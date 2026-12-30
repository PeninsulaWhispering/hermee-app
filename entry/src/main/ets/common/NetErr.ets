/**
 * M199：断网 / 超时统一友好文案。
 * 系统 http / webSocket 底层超时可能抛出英文原文（如 "operation timeout"），
 * 这里统一收敛成一句中文提示，避免界面直露英文。
 */
export const NET_OFFLINE_MSG: string = '网络连接已断开，请检查网络连接';

/** M217：请求超时（网关响应慢/无响应）单独文案，避免和断网混为一谈 */
export const NET_TIMEOUT_MSG: string = '请求超时：网关响应太慢，请稍后重试';

/** M213：HTTPS/WSS 自签或不受信证书被系统拒绝时的友好提示（不做任何跳过校验） */
export const NET_CERT_MSG: string = '证书不受信任：请先在系统信任该证书，或改用 http 连接';

/** 底层错误文本是否属于证书/TLS 握手类失败 */
export function isCertErrorText(msg: string): boolean {
  if (msg === undefined || msg === null || msg.length === 0) {
    return false;
  }
  const m: string = msg.toLowerCase();
  if (m.indexOf('certificate') >= 0 || m.indexOf('cert') >= 0 || m.indexOf('self signed') >= 0
    || m.indexOf('self-signed') >= 0 || m.indexOf('peer cert') >= 0) {
    return true;
  }
  if (m.indexOf('ssl') >= 0 || m.indexOf('tls') >= 0 || m.indexOf('handshake') >= 0
    || m.indexOf('x509') >= 0) {
    return true;
  }
  return false;
}

/** 是否属于网络断开 / 超时类错误（看英文或中文关键词） */
export function isNetFailure(msg: string): boolean {
  if (msg === undefined || msg === null || msg.length === 0) {
    return false;
  }
  const m: string = msg.toLowerCase();
  if (m.indexOf('timeout') >= 0 || m.indexOf('timed out') >= 0 || m.indexOf('operation timeout') >= 0) {
    return true;
  }
  if (m.indexOf('network') >= 0 || m.indexOf('unreachable') >= 0 || m.indexOf('econn') >= 0
    || m.indexOf('socket') >= 0 || m.indexOf('failed to connect') >= 0 || m.indexOf('connect fail') >= 0) {
    return true;
  }
  if (m.indexOf('超时') >= 0 || m.indexOf('网络') >= 0 || m.indexOf('断网') >= 0 || m.indexOf('已断开') >= 0
    || m.indexOf('网络不稳定') >= 0 || m.indexOf('连接持续失败') >= 0 || m.indexOf('连接失败') >= 0
    || m.indexOf('未连接') >= 0 || m.indexOf('恢复会话失败') >= 0 || m.indexOf('ws 连接失败') >= 0
    || m.indexOf('发送失败') >= 0) {
    return true;
  }
  return false;
}

/** 网络/超时类错误 → 统一中文文案；其它错误保持原文；空串也回落统一文案 */
export function friendlyNetMessage(msg: string): string {
  if (msg === undefined || msg === null || msg.length === 0) {
    return NET_OFFLINE_MSG;
  }
  return isNetFailure(msg) ? NET_OFFLINE_MSG : msg;
}

/** 兜底包装：任何异常信息都过一遍友好化（非网络错误保持原样） */
export function friendlyErr(e: Object, fallback: string): string {
  try {
    const err = e as Error;
    const m: string = err !== undefined && err !== null && err.message !== undefined && err.message.length > 0
      ? err.message : fallback;
    return friendlyNetMessage(m);
  } catch (ex) {
    return friendlyNetMessage(fallback);
  }
}
/** 连接页错误分类（M225）：地址/端口类 vs 账号密码类，提示到具体环节 */
export const NET_ADDR_UNRESOLVED_MSG: string = '地址无法解析：请检查服务器地址是否填错（局域网填 IP，如 192.168.1.8）';
export const NET_PORT_REFUSED_MSG: string = '无法连接服务器：端口可能填错，或网关服务未启动';
export const NET_BAD_URL_MSG: string = '地址格式不正确：请检查服务器地址（如 192.168.1.8 或 https://域名）';
export const NET_CONNECT_TIMEOUT_MSG: string = '连接超时：请检查地址、端口是否填对，手机和服务器是否在同一网络';
export const NET_NOT_GATEWAY_MSG: string = '地址能访问，但不是鹤觅网关：请检查端口是否填错';
export const NET_GW_DOWN_MSG: string = '已连上服务器，但网关未运行：请先在服务器上启动网关';

/** 底层网络异常（系统 http 错误码/英文文本）→ 分类文案：地址解析 / 端口拒绝 / 地址格式 / 超时 / 证书 / 其它 */
export function classifyNetError(code: number, msg: string): string {
  const m: string = msg !== undefined && msg !== null ? msg.toLowerCase() : '';
  if (isCertErrorText(m)) {
    return NET_CERT_MSG;
  }
  if (code === 2300028 || m.indexOf('timeout') >= 0 || m.indexOf('timed out') >= 0) {
    return NET_CONNECT_TIMEOUT_MSG;
  }
  if (code === 2300006 || m.indexOf('resolve') >= 0 || m.indexOf('unknown host') >= 0 || m.indexOf('no address') >= 0) {
    return NET_ADDR_UNRESOLVED_MSG;
  }
  if (code === 2300007 || m.indexOf('refused') >= 0 || m.indexOf('failed to connect') >= 0
    || m.indexOf('couldn\'t connect') >= 0) {
    return NET_PORT_REFUSED_MSG;
  }
  if (code === 2300001 || code === 2300003 || m.indexOf('url') >= 0 || m.indexOf('protocol') >= 0) {
    return NET_BAD_URL_MSG;
  }
  return NET_OFFLINE_MSG;
}
