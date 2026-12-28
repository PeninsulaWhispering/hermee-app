/**
 * 传输安全判定（上架合规：公网地址必须 HTTPS；私网地址允许 HTTP 但需用户显式确认）。
 * 纯函数、无依赖，供 HttpClient / AuthManager / ConnectPage 共用。
 */

/** 取地址 scheme：'https' | 'http' | '' */
export function schemeOf(url: string): string {
  const s = url.trim().toLowerCase();
  if (s.startsWith('https://')) {
    return 'https';
  }
  if (s.startsWith('http://')) {
    return 'http';
  }
  return '';
}

/** 取主机名（去 scheme、去端口、去路径，IPv6 去方括号），小写 */
export function hostOf(url: string): string {
  let s = url.trim();
  const sch = schemeOf(s);
  if (sch.length > 0) {
    s = s.substring(sch.length + 3);
  }
  const slash = s.indexOf('/');
  if (slash >= 0) {
    s = s.substring(0, slash);
  }
  const q = s.indexOf('?');
  if (q >= 0) {
    s = s.substring(0, q);
  }
  if (s.startsWith('[')) {
    const end = s.indexOf(']');
    if (end > 0) {
      s = s.substring(1, end);
    }
  } else {
    const colon = s.lastIndexOf(':');
    if (colon > 0) {
      s = s.substring(0, colon);
    }
  }
  return s.trim().toLowerCase();
}

/** 是否私网/本机地址（允许明文 HTTP 的范围） */
export function isPrivateHost(host: string): boolean {
  const h = host.trim().toLowerCase();
  if (h.length === 0) {
    return false;
  }
  if (h === 'localhost' || h.endsWith('.localhost') || h.endsWith('.local') || h.endsWith('.lan') ||
    h.endsWith('.internal') || h.endsWith('.home.arpa')) {
    return true;
  }
  // IPv6：环回 ::1、链路本地 fe80:、唯一本地 fc00::/7
  if (h === '::1' || h.startsWith('fe80:') || h.startsWith('fc') || h.startsWith('fd')) {
    return true;
  }
  const parts = h.split('.');
  if (parts.length === 4) {
    const a = parseInt(parts[0], 10);
    const b = parseInt(parts[1], 10);
    const c = parseInt(parts[2], 10);
    const d = parseInt(parts[3], 10);
    if (isNaN(a) || isNaN(b) || isNaN(c) || isNaN(d)) {
      return false;
    }
    if (a === 127 || a === 10 || a === 0) {
      return true;
    }
    if (a === 192 && b === 168) {
      return true;
    }
    if (a === 172 && b >= 16 && b <= 31) {
      return true;
    }
    if (a === 169 && b === 254) {
      return true;
    }
    if (a === 100 && b >= 64 && b <= 127) {
      return true; // CGNAT / Tailscale 等 100.64.0.0/10
    }
  }
  return false;
}

/**
 * M194：Tailscale / tailnet 地址判定（100.64.0.0/10、*.ts.net）。
 * 链路本身由 WireGuard 端到端加密，虽然填的是 http:// 也不属于「明文裸奔」，
 * 不再弹「非加密连接提示」，也不该把用户吓回去；
 * 注意：isPrivateHost 仍为 true —— 未写 scheme 时仍按 http:// 生成地址（网关通常只监听 http）。
 */
export function isTailnetHost(host: string): boolean {
  const h = host.trim().toLowerCase();
  if (h.length === 0) {
    return false;
  }
  if (h.endsWith('.ts.net')) {
    return true;
  }
  const parts = h.split('.');
  if (parts.length === 4) {
    const a = parseInt(parts[0], 10);
    const b = parseInt(parts[1], 10);
    if (!isNaN(a) && !isNaN(b) && a === 100 && b >= 64 && b <= 127) {
      return true;
    }
  }
  return false;
}

/**
 * 传输安全裁决：返回空串表示放行；非空为错误文案（拒绝连接）。
 * 规则：https 放行；http + 私网放行（由调用方提示用户确认）；http + 公网拒绝。
 */
export function transportVerdict(server: string): string {
  const sch = schemeOf(server);
  if (sch === 'https') {
    return '';
  }
  const h = hostOf(server);
  if (isPrivateHost(h)) {
    return '';
  }
  return '为保护账号安全，公网服务器必须使用 https:// 地址（当前为非加密连接）';
}

/** 是否是「私网上明文 HTTP」——允许连接但必须提示用户确认 */
export function isInsecurePrivate(server: string): boolean {
  const h = hostOf(server);
  if (isTailnetHost(h)) {
    return false;   // M194：Tailscale 是 WireGuard 加密链路，不按明文 HTTP 提示
  }
  return schemeOf(server) !== 'https' && isPrivateHost(h);
}
