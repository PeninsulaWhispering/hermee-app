import { WsClient, GatewayEvent, ServerRequest } from './WsClient';
import { ApiError } from '../model/Types';
import { AuthManager } from './AuthManager';
import util from '@ohos.util';
import hilog from '@ohos.hilog';
import { NET_OFFLINE_MSG } from '../common/NetErr';
import { onGatewayEvent, onGatewayServerRequest } from '../common/Notifier';

/** 连接编排：ws-ticket → connect → 等 gateway.ready → client.capabilities。
 *  断线自动重连（2/4/8s 退避，重连后重跑握手并通知页面重建状态）。
 */

const READY_TIMEOUT_MS = 10000;
const DEFAULT_CALL_TIMEOUT_MS = 60000;
const LONG_CALL_TIMEOUT_MS = 300000;

interface ReplayResult {
  events: Array<GatewayEvent>;
  lastSequence: number;
  replayEpoch: string;
  truncated: boolean;
  snapshotRequired: boolean;
}

export class Gateway {
  private server: string;
  private cookie: string;
  private ws: WsClient | null = null;
  private connecting: Promise<void> | null = null;
  private backoffIdx: number = 0;
  private manuallyClosed: boolean = false;

  onEvent: ((e: GatewayEvent) => void) | null = null;
  onRequest: ((r: ServerRequest) => void) | null = null;
  onDisconnected: (() => void) | null = null;
  onReconnected: (() => void) | null = null;

  constructor(server: string, cookie: string) {
    this.server = server;
    this.cookie = cookie;
  }

  isConnected(): boolean {
    return this.ws !== null && this.ws.isConnected();
  }

  /** M8批3：liveness——socket 假活（NAT 掐死未感知）时距上次收帧会很长 */
  msSinceRecv(): number {
    if (this.ws === null) {
      return Number.MAX_SAFE_INTEGER;
    }
    return this.ws.msSinceRecv();
  }

  /** M8批3：强制断开重连（死 socket 时 ensureConnected 会被假活短路，须先拆） */
  forceReconnect(): Promise<void> {
    this.backoffIdx = 0;
    this.close();
    this.manuallyClosed = false;
    return this.ensureConnected();
  }

  setCookie(c: string): void {
    this.cookie = c;
  }

  /** M16：当前网关所连服务器（切服务器检测用） */
  getServer(): string {
    return this.server;
  }

  /** 建立连接并完成握手；已在连接中则复用同一个 Promise */
  ensureConnected(): Promise<void> {
    if (this.isConnected()) {
      return Promise.resolve();
    }
    if (this.connecting !== null) {
      return this.connecting;
    }
    this.manuallyClosed = false;
    this.connecting = this.doConnect().then(() => {
      this.connecting = null;
      this.backoffIdx = 0;
    }).catch((e: Error) => {
      this.connecting = null;
      throw e;
    });
    return this.connecting;
  }

  private async doConnect(): Promise<void> {
    const client = new WsClient();
    this.ws = client;
    client.onEvent = (e: GatewayEvent) => {
      // 全局事件钩子：维护后台保活态 + 发后台通知（不依赖聊天页实例）
      onGatewayEvent(e);
      if (this.onEvent !== null) {
        this.onEvent(e);
      }
    };
    client.onRequest = (r: ServerRequest) => {
      onGatewayServerRequest(r.method, r.id, r.params);
      if (this.onRequest !== null) {
        this.onRequest(r);
      }
    };
    client.onClosed = () => {
      this.handleClosed();
    };
    let ticket: string = '';
    this.cookie = AuthManager.cookieOr(this.cookie);
    try {
      ticket = await client.fetchTicket(this.server, this.cookie);
    } catch (e) {
      const ae: Error = e as Error;
      // cookie 过期/不匹配（401）→ 先用已存账号密码自动重登一次，换新 cookie 再取票重试；
      // 自动重登失败才置 manuallyClosed 阻断 handleClosed 的自动重连循环，交由页面提示去登录。
      if (ae.message.indexOf('(HTTP 401)') >= 0) {
        const ok = await AuthManager.relogin();
        if (ok) {
          this.cookie = AuthManager.cookieOr(this.cookie);
          hilog.info(0x0000, 'HERMES_WS', 'ws-ticket 401 → auto relogin ok, retry');
          try {
            ticket = await client.fetchTicket(this.server, this.cookie);
          } catch (e2) {
            const ae2: Error = e2 as Error;
            if (ae2.message.indexOf('(HTTP 401)') >= 0) {
              this.manuallyClosed = true;
            }
            throw ae2;
          }
        } else {
          this.manuallyClosed = true;
          throw ae;
        }
      } else {
        throw ae;
      }
    }
    await client.connect(this.server, this.cookie, ticket);
    // 等 gateway.ready 首帧
    await this.waitReady(client);
    await client.call('client.capabilities', this.capParams(), DEFAULT_CALL_TIMEOUT_MS);
  }

  private capParams(): Record<string, Object> {
    const p: Record<string, Object> = {};
    p['server_requests'] = true;
    return p;
  }

  private waitReady(client: WsClient): Promise<void> {
    return new Promise<void>((resolve, reject) => {
      const timer = setTimeout(() => {
        reject(new ApiError(-2, NET_OFFLINE_MSG));
      }, READY_TIMEOUT_MS);
      const prev = client.onEvent;
      client.onEvent = (e: GatewayEvent) => {
        if (prev !== null) {
          prev(e);
        }
        if (e.type === 'gateway.ready') {
          clearTimeout(timer);
          client.onEvent = prev;
          resolve();
        }
      };
    });
  }

  private handleClosed(): void {
    if (this.onDisconnected !== null) {
      this.onDisconnected();
    }
    if (this.manuallyClosed) {
      return;
    }
    // M8批3：指数退避 1s/2s/5s/10s，之后 30s 循环
    const delays = [1000, 2000, 5000, 10000];
    const delay = this.backoffIdx < delays.length ? delays[this.backoffIdx] : 30000;
    this.backoffIdx++;
    setTimeout(() => {
      this.ensureConnected().then(() => {
        if (this.onReconnected !== null) {
          this.onReconnected();
        }
      }).catch((e: Error) => {
        this.handleClosed();
      });
    }, delay);
  }

  close(): void {
    this.manuallyClosed = true;
    if (this.ws !== null) {
      this.ws.close();
      this.ws = null;
    }
  }

  call(method: string, params: Record<string, Object>, timeoutMs: number = DEFAULT_CALL_TIMEOUT_MS):
    Promise<Record<string, Object>> {
    if (this.ws === null) {
      return Promise.reject(new ApiError(0, NET_OFFLINE_MSG));
    }
    return this.ws.call(method, params, timeoutMs);
  }

  /** 断线补事件：session.events.since */
  async eventsSince(sessionId: string, lastSequence: number, replayEpoch: string): Promise<ReplayResult> {
    const p: Record<string, Object> = {};
    p['session_id'] = sessionId;
    p['last_sequence'] = lastSequence;
    if (replayEpoch.length > 0) {
      p['replay_epoch'] = replayEpoch;
    }
    const r = await this.call('session.events.since', p, DEFAULT_CALL_TIMEOUT_MS);
    const evList = r['events'] as Array<Object>;
    const events: Array<GatewayEvent> = [];
    if (evList !== undefined && evList !== null) {
      for (const item of evList) {
        const e = item as Record<string, Object>;
        const payload = (e['payload'] ?? {}) as Record<string, Object>;
        events.push({
          type: typeof e['type'] === 'string' ? e['type'] as string : '',
          sessionId: typeof e['session_id'] === 'string' ? e['session_id'] as string : sessionId,
          seq: typeof e['seq'] === 'number' ? e['seq'] as number : 0,
          executionGeneration: typeof e['execution_generation'] === 'number'
            ? e['execution_generation'] as number : 0,
          payload: payload
        } as GatewayEvent);
      }
    }
    const out: ReplayResult = {
      events: events,
      lastSequence: typeof r['last_sequence'] === 'number' ? r['last_sequence'] as number : lastSequence,
      replayEpoch: typeof r['replay_epoch'] === 'string' ? r['replay_epoch'] as string : replayEpoch,
      truncated: r['truncated'] === true,
      snapshotRequired: r['snapshot_required'] === true
    };
    return out;
  }

  /** 旧线兼容：以 error 帧拒绝服务端请求 */
  respondRequestError(id: string): void {
    if (this.ws !== null) {
      this.ws.respondError(id, -32601, 'unsupported request method');
    }
  }

  /** 旧线兼容：直接应答服务端→客户端请求帧 */
  respondRequest(id: string, result: Record<string, Object>): void {
    if (this.ws !== null) {
      this.ws.respond(id, result);
    }
  }

  /** 审批应答（canonical，结果需 ≥300s 超时） */
  respondApproval(sessionId: string, executionGeneration: number, promptId: string, choice: string):
    Promise<Record<string, Object>> {
    const p: Record<string, Object> = {};
    p['session_id'] = sessionId;
    p['execution_generation'] = executionGeneration;
    p['prompt_id'] = promptId;
    p['choice'] = choice;
    return this.call('approval.respond', p, LONG_CALL_TIMEOUT_MS);
  }

  longTimeout(): number {
    return LONG_CALL_TIMEOUT_MS;
  }

  /** M7批C 第 2 项：删除会话——revision/generation 从 resume 快照取，冲突时刷新重试一次 */
  async deleteSession(sessionId: string): Promise<Record<string, Object>> {
    const snap = await this.call('session.resume', this.oneParam('session_id', sessionId),
      DEFAULT_CALL_TIMEOUT_MS);
    let revision = typeof snap['revision'] === 'number' ? snap['revision'] as number : 0;
    let generation = typeof snap['execution_generation'] === 'number'
      ? snap['execution_generation'] as number : 0;
    const attempt = async (): Promise<Record<string, Object>> => {
      const p: Record<string, Object> = {};
      p['session_id'] = sessionId;
      p['request_id'] = util.generateRandomUUID(false);
      p['expected_revision'] = revision;
      p['expected_generation'] = generation;
      p['operation'] = 'delete';
      p['payload'] = {} as Record<string, Object>;
      return await this.call('session.mutate', p, LONG_CALL_TIMEOUT_MS);
    };
    try {
      return await attempt();
    } catch (e) {
      const err = e as Error;
      if (err.message.indexOf('revision_conflict') >= 0 || err.message.indexOf('stale_generation') >= 0) {
        const snap2 = await this.call('session.resume', this.oneParam('session_id', sessionId),
          DEFAULT_CALL_TIMEOUT_MS);
        revision = typeof snap2['revision'] === 'number' ? snap2['revision'] as number : 0;
        generation = typeof snap2['execution_generation'] === 'number'
          ? snap2['execution_generation'] as number : 0;
        return await attempt();
      }
      throw new Error(err.message);
    }
  }

  /** M11：会话置顶/取消置顶——canonical session.mutate operation "sidebar"，
   *  payload {pinned: bool}；只需 expected_revision（sidebar 不属 generation 级操作，已核
   *  persistence/authority/runtime.py METADATA_FIELDS 与 canonical.py L97）。冲突时刷新 revision 重试一次。 */
  async pinSession(sessionId: string, pinned: boolean): Promise<Record<string, Object>> {
    const snap = await this.call('session.resume', this.oneParam('session_id', sessionId),
      DEFAULT_CALL_TIMEOUT_MS);
    let revision = typeof snap['revision'] === 'number' ? snap['revision'] as number : 0;
    const attempt = async (): Promise<Record<string, Object>> => {
      const p: Record<string, Object> = {};
      p['session_id'] = sessionId;
      p['request_id'] = util.generateRandomUUID(false);
      p['expected_revision'] = revision;
      p['operation'] = 'sidebar';
      const pl: Record<string, Object> = {};
      pl['pinned'] = pinned;
      p['payload'] = pl;
      return await this.call('session.mutate', p, LONG_CALL_TIMEOUT_MS);
    };
    try {
      return await attempt();
    } catch (e) {
      const err = e as Error;
      if (err.message.indexOf('revision_conflict') >= 0) {
        const snap2 = await this.call('session.resume', this.oneParam('session_id', sessionId),
          DEFAULT_CALL_TIMEOUT_MS);
        revision = typeof snap2['revision'] === 'number' ? snap2['revision'] as number : 0;
        return await attempt();
      }
      throw new Error(err.message);
    }
  }

  private oneParam(k: string, v: string): Record<string, Object> {
    const p: Record<string, Object> = {};
    p[k] = v;
    return p;
  }

  /**
   * M19：通用 session.mutate（先 session.resume 取 revision/generation，冲突自动刷新重试一次）。
   * 对齐 gateway/session_mutations.py：rename {title} / archive {archived} / sidebar {pinned} /
   * rewind {target_message_id} / branch {through_message_id} / delete {} / compress / reset / model / reasoning。
   */
  async mutateSession(sessionId: string, operation: string, payload: Record<string, Object>): Promise<Record<string, Object>> {
    const snap = await this.call('session.resume', this.oneParam('session_id', sessionId),
      DEFAULT_CALL_TIMEOUT_MS);
    let revision = typeof snap['revision'] === 'number' ? snap['revision'] as number : 0;
    let generation = typeof snap['execution_generation'] === 'number'
      ? snap['execution_generation'] as number : 0;
    const attempt = async (): Promise<Record<string, Object>> => {
      const p: Record<string, Object> = {};
      p['session_id'] = sessionId;
      p['request_id'] = util.generateRandomUUID(false);
      p['expected_revision'] = revision;
      p['expected_generation'] = generation;
      p['operation'] = operation;
      p['payload'] = payload;
      return await this.call('session.mutate', p, LONG_CALL_TIMEOUT_MS);
    };
    try {
      return await attempt();
    } catch (e) {
      const err = e as Error;
      if (err.message.indexOf('revision_conflict') >= 0 || err.message.indexOf('stale_generation') >= 0) {
        const snap2 = await this.call('session.resume', this.oneParam('session_id', sessionId),
          DEFAULT_CALL_TIMEOUT_MS);
        revision = typeof snap2['revision'] === 'number' ? snap2['revision'] as number : 0;
        generation = typeof snap2['execution_generation'] === 'number'
          ? snap2['execution_generation'] as number : 0;
        return await attempt();
      }
      throw new Error(err.message);
    }
  }

  /** M19：重命名 */
  async renameSession(sessionId: string, title: string): Promise<Record<string, Object>> {
    const pl: Record<string, Object> = {};
    pl['title'] = title;
    return await this.mutateSession(sessionId, 'rename', pl);
  }

  /** M19：归档 / 取消归档 */
  async archiveSession(sessionId: string, archived: boolean): Promise<Record<string, Object>> {
    const pl: Record<string, Object> = {};
    pl['archived'] = archived;
    return await this.mutateSession(sessionId, 'archive', pl);
  }
}
