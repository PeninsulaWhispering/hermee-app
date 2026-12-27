import http from '@ohos.net.http';
import hilog from '@ohos.hilog';
import { AppCtx } from '../common/AppCtx';
import { getServer, getUsername, getPassword, setCookie } from '../common/Prefs';
import { hostOf, isPrivateHost, transportVerdict } from './Transport';

const TAG: string = 'HERMES_AUTH';

/** 单条 Set-Cookie 的解析结果：remove=true 表示服务端删除该 cookie（空值/Max-Age=0/deleted） */
interface CookieUpdate {
  name: string;
  value: string;
  remove: boolean;
}

/** 解析响应头 Set-Cookie（数组或多行合并字符串）为更新列表 */
function parseSetCookieHeader(header: Object): Array<CookieUpdate> {
  const out: Array<CookieUpdate> = [];
  if (header === undefined || header === null) {
    return out;
  }
  const rec = header as Record<string, Object>;
  let raw = rec['set-cookie'];
  if (raw === undefined || raw === null) {
    raw = rec['Set-Cookie'];
  }
  if (raw === undefined || raw === null) {
    return out;
  }
  const lines: Array<string> = [];
  if (Array.isArray(raw)) {
    const arr = raw as Array<string>;
    for (const l of arr) {
      lines.push(l);
    }
  } else {
    lines.push(raw as string);
  }
  for (const line of lines) {
    const segs = line.split(';');
    const first = segs[0].trim();
    const eq = first.indexOf('=');
    if (eq <= 0) {
      continue;
    }
    const name = first.substring(0, eq).trim();
    let val = first.substring(eq + 1).trim();
    if (val.length >= 2 && val.startsWith('"') && val.endsWith('"')) {
      val = val.substring(1, val.length - 1);
    }
    let remove = val.length === 0 || val === 'deleted';
    for (let i = 1; i < segs.length; i++) {
      const a = segs[i].trim().toLowerCase();
      if (a === 'max-age=0' || a.startsWith('max-age=-')) {
        remove = true;
      }
    }
    const u: CookieUpdate = { name: name, value: val, remove: remove };
    out.push(u);
  }
  return out;
}

/**
 * 把 Set-Cookie 更新应用到现有 cookie 串：
 * 删除项移除同名 cookie（而不是写入空值——服务端会优先读 __Host-/__Secure- 空 cookie → 401），
 * 正常项同名覆盖、保留原顺序。
 */
export function applyCookieUpdates(existing: string, updates: Array<CookieUpdate>): string {
  const order: Array<string> = [];
  const map = new Map<string, string>();
  for (const p of existing.split(';')) {
    const kv = p.trim();
    const eq = kv.indexOf('=');
    if (eq <= 0) {
      continue;
    }
    const name = kv.substring(0, eq).trim();
    const val = kv.substring(eq + 1).trim();
    if (val.length === 0) {
      continue; // 清掉历史遗留的空值项
    }
    if (!map.has(name)) {
      order.push(name);
    }
    map.set(name, kv);
  }
  for (const u of updates) {
    if (u.remove) {
      map.delete(u.name);
      continue;
    }
    if (!map.has(u.name)) {
      order.push(u.name);
    }
    map.set(u.name, u.name + '=' + u.value);
  }
  const out: Array<string> = [];
  for (const n of order) {
    const v = map.get(n);
    if (v !== undefined) {
      out.push(v);
    }
  }
  return out.join('; ');
}

/** 归一化服务器地址（与 HttpClient.normalizeServer 同规则，避免跨文件循环依赖） */
function normServer(raw: string): string {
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

/**
 * 登录态管家（进会话后各页/网关共享）：
 * 1) 任何 HTTP 响应带 Set-Cookie（服务端 refresh token 续签）→ 合并进当前 cookie 并落盘，不再丢弃；
 * 2) cookie 失效（401）→ 用已存用户名/密码自动重登一次，换新 cookie 后重试，失败才让上层提示去登录。
 */
export class AuthManager {
  private static liveCookie: string = '';
  private static inflight: Promise<boolean> | null = null;
  /** M160：显式登出后锁住自动重登与内存 cookie 回退，直到下一次显式登录成功 */
  private static loggedOut: boolean = false;

  /** M160：真正登出——清内存 cookie、清落盘 cookie、禁止自动重登 */
  static logout(): void {
    AuthManager.loggedOut = true;
    AuthManager.liveCookie = '';
    AuthManager.inflight = null;
    const ctx = AppCtx.get();
    if (ctx !== null) {
      setCookie(ctx, '').catch((e: Error) => {
        hilog.warn(0x0000, TAG, 'logout clear cookie fail: ' + e.message);
      });
    }
  }

  /** M160：显式登录成功后解除登出锁并写入新 cookie */
  static markLoggedIn(cookie: string): void {
    AuthManager.loggedOut = false;
    AuthManager.persistCookie(cookie);
  }

  static isLoggedOut(): boolean {
    return AuthManager.loggedOut;
  }

  /** 当前可用 cookie：优先内存里的续签结果，否则用调用方传入的 */
  static cookieOr(fallback: string): string {
    if (AuthManager.loggedOut) {
      return fallback;
    }
    return AuthManager.liveCookie.length > 0 ? AuthManager.liveCookie : fallback;
  }

  /** 写入新 cookie：内存同步 + 异步落盘 */
  static persistCookie(c: string): void {
    if (c.length === 0 || AuthManager.loggedOut) {
      return;
    }
    AuthManager.liveCookie = c;
    const ctx = AppCtx.get();
    if (ctx !== null) {
      setCookie(ctx, c).catch((e: Error) => {
        hilog.warn(0x0000, TAG, 'persistCookie fail: ' + e.message);
      });
    }
  }

  /** 吸收响应头 Set-Cookie：返回更新后的 cookie（无 Set-Cookie 原样返回 base） */
  static absorb(baseCookie: string, header: Object): string {
    if (AuthManager.loggedOut) {
      return baseCookie;
    }
    const updates = parseSetCookieHeader(header);
    if (updates.length === 0) {
      return baseCookie;
    }
    const base = AuthManager.cookieOr(baseCookie);
    const merged = applyCookieUpdates(base, updates);
    if (merged.length > 0) {
      AuthManager.persistCookie(merged);
      hilog.info(0x0000, TAG, 'cookie refreshed from Set-Cookie');
    } else {
      // 服务端把手中的 cookie 全删了（登出/失效）：清内存态，别让旧值继续被回退使用
      AuthManager.liveCookie = '';
    }
    return merged;
  }

  /** 用已存用户名/密码自动重登（并发去重）；成功返回 true，cookie 已更新并落盘 */
  static relogin(): Promise<boolean> {
    if (AuthManager.loggedOut) {
      return Promise.resolve(false);
    }
    if (AuthManager.inflight !== null) {
      return AuthManager.inflight;
    }
    const p = AuthManager.doRelogin().then((ok: boolean) => {
      AuthManager.inflight = null;
      return ok;
    }).catch(() => {
      AuthManager.inflight = null;
      return false;
    });
    AuthManager.inflight = p;
    return p;
  }

  private static async doRelogin(): Promise<boolean> {
    const ctx = AppCtx.get();
    if (ctx === null) {
      return false;
    }
    const server = await getServer(ctx);
    const user = await getUsername(ctx);
    const pass = await getPassword(ctx);
    if (server.length === 0 || user.length === 0 || pass.length === 0) {
      hilog.info(0x0000, TAG, 'relogin skipped: no saved credentials');
      return false;
    }
    const verdict = transportVerdict(server);
    if (verdict.length > 0) {
      hilog.warn(0x0000, TAG, 'relogin refused: ' + verdict);
      return false;
    }
    const body: Record<string, string> = {
      'provider': 'basic',
      'username': user,
      'password': pass,
      'next': ''
    };
    const client = http.createHttp();
    try {
      const hdr: Record<string, string> = { 'Content-Type': 'application/json' };
      const resp = await client.request(normServer(server) + '/auth/password-login', {
        method: http.RequestMethod.POST,
        header: hdr,
        extraData: JSON.stringify(body),
        readTimeout: 10000,
        connectTimeout: 8000,
        expectDataType: http.HttpDataType.STRING
      });
      const code = resp.responseCode;
      if (code !== 200 && code !== 302 && code !== 303) {
        hilog.warn(0x0000, TAG, 'relogin fail HTTP ' + code);
        return false;
      }
      const updates = parseSetCookieHeader(resp.header as Object);
      const merged = applyCookieUpdates(AuthManager.cookieOr(''), updates);
      if (merged.length === 0) {
        hilog.warn(0x0000, TAG, 'relogin ok but no Set-Cookie');
        return false;
      }
      AuthManager.persistCookie(merged);
      hilog.info(0x0000, TAG, 'relogin ok (auto)');
      return true;
    } catch (e) {
      const err = e as Error;
      hilog.warn(0x0000, TAG, 'relogin error: ' + err.message);
      return false;
    } finally {
      client.destroy();
    }
  }
}
