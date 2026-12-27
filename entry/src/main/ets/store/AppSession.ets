import { Gateway } from '../net/Gateway';
import { SessionInfo } from '../model/Types';

/** 进程级网关单例（连接参数来自 preferences，由页面在进入时装配） */
let gateway: Gateway | null = null;

/** 最近一次会话级模型/思考档选择（新会话 create 时作为覆盖参数带上，§8.5） */
let lastProvider: string = '';
let lastModel: string = '';
let lastEffort: string = '';

export function setGateway(g: Gateway): void {
  gateway = g;
}

export function getGateway(): Gateway | null {
  return gateway;
}

export function resetGateway(): void {
  if (gateway !== null) {
    gateway.close();
  }
  gateway = null;
}

/** M16：按 server+cookie 装配单例——server 变了就重建（修切换服务器后沿用旧 server 致 ws-ticket 401） */
export function ensureGateway(server: string, cookie: string): Gateway {
  let g = getGateway();
  if (g === null || g.getServer() !== server) {
    resetGateway();
    g = new Gateway(server, cookie);
    setGateway(g);
  } else {
    g.setCookie(cookie);
  }
  return g;
}

export function setLastPick(provider: string, model: string, effort: string): void {
  if (provider.length > 0 && model.length > 0) {
    lastProvider = provider;
    lastModel = model;
  }
  if (effort.length > 0) {
    lastEffort = effort;
  }
}

export function getLastPick(): Record<string, string> {
  const out: Record<string, string> = {};
  out['provider'] = lastProvider;
  out['model'] = lastModel;
  out['effort'] = lastEffort;
  return out;
}

// M73：会话列表进程内缓存——在 设置/连接/对话 三页间切换（replaceUrl 重建页面）时先用缓存即时渲染，不再每次显示加载态
let cachedSessions: Array<SessionInfo> = [];

export function getCachedSessions(): Array<SessionInfo> {
  return cachedSessions;
}

export function setCachedSessions(list: Array<SessionInfo>): void {
  cachedSessions = list.slice(0, 100);
}

/** M161：登出时清掉会话列表缓存（否则退出后列表/运行中呼吸点仍是旧数据） */
export function clearCachedSessions(): void {
  cachedSessions = [];
}
