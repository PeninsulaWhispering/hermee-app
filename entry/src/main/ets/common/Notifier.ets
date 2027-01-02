import notificationManager from '@ohos.notificationManager';
import wantAgent from '@ohos.app.ability.wantAgent';
import { BusinessError } from '@ohos.base';
import { hilog } from '@kit.PerformanceAnalysisKit';
import common from '@ohos.app.ability.common';
import { getNotifyEnabled, getNotifyKindEnabled } from './Prefs';
import { setBgTurnActive } from './BgTask';
import { GatewayEvent } from '../net/WsClient';
import { cardApprovalPending, cardApprovalSettled, cardClarifyPending, cardClarifySettled } from './CardStats';

/**
 * 批D 第 3 项：本地通知。
 * 门禁：App 前台（ability onForeground）不发；后台收到 message.complete / approval.request /
 * clarify.request 时发系统通知，点击回对应会话（want parameters 带 session_id）。
 */

const TAG = 'HERMES_NOTIF';

/** App 是否前台（EntryAbility onForeground/onBackground 维护） */
let appForeground: boolean = true;
/** 通知权限是否已确认（首次引导过就不再弹） */
let permissionReady: boolean = false;
/** bundleName/abilityName（EntryAbility 启动时注入，wantAgent 用） */
let bundleName: string = 'com.hermee.app';
const abilityName: string = 'EntryAbility';
/** M155：通知开关（总开关 + 分场景），由 loadNotifyPrefs 从 Prefs 同步 */
let notifyAll: boolean = true;
const notifyKinds: Map<string, boolean> = new Map();
notifyKinds.set('approval', true);
notifyKinds.set('clarify', true);
notifyKinds.set('complete', true);

/** 读取 Prefs 里的通知开关到内存（启动、前台恢复、通知设置页改动时调用） */
export async function loadNotifyPrefs(ctx: common.Context): Promise<void> {
  try {
    notifyAll = await getNotifyEnabled(ctx);
    notifyKinds.set('approval', await getNotifyKindEnabled(ctx, 'approval'));
    notifyKinds.set('clarify', await getNotifyKindEnabled(ctx, 'clarify'));
    notifyKinds.set('complete', await getNotifyKindEnabled(ctx, 'complete'));
  } catch (e) {
    const err = e as Error;
    hilog.warn(0x0000, TAG, 'load prefs err ' + err.message);
  }
}

/** 应用内真实未读（SessionsPage.syncBadge 维护）；发通知后被桌面重新顶起的角标要用它压回去 */
let lastKnownBadge: number = 0;

/** 桌面应用图标未读角标（数字小圆点）：传 0 清除；失败静默（部分机型/未开通知时不支持） */
export async function setUnreadBadge(n: number): Promise<void> {
  let v = Math.floor(n);
  if (isNaN(v) || v < 0) {
    v = 0;
  }
  if (v > 99) {
    v = 99;
  }
  lastKnownBadge = v;
  try {
    await notificationManager.setBadgeNumber(v);
  } catch (e) {
    const err = e as Error;
    hilog.warn(0x0000, TAG, 'badge err ' + err.message);
  }
}

/** 发布通知后回调：部分桌面（华为）发通知会自动给图标角标 +1，与应用内未读数不一致 → 用真实值压回 */
async function reassertBadge(): Promise<void> {
  try {
    await notificationManager.setBadgeNumber(lastKnownBadge);
  } catch (e) {
    const err = e as Error;
    hilog.warn(0x0000, TAG, 'badge reassert err ' + err.message);
  }
}

export function setAppForeground(v: boolean): void {
  appForeground = v;
  hilog.info(0x0000, TAG, 'appForeground=' + v);
  if (v) {
    clearStaleBadge();
  }
}

/**
 * 回前台清一次「通知驱动的假角标」：
 * 部分桌面（华为/HarmonyOS）对已发布通知自动累计角标——用户读完后退出，后台回合完成时
 * 发布「回复完成」通知会把图标角标重新顶起来，点开应用应用内未读却是 0（角标≠应用内未读）。
 * 回前台先清 0，真实未读由会话页加载后按水位重新 sync（forceUnread）。
 */
async function clearStaleBadge(): Promise<void> {
  try {
    await notificationManager.cancelAll();
  } catch (e) {
    const err = e as Error;
    hilog.warn(0x0000, TAG, 'cancelAll err ' + err.message);
  }
  try {
    await notificationManager.setBadgeNumber(0);
  } catch (e) {
    const err = e as Error;
    hilog.warn(0x0000, TAG, 'badge reset err ' + err.message);
  }
}

export function setNotifierBundle(b: string): void {
  bundleName = b;
}

/**
 * 首次引导授权（幂等；已授权直接通过）。
 * M168：不再“调过一次就当授权成功”——requestEnableNotification 在用户此前拒绝过时会抛 1600004
 * （弹不出授权框），旧写法把 permissionReady 置 true 且吞掉错误，导致后来点「去开启权限」直接返回、
 * 界面毫无反应。现在每次都以 isNotificationEnabled() 的真实结果为准。
 */
export async function ensureNotifyPermission(uiCtx: common.UIAbilityContext): Promise<boolean> {
  try {
    const enabled = await notificationManager.isNotificationEnabled();
    if (enabled) {
      permissionReady = true;
      return true;
    }
    try {
      await notificationManager.requestEnableNotification(uiCtx);
    } catch (e) {
      const err = e as BusinessError;
      hilog.warn(0x0000, TAG, 'requestEnable err ' + err.code + ' ' + err.message);
    }
    const after = await notificationManager.isNotificationEnabled();
    permissionReady = after;
    return after;
  } catch (e) {
    const err = e as Error;
    hilog.warn(0x0000, TAG, 'permission err ' + err.message);
    return false;
  }
}

/**
 * M168：「去开启权限」按钮专用——主动引导并回查：
 * 1) 已开启直接返回 true；
 * 2) 未开启 → 弹系统授权框（requestEnableNotification）；
 * 3) 仍关闭（此前拒绝过弹不出授权框 / 用户点了取消）→ 打开本应用的通知设置半模态窗（openNotificationSettings）；
 * 4) 窗口关闭后回查 isNotificationEnabled()，返回最终状态。
 */
export async function requestNotifyPermission(uiCtx: common.UIAbilityContext): Promise<boolean> {
  let enabled = false;
  try {
    enabled = await notificationManager.isNotificationEnabled();
  } catch (e) {
    enabled = false;
  }
  if (enabled) {
    permissionReady = true;
    return true;
  }
  try {
    await notificationManager.requestEnableNotification(uiCtx);
  } catch (e) {
    const err = e as BusinessError;
    hilog.warn(0x0000, TAG, 'requestEnable err ' + err.code + ' ' + err.message);
  }
  try {
    enabled = await notificationManager.isNotificationEnabled();
  } catch (e) {
    enabled = false;
  }
  if (enabled) {
    permissionReady = true;
    return true;
  }
  try {
    await notificationManager.openNotificationSettings(uiCtx);
  } catch (e) {
    const err = e as BusinessError;
    hilog.warn(0x0000, TAG, 'openSettings err ' + err.code + ' ' + err.message);
  }
  try {
    enabled = await notificationManager.isNotificationEnabled();
  } catch (e) {
    enabled = false;
  }
  permissionReady = enabled;
  return enabled;
}

/** 发布通知：title/text 区分场景，点击落回 sessionId 对应会话 */
export async function notifyTurnEvent(sessionId: string, title: string, text: string,
  force: boolean = false): Promise<void> {
  if (!force) {
    if (appForeground) {
      hilog.info(0x0000, TAG, 'skip: foreground ' + title);
      return; // 前台运行时不发
    }
    if (!notifyAll) {
      hilog.info(0x0000, TAG, 'skip: notifyAll off ' + title);
      return; // 总开关关闭
    }
  }
  if (!permissionReady) {
    // M203：不再靠进入页面时主动申请把 permissionReady 置真；发通知前静默查一次系统真实权限（不弹窗），
    // 未授权则静默跳过（App 内消息显示不受影响），已授权则后台提醒照常工作
    try {
      permissionReady = await notificationManager.isNotificationEnabled();
    } catch (e) {
      permissionReady = false;
    }
    if (!permissionReady) {
      return;
    }
  }
  try {
    const info: wantAgent.WantAgentInfo = {
      wants: [{
        bundleName: bundleName,
        abilityName: abilityName,
        parameters: { 'session_id': sessionId } as Record<string, Object>
      }],
      operationType: wantAgent.OperationType.START_ABILITY,
      requestCode: 0,
      wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    };
    const agent = await wantAgent.getWantAgent(info);
    const request: notificationManager.NotificationRequest = {
      id: Math.floor(Date.now() % 2000000000),
      content: {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
        normal: { title: title, text: text, additionalText: '' }
      },
      notificationSlotType: notificationManager.SlotType.SOCIAL_COMMUNICATION,
      wantAgent: agent
    };
    await notificationManager.publish(request);
    hilog.info(0x0000, TAG, 'published ' + title);
    // 桌面可能因发布通知自动累计角标 → 立即用应用内真实未读数压回（未读 0 时等于清掉假角标）
    await reassertBadge();
  } catch (e) {
    const err = e as Error;
    hilog.warn(0x0000, TAG, 'publish err ' + err.message);
  }
}

/** 文案分型：回复完成 / 等你审批 / 等你回答 */
export async function notifyKind(kind: string, sessionId: string, body: string): Promise<void> {
  const k = kind === 'approval' ? 'approval' : (kind === 'clarify' ? 'clarify' : 'complete');
  const on = notifyKinds.get(k);
  if (on === false) {
    return; // 该场景已关闭（M155）
  }
  if (!notifyAll) {
    return;
  }
  if (k === 'approval') {
    await notifyTurnEvent(sessionId, '等你审批', body.length > 0 ? body : '有操作需要你确认');
  } else if (k === 'clarify') {
    await notifyTurnEvent(sessionId, '等你回答', body.length > 0 ? body : 'Hermes 有问题要问你');
  } else {
    await notifyTurnEvent(sessionId, '回复完成', body.length > 0 ? body : '生成已完成');
  }
}

/** M155：测试通知（通知设置页用）——不受前台/开关影响，只要求已授权 */
export async function notifyTest(): Promise<void> {
  await notifyTurnEvent('', '鹤觅 通知测试', '通知已正常送达，点此可回到应用', true);
}

/** 跟网关事件走的会话运行态（不依赖聊天页实例存活）：有会话在跑时后台才持有长时任务 */
const turnSessions: Set<string> = new Set();

function markTurn(sessionId: string, on: boolean): void {
  if (on) {
    turnSessions.add(sessionId);
  } else {
    turnSessions.delete(sessionId);
  }
  setBgTurnActive(turnSessions.size > 0);
}

function clip(text: string): string {
  return text.length > 60 ? text.substring(0, 60) : text;
}

/**
 * 网关事件总入口（Gateway 每收到一条事件都会调用）：
 * - 维护「有会话在跑」→ 后台保活长时任务按需起停（退出会话页也不会被误停）；
 * - 发后台通知（回复完成 / 等你审批 / 等你回答），不依赖聊天页实例存活。
 */
function statKey(p: Record<string, Object>, fallback: string): string {
  if (typeof p['prompt_id'] === 'string' && (p['prompt_id'] as string).length > 0) {
    return p['prompt_id'] as string;
  }
  if (typeof p['request_id'] === 'string' && (p['request_id'] as string).length > 0) {
    return p['request_id'] as string;
  }
  return fallback;
}

/** 服务端→客户端请求（旧线 approval / clarify）：卡片待审批、待回答计数 */
export function onGatewayServerRequest(method: string, reqId: string, p: Record<string, Object>): void {
  try {
    if (method === 'approval') {
      cardApprovalPending(statKey(p, reqId));
    } else if (method === 'clarify') {
      cardClarifyPending(statKey(p, reqId));
    }
  } catch (err) {
    // 忽略统计异常
  }
}

export function onGatewayEvent(e: GatewayEvent): void {
  try {
    const t = e.type;
    const p = e.payload;
    if (t === 'approval.request') {
      cardApprovalPending(statKey(p, e.sessionId));
    } else if (t === 'approval.settled' || t === 'approval.answered' || t === 'approval.responded') {
      cardApprovalSettled(statKey(p, ''));
    } else if (t === 'clarify.request') {
      cardClarifyPending(statKey(p, e.sessionId));
    } else if (t === 'clarify.settled' || t === 'clarify.answered' || t === 'clarify.responded') {
      cardClarifySettled(statKey(p, ''));
    } else if (t === 'request.cancel') {
      const id = typeof p['id'] === 'string' ? p['id'] as string : '';
      if (id.length > 0) {
        cardApprovalSettled(id);
        cardClarifySettled(id);
      }
    }
    if (t === 'message.complete' || t === 'approval.request' || t === 'clarify.request') {
      hilog.info(0x0000, TAG, 'evt ' + t + ' fg=' + appForeground + ' perm=' + permissionReady);
    }
    if (t === 'message.start' || t === 'message.delta' || t === 'message.interim'
      || t === 'reasoning.delta' || t === 'reasoning.available'
      || t === 'thinking.delta' || t === 'thinking.available'
      || t === 'tool.start' || t === 'tool.progress' || t === 'tool.complete') {
      markTurn(e.sessionId, true);
    } else if (t === 'message.complete') {
      markTurn(e.sessionId, false);
      const doneText = typeof p['text'] === 'string' ? p['text'] as string : '';
      notifyKind('complete', e.sessionId, clip(doneText));
    } else if (t === 'status.update') {
      const kind = typeof p['kind'] === 'string' ? p['kind'] as string : '';
      if (kind === 'idle' || kind === 'waiting' || kind === 'terminal') {
        markTurn(e.sessionId, false);
      } else if (kind === 'running' || kind === 'busy') {
        markTurn(e.sessionId, true);
      }
    } else if (t === 'error') {
      markTurn(e.sessionId, false);
    } else if (t === 'approval.request') {
      const cmd = typeof p['command'] === 'string' ? p['command'] as string
        : (typeof p['description'] === 'string' ? p['description'] as string : '');
      notifyKind('approval', e.sessionId, clip(cmd));
    } else if (t === 'clarify.request') {
      let q = typeof p['question'] === 'string' ? p['question'] as string : '';
      if (q.length === 0) {
        const qs = p['questions'] as Array<Object>;
        if (qs !== undefined && qs !== null && qs.length > 0) {
          const item = qs[0] as Record<string, Object>;
          q = typeof item['question'] === 'string' ? item['question'] as string : '';
        }
      }
      notifyKind('clarify', e.sessionId, clip(q));
    }
  } catch (err) {
    // 通知/保活异常不影响页面自身的事件处理
  }
}
