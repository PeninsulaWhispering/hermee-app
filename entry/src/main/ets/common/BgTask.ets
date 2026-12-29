import backgroundTaskManager from '@ohos.resourceschedule.backgroundTaskManager';
import wantAgent from '@ohos.app.ability.wantAgent';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { bundleManager } from '@kit.AbilityKit';
import common from '@ohos.app.ability.common';

/**
 * M169：后台保活长时任务（连续任务，系统会发一条常驻通知）。
 * 旧实现：只要 App 切后台就无条件申请 → 对话早就结束了，通知栏还挂着「鹤觅 正在运行数据传输任务…」。
 * 现在只在「有回合在跑 且 App 在后台」时申请，回合结束立刻停止：
 *  - ChatPage 回合 running 变化 → setBgTurnActive(v)
 *  - EntryAbility onBackground / onForeground → onBgBackground / onBgForeground
 * 说明：手机端 TASK_KEEPING 需要受限 ACL 权限拿不到，实际会降级成 DATA_TRANSFER（系统文案「数据传输任务」），
 * 因此更要限定时长，只在等回复的这段时间里持有。
 */
const DOMAIN: number = 0x0000;
const TAG: string = 'HERMES_BGTASK';

let uiCtx: common.UIAbilityContext | null = null;
let foreground: boolean = true;
/** 本应用 bundleName（动态取，避免测试包/改包名后 wantAgent 指向不存在的包） */
let selfBundle: string = '';

export function initBgTask(ctx: common.UIAbilityContext): void {
  uiCtx = ctx;
  try {
    const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
    if (info !== undefined && info !== null && info.name !== undefined && info.name.length > 0) {
      selfBundle = info.name;
    }
  } catch (e) {
    // 取不到就用默认
  }
}
/** 是否有回合在跑（生成中 / 等审批 / 等回答） */
let turnActive: boolean = false;
/** 当前是否已持有长时任务 */
let taskRunning: boolean = false;

/** 回合运行态变化（ChatPage running @Watch）：后台时按需起停长时任务 */
export function setBgTurnActive(v: boolean): void {
  turnActive = v;
  if (!foreground) {
    if (v) {
      startTask();
    } else {
      stopTask();
    }
  }
}

export function onBgForeground(): void {
  foreground = true;
  stopTask();
}

export function onBgBackground(): void {
  foreground = false;
  if (turnActive) {
    startTask();
  } else {
    stopTask();
  }
}

async function startTask(): Promise<void> {
  if (taskRunning || uiCtx === null) {
    return;
  }
  const ctx = uiCtx;
  taskRunning = true;
  // 起任务期间已回前台/回合已结束 → 立即撤销，避免留下孤儿通知
  const shouldRun = (): boolean => !foreground && turnActive;
  if (!shouldRun()) {
    taskRunning = false;
    return;
  }
  hilog.info(DOMAIN, TAG, 'bgTask: begin');
  const info: wantAgent.WantAgentInfo = {
    wants: [{ bundleName: selfBundle.length > 0 ? selfBundle : 'com.hermee.app', abilityName: 'EntryAbility' }],
    operationType: wantAgent.OperationType.START_ABILITY,
    requestCode: 0,
    wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
  };
  try {
    const a = await wantAgent.getWantAgent(info);
    try {
      await backgroundTaskManager.startBackgroundRunning(ctx,
        backgroundTaskManager.BackgroundMode.TASK_KEEPING, a);
      hilog.info(DOMAIN, TAG, 'bgTask: taskKeeping started');
      if (!shouldRun()) {
        stopTask();
      }
      return;
    } catch (e1) {
      const m1 = e1 as Error;
      hilog.warn(DOMAIN, TAG, 'bgTask: taskKeeping fail ' + m1.message);
    }
    try {
      await backgroundTaskManager.startBackgroundRunning(ctx,
        backgroundTaskManager.BackgroundMode.DATA_TRANSFER, a);
      hilog.info(DOMAIN, TAG, 'bgTask: dataTransfer started');
      if (!shouldRun()) {
        stopTask();
      }
    } catch (e2) {
      taskRunning = false;
      const m2 = e2 as Error;
      hilog.warn(DOMAIN, TAG, 'bgTask: dataTransfer fail ' + m2.message);
    }
  } catch (e0) {
    taskRunning = false;
    const m0 = e0 as Error;
    hilog.warn(DOMAIN, TAG, 'bgTask: wantAgent fail ' + m0.message);
  }
}

function stopTask(): void {
  if (!taskRunning || uiCtx === null) {
    return;
  }
  taskRunning = false;
  backgroundTaskManager.stopBackgroundRunning(uiCtx).then(() => {
    hilog.info(DOMAIN, TAG, 'bgTask: stopped');
  }).catch((e: Error) => {
    hilog.warn(DOMAIN, TAG, 'bgTask: stop fail ' + e.message);
  });
}
