import { AbilityConstant, Configuration, UIAbility, Want, bundleManager } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { KeyboardAvoidMode, window } from '@kit.ArkUI';
import display from '@ohos.display';
import { setAppForeground, setNotifierBundle, loadNotifyPrefs, ensureNotifyPermission } from '../ets/common/Notifier';
import { initBgTask, onBgForeground, onBgBackground } from '../ets/common/BgTask';
import { AppTheme } from '../ets/common/AppTheme';
import { AppCtx } from '../ets/common/AppCtx';

const DOMAIN: number = 0x0000;
const TAG: string = 'EntryAbility';

/** 本进程是否已引导过系统通知权限（只引导一次，不反复打扰） */
let notifyPermAsked: boolean = false;

/** 通知点击跳转：want.parameters 带 session_id → 存全局，ConnectPage 加载后路由 */
export let pendingJumpSessionId: string = '';

export function takePendingJump(): string {
  const v = pendingJumpSessionId;
  pendingJumpSessionId = '';
  return v;
}

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, TAG, 'Ability onCreate');
    // 全局上下文寄存：无 UI 上下文的模块（AuthManager 自动重登/续签持久化）要用 prefs
    AppCtx.set(this.context);
    initBgTask(this.context);
    try {
      const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      setNotifierBundle(info.name);
    } catch (e) {
      // 用缺省包名兜底
    }
    this.captureJump(want);
    loadNotifyPrefs(this.context);
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    this.captureJump(want);
  }

  private captureJump(want: Want): void {
    try {
      const params = want.parameters as Record<string, Object> | undefined;
      if (params !== undefined && params !== null) {
        const sid = params['session_id'] as string;
        if (sid !== undefined && sid !== null && sid.length > 0) {
          pendingJumpSessionId = sid;
          // 热启动（App 已在后台/前台）时通知点击不会重建页面：用 AppStorage 时间戳通知会话列表立即跳转
          AppStorage.SetOrCreate('hermes.jumpTick', Date.now());
        }
      }
    } catch (e) {
      // 忽略非法 want
    }
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    hilog.info(DOMAIN, TAG, 'Ability onWindowStageCreate');
    windowStage.getMainWindow(async (err, win) => {
      if (err.code) {
        hilog.warn(DOMAIN, TAG, 'getMainWindow fail: %{public}s', JSON.stringify(err));
      } else {
        // 全屏沉浸：内容铺到状态栏/手势条下，白条死区消除；各页面按 AppStorage insets 自补 padding
        try {
          await win.setWindowLayoutFullScreen(true);
        } catch (e) {
          hilog.warn(DOMAIN, TAG, 'setWindowLayoutFullScreen fail');
        }
        // 键盘避让改 RESIZE：默认 OFFSET 会把整页上推（顶栏推出屏外、消息区压进状态栏），
        // RESIZE 只压缩窗口高度，顶栏留在状态栏下方，消息列表收缩
        try {
          win.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
        } catch (e) {
          hilog.warn(DOMAIN, TAG, 'setKeyboardAvoidMode fail');
        }
        // 状态栏/手势条避让高度（px→vp），供页面读 AppStorage('statusBarHeight'/'navBarHeight')
        try {
          const sp = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
          let navH = 0;
          // M25：底部避让优先用「导航指示条」区域（全屏沉浸下 TYPE_SYSTEM.bottom 可能为 0，输入条会压住系统手势条/小艺条）
          try {
            const ni = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
            navH = ni.bottomRect.height;
          } catch (e2) {
            navH = 0;
          }
          if (navH <= 0) {
            navH = sp.bottomRect.height;
          }
          const d = display.getDefaultDisplaySync().densityPixels;
          AppStorage.setOrCreate('statusBarHeight', Math.ceil(sp.topRect.height / d));
          AppStorage.setOrCreate('navBarHeight', Math.ceil(navH / d));
          // 键盘高度（vp）：输入条在键盘弹出时不再叠加手势条避让，避免输入条被顶到键盘工具条上
          try {
            win.on('keyboardHeightChange', (h: number) => {
              AppStorage.setOrCreate('kbHeight', Math.ceil(h / d));
            });
          } catch (e3) {
            hilog.warn(DOMAIN, TAG, 'keyboardHeightChange listen fail');
          }
          hilog.info(DOMAIN, TAG, 'insets: status=%{public}d nav=%{public}d (vp)',
            Math.ceil(sp.topRect.height / d), Math.ceil(navH / d));
        } catch (e) {
          hilog.warn(DOMAIN, TAG, 'avoid area fail');
        }
      }
    });
    // M202：接入华为隐私托管后，隐私声明/弹窗由系统统一弹出；不再加载应用内自建隐私同意门
    windowStage.loadContent('pages/ConnectPage', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, TAG, 'Failed to load content. Cause: %{public}s', JSON.stringify(err));
        return;
      }
      hilog.info(DOMAIN, TAG, 'Succeeded in loading the content.');
    });
  }

  onWindowStageDestroy(): void {
    hilog.info(DOMAIN, TAG, 'Ability onWindowStageDestroy');
  }

  /** 系统深浅色等配置变化：外观=跟随系统时重解析主题并通知页面重绘 */
  onConfigurationUpdate(config: Configuration): void {
    try {
      AppTheme.load(this.context).then(() => {
        if (AppTheme.modeOf() === 'system') {
          AppStorage.setOrCreate('themeTick', Date.now());
        }
      }).catch((e: Error) => {
        hilog.warn(DOMAIN, TAG, 'theme reload fail: %{public}s', e.message);
      });
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'onConfigurationUpdate fail');
    }
  }

  onForeground(): void {
    setAppForeground(true);
    loadNotifyPrefs(this.context);
    onBgForeground();
    hilog.info(DOMAIN, TAG, 'Ability onForeground');
    // 首次回到前台时引导一次系统通知权限（未授权时弹系统授权框；已授权直接通过）
    if (!notifyPermAsked) {
      notifyPermAsked = true;
      setTimeout(() => {
        ensureNotifyPermission(this.context).then((ok: boolean) => {
          hilog.info(DOMAIN, TAG, 'notify permission: ' + ok);
        }).catch(() => {
        });
      }, 1200);
    }
  }

  onBackground(): void {
    setAppForeground(false);
    hilog.info(DOMAIN, TAG, 'Ability onBackground v2');
    onBgBackground();
  }
}
