import common from '@ohos.app.ability.common';
import router from '@ohos.router';
import promptAction from '@ohos.promptAction';
import notificationManager from '@ohos.notificationManager';
import { AppTheme } from '../common/AppTheme';
import { VisualFx } from '../common/VisualFx';
import {
  getNotifyEnabled, setNotifyEnabled,
  getNotifyKindEnabled, setNotifyKindEnabled
} from '../common/Prefs';
import { ensureNotifyPermission, loadNotifyPrefs, notifyTest, requestNotifyPermission } from '../common/Notifier';
import { curves } from '@kit.ArkUI';
import { navEnterPushX, navExitPushX, navEnterPopX, navExitPopX, screenWidthVp } from '../common/PageNav';

interface NotifyScene {
  kind: string;
  title: string;
  desc: string;
}

const SCENES: Array<NotifyScene> = [
  { kind: 'complete', title: '回复完成', desc: '回复生成完成后提醒' } as NotifyScene,
  { kind: 'approval', title: '等你审批', desc: '有操作需要你确认时提醒' } as NotifyScene,
  { kind: 'clarify', title: '等你回答', desc: '助手有问题要问你时提醒' } as NotifyScene
];

/**
 * M155：通知设置二级页（从 设置 → 通知 进入）。
 * 总开关 + 三个场景开关（回复完成 / 等你审批 / 等你回答）+ 系统权限状态 + 测试通知。
 * 改动即时落 Prefs 并同步到 Notifier 内存开关（loadNotifyPrefs）。
 */
@Entry
@Component
struct NotifyPage {
  @State master: boolean = true;
  @State onComplete: boolean = true;
  @State onApproval: boolean = true;
  @State onClarify: boolean = true;
  @State sysEnabled: boolean = true;
  @State dark: boolean = AppTheme.isDark();
  @State fontScale: number = 1.0;
  @State acc: string = AppTheme.accent();
  private ctx: common.Context | null = null;
  @StorageProp('themeTick') @Watch('onThemeTick') themeTick: number = 0;

  async onThemeTick(): Promise<void> {
    if (this.ctx === null) {
      return;
    }
    await AppTheme.load(this.ctx!);
    this.dark = AppTheme.isDark();
    this.fontScale = AppTheme.fontScale();
    this.acc = AppTheme.accent();
  }

  async aboutToAppear(): Promise<void> {
    this.ctx = getContext(this) as common.Context;
    this.master = await getNotifyEnabled(this.ctx);
    this.onComplete = await getNotifyKindEnabled(this.ctx, 'complete');
    this.onApproval = await getNotifyKindEnabled(this.ctx, 'approval');
    this.onClarify = await getNotifyKindEnabled(this.ctx, 'clarify');
    await AppTheme.load(this.ctx);
    this.dark = AppTheme.isDark();
    this.fontScale = AppTheme.fontScale();
    this.acc = AppTheme.accent();
    await this.refreshSys();
  }

  private async refreshSys(): Promise<void> {
    try {
      this.sysEnabled = await notificationManager.isNotificationEnabled();
    } catch (e) {
      this.sysEnabled = false;
    }
  }

  private cMain(): string {
    return this.dark ? '#F3F4F6' : '#182431';
  }

  private cSub(): string {
    return this.dark ? '#99EBEEF5' : '#55606E';
  }

  private cCard(): string {
    return this.dark ? '#1A1C22' : '#FFFFFF';
  }

  private cBorder(): string {
    return this.dark ? '#2A3242' : '#14182431';
  }

  private cAccent(): string {
    return this.acc;
  }

  private sysTop(): number {
    const h = AppStorage.get<number>('statusBarHeight');
    return h !== undefined ? h : 0;
  }

  private sysBottom(): number {
    const h = AppStorage.get<number>('navBarHeight');
    return h !== undefined ? h : 0;
  }

  private async applyPrefs(): Promise<void> {
    if (this.ctx !== null) {
      await loadNotifyPrefs(this.ctx!);
    }
  }

  private async saveMaster(v: boolean): Promise<void> {
    this.master = v;
    if (this.ctx !== null) {
      await setNotifyEnabled(this.ctx!, v);
      await this.applyPrefs();
      if (v) {
        try {
          await ensureNotifyPermission(this.ctx as common.UIAbilityContext);
          await this.refreshSys();
        } catch (e) {
          // 引导失败静默
        }
      }
    }
  }

  private async saveKind(kind: string, v: boolean): Promise<void> {
    if (kind === 'complete') {
      this.onComplete = v;
    } else if (kind === 'approval') {
      this.onApproval = v;
    } else {
      this.onClarify = v;
    }
    if (this.ctx !== null) {
      await setNotifyKindEnabled(this.ctx!, kind, v);
      await this.applyPrefs();
    }
  }

  private kindOn(kind: string): boolean {
    if (kind === 'complete') {
      return this.onComplete;
    }
    return kind === 'approval' ? this.onApproval : this.onClarify;
  }

  /** M168：「去开启权限」——先弹系统授权框，弹不出（此前拒绝过）就打开本应用通知设置页，关窗后回查状态 */
  private async askPermission(silent: boolean = false): Promise<void> {
    if (this.ctx === null) {
      return;
    }
    let ok = false;
    try {
      ok = await requestNotifyPermission(this.ctx as common.UIAbilityContext);
    } catch (e) {
      ok = false;
    }
    await this.refreshSys();
    if (silent) {
      return;
    }
    if (ok) {
      promptAction.showToast({ message: '系统通知已开启', duration: 1500 });
    } else {
      promptAction.showToast({ message: '系统通知仍未开启，请在通知设置里打开「允许通知」', duration: 2600 });
    }
  }

  private async sendTest(): Promise<void> {
    await this.askPermission(true);
    if (!this.sysEnabled) {
      promptAction.showToast({ message: '系统通知未开启，测试通知发不出去', duration: 2200 });
      return;
    }
    await notifyTest();
    promptAction.showToast({ message: '已发送测试通知，请下拉通知栏查看', duration: 1800 });
  }

  /** 从系统通知设置返回时刷新权限状态 */
  async onPageShow(): Promise<void> {
    await this.refreshSys();
  }

  @Builder
  sceneRow(sc: NotifyScene) {
    Row() {
      Column() {
        Text(sc.title)
          .fontSize(15 * this.fontScale)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.cMain())
        Text(sc.desc)
          .fontSize(11.5 * this.fontScale)
          .fontColor(this.cSub())
          .margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: this.kindOn(sc.kind) })
        .selectedColor(this.cAccent())
        .switchStyle({ pointColor: '#FFFFFF', unselectedColor: this.dark ? '#6B7280' : '#7C8798' })
        .enabled(this.master)
        .opacity(this.master ? 1 : 0.45)
        .onChange((v: boolean) => {
          this.saveKind(sc.kind, v);
        })
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
    .padding({ top: 10, bottom: 10 })
    .opacity(this.master ? 1 : 0.55)
  }

  pageTransition(): void {
    // M221：按华为「通用应用 UX 体验标准 2.1.5.1.1 层级转场」——左右位移、优先弹簧曲线、时长 ≥200ms：
    // push 新页整幅滑入（w→0）、旧页 -0.3w 视差；pop 当前页整幅滑回、下层页复位；全程不透明。
    // M222：时长 350→420（用户觉得偏快）；方向随页签位置（左侧页签自左滑入、右侧页签自右滑入）
    PageTransitionEnter({ type: RouteType.Push, duration: 420, curve: curves.springCurve(0, 1, 328, 34) })
      .translate({ x: navEnterPushX() })
    PageTransitionExit({ type: RouteType.Push, duration: 420, curve: curves.springCurve(0, 1, 328, 34) })
      .translate({ x: navExitPushX() })
    PageTransitionEnter({ type: RouteType.Pop, duration: 420, curve: curves.springCurve(0, 1, 328, 34) })
      .translate({ x: navEnterPopX() })
    PageTransitionExit({ type: RouteType.Pop, duration: 420, curve: curves.springCurve(0, 1, 328, 34) })
      .translate({ x: navExitPopX() })
  }

  build() {
    Stack() {
      Column() {
        // 顶栏
        Row() {
          Row() {
            SymbolGlyph($r('sys.symbol.chevron_left'))
              .fontSize(22)
              .fontColor([this.cMain()])
          }
          .width(44)
          .height(44)
          .justifyContent(FlexAlign.Center)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
          .accessibilityText('返回')
          .accessibilityGroup(true)
          .onClick(() => {
            router.back();
          })
          Text('通知')
            .fontSize(22 * this.fontScale)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.cMain())
            .layoutWeight(1)
        }
        .width('100%')
        .padding({ left: 10, right: 14, top: this.sysTop() + 6, bottom: 6 })
        .alignItems(VerticalAlign.Center)
        .backgroundColor(VisualFx.barBg(this.cCard()))
        .systemMaterial(VisualFx.barMaterial())
        .backgroundBlurStyle(VisualFx.barBlur())

        Scroll() {
          Column() {
            // 总开关
            Column() {
              Row() {
                Column() {
                  Text('接收通知').fontSize(15 * this.fontScale).fontWeight(FontWeight.Bold)
                    .fontColor(this.cMain())
                  Text('后台收到回复完成、待审批、待回答时推送系统通知')
                    .fontSize(11.5 * this.fontScale)
                    .fontColor(this.cSub())
                    .margin({ top: 2 })
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: this.master })
                  .selectedColor(this.cAccent())
                  .switchStyle({ pointColor: '#FFFFFF', unselectedColor: this.dark ? '#6B7280' : '#7C8798' })
                  .onChange((v: boolean) => {
                    this.saveMaster(v);
                  })
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
            }
            .alignItems(HorizontalAlign.Start)
            .padding(16)
            .borderRadius(18)
            .backgroundColor(this.cCard())
            .border({ width: 1, color: this.cBorder() })
            .width('100%')
            .margin({ bottom: 16 })

            // 场景开关
            Column() {
              Text('通知场景').fontSize(15 * this.fontScale).fontWeight(FontWeight.Bold)
                .fontColor(this.cMain()).width('100%')
              ForEach(SCENES, (sc: NotifyScene) => {
                this.sceneRow(sc)
              }, (sc: NotifyScene) => sc.kind)
            }
            .alignItems(HorizontalAlign.Start)
            .padding(16)
            .borderRadius(18)
            .backgroundColor(this.cCard())
            .border({ width: 1, color: this.cBorder() })
            .width('100%')
            .margin({ bottom: 16 })

            // 系统权限 + 测试
            Column({ space: 10 }) {
              Text('系统通知').fontSize(15 * this.fontScale).fontWeight(FontWeight.Bold)
                .fontColor(this.cMain()).width('100%')
              Text('App 退到后台后，用系统通知栏提醒你「回复完成 / 等你审批 / 等你回答」；关掉后只在应用内提示。')
                .fontSize(11.5 * this.fontScale)
                .fontColor(this.cSub())
                .width('100%')
              Row() {
                Text('系统通知权限').fontSize(14 * this.fontScale).fontColor(this.cMain()).layoutWeight(1)
                Text(this.sysEnabled ? '已开启' : '未开启')
                  .fontSize(14 * this.fontScale)
                  .fontColor(this.sysEnabled ? this.cSub() : (this.dark ? '#F87171' : '#B42318'))
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)

              Row({ space: 10 }) {
                Button('去开启权限')
                  .fontSize(14 * this.fontScale)
                  .fontColor(this.cAccent())
                  .backgroundColor(this.dark ? '#22333A' : '#E3F3F0')
                  .height(40)
                  .borderRadius(20)
                  .layoutWeight(1)
                  .onClick(() => {
                    this.askPermission();
                  })
                Button('发送测试通知')
                  .fontSize(14 * this.fontScale)
                  .fontColor(AppTheme.onAccent())
                  .backgroundColor(this.cAccent())
                  .height(40)
                  .borderRadius(20)
                  .layoutWeight(1)
                  .onClick(() => {
                    this.sendTest();
                  })
              }
              .width('100%')
            }
            .alignItems(HorizontalAlign.Start)
            .padding(16)
            .borderRadius(18)
            .backgroundColor(this.cCard())
            .border({ width: 1, color: this.cBorder() })
            .width('100%')
            .margin({ bottom: 24 })
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 10, bottom: this.sysBottom() + 28 })
        }
        .width('100%')
        .layoutWeight(1)
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
      }
      .width('100%')
      .height('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.dark ? '#0B0C0F' : '#F1F3F5')
  }
}
