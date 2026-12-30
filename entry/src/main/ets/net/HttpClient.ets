import http from '@ohos.net.http';
import hilog from '@ohos.hilog';
import { StatusInfo, MeInfo, SessionInfo, MessageRow, LoginResult, ApiError } from '../model/Types';
import { AuthManager } from './AuthManager';
import { hostOf, isPrivateHost, transportVerdict } from './Transport';
import { NET_OFFLINE_MSG, NET_CERT_MSG, NET_TIMEOUT_MSG, isCertErrorText, classifyNetError } from '../common/NetErr';

/**
 * M131：/api/model/options 的 provider/model 行（对应网关 contracts ModelOptionProvider + ModelCapabilities / ModelPricing）。
 * baseline: provider=slug、model=模型 id；M131 起带上桌面端选择器要用的名字/能力/价格/可用性。
 */
export interface ModelOption {
  provider: string;        // slug
  providerName: string;    // 展示名（无则=slug）
  model: string;           // 模型 id
  fast: boolean;           // 能力：快速
  reasoning: boolean;      // 能力：思考模型
  efforts: Array<string>;  // 声明的思考档位（空=全套阶梯）
  canDisable: boolean;     // 可关闭思考（none）
  free: boolean;           // 免费
  authed: boolean;         // 该提供商已配置凭据
  custom: boolean;         // 用户自定义提供商
  current: boolean;        // 当前生效（payload.model / payload.provider）
  limited: number;         // 0 正常，1 账号限额，2 仅该模型限额
  featured: boolean;       // 在提供商 featured_models 短名单里（M132：未自定义可见性时默认展示）
  featuredCount: number;   // 该提供商 featured_models 条数（0=没有短名单，默认取前 50）
  idxInProv: number;       // 在所属提供商 models 里的下标（M132 默认前 50 用）
}

/** M135：用量统计（GET /api/analytics/usage） */
export interface UsageTotals {
  sessions: number;
  apiCalls: number;
  input: number;
  output: number;
  cacheRead: number;
  reasoning: number;
  estimatedCost: number;
  actualCost: number;
}

export interface UsageDay {
  day: string;
  input: number;
  output: number;
  cacheRead: number;
  reasoning: number;
  estimatedCost: number;
  apiCalls: number;
  sessions: number;
}

export interface UsageModel {
  model: string;
  apiCalls: number;
  input: number;
  output: number;
  estimatedCost: number;
  sessions: number;
}

export interface UsageReport {
  totals: UsageTotals;
  daily: Array<UsageDay>;
  byModel: Array<UsageModel>;
  periodDays: number;
}

/** M135：fallback_providers 条目（config.yaml 顶层） */
export interface FallbackEntry {
  provider: string;
  model: string;
}

/** M135：模型设置（GET /api/config?include_defaults=false） */
export interface ModelConfigState {
  main: string;
  mainProvider: string;
  fallbacks: Array<FallbackEntry>;
}

/** M135：POST /api/model/set 的结果（选择守卫会回 confirm_required） */
export interface ModelSetResult {
  ok: boolean;
  confirmRequired: boolean;
  confirmMessage: string;
  error: string;
}

/** M142：例行任务（GET /api/cron/jobs，桌面端 CronJob 契约子集） */
export interface CronJob {
  id: string;
  name: string;
  prompt: string;
  scheduleDisplay: string;   // "every 30m" / "0 9 * * *"
  scheduleKind: string;      // 'interval' | 'cron' | 'once' | ''
  enabled: boolean;
  state: string;             // 'scheduled' | 'paused' | 'completed' | 'blocked' ...
  nextRunAt: number;         // ms（0=未知/无）
  lastRunAt: number;         // ms
  lastStatus: string;        // 'ok' | 'error' | ''
  lastError: string;
  deliver: string;
  failureStreak: number;
  lastRunSilent: boolean;
  noAgent: boolean;
  model: string;
  live: boolean;             // 有执行中的 run（latest_execution/live_execution 为 claimed/running）
  repeatTimes: number;       // 0=不限
  repeatCompleted: number;
}

/** M142：例行任务的一次运行记录（GET /api/cron/jobs/{id}/runs） */
export interface CronRun {
  id: string;
  title: string;
  preview: string;
  startedAt: number;    // ms
  endedAt: number;      // ms（0=未结束）
  active: boolean;
  outcome: string;      // 执行账本结论（ok/failed/cancelled…），可能为空
  delivery: string;
  inputTokens: number;
  outputTokens: number;
  messageCount: number;
}

/** M142：投递目标（GET /api/cron/delivery-targets） */
export interface CronTarget {
  id: string;
  name: string;
  homeTargetSet: boolean;
}

/** 时间字段归一：ISO 字符串或 epoch 秒/毫秒 → ms（0=无效） */
export function cronTimeMs(v: Object | undefined): number {
  if (v === undefined || v === null) {
    return 0;
  }
  if (typeof v === 'number') {
    const n = v as number;
    if (n <= 0) {
      return 0;
    }
    return n < 100000000000 ? Math.round(n * 1000) : Math.round(n);
  }
  if (typeof v === 'string') {
    const s = (v as string).trim();
    if (s.length === 0) {
      return 0;
    }
    const n = parseFloat(s);
    if (!isNaN(n) && s.indexOf('-') < 0 && s.indexOf(':') < 0 && s.indexOf('T') < 0) {
      return n < 100000000000 ? Math.round(n * 1000) : Math.round(n);
    }
    const t = Date.parse(s);
    return isNaN(t) ? 0 : t;
  }
  return 0;
}

/** 归一化服务器地址：去尾部斜杠；未写 scheme 时按主机类型选择（私网 http / 公网 https） */
export function normalizeServer(raw: string): string {
  let s = raw.trim();
  if (s.length === 0) {
    return s;
  }
  if (!s.startsWith('http://') && !s.startsWith('https://')) {
    s = (isPrivateHost(hostOf(s)) ? 'http://' : 'https://') + s;
  }
  while (s.endsWith('/')) {
    s = s.substring(0, s.length - 1);
  }
  return s;
}

/** 从响应头提取 Set-Cookie，拼成请求用 Cookie 值（取每个 cookie 的 name=value） */
function extractCookies(header: Object): string {
  const rec = header as Record<string, Object>;
  let raw = rec['set-cookie'];
  if (raw === undefined || raw === null) {
    raw = rec['Set-Cookie'];
  }
  if (raw === undefined || raw === null) {
    return '';
  }
  const parts: Array<string> = [];
  if (Array.isArray(raw)) {
    const arr = raw as Array<string>;
    for (const line of arr) {
      parts.push(line);
    }
  } else {
    parts.push(raw as string);
  }
  const pairs: Array<string> = [];
  for (const line of parts) {
    const first = line.split(';')[0].trim();
    if (first.length > 0) {
      pairs.push(first);
    }
  }
  return pairs.join('; ');
}

interface RespText {
  code: number;
  body: string;
  cookie: string;
  header: Object;
}

async function requestRaw(url: string, method: string, cookie: string,
  bodyObj: Object | null, timeoutMs: number): Promise<RespText> {
  // M170 安全底线：公网明文 HTTP 一律拒绝（私网 http 由连接页提示确认）
  const verdict = transportVerdict(url);
  if (verdict.length > 0) {
    throw new ApiError(0, verdict);
  }
  const client = http.createHttp();
  try {
    const hdr: Record<string, string> = {};
    if (cookie.length > 0) {
      hdr['Cookie'] = cookie;
    }
    if (bodyObj !== null) {
      hdr['Content-Type'] = 'application/json';
    }
    const opts: http.HttpRequestOptions = {
      method: method as http.RequestMethod,
      header: hdr,
      readTimeout: timeoutMs,
      connectTimeout: timeoutMs,
      expectDataType: http.HttpDataType.STRING
    };
    if (bodyObj !== null) {
      opts.extraData = JSON.stringify(bodyObj);
    }
    const resp = await client.request(url, opts);
    return {
      code: resp.responseCode,
      body: resp.result as string,
      cookie: extractCookies(resp.header),
      header: resp.header as Object
    };
  } catch (e) {
    const err = e as BusinessErrorLike;
    // M225：按系统错误码/文本细分——地址解析失败 / 端口拒绝(服务未起) / 地址格式 / 超时 / 证书 / 其它断网
    const code: number = err !== undefined && err !== null && err.code !== undefined ? err.code as number : 0;
    const msg: string = err !== undefined && err !== null && err.message !== undefined ? err.message : '';
    throw new ApiError(0, classifyNetError(code, msg));
  } finally {
    client.destroy();
  }
}

interface BusinessErrorLike {
  code?: number;
  message?: string;
}

/** M217：底层是否为读/连超时（系统 http 超时错误码 2300028，或英文 timeout 文本） */
function isTimeoutError(err: BusinessErrorLike): boolean {
  if (err === undefined || err === null) {
    return false;
  }
  if (err.code === 2300028) {
    return true;
  }
  const m: string = err.message !== undefined ? err.message.toLowerCase() : '';
  return m.indexOf('timeout') >= 0 || m.indexOf('timed out') >= 0;
}

/** M20：历史分页结果 */
export interface MsgPage {
  rows: Array<MessageRow>;
  hasMore: boolean;
  nextCursor: string;
}

function parseObj(body: string): Record<string, Object> {
  try {
    const o = JSON.parse(body) as Object;
    return o as Record<string, Object>;
  } catch (e) {
    throw new ApiError(-1, '响应不是合法 JSON');
  }
}

export interface FsEntry {
  name: string;
  path: string;
  isDirectory: boolean;
}

export interface FsListResult {
  entries: Array<FsEntry>;
  error: string;
}

export interface FsTextResult {
  binary: boolean;
  byteSize: number;
  language: string;
  mimeType: string;
  text: string;
  truncated: boolean;
}

export class ApiClient {
  private server: string;
  private cookie: string;

  constructor(server: string, cookie: string) {
    this.server = normalizeServer(server);
    this.cookie = cookie;
  }

  getServer(): string {
    return this.server;
  }

  getCookie(): string {
    return this.cookie;
  }

  setCookie(c: string): void {
    this.cookie = c;
  }

  /**
   * 带登录态的请求：
   * - 响应带 Set-Cookie（服务端续签）→ 合并进 cookie 并落盘，后续请求用新的；
   * - 401 → 用已存账号密码自动重登一次换新 cookie 重试，仍失败才把 401 抛给上层。
   */
  private async req(url: string, method: http.RequestMethod, bodyObj: Object | null,
    timeoutMs: number): Promise<RespText> {
    let r = await requestRaw(url, method, this.cookie, bodyObj, timeoutMs);
    if (r.cookie.length > 0) {
      this.cookie = AuthManager.absorb(this.cookie, r.header);
    }
    if (r.code === 401) {
      const ok = await AuthManager.relogin();
      if (ok) {
        this.cookie = AuthManager.cookieOr(this.cookie);
        r = await requestRaw(url, method, this.cookie, bodyObj, timeoutMs);
        if (r.cookie.length > 0) {
          this.cookie = AuthManager.absorb(this.cookie, r.header);
        }
      }
    }
    return r;
  }

  /** M216：GET /api/fs/default-cwd —— 当前工作目录（文件树根） */
  async fsDefaultCwd(): Promise<string> {
    const r = await this.req(this.server + '/api/fs/default-cwd', http.RequestMethod.GET, null, 8000);
    if (r.code !== 200) {
      throw new ApiError(r.code, '获取工作目录失败 (HTTP ' + r.code + ')');
    }
    const o = parseObj(r.body);
    return typeof o['cwd'] === 'string' ? o['cwd'] as string : '';
  }

  /** M216：GET /api/fs/list?path=… —— 目录列表（网关 /api/fs 系列，与桌面端文件树同源） */
  async fsList(path: string): Promise<FsListResult> {
    const url = this.server + '/api/fs/list?path=' + encodeURIComponent(path);
    const r = await this.req(url, http.RequestMethod.GET, null, 12000);
    if (r.code !== 200) {
      throw new ApiError(r.code, '读取目录失败 (HTTP ' + r.code + ')');
    }
    const o = parseObj(r.body);
    const out: Array<FsEntry> = [];
    const arr = o['entries'] as Array<Object>;
    if (arr !== undefined && arr !== null) {
      for (const it of arr) {
        const e = it as Record<string, Object>;
        const name = typeof e['name'] === 'string' ? e['name'] as string : '';
        const pth = typeof e['path'] === 'string' ? e['path'] as string : '';
        if (name.length === 0 || pth.length === 0) {
          continue;
        }
        out.push({ name: name, path: pth, isDirectory: e['isDirectory'] === true } as FsEntry);
      }
    }
    const err = typeof o['error'] === 'string' ? o['error'] as string : '';
    return { entries: out, error: err } as FsListResult;
  }

  /** GET /api/fs/read-text?path=… —— 文件树文本预览（网关 /api/fs 系列，同桌面端预览数据源） */
  async fsReadText(path: string): Promise<FsTextResult> {
    const url = this.server + '/api/fs/read-text?path=' + encodeURIComponent(path);
    const r = await this.req(url, http.RequestMethod.GET, null, 15000);
    if (r.code !== 200) {
      throw new ApiError(r.code, '读取文件失败 (HTTP ' + r.code + ')');
    }
    const o = parseObj(r.body);
    return {
      binary: o['binary'] === true,
      byteSize: typeof o['byteSize'] === 'number' ? o['byteSize'] as number : 0,
      language: typeof o['language'] === 'string' ? o['language'] as string : 'text',
      mimeType: typeof o['mimeType'] === 'string' ? o['mimeType'] as string : '',
      text: typeof o['text'] === 'string' ? o['text'] as string : '',
      truncated: o['truncated'] === true
    } as FsTextResult;
  }

  /** GET /api/fs/read-data-url?path=… —— 图片预览（返回 data:image/…;base64 字符串） */
  async fsReadDataUrl(path: string): Promise<string> {
    const url = this.server + '/api/fs/read-data-url?path=' + encodeURIComponent(path);
    const r = await this.req(url, http.RequestMethod.GET, null, 20000);
    if (r.code !== 200) {
      throw new ApiError(r.code, '读取图片失败 (HTTP ' + r.code + ')');
    }
    const o = parseObj(r.body);
    return typeof o['dataUrl'] === 'string' ? o['dataUrl'] as string : '';
  }

  /** GET /api/status（公开） */
  async status(timeoutMs: number = 8000): Promise<StatusInfo> {
    const r = await requestRaw(this.server + '/api/status', http.RequestMethod.GET, '', null, timeoutMs);
    const o = parseObj(r.body);
    const info: StatusInfo = {
      version: typeof o['version'] === 'string' ? o['version'] as string : '',
      authRequired: o['auth_required'] === true,
      gatewayRunning: o['gateway_running'] === undefined || o['gateway_running'] === null
        || o['gateway_running'] === true,
      ok: r.code === 200,
      httpCode: r.code
    };
    return info;
  }

  /** POST /auth/password-login；成功时吸收 Set-Cookie */
  async login(username: string, password: string): Promise<LoginResult> {
    const payload: Record<string, string> = {
      'provider': 'basic',
      'username': username,
      'password': password,
      'next': ''
    };
    let r: RespText;
    try {
      r = await requestRaw(this.server + '/auth/password-login', http.RequestMethod.POST, '', payload, 10000);
    } catch (e) {
      const err = e as ApiError;
      return { ok: false, code: err.code, message: err.message };
    }
    if (r.code === 200 || r.code === 303 || r.code === 302) {
      if (r.cookie.length > 0) {
        this.cookie = r.cookie;
        AuthManager.persistCookie(this.cookie);
      }
      const ok: LoginResult = { ok: true, code: r.code, message: '' };
      return ok;
    }
    if (r.code === 401) {
      return { ok: false, code: 401, message: '用户名或密码错误' };
    }
    if (r.code === 403) {
      return { ok: false, code: 403, message: '账号被禁止登录（HTTP 403）' };
    }
    if (r.code === 404) {
      return { ok: false, code: 404, message: '网关地址不对：登录接口不存在（HTTP 404），请检查地址和端口' };
    }
    if (r.code === 429) {
      return { ok: false, code: 429, message: '尝试过于频繁，请稍后再试' };
    }
    if (r.code >= 500) {
      return { ok: false, code: r.code, message: '网关内部错误（HTTP ' + r.code + '），请稍后重试' };
    }
    return { ok: false, code: r.code, message: '登录失败（HTTP ' + r.code + '）' };
  }

  /** GET /api/auth/me */
  async me(): Promise<MeInfo> {
    const r = await this.req(this.server + '/api/auth/me', http.RequestMethod.GET, null, 8000);
    if (r.code !== 200) {
      throw new ApiError(r.code, '未登录或会话失效 (HTTP ' + r.code + ')');
    }
    const o = parseObj(r.body);
    const info: MeInfo = {
      ok: true,
      username: typeof o['username'] === 'string' ? o['username'] as string
        : (typeof o['name'] === 'string' ? o['name'] as string : '已登录')
    };
    return info;
  }

  /** GET /api/sessions?limit=&offset=&order=latest */
  async sessions(limit: number): Promise<Array<SessionInfo>> {
    const url = this.server + '/api/sessions?limit=' + limit + '&offset=0&order=recent';
    const r = await this.req(url, http.RequestMethod.GET, null, 10000);
    if (r.code !== 200) {
      hilog.info(0x0000, 'HERMES_HTTP', 'sessions ' + r.code + ' url=' + url + ' body=' + r.body);
      throw new ApiError(r.code, '获取会话列表失败 (HTTP ' + r.code + ') ' + r.body.slice(0, 200));
    }
    const o = parseObj(r.body);
    const rawList = o['sessions'] as Array<Object>;
    const out: Array<SessionInfo> = [];
    if (rawList === undefined || rawList === null) {
      return out;
    }
    for (const item of rawList) {
      const s = item as Record<string, Object>;
      // 服务端行格式：id（非 session_id）、last_active（非 last_active_at）
      const info: SessionInfo = {
        sessionId: this.str(s['id']),
        title: this.str(s['title']),
        preview: this.str(s['preview']),
        running: s['running'] === true,
        // 服务端 last_active 是 epoch 秒（float），原样转字符串，fmtTime 按秒解析
        lastActiveAt: typeof s['last_active'] === 'number' ? String(s['last_active'] as number) : this.str(s['last_active']),
        messageCount: typeof s['message_count'] === 'number' ? s['message_count'] as number : 0,
        pinned: s['pinned'] === true
      };
      out.push(info);
    }
    return out;
  }

  /** GET /api/sessions/{id}/messages */
  async messages(sessionId: string, limit: number): Promise<Array<MessageRow>> {
    const pg = await this.messagesPage(sessionId, limit, '');
    return pg.rows;
  }

  /**
   * M20：分页拉历史。beforeCursor 为空 = 最新一页；否则拉该游标之前的更早一页。
   * 响应：{ messages: [...], pagination: { has_more, next_cursor } }
   */
  async messagesPage(sessionId: string, limit: number, beforeCursor: string): Promise<MsgPage> {
    let url = this.server + '/api/sessions/' + encodeURIComponent(sessionId)
      + '/messages?limit=' + limit + '&order=latest&inline_images=false';
    if (beforeCursor.length > 0) {
      url += '&before_cursor=' + encodeURIComponent(beforeCursor);
    }
    const r = await this.req(url, http.RequestMethod.GET, null, 20000);
    if (r.code !== 200) {
      throw new ApiError(r.code, '获取消息失败 (HTTP ' + r.code + ')');
    }
    const o = parseObj(r.body);
    const rowsKey = o['data'] !== undefined ? 'data' : (o['rows'] !== undefined ? 'rows' : 'messages');
    const rawList = o[rowsKey] as Array<Object>;
    const out: Array<MessageRow> = [];
    if (rawList !== undefined && rawList !== null) {
      for (const item of rawList) {
        const s = item as Record<string, Object>;
        const row: MessageRow = {
          role: this.str(s['role']),
          text: this.str(s['text']),
          rowKind: this.str(s['row_kind']),
          timestamp: s['timestamp'] !== undefined ? String(s['timestamp']) : '',
          tsNum: this.numOf(s['timestamp'])
        };
        if (typeof s['id'] === 'number') {
          row.id = s['id'] as number;
        }
        if (row.text.length === 0 && s['content'] !== undefined) {
          row.text = this.str(s['content']);
        }
        out.push(row);
      }
    }
    // 服务端 order=latest 的排序随网关版本不同（NAS 网关返回 newest-first，PC 网关返回 oldest-first）
    // 按首尾时间戳判断并归一化为时间正序（早→晚），不再无条件 reverse
    if (out.length > 1) {
      const a0: number | undefined = out[0].tsNum;
      const aN: number | undefined = out[out.length - 1].tsNum;
      const tHead: number = a0 !== undefined ? a0 : NaN;
      const tTail: number = aN !== undefined ? aN : NaN;
      if (!isNaN(tHead) && !isNaN(tTail) && tHead > tTail) {
        out.reverse();
      }
    }
    const pg: MsgPage = { rows: out, hasMore: false, nextCursor: '' };
    const pag = o['pagination'] as Record<string, Object>;
    if (pag !== undefined && pag !== null) {
      pg.hasMore = pag['has_more'] === true;
      const nc = pag['next_cursor'];
      if (typeof nc === 'string') {
        pg.nextCursor = nc as string;
      }
    }
    return pg;
  }

  private str(v: Object | undefined): string {
    return typeof v === 'string' ? v as string : '';
  }

  /** M16.1：数值解析（服务端 timestamp 为 epoch 秒 number，旧 str() 会丢成 '' → NaN） */
  private numOf(v: Object | undefined): number {
    if (typeof v === 'number') {
      return v as number;
    }
    if (typeof v === 'string') {
      return parseFloat(v as string);
    }
    return NaN;
  }

  /** GET /api/model/options[?refresh=true] —— M131 起按网关 model.options 契约解析（providers[].slug/name/models/capabilities/pricing/authenticated/limit） */
  async modelOptions(refresh: boolean = false): Promise<Array<ModelOption>> {
    const url = this.server + '/api/model/options' + (refresh ? '?refresh=true' : '');
    const r = await this.req(url, http.RequestMethod.GET, null, refresh ? 30000 : 12000);
    hilog.info(0x0000, 'HERMES_HTTP', 'model/options code=' + r.code + ' len=' + r.body.length + ' head=' + r.body.substring(0, 300));
    if (r.code !== 200) {
      throw new ApiError(r.code, '获取模型列表失败 (HTTP ' + r.code + ')');
    }
    const o = parseObj(r.body);
    const curModel = typeof o['model'] === 'string' ? o['model'] as string : '';
    const curProv = typeof o['provider'] === 'string' ? o['provider'] as string : '';
    const out: Array<ModelOption> = [];
    const providers = o['providers'] as Array<Object>;
    if (providers !== undefined && providers !== null) {
      for (const pv of providers) {
        const po = pv as Record<string, Object>;
        const slug = typeof po['slug'] === 'string' ? po['slug'] as string
          : (typeof po['provider'] === 'string' ? po['provider'] as string : '');
        const pname = typeof po['name'] === 'string' ? po['name'] as string : '';
        const provName = pname.length > 0 ? pname : slug;
        const authed = po['authenticated'] === undefined || po['authenticated'] === null ? true
          : po['authenticated'] === true;
        const custom = po['is_user_defined'] === true;
        const caps = po['capabilities'] as Record<string, Object>;
        const pricing = po['pricing'] as Record<string, Object>;
        const lim = po['limit'] as Record<string, Object>;
        const limModels = lim === undefined || lim === null ? undefined : (lim['models'] as Record<string, Object>);
        const featuredRaw = po['featured_models'] as Array<Object>;
        const featured: Array<string> = [];
        if (featuredRaw !== undefined && featuredRaw !== null) {
          for (const f of featuredRaw) {
            if (typeof f === 'string') {
              featured.push(f as string);
            }
          }
        }
        const models = po['models'] as Array<Object>;
        if (models === undefined || models === null) {
          continue;
        }
        const baseIdx = out.length;
        for (const m of models) {
          let name = '';
          if (typeof m === 'string') {
            name = m as string;
          } else {
            const mo = m as Record<string, Object>;
            name = typeof mo['model'] === 'string' ? mo['model'] as string
              : (typeof mo['name'] === 'string' ? mo['name'] as string
                : (typeof mo['id'] === 'string' ? mo['id'] as string : ''));
          }
          if (name.length === 0) {
            continue;
          }
          const cap = caps !== undefined && caps !== null ? caps[name] as Record<string, Object> : undefined;
          const pr = pricing !== undefined && pricing !== null ? pricing[name] as Record<string, Object> : undefined;
          const efforts: Array<string> = [];
          if (cap !== undefined && cap !== null && cap['reasoning_efforts'] instanceof Array) {
            for (const e of cap['reasoning_efforts'] as Array<Object>) {
              if (typeof e === 'string') {
                efforts.push(e as string);
              }
            }
          }
          let limited = 0;
          if (lim !== undefined && lim !== null && lim['scope'] === 'account') {
            limited = 1;
          } else if (limModels !== undefined && limModels !== null && limModels[name] !== undefined) {
            limited = 2;
          }
          out.push({
            provider: slug,
            providerName: provName,
            model: name,
            fast: cap !== undefined && cap !== null && cap['fast'] === true,
            reasoning: cap !== undefined && cap !== null && cap['reasoning'] === true,
            efforts: efforts,
            canDisable: cap !== undefined && cap !== null && cap['can_disable_reasoning'] === true,
            free: pr !== undefined && pr !== null && pr['free'] === true,
            authed: authed,
            custom: custom,
            current: name === curModel && (curProv.length === 0 || curProv === slug),
            limited: limited,
            featured: featured.indexOf(name) >= 0,
            featuredCount: featured.length,
            idxInProv: out.length - baseIdx
          } as ModelOption);
        }
      }
    }
    return out;
  }

  /** POST /api/model/set {scope:"main", provider, model} */
  async modelSet(provider: string, model: string): Promise<boolean> {
    const r = await this.modelSetResult(provider, model, false);
    if (!r.ok) {
      throw new ApiError(400, r.error.length > 0 ? r.error : '模型切换失败');
    }
    return true;
  }

  /** M135：POST /api/model/set 带 confirm_expensive_model 的完整结果（桌面端 /api/model/set 选择守卫同款） */
  async modelSetResult(provider: string, model: string, confirm: boolean): Promise<ModelSetResult> {
    const payload: Record<string, Object> = {};
    payload['scope'] = 'main';
    payload['provider'] = provider;
    payload['model'] = model;
    if (confirm) {
      payload['confirm_expensive_model'] = true;
    }
    const r = await this.req(this.server + '/api/model/set', http.RequestMethod.POST, payload, 15000);
    if (r.code !== 200) {
      let detail = 'HTTP ' + r.code;
      try {
        const o = parseObj(r.body);
        if (typeof o['detail'] === 'string') {
          detail = o['detail'] as string;
        }
      } catch (e) {
      }
      return { ok: false, confirmRequired: false, confirmMessage: '', error: detail } as ModelSetResult;
    }
    let confirmRequired = false;
    let confirmMessage = '';
    try {
      const o = parseObj(r.body);
      confirmRequired = o['confirm_required'] === true;
      if (typeof o['confirm_message'] === 'string') {
        confirmMessage = o['confirm_message'] as string;
      }
      if (!confirmRequired && o['ok'] === false) {
        return { ok: false, confirmRequired: false, confirmMessage: '',
          error: '模型设置未生效' } as ModelSetResult;
      }
    } catch (e) {
    }
    return { ok: true, confirmRequired: confirmRequired, confirmMessage: confirmMessage, error: '' } as ModelSetResult;
  }

  /** M135：GET /api/analytics/usage?days=N —— 用量统计（网关 web_routers/analytics.py） */
  async usageAnalytics(days: number): Promise<UsageReport> {
    // M217：20s → 45s（网关首次聚合 30 天用量可能很慢，20s 会直接超时）
    const r = await this.req(this.server + '/api/analytics/usage?days=' + days, http.RequestMethod.GET, null, 45000);
    if (r.code !== 200) {
      throw new ApiError(r.code, '获取用量统计失败 (HTTP ' + r.code + ')');
    }
    const o = parseObj(r.body);
    const num = (v: Object | undefined): number => {
      if (typeof v === 'number') {
        return v as number;
      }
      if (typeof v === 'string') {
        const n = parseFloat(v as string);
        return isNaN(n) ? 0 : n;
      }
      return 0;
    };
    const to = o['totals'];
    const t = (to !== undefined && to !== null ? to : {}) as Record<string, Object>;
    const totals: UsageTotals = {
      sessions: num(t['total_sessions']),
      apiCalls: num(t['total_api_calls']),
      input: num(t['total_input']),
      output: num(t['total_output']),
      cacheRead: num(t['total_cache_read']),
      reasoning: num(t['total_reasoning']),
      estimatedCost: num(t['total_estimated_cost']),
      actualCost: num(t['total_actual_cost'])
    };
    const daily: Array<UsageDay> = [];
    const dr = o['daily'] as Array<Object>;
    if (dr !== undefined && dr !== null) {
      for (const it of dr) {
        const d = it as Record<string, Object>;
        daily.push({
          day: typeof d['day'] === 'string' ? d['day'] as string : '',
          input: num(d['input_tokens']),
          output: num(d['output_tokens']),
          cacheRead: num(d['cache_read_tokens']),
          reasoning: num(d['reasoning_tokens']),
          estimatedCost: num(d['estimated_cost']),
          apiCalls: num(d['api_calls']),
          sessions: num(d['sessions'])
        } as UsageDay);
      }
    }
    const byModel: Array<UsageModel> = [];
    const mr = o['by_model'] as Array<Object>;
    if (mr !== undefined && mr !== null) {
      for (const it of mr) {
        const d = it as Record<string, Object>;
        byModel.push({
          model: typeof d['model'] === 'string' ? d['model'] as string : '',
          apiCalls: num(d['api_calls']),
          input: num(d['input_tokens']),
          output: num(d['output_tokens']),
          estimatedCost: num(d['estimated_cost']),
          sessions: num(d['sessions'])
        } as UsageModel);
      }
    }
    return {
      totals: totals, daily: daily, byModel: byModel,
      periodDays: num(o['period_days'])
    } as UsageReport;
  }

  /** M135：GET /api/config?include_defaults=false → 主模型 / 备用模型链（fallback_providers） */
  async modelConfig(): Promise<ModelConfigState> {
    const r = await this.req(this.server + '/api/config?include_defaults=false', http.RequestMethod.GET, null, 15000);
    if (r.code !== 200) {
      throw new ApiError(r.code, '读取模型设置失败 (HTTP ' + r.code + ')');
    }
    const o = parseObj(r.body);
    const cfg = o['config'] !== undefined && typeof o['config'] === 'object' ? o['config'] as Record<string, Object> : o;
    let main = '';
    const mv = cfg['model'];
    if (typeof mv === 'string') {
      main = mv as string;
    } else if (mv !== undefined && mv !== null) {
      const mo = mv as Record<string, Object>;
      if (typeof mo['default'] === 'string') {
        main = mo['default'] as string;
      }
    }
    const fallbacks: Array<FallbackEntry> = [];
    const fr = cfg['fallback_providers'] as Array<Object>;
    if (fr !== undefined && fr !== null) {
      for (const it of fr) {
        if (typeof it === 'string') {
          const s = it as string;
          const sl = s.indexOf('/');
          fallbacks.push({ provider: sl > 0 ? s.substring(0, sl) : '', model: sl > 0 ? s.substring(sl + 1) : s } as FallbackEntry);
        } else {
          const d = it as Record<string, Object>;
          fallbacks.push({
            provider: typeof d['provider'] === 'string' ? d['provider'] as string : '',
            model: typeof d['model'] === 'string' ? d['model'] as string : ''
          } as FallbackEntry);
        }
      }
    }
    return { main: main, mainProvider: '', fallbacks: fallbacks } as ModelConfigState;
  }

  /** M135：PUT /api/config —— 深合并局部配置（fallback_providers 是列表，直接整表替换） */
  async configPut(partial: Record<string, Object>): Promise<void> {
    const body: Record<string, Object> = {};
    body['config'] = partial;
    const r = await this.req(this.server + '/api/config', http.RequestMethod.PUT, body, 15000);
    if (r.code !== 200) {
      let detail = 'HTTP ' + r.code;
      try {
        const o = parseObj(r.body);
        if (typeof o['detail'] === 'string') {
          detail = o['detail'] as string;
        }
      } catch (e) {
      }
      throw new ApiError(r.code, '保存配置失败: ' + detail);
    }
  }

  // ── M142：例行任务（/api/cron/*，网关 web_routers/cron.py）──

  private errDetail(body: string, code: number): string {
    try {
      const o = parseObj(body);
      const d = o['detail'];
      if (typeof d === 'string' && (d as string).length > 0) {
        return d as string;
      }
    } catch (e) {
      // 非 JSON 错误体
    }
    return 'HTTP ' + code;
  }

  private parseCronJob(o: Record<string, Object>): CronJob {
    const sched = (o['schedule'] !== undefined && o['schedule'] !== null
      ? o['schedule'] : {}) as Record<string, Object>;
    let sd = typeof o['schedule_display'] === 'string' ? o['schedule_display'] as string : '';
    if (sd.length === 0) {
      sd = typeof sched['display'] === 'string' ? sched['display'] as string : '';
    }
    let enabled = o['enabled'] !== false;
    const state = typeof o['state'] === 'string' ? o['state'] as string : '';
    if (state === 'paused') {
      enabled = false;
    }
    let live = false;
    const le = o['live_execution'];
    if (le !== undefined && le !== null) {
      const leo = le as Record<string, Object>;
      const lst = typeof leo['status'] === 'string' ? leo['status'] as string : '';
      live = lst === 'claimed' || lst === 'running';
    }
    if (!live) {
      const ex = o['latest_execution'];
      if (ex !== undefined && ex !== null) {
        const exo = ex as Record<string, Object>;
        const est = typeof exo['status'] === 'string' ? exo['status'] as string : '';
        live = est === 'claimed' || est === 'running';
      }
    }
    let repTimes = 0;
    let repDone = 0;
    const rep = o['repeat'];
    if (rep !== undefined && rep !== null) {
      if (typeof rep === 'number') {
        repTimes = rep as number;
      } else if (typeof rep === 'object') {
        const ro = rep as Record<string, Object>;
        if (typeof ro['times'] === 'number') {
          repTimes = ro['times'] as number;
        }
        if (typeof ro['completed'] === 'number') {
          repDone = ro['completed'] as number;
        }
      }
    }
    return {
      id: typeof o['id'] === 'string' ? o['id'] as string : '',
      name: typeof o['name'] === 'string' ? o['name'] as string : '',
      prompt: typeof o['prompt'] === 'string' ? o['prompt'] as string : '',
      scheduleDisplay: sd,
      scheduleKind: typeof sched['kind'] === 'string' ? sched['kind'] as string : '',
      enabled: enabled,
      state: state,
      nextRunAt: cronTimeMs(o['next_run_at']),
      lastRunAt: cronTimeMs(o['last_run_at']),
      lastStatus: typeof o['last_status'] === 'string' ? o['last_status'] as string : '',
      lastError: typeof o['last_error'] === 'string' ? o['last_error'] as string : '',
      deliver: typeof o['deliver'] === 'string' ? o['deliver'] as string : '',
      failureStreak: typeof o['failure_streak'] === 'number' ? o['failure_streak'] as number : 0,
      lastRunSilent: o['last_run_silent'] === true,
      noAgent: o['no_agent'] === true,
      model: typeof o['model'] === 'string' ? o['model'] as string : '',
      live: live,
      repeatTimes: repTimes,
      repeatCompleted: repDone
    } as CronJob;
  }

  /** GET /api/cron/jobs（全部 profile 聚合） */
  async cronJobs(): Promise<Array<CronJob>> {
    const r = await this.req(this.server + '/api/cron/jobs', http.RequestMethod.GET, null, 15000);
    if (r.code !== 200) {
      throw new ApiError(r.code, '获取例行任务失败: ' + this.errDetail(r.body, r.code));
    }
    let arr: Array<Object> | null = null;
    if (r.body.trim().charAt(0) === '[') {
      // FastAPI 直出列表
      arr = JSON.parse(r.body) as Array<Object>;
    } else {
      const o = parseObj(r.body);
      if (o['jobs'] !== undefined && o['jobs'] !== null) {
        arr = o['jobs'] as Array<Object>;
      }
    }
    const out: Array<CronJob> = [];
    if (arr !== null) {
      for (const it of arr) {
        out.push(this.parseCronJob(it as Record<string, Object>));
      }
    }
    return out;
  }

  /** GET /api/cron/jobs/{id}（单个任务） */
  async cronJob(jobId: string): Promise<CronJob> {
    const url = this.server + '/api/cron/jobs/' + encodeURIComponent(jobId);
    const r = await this.req(url, http.RequestMethod.GET, null, 15000);
    if (r.code !== 200) {
      throw new ApiError(r.code, '获取例行任务失败: ' + this.errDetail(r.body, r.code));
    }
    return this.parseCronJob(parseObj(r.body));
  }

  /** PUT /api/cron/jobs/{id} {updates:{name,prompt,schedule,deliver}} —— 返回更新后的任务 */
  async cronUpdate(jobId: string, updates: Record<string, Object>): Promise<CronJob> {
    const url = this.server + '/api/cron/jobs/' + encodeURIComponent(jobId);
    const body: Record<string, Object> = {};
    body['updates'] = updates;
    const r = await this.req(url, http.RequestMethod.PUT, body, 20000);
    if (r.code !== 200) {
      throw new ApiError(r.code, this.errDetail(r.body, r.code));
    }
    return this.parseCronJob(parseObj(r.body));
  }

  /** GET /api/cron/jobs/{id}/runs（新→旧） */
  async cronRuns(jobId: string, limit: number): Promise<Array<CronRun>> {
    const url = this.server + '/api/cron/jobs/' + encodeURIComponent(jobId) + '/runs?limit=' + limit;
    const r = await this.req(url, http.RequestMethod.GET, null, 15000);
    if (r.code !== 200) {
      throw new ApiError(r.code, '获取运行记录失败: ' + this.errDetail(r.body, r.code));
    }
    const o = parseObj(r.body);
    const list = o['runs'] as Array<Object>;
    const out: Array<CronRun> = [];
    if (list !== undefined && list !== null) {
      for (const it of list) {
        const d = it as Record<string, Object>;
        let outcome = '';
        let delivery = '';
        const eo = d['execution_outcome'];
        if (eo !== undefined && eo !== null) {
          const e = eo as Record<string, Object>;
          outcome = typeof e['status'] === 'string' ? e['status'] as string : '';
          delivery = typeof e['delivery_outcome'] === 'string' ? e['delivery_outcome'] as string : '';
        }
        const title = typeof d['title'] === 'string' ? d['title'] as string : '';
        // 脚本类(no_agent)运行没有 execution_outcome，结论写在 title 前缀里：COMPLETED / FAILED / MISSED / CANCELLED
        if (outcome.length === 0 && title.length > 0) {
          const head = title.split(' · ')[0].trim().toLowerCase();
          if (head === 'completed' || head === 'failed' || head === 'missed' || head === 'cancelled') {
            outcome = head;
          }
        }
        out.push({
          id: typeof d['id'] === 'string' ? d['id'] as string : '',
          title: title,
          preview: typeof d['preview'] === 'string' ? d['preview'] as string : '',
          startedAt: cronTimeMs(d['started_at']),
          endedAt: cronTimeMs(d['ended_at']),
          active: d['is_active'] === true,
          outcome: outcome,
          delivery: delivery,
          inputTokens: typeof d['input_tokens'] === 'number' ? d['input_tokens'] as number : 0,
          outputTokens: typeof d['output_tokens'] === 'number' ? d['output_tokens'] as number : 0,
          messageCount: typeof d['message_count'] === 'number' ? d['message_count'] as number : 0
        } as CronRun);
      }
    }
    return out;
  }

  /** POST /api/cron/jobs/{id}/{pause|resume|trigger} —— 返回刷新后的任务 */
  async cronAction(jobId: string, action: string): Promise<CronJob> {
    const url = this.server + '/api/cron/jobs/' + encodeURIComponent(jobId) + '/' + action;
    const r = await this.req(url, http.RequestMethod.POST, {} as Record<string, Object>, 30000);
    if (r.code !== 200) {
      throw new ApiError(r.code, this.errDetail(r.body, r.code));
    }
    return this.parseCronJob(parseObj(r.body));
  }

  /** POST /api/cron/jobs/{id}/cancel —— 停止执行中的一次运行（调度不动） */
  async cronCancel(jobId: string): Promise<boolean> {
    const url = this.server + '/api/cron/jobs/' + encodeURIComponent(jobId) + '/cancel';
    const r = await this.req(url, http.RequestMethod.POST, {} as Record<string, Object>, 20000);
    if (r.code !== 200) {
      throw new ApiError(r.code, this.errDetail(r.body, r.code));
    }
    const o = parseObj(r.body);
    return o['cancelled'] === true;
  }

  /** DELETE /api/cron/jobs/{id} */
  async cronDelete(jobId: string): Promise<void> {
    const url = this.server + '/api/cron/jobs/' + encodeURIComponent(jobId);
    const r = await this.req(url, http.RequestMethod.DELETE, null, 15000);
    if (r.code !== 200) {
      throw new ApiError(r.code, this.errDetail(r.body, r.code));
    }
  }

  /** GET /api/cron/delivery-targets */
  async cronTargets(): Promise<Array<CronTarget>> {
    const r = await this.req(this.server + '/api/cron/delivery-targets', http.RequestMethod.GET, null, 12000);
    if (r.code !== 200) {
      throw new ApiError(r.code, this.errDetail(r.body, r.code));
    }
    const o = parseObj(r.body);
    const list = o['targets'] as Array<Object>;
    const out: Array<CronTarget> = [];
    if (list !== undefined && list !== null) {
      for (const it of list) {
        const d = it as Record<string, Object>;
        out.push({
          id: typeof d['id'] === 'string' ? d['id'] as string : '',
          name: typeof d['name'] === 'string' ? d['name'] as string : '',
          homeTargetSet: d['home_target_set'] !== false
        } as CronTarget);
      }
    }
    return out;
  }

  /** POST /api/cron/jobs —— 新建（name/prompt/schedule/deliver） */
  async cronCreate(name: string, prompt: string, schedule: string, deliver: string): Promise<CronJob> {
    const body: Record<string, Object> = {};
    body['name'] = name;
    body['prompt'] = prompt;
    body['schedule'] = schedule;
    if (deliver.length > 0) {
      body['deliver'] = deliver;
    }
    const r = await this.req(this.server + '/api/cron/jobs', http.RequestMethod.POST, body, 20000);
    if (r.code !== 200 && r.code !== 201) {
      throw new ApiError(r.code, this.errDetail(r.body, r.code));
    }
    return this.parseCronJob(parseObj(r.body));
  }
}
