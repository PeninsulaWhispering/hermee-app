import { ChatRow } from './Reducer';

/**
 * M206：会话页内存快照缓存（按 sessionId）。
 * 从对话页退出再进同一会话：先用上次已加载的行/元信息立即渲染，再后台静默 resume 校准，
 * 不再每次整页 loading 等待。纯内存（进程级），不落盘、不含任何凭据。
 */
export interface ChatSnap {
  sessionId: string;
  rows: Array<ChatRow>;
  title: string;
  modelLabel: string;
  provider: string;
  reasoningEffort: string;
  approvalMode: string;
  generation: number;
  revision: number;
  lastSequence: number;
  replayEpoch: string;
  ts: number;
}

const cache: Map<string, ChatSnap> = new Map();
const order: Array<string> = [];
const MAX_SNAPS: number = 8;

export function getChatSnap(sessionId: string): ChatSnap | undefined {
  if (sessionId.length === 0) {
    return undefined;
  }
  return cache.get(sessionId);
}

export function putChatSnap(snap: ChatSnap): void {
  if (snap.sessionId.length === 0) {
    return;
  }
  if (!cache.has(snap.sessionId)) {
    order.push(snap.sessionId);
  }
  cache.set(snap.sessionId, snap);
  // 最多保留最近 8 个会话快照，淘汰最旧的
  while (order.length > MAX_SNAPS) {
    const old = order.shift();
    if (old !== undefined) {
      cache.delete(old);
    }
  }
}

export function clearChatSnap(sessionId: string): void {
  cache.delete(sessionId);
  const idx = order.indexOf(sessionId);
  if (idx >= 0) {
    order.splice(idx, 1);
  }
}
