import webSocket from '@ohos.net.webSocket';
import { BusinessError } from '@ohos.base';
import http from '@ohos.net.http';
import { ApiError } from '../model/Types';
import hilog from '@ohos.hilog';
import util from '@ohos.util';
import { AuthManager } from './AuthManager';
import { transportVerdict } from './Transport';
import { NET_OFFLINE_MSG, NET_CERT_MSG, isCertErrorText } from '../common/NetErr';

/** JSON-RPC 2.0 over WebSocket（文本帧）。
 *  - call(): 请求按 id 配对，默认超时 60s（审批等长操作自行传 300000）
 *  - 通知 method:"event" 交给 onEvent
 *  - 服务端→客户端请求（带 id 的 method，如 approval/clarify）交给 onRequest，由 UI 应答 respond()
 */

interface PendingCall {
  resolve: (value: Record<string, Object>) => void;
  reject: (e: ApiError) => void;
}

export interface GatewayEvent {
  type: string;
  sessionId: string;
  seq: number;
  // M163d：事件帧顶层带 execution_generation（服务端每轮递增），停止/审批要跟住最新值
  executionGeneration: number;
  payload: Record<string, Object>;
}

export interface ServerRequest {
  id: string;
  method: string;
  params: Record<string, Object>;
}

export class WsClient {
  private ws: webSocket.WebSocket | null = null;
  private nextIdNum: number = 1;
  private pending: Map<string, PendingCall> = new Map();
  private ready: boolean = false;
  // M8批3：keepalive + liveness（蜂窝 NAT 掐空闲 TCP；活跃期暂停保活计时）
  private lastRecvMs: number = 0;
  private lastActivityMs: number = 0;
  private keepaliveTimer: number = -1;
  private keepaliveFailStreak: number = 0;

  onEvent: ((e: GatewayEvent) => void) | null = null;
  onRequest: ((r: ServerRequest) => void) | null = null;
  onClosed: (() => void) | null = null;

  isConnected(): boolean {
    return this.ready;
  }

  /** 距最近一次收到服务端帧的毫秒数（liveness 检查用） */
  msSinceRecv(): number {
    if (this.lastRecvMs === 0) {
      return Number.MAX_SAFE_INTEGER;
    }
    return Date.now() - this.lastRecvMs;
  }

  /** 先取一次性 ticket 再连 WS；解析完 gateway.ready 与 client.capabilities 由 Gateway 编排 */
  async connect(server: string, cookie: string, ticket: string): Promise<void> {
    // M170 安全底线：与 HTTP 同规则（公网必须 https→wss，私网 http→ws 放行）
    const verdict = transportVerdict(server);
    if (verdict.length > 0) {
      throw new ApiError(0, verdict);
    }
    const url = server.replace(/^http/, 'ws') + '/api/ws?ticket=' + encodeURIComponent(ticket);
    this.ws = webSocket.createWebSocket();
    this.bindHandlers();
    await new Promise<string>((resolve, reject) => {
      this.ws!.connect(url, (err: BusinessError, value: Object) => {
        if (err !== undefined && err !== null) {
          hilog.info(0x0000, 'HERMES_WS', 'open fail: ' + err.code + ' ' + err.message);
          reject(new ApiError(0, isCertErrorText(err.message) ? NET_CERT_MSG : NET_OFFLINE_MSG));
        } else {
          hilog.info(0x0000, 'HERMES_WS', 'open ok');
          resolve(value as string);
        }
      });
    });
    this.ready = true;
    this.lastRecvMs = Date.now();
    this.lastActivityMs = this.lastRecvMs;
    this.startKeepalive();
  }

  /** M8批3：空闲期每 20s 发轻量保活——任何带 id 的响应（成功或错误）都证明 socket 双向存活；
   *  连续 2 次失败(5s 超时/发送失败)→ 强制关闭进重连。活跃（15s 内有收到帧）时跳过本轮保活。
   *  M196：原来发的是 `client.activity {}`——网关现在真实现了这个方法，空参缺 sessions 被拒
   *  （invalid_params：sessions 必须是 ≤16 个 id 的数组），每 60s 在网关日志刷一条 WARNING。
   *  client.activity 是「用户正在看哪个会话」的在线状态上报，带着 can_alert/away 语义，拿来当心跳会污染
   *  通知判定；心跳改发只读且最小化的 `session.list {limit:1}`（scope 默认 live，返回至多 1 条），无副作用。 */
  private startKeepalive(): void {
    this.stopKeepalive();
    const tick = (): void => {
      this.keepaliveTimer = setTimeout(() => {
        if (!this.ready) {
          return;
        }
        if (Date.now() - this.lastRecvMs < 15000) {
          // 活跃期：暂停计时，无需保活
          this.keepaliveFailStreak = 0;
          tick();
          return;
        }
        const ok = (): void => {
          this.keepaliveFailStreak = 0;
          tick();
        };
        const fail = (): void => {
          this.keepaliveFailStreak++;
          hilog.info(0x0000, 'HERMES_WS', 'keepalive fail streak=' + this.keepaliveFailStreak);
          if (this.keepaliveFailStreak >= 2) {
            hilog.info(0x0000, 'HERMES_WS', 'keepalive dead → force close');
            this.close();
            return;
          }
          tick();
        };
        // 真机教训（18:21 hilog）：服务端回 JSON-RPC error —— error 回包同样证明 socket 双向存活；
        // 只有超时（5s 内无任何帧）才判死。否则活着也误判死、白白重连。
        const sentAtMs: number = Date.now();
        const kp: Record<string, Object> = {};
        kp['limit'] = 1;
        this.call('session.list', kp, 5000).then(ok)
          .catch((e: ApiError) => {
            if (this.lastRecvMs >= sentAtMs) {
              ok(); // 期间收到过任何帧（含本请求的 error 回包）→ 连接活着
            } else {
              fail();
            }
          });
      }, 20000);
    };
    tick();
  }

  private stopKeepalive(): void {
    if (this.keepaliveTimer >= 0) {
      clearTimeout(this.keepaliveTimer);
      this.keepaliveTimer = -1;
    }
    this.keepaliveFailStreak = 0;
  }

  /** 取一次性 ws-ticket（TTL 30s） */
  async fetchTicket(server: string, cookie: string): Promise<string> {
    const client = http.createHttp();
    try {
      const hdr: Record<string, string> = { 'Cookie': cookie };
      const resp = await client.request(server + '/api/auth/ws-ticket', {
        method: http.RequestMethod.POST,
        header: hdr,
        readTimeout: 8000,
        connectTimeout: 8000,
        expectDataType: http.HttpDataType.STRING
      });
      // 票据响应若带 Set-Cookie（服务端续签）→ 吸收进登录态并落盘
      AuthManager.absorb(cookie, resp.header as Object);
      if (resp.responseCode !== 200) {
        throw new ApiError(resp.responseCode, '获取 ws-ticket 失败 (HTTP ' + resp.responseCode + ')');
      }
      const o = JSON.parse(resp.result as string) as Record<string, Object>;
      const t = typeof o['ticket'] === 'string' ? o['ticket'] as string : '';
      if (t.length === 0) {
        throw new ApiError(-1, 'ws-ticket 为空');
      }
      return t;
    } catch (e) {
      const err = e as Error;
      if (err !== undefined && err !== null && isCertErrorText(err.message)) {
        throw new ApiError(0, NET_CERT_MSG);
      }
      throw err;
    } finally {
      client.destroy();
    }
  }

  close(): void {
    this.stopKeepalive();
    this.ready = false;
    this.rejectAll('连接已关闭');
    if (this.ws !== null) {
      try {
        this.ws.close();
      } catch (e) {
        // 忽略关闭异常
      }
      this.ws = null;
    }
  }

  /** JSON-RPC 请求 */
  call(method: string, params: Record<string, Object>, timeoutMs: number): Promise<Record<string, Object>> {
    const id = 'r' + this.nextIdNum;
    this.nextIdNum++;
    const frame: RpcFrame = {
      jsonrpc: '2.0',
      id: id,
      method: method,
      params: params
    };
    const ws = this.ws;
    if (ws === null || !this.ready) {
      return Promise.reject(new ApiError(0, NET_OFFLINE_MSG));
    }
    return new Promise<Record<string, Object>>((resolve, reject) => {
      this.pending.set(id, { resolve: resolve, reject: reject } as PendingCall);
      hilog.info(0x0000, 'HERMES_WS', 'send ' + method + ' id=' + id);
      ws.send(JSON.stringify(frame), (err: BusinessError) => {
        if (err !== undefined && err !== null) {
          this.pending.delete(id);
          reject(new ApiError(0, NET_OFFLINE_MSG));
          return;
        }
        setTimeout(() => {
          if (this.pending.has(id)) {
            this.pending.delete(id);
            reject(new ApiError(-2, NET_OFFLINE_MSG));
          }
        }, timeoutMs);
      });
    });
  }

  /** 应答服务端→客户端请求 */
  respond(id: string, result: Record<string, Object>): void {
    const frame: RpcResponseFrame = {
      jsonrpc: '2.0',
      id: id,
      result: result
    };
    if (this.ws !== null && this.ready) {
      this.ws.send(JSON.stringify(frame), (err: BusinessError) => {
        // 应答失败不中断 UI
      });
    }
  }

  /** 以 JSON-RPC error 帧拒绝服务端请求 */
  respondError(id: string, code: number, message: string): void {
    const frame: RpcErrorFrame = {
      jsonrpc: '2.0',
      id: id,
      error: { code: code, message: message } as RpcErrorBody
    };
    if (this.ws !== null && this.ready) {
      this.ws.send(JSON.stringify(frame), (err: BusinessError) => {
        // 忽略
      });
    }
  }

  private bindHandlers(): void {
    const ws = this.ws!;
    ws.on('message', (err: BusinessError, value: string | ArrayBuffer) => {
      if (err !== undefined && err !== null) {
        return;
      }
      if (typeof value === 'string') {
        this.handleFrame(value);
        return;
      }
      // 二进制帧：UTF-8 解码后按文本处理
      try {
        const decoder = util.TextDecoder.create('utf-8');
        const text = decoder.decodeToString(new Uint8Array(value));
        this.handleFrame(text);
      } catch (e) {
        hilog.info(0x0000, 'HERMES_WS', 'decode fail');
      }
    });
    ws.on('close', (err: BusinessError, value: Object) => {
      hilog.info(0x0000, 'HERMES_WS', 'closed');
      this.ready = false;
      this.rejectAll('连接已关闭');
      if (this.onClosed !== null) {
        this.onClosed();
      }
    });
    ws.on('error', (err: Error) => {
      hilog.info(0x0000, 'HERMES_WS', 'ws error: ' + (err !== undefined && err !== null ? err.message : '?'));
      this.ready = false;
      this.rejectAll('连接错误');
      if (this.onClosed !== null) {
        this.onClosed();
      }
    });
  }

  private rejectAll(reason: string): void {
    const ids: Array<string> = [];
    this.pending.forEach((p: PendingCall, id: string) => {
      ids.push(id);
    });
    for (const id of ids) {
      const p = this.pending.get(id);
      if (p !== undefined) {
        p.reject(new ApiError(0, reason));
      }
    }
    this.pending = new Map();
  }

  private handleFrame(text: string): void {
    hilog.info(0x0000, 'HERMES_WS', 'recv ' + text.substring(0, 200));
    this.lastRecvMs = Date.now();
    this.lastActivityMs = this.lastRecvMs;
    let o: Record<string, Object>;
    try {
      o = JSON.parse(text) as Record<string, Object>;
    } catch (e) {
      return;
    }
    const idVal = o['id'];
    const method = typeof o['method'] === 'string' ? o['method'] as string : '';
    // 1) 响应（带 id，无 method）
    if (idVal !== undefined && idVal !== null && method.length === 0) {
      const id = '' + idVal;
      const p = this.pending.get(id);
      if (p === undefined) {
        return;
      }
      this.pending.delete(id);
      const errObj = o['error'] as Record<string, Object>;
      if (errObj !== undefined && errObj !== null) {
        const msg = typeof errObj['message'] === 'string' ? errObj['message'] as string : 'RPC 错误';
        p.reject(new ApiError(-1, msg));
      } else {
        const res = o['result'] as Record<string, Object>;
        p.resolve(res !== undefined && res !== null ? res : {} as Record<string, Object>);
      }
      return;
    }
    // 2) 服务端→客户端请求（带 id 且有 method，且非 event）
    if (idVal !== undefined && idVal !== null && method.length > 0 && method !== 'event') {
      if (this.onRequest !== null) {
        const params = (o['params'] ?? {}) as Record<string, Object>;
        this.onRequest({ id: '' + idVal, method: method, params: params } as ServerRequest);
      }
      return;
    }
    // 3) 通知
    if (method === 'event') {
      const params = (o['params'] ?? {}) as Record<string, Object>;
      const payload = (params['payload'] ?? {}) as Record<string, Object>;
      const ev: GatewayEvent = {
        type: typeof params['type'] === 'string' ? params['type'] as string : '',
        sessionId: typeof params['session_id'] === 'string' ? params['session_id'] as string : '',
        seq: typeof params['seq'] === 'number' ? params['seq'] as number : 0,
        executionGeneration: typeof params['execution_generation'] === 'number'
          ? params['execution_generation'] as number : 0,
        payload: payload
      };
      if (this.onEvent !== null) {
        this.onEvent(ev);
      }
    }
  }
}

interface RpcFrame {
  jsonrpc: string;
  id: string;
  method: string;
  params: Record<string, Object>;
}

interface RpcErrorBody {
  code: number;
  message: string;
}

interface RpcErrorFrame {
  jsonrpc: string;
  id: string;
  error: RpcErrorBody;
}

interface RpcResponseFrame {
  jsonrpc: string;
  id: string;
  result: Record<string, Object>;
}
