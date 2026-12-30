import { fileIo as fs } from '@kit.CoreFileKit';
import { formProvider, formBindingData } from '@kit.FormKit';
import { bundleManager } from '@kit.AbilityKit';
import common from '@ohos.app.ability.common';
import { AppCtx } from './AppCtx';

/**
 * 桌面服务卡片「家里 Hermes」的数据快照：
 * 应用进程负责维护 未读对话数 / 待审批 / 待回答 三项计数，写入共享沙箱文件 card_stats.json，
 * 卡片扩展（独立进程）读同一文件展示；应用进程同时把 formId 列表里的卡片顺手 updateForm 刷新。
 */
export interface CardStatsData {
  unread: number;    // 未读对话数（有未读消息的会话个数）
  approval: number;  // 待审批（未处理的审批请求数）
  clarify: number;   // 待回答（未回答的追问请求数）
  ts: number;
}

let unreadCount: number = 0;
const approvals: Set<string> = new Set();
const clarifies: Set<string> = new Set();

function statsPath(ctx: common.Context): string {
  return ctx.filesDir + '/card_stats.json';
}

export function formsPath(ctx: common.Context): string {
  return ctx.filesDir + '/card_forms.json';
}

function curStats(): CardStatsData {
  return { unread: unreadCount, approval: approvals.size, clarify: clarifies.size, ts: Date.now() };
}

function readText(ctx: common.Context, path: string): string {
  try {
    return fs.readTextSync(path);
  } catch (e) {
    return '';
  }
}

function writeText(ctx: common.Context, path: string, text: string): void {
  try {
    const f = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    fs.writeSync(f.fd, text);
    fs.closeSync(f);
  } catch (e) {
    // 忽略写入失败
  }
}

/** 卡片扩展读取统计快照（无文件返回全 0） */
export function readCardStats(ctx: common.Context): CardStatsData {
  const out: CardStatsData = { unread: 0, approval: 0, clarify: 0, ts: 0 };
  const t = readText(ctx, statsPath(ctx));
  if (t.length === 0) {
    return out;
  }
  try {
    const o = JSON.parse(t) as Record<string, Object>;
    out.unread = typeof o['unread'] === 'number' ? o['unread'] as number : 0;
    out.approval = typeof o['approval'] === 'number' ? o['approval'] as number : 0;
    out.clarify = typeof o['clarify'] === 'number' ? o['clarify'] as number : 0;
    out.ts = typeof o['ts'] === 'number' ? o['ts'] as number : 0;
  } catch (e) {
    // 内容损坏按 0 处理
  }
  return out;
}

/** 卡片扩展登记 formId（onAddForm/onUpdateForm 时调用），供应用进程主动刷新卡片 */
export function rememberFormId(ctx: common.Context, formId: string): void {
  if (formId.length === 0) {
    return;
  }
  let ids: Array<string> = [];
  const t = readText(ctx, formsPath(ctx));
  if (t.length > 0) {
    try {
      const a = JSON.parse(t) as Array<Object>;
      for (const x of a) {
        if (typeof x === 'string') {
          ids.push(x as string);
        }
      }
    } catch (e) {
      ids = [];
    }
  }
  let found = false;
  for (const x of ids) {
    if (x === formId) {
      found = true;
      break;
    }
  }
  if (!found) {
    ids.push(formId);
    writeText(ctx, formsPath(ctx), JSON.stringify(ids));
  }
}

/** 卡片扩展移除卡片时注销 formId */
export function forgetFormId(ctx: common.Context, formId: string): void {
  const t0 = readText(ctx, formsPath(ctx));
  if (t0.length === 0) {
    return;
  }
  let ids: Array<string> = [];
  try {
    const a = JSON.parse(t0) as Array<Object>;
    for (const x of a) {
      if (typeof x === 'string' && (x as string) !== formId) {
        ids.push(x as string);
      }
    }
  } catch (e) {
    return;
  }
  writeText(ctx, formsPath(ctx), JSON.stringify(ids));
}

let lastOnline: boolean = false;

function currentOnline(): boolean {
  const ls = AppStorage.Get<string>('hermes.linkState') ?? '';
  return ls === 'ok' || ls === 'warn';
}

/** 连接状态变化时调用：在线状态变了才推一次卡片，避免应用启动瞬间 linkState 未就绪写错 */
export function noteCardLink(): void {
  if (currentOnline() !== lastOnline) {
    flush();
  }
}

function hm(): string {
  const d = new Date();
  const h = d.getHours();
  const m = d.getMinutes();
  return (h < 10 ? '0' + h.toString() : h.toString()) + ':' + (m < 10 ? '0' + m.toString() : m.toString());
}

function bundleNameOf(): string {
  try {
    return bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT).name;
  } catch (e) {
    return '';
  }
}

/** 应用进程把最新统计写入文件，并尝试刷新桌面上已添加的卡片 */
function flush(): void {
  const ctx = AppCtx.get();
  if (ctx === null) {
    return;
  }
  const s = curStats();
  writeText(ctx, statsPath(ctx), JSON.stringify(s));
  const t = readText(ctx, formsPath(ctx));
  if (t.length === 0) {
    return;
  }
  let ids: Array<string> = [];
  try {
    const a = JSON.parse(t) as Array<Object>;
    for (const x of a) {
      if (typeof x === 'string') {
        ids.push(x as string);
      }
    }
  } catch (e) {
    return;
  }
  if (ids.length === 0) {
    return;
  }
  const online = currentOnline();
  lastOnline = online;
  const o: Record<string, Object> = {};
  o['online'] = online;
  o['statusText'] = online ? '在线' : '离线';
  o['unreadText'] = '未读 ' + s.unread.toString();
  o['pendingText'] = '待审批 ' + s.approval.toString() + ' · 待回答 ' + s.clarify.toString();
  o['timeText'] = hm();
  o['bundleName'] = bundleNameOf();
  for (const id of ids) {
    try {
      formProvider.updateForm(id, formBindingData.createFormBindingData(o)).catch(() => {
      });
    } catch (e) {
      // 卡片已被移除或宿主不可用
    }
  }
}

/** 应用启动时强制写一次快照（清掉上次运行遗留的待审批/待回答计数） */
export function syncCardStats(): void {
  flush();
}

/** 未读对话数（有未读的会话个数）变化 */
export function setCardUnread(n: number): void {
  const v = n > 0 ? n : 0;
  if (v === unreadCount) {
    return;
  }
  unreadCount = v;
  flush();
}

export function cardApprovalPending(key: string): void {
  if (key.length === 0 || approvals.has(key)) {
    return;
  }
  approvals.add(key);
  flush();
}

export function cardApprovalSettled(key: string): void {
  if (key.length === 0 || !approvals.has(key)) {
    return;
  }
  approvals.delete(key);
  flush();
}

export function cardClarifyPending(key: string): void {
  if (key.length === 0 || clarifies.has(key)) {
    return;
  }
  clarifies.add(key);
  flush();
}

export function cardClarifySettled(key: string): void {
  if (key.length === 0 || !clarifies.has(key)) {
    return;
  }
  clarifies.delete(key);
  flush();
}
