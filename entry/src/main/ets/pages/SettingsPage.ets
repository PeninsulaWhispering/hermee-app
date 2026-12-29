import common from '@ohos.app.ability.common';
import { BottomTabs } from '../components/BottomTabs';
import router from '@ohos.router';
import { VisualFx } from '../common/VisualFx';
import promptAction from '@ohos.promptAction';
import {
  getNotifyEnabled, getNotifyKindEnabled,
  getServer, getUsername, getCookie
} from '../common/Prefs';
import { ApiClient } from '../net/HttpClient';
import Want from '@ohos.app.ability.Want';
import {
  ACCENT_PRESETS, AccentPreset, DEFAULT_ACCENT, hexOk, shade
} from '../common/theme';
import { AppTheme } from '../common/AppTheme';
import { loadNotifyPrefs } from '../common/Notifier';
import { curves } from '@kit.ArkUI';
import { navEnterPushX, navExitPushX, navEnterPopX, navExitPopX, screenWidthVp } from '../common/PageNav';




/** 设置页（M15 §1.12 对齐 dsh-go Theme 页）：外观三预览卡 + 强调色色板 + 壁纸取色占位 + 字号/通知 */
@Entry
@Component
struct SettingsPage {
  @State notifyOn: boolean = true;
  @State notifyComplete: boolean = true;
  @State notifyApproval: boolean = true;
  @State notifyClarify: boolean = true;
  // M162：已退出登录（无 cookie）→ 连接卡显示「已断开连接，请登录」，需登录的模块禁用
  @State loggedOut: boolean = false;
  // M94：首帧就用 AppTheme 已解析的深浅色（原来固定 false，深色模式下切页首帧是浅色 → 闪烁）
  @State dark: boolean = AppTheme.isDark();
  @State fontScale: number = 1.0;
  @State acc: string = DEFAULT_ACCENT;
  @State serverLabel: string = '';
  @State account: string = '';
  private ctx: common.Context | null = null;
  // 系统深浅色切换（EntryAbility 配置更新）→ 跟随系统时即时重刷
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
    const ck = await getCookie(this.ctx!);
    this.loggedOut = ck.length === 0;
    await this.loadNotifyState();
    this.serverLabel = (await getServer(this.ctx!)).replace('http://', '');
    this.account = await getUsername(this.ctx!);
    await AppTheme.load(this.ctx!);
    this.dark = AppTheme.isDark();
    this.fontScale = AppTheme.fontScale();
    this.acc = AppTheme.accent();
  }

  private cMain(): string {
    return this.dark ? '#F3F4F6' : '#182431';
  }

  private cSub(): string {
    return this.dark ? '#99EBEEF5' : '#55606E';
  }

  private cLabel(): string {
    return this.dark ? '#D1D5DB' : '#374151';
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

  private cChipBg(): string {
    return this.dark ? '#232936' : '#ECEFF3';
  }

  private cChipText(): string {
    return this.dark ? '#B8BEC9' : '#4B5563';
  }



  /** M155：从通知二级页返回时刷新摘要 */
  async onPageShow(): Promise<void> {
    if (this.ctx !== null) {
      const ck = await getCookie(this.ctx!);
      this.loggedOut = ck.length === 0;
      await this.loadNotifyState();
      await loadNotifyPrefs(this.ctx!);
    }
  }

  private async loadNotifyState(): Promise<void> {
    if (this.ctx === null) {
      return;
    }
    this.notifyOn = await getNotifyEnabled(this.ctx!);
    this.notifyComplete = await getNotifyKindEnabled(this.ctx!, 'complete');
    this.notifyApproval = await getNotifyKindEnabled(this.ctx!, 'approval');
    this.notifyClarify = await getNotifyKindEnabled(this.ctx!, 'clarify');
  }

  /** 通知入口摘要：已开启 · 回复完成 / 等你审批 / 等你回答；或 已关闭 */
  private notifySummary(): string {
    if (!this.notifyOn) {
      return '已关闭';
    }
    const parts: Array<string> = [];
    if (this.notifyComplete) {
      parts.push('回复完成');
    }
    if (this.notifyApproval) {
      parts.push('等你审批');
    }
    if (this.notifyClarify) {
      parts.push('等你回答');
    }
    if (parts.length === 0) {
      return '已开启 · 所有场景已关闭';
    }
    return '已开启 · ' + parts.join(' / ');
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
        // M87：去掉返回箭头；标题字号与对话主页一致（22）
        Text('设置')
          .fontSize(24 * this.fontScale)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.cMain())
          .layoutWeight(1)
      }
      .width('100%')
      // M77/M88：顶栏延伸到状态栏下；几何对齐对话主页顶栏（左右 14 + 标题内 4、上 sysTop+8、下 8）
      .padding({ left: 18, right: 14, top: this.sysTop() + 8, bottom: 8 })
      .backgroundColor(VisualFx.barBg(this.cCard()))
      .systemMaterial(VisualFx.barMaterial())
        .backgroundBlurStyle(VisualFx.barBlur())

      Scroll() {
        Column() {
          // M148：外观入口（主题 · 强调色 · 侧边栏视图 · 窗口透明 → AppearancePage）
          Column() {
            Row() {
              Column() {
                Text('外观').fontSize(15 * this.fontScale).fontWeight(FontWeight.Bold).fontColor(this.cMain())
                Text('颜色模式 · 强调色 · 字号 · 聊天气泡')
                  .fontSize(11.5 * this.fontScale)
                  .fontColor(this.cSub())
                  .margin({ top: 2 })
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(16)
                .fontColor([this.cSub()])
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
          }
          .alignItems(HorizontalAlign.Start)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          .onClick(() => {
            router.pushUrl({ url: 'pages/AppearancePage' });
          })
          .padding(16)
          .borderRadius(18)
          .backgroundColor(this.cCard())
          .border({ width: 1, color: this.cBorder() })
          .width('100%')
          .margin({ bottom: 16 })


          // M155：通知入口（二级页：总开关 + 三场景 + 系统权限/测试）
          Column() {
            Row() {
              Column() {
                Text('通知').fontSize(15 * this.fontScale).fontWeight(FontWeight.Bold).fontColor(this.cMain())
                Text(this.notifySummary())
                  .fontSize(11.5 * this.fontScale)
                  .fontColor(this.cSub())
                  .margin({ top: 2 })
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(16)
                .fontColor([this.cSub()])
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
          }
          .alignItems(HorizontalAlign.Start)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          .onClick(() => {
            router.pushUrl({ url: 'pages/NotifyPage' });
          })
          .padding(16)
          .borderRadius(18)
          .backgroundColor(this.cCard())
          .border({ width: 1, color: this.cBorder() })
          .width('100%')
          .margin({ bottom: 16 })


          // M154：模型设置 / 用量统计 / 例行任务 拆成三张独立入口卡（与外观、通知并列；标题不看图标，点击进二级页）
          Column() {
            Row() {
              Column() {
                Text('模型设置').fontSize(15 * this.fontScale).fontWeight(FontWeight.Bold).fontColor(this.cMain())
                Text('主模型与备用模型链')
                  .fontSize(11.5 * this.fontScale)
                  .fontColor(this.cSub())
                  .margin({ top: 2 })
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(16)
                .fontColor([this.cSub()])
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
          }
          .alignItems(HorizontalAlign.Start)
          .opacity(this.loggedOut ? 0.45 : 1)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          .onClick(() => {
            if (this.loggedOut) {
              promptAction.showToast({ message: '已断开连接，请登录后使用', duration: 1800 });
              return;
            }
            router.pushUrl({ url: 'pages/ModelSettingsPage' });
          })
          .padding(16)
          .borderRadius(18)
          .backgroundColor(this.cCard())
          .border({ width: 1, color: this.cBorder() })
          .width('100%')
          .margin({ bottom: 16 })

          Column() {
            Row() {
              Column() {
                Text('用量统计').fontSize(15 * this.fontScale).fontWeight(FontWeight.Bold).fontColor(this.cMain())
                Text('tokens、调用次数与费用估算')
                  .fontSize(11.5 * this.fontScale)
                  .fontColor(this.cSub())
                  .margin({ top: 2 })
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(16)
                .fontColor([this.cSub()])
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
          }
          .alignItems(HorizontalAlign.Start)
          .opacity(this.loggedOut ? 0.45 : 1)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          .onClick(() => {
            if (this.loggedOut) {
              promptAction.showToast({ message: '已断开连接，请登录后使用', duration: 1800 });
              return;
            }
            router.pushUrl({ url: 'pages/UsagePage' });
          })
          .padding(16)
          .borderRadius(18)
          .backgroundColor(this.cCard())
          .border({ width: 1, color: this.cBorder() })
          .width('100%')
          .margin({ bottom: 16 })

          Column() {
            Row() {
              Column() {
                Text('例行任务').fontSize(15 * this.fontScale).fontWeight(FontWeight.Bold).fontColor(this.cMain())
                Text('定时任务：查看、暂停、立即运行、新建')
                  .fontSize(11.5 * this.fontScale)
                  .fontColor(this.cSub())
                  .margin({ top: 2 })
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(16)
                .fontColor([this.cSub()])
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
          }
          .alignItems(HorizontalAlign.Start)
          .opacity(this.loggedOut ? 0.45 : 1)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          .onClick(() => {
            if (this.loggedOut) {
              promptAction.showToast({ message: '已断开连接，请登录后使用', duration: 1800 });
              return;
            }
            router.pushUrl({ url: 'pages/CronPage' });
          })
          .padding(16)
          .borderRadius(18)
          .backgroundColor(this.cCard())
          .border({ width: 1, color: this.cBorder() })
          .width('100%')
          .margin({ bottom: 16 })

          // M194：连接入口（二级页：服务器 / 账号 / 退出登录）——原来整卡摊在这里，退出登录按钮容易误触
          Column() {
            Row() {
              Column() {
                Text('连接').fontSize(15 * this.fontScale).fontWeight(FontWeight.Bold).fontColor(this.cMain())
                Text(this.loggedOut ? '已断开连接，请登录'
                  : (this.serverLabel.length > 0 ? this.serverLabel : '服务器、账号、退出登录'))
                  .fontSize(11.5 * this.fontScale)
                  .fontColor(this.loggedOut ? (this.dark ? '#FF9F0A' : '#B45309') : this.cSub())
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .margin({ top: 2 })
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(16)
                .fontColor([this.cSub()])
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
          }
          .alignItems(HorizontalAlign.Start)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          .onClick(() => {
            router.pushUrl({ url: 'pages/ConnectionPage' });
          })
          .padding(16)
          .borderRadius(18)
          .backgroundColor(this.cCard())
          .border({ width: 1, color: this.cBorder() })
          .width('100%')
          .margin({ bottom: 16 })

          // M156：关于入口（二级页：版本/服务器信息/文档/主要特性）
          Column() {
            Row() {
              Column() {
                Text('关于').fontSize(15 * this.fontScale).fontWeight(FontWeight.Bold).fontColor(this.cMain())
                Text('版本、服务器信息、协议与隐私')
                  .fontSize(11.5 * this.fontScale)
                  .fontColor(this.cSub())
                  .margin({ top: 2 })
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(16)
                .fontColor([this.cSub()])
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
          }
          .alignItems(HorizontalAlign.Start)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          .onClick(() => {
            router.pushUrl({ url: 'pages/AboutPage' });
          })
          .padding(16)
          .borderRadius(18)
          .backgroundColor(this.cCard())
          .border({ width: 1, color: this.cBorder() })
          .width('100%')
          .margin({ bottom: 16 })
        }
        .padding({ left: 12, right: 12, top: 12, bottom: 86 + this.sysBottom() })
        .width('100%')
        .constraintSize({ maxWidth: 640 })
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .layoutWeight(1)
      .align(Alignment.Top)
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.dark ? '#0B0C0F' : '#F1F3F5')

    // M35：底部悬浮三键（覆盖在内容之上）
    Column() {
      BottomTabs({ active: 'settings', dark: this.dark })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.End)
    .alignItems(HorizontalAlign.Center)
    .hitTestBehavior(HitTestMode.Transparent)


    }
    .width('100%')
    .height('100%')
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }

  /** 全屏沉浸：状态栏避让（vp） */
  private sysTop(): number {
    const h = AppStorage.get<number>('statusBarHeight');
    return h !== undefined ? h : 0;
  }

  /** 全屏沉浸：手势条避让（vp） */
  private sysBottom(): number {
    const h = AppStorage.get<number>('navBarHeight');
    return h !== undefined ? h : 0;
  }


}