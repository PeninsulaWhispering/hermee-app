import common from '@ohos.app.ability.common';
import router from '@ohos.router';
import { navEnterPushX, navExitPushX, navEnterPopX, navExitPopX, screenWidthVp, replaceWithFade, PageNavParams } from '../common/PageNav';
import promptAction from '@ohos.promptAction';
import { VisualFx } from '../common/VisualFx';
import { getServer, getUsername, clearSession, getCookie } from '../common/Prefs';
import { resetGateway, clearCachedSessions } from '../store/AppSession';
import { AuthManager } from '../net/AuthManager';
import { setBgTurnActive } from '../common/BgTask';
import { AppTheme } from '../common/AppTheme';
import { ApiClient } from '../net/HttpClient';
import { curves } from '@kit.ArkUI';

/**
 * M194：连接二级页（设置 → 连接 进入）。
 * 原来「连接」卡直接摊在设置一级页里，退出登录按钮一眼就在拇指下面，容易误触；
 * 现在拆成和「外观 / 通知 / 关于」一样的二级入口，退出登录还要再过一道二次确认。
 */
@Entry
@Component
struct ConnectionPage {
  @State dark: boolean = AppTheme.isDark();
  @State fontScale: number = 1.0;
  @State acc: string = AppTheme.accent();
  @State loggedOut: boolean = false;
  @State serverLabel: string = '';
  @State account: string = '';
  @State confirmLogout: boolean = false;
  // M199：真实在线状态（断网时不能拿旧 cookie 当「已登录」展示；定时探测恢复后自动回到已登录）
  // M217：状态缓存到 AppStorage——进页面先用上次结果，不再每次进来都重新探测/闪「检测中…」；只有从未探测过才探一次
  // M217b：缓存可能是断网时写下的 false → 先用会话页实时 WS 的 hermes.linkState 校正首帧（'ok' 算在线）
  @State probing: boolean = AppStorage.Get<boolean>('hermes.connProbed') !== true;
  @State online: boolean = AppStorage.Get<boolean>('hermes.connOnline') === true
    || (AppStorage.Get<string>('hermes.linkState') ?? '') === 'ok';
  private probeTimer: number = -1;
  private ctx: common.Context | null = null;
  @StorageProp('themeTick') @Watch('onThemeTick') themeTick: number = 0;
  // M224：网关版本（原「关于-服务器信息」搬到这里，与连接状态/服务器/账号放一起）
  @StorageProp('hermes.connVersion') gwVersion: string = '';

  async onThemeTick(): Promise<void> {
    if (this.ctx === null) {
      return;
    }
    await AppTheme.load(this.ctx);
    this.dark = AppTheme.isDark();
    this.fontScale = AppTheme.fontScale();
    this.acc = AppTheme.accent();
  }

  async aboutToAppear(): Promise<void> {
    this.ctx = getContext(this) as common.Context;
    await AppTheme.load(this.ctx);
    this.dark = AppTheme.isDark();
    this.fontScale = AppTheme.fontScale();
    this.acc = AppTheme.accent();
    await this.loadLocalState();
    if (this.probing) {
      await this.probeOnline();
    } else {
      // M217：进页不闪「检测中…」，但 0.8s 后静默校准一次（有缓存值时不改文案，只在真变时切换）
      setTimeout(() => {
        this.probeOnline();
      }, 800);
    }
    this.startProbeLoop();
  }

  async onPageShow(): Promise<void> {
    // M217：切回本页只刷新本地字段（账号/服务器），不重新探测，状态沿用缓存
    await this.loadLocalState();
    this.startProbeLoop();
  }

  onPageHide(): void {
    this.stopProbeLoop();
  }

  aboutToDisappear(): void {
    this.stopProbeLoop();
  }

  /** M199：页面可见时每 5s 探一次服务器可达性——断网显示离线，恢复后自动回到已登录 */
  private startProbeLoop(): void {
    if (this.probeTimer >= 0) {
      return;
    }
    this.probeTimer = setInterval(() => {
      this.probeOnline();
    }, 5000);
  }

  private stopProbeLoop(): void {
    if (this.probeTimer >= 0) {
      clearInterval(this.probeTimer);
      this.probeTimer = -1;
    }
  }

  private async probeOnline(): Promise<void> {
    if (this.ctx === null || this.loggedOut) {
      this.online = false;
      this.probing = false;
      AppStorage.SetOrCreate('hermes.connOnline', false);
      AppStorage.SetOrCreate('hermes.connProbed', true);
      return;
    }
    const server = await getServer(this.ctx);
    if (server.length === 0) {
      this.online = false;
      this.probing = false;
      AppStorage.SetOrCreate('hermes.connOnline', false);
      AppStorage.SetOrCreate('hermes.connProbed', true);
      return;
    }
    try {
      const c = new ApiClient(server, '');
      const st = await c.status(4000);
      this.online = st.ok;
    } catch (e) {
      this.online = false;
    }
    this.probing = false;
    AppStorage.SetOrCreate('hermes.connOnline', this.online);
    AppStorage.SetOrCreate('hermes.connProbed', true);
  }

  private statusLabel(): string {
    if (this.loggedOut) {
      return '已断开连接，请登录';
    }
    if (this.probing && !this.online) {
      return '检测中…';
    }
    return this.online ? '已登录' : '未连接（网络不可用）';
  }

  private statusColor(): string {
    if (this.loggedOut) {
      return this.dark ? '#FF9F0A' : '#B45309';
    }
    if (this.online) {
      return this.dark ? '#22C55E' : '#15803D';
    }
    return this.probing ? this.cSub() : (this.dark ? '#FF9F0A' : '#B45309');
  }

  /** M217：只刷新本地字段（登录态 / 服务器 / 账号），不发起网络探测 */
  private async loadLocalState(): Promise<void> {
    if (this.ctx === null) {
      return;
    }
    const ck = await getCookie(this.ctx);
    this.loggedOut = ck.length === 0;
    this.serverLabel = (await getServer(this.ctx)).replace('http://', '').replace('https://', '');
    this.account = await getUsername(this.ctx);
    if (this.loggedOut) {
      this.online = false;
      this.probing = false;
    }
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

  /** 退出登录：清本地会话 → 回登录页（沿用 M160 的登出顺序，语义不变） */
  private async logout(): Promise<void> {
    AuthManager.logout();
    resetGateway();
    if (this.ctx !== null) {
      await clearSession(this.ctx);
    }
    clearCachedSessions();
    try {
      setBgTurnActive(false);
    } catch (e) {
      // 长时任务释放失败不阻塞
    }
    AppStorage.SetOrCreate('hermes.linkState', 'off');
    AppStorage.SetOrCreate('hermes.connOnline', false);
    AppStorage.SetOrCreate('hermes.connProbed', false);
    await replaceWithFade('pages/ConnectPage');
  }

  private sysTop(): number {
    const h = AppStorage.get<number>('statusBarHeight');
    return h !== undefined ? h : 0;
  }

  private sysBottom(): number {
    const h = AppStorage.get<number>('navBarHeight');
    return h !== undefined ? h : 0;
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
        Row() {
          Row() {
            SymbolGlyph($r('sys.symbol.chevron_left'))
              .fontSize(22)
              .fontColor([this.cMain()])
              .fontWeight(FontWeight.Medium)
          }
          .width(44)
          .height(44)
          .justifyContent(FlexAlign.Center)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          .accessibilityText('返回')
          .accessibilityGroup(true)
          .onClick(() => {
            router.back();
          })
          Text('连接')
            .fontSize(24 * this.fontScale)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.cMain())
            .layoutWeight(1)
        }
        .width('100%')
        .padding({ left: 10, right: 14, top: this.sysTop() + 8, bottom: 8 })
        .backgroundColor(VisualFx.barBg(this.cCard()))
        .systemMaterial(VisualFx.barMaterial())
        .backgroundBlurStyle(VisualFx.barBlur())

        Scroll() {
          Column() {
            // 连接信息卡
            Column({ space: 12 }) {
              Row() {
                Text('状态').fontSize(14 * this.fontScale).fontColor(this.cLabel()).layoutWeight(1)
                Text(this.statusLabel())
                  .fontSize(14 * this.fontScale)
                  .fontColor(this.statusColor())
              }
              .width('100%')

              Row() {
                Text('服务器').fontSize(14 * this.fontScale).fontColor(this.cLabel()).layoutWeight(1)
                Text(this.serverLabel.length > 0 ? this.serverLabel : '未设置')
                  .fontSize(14 * this.fontScale).fontColor(this.cSub())
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .width('100%')

              Row() {
                Text('服务器版本').fontSize(14 * this.fontScale).fontColor(this.cLabel()).layoutWeight(1)
                Text(this.gwVersion.length > 0 ? 'v' + this.gwVersion : '—')
                  .fontSize(14 * this.fontScale).fontColor(this.cSub())
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .width('100%')

              Row() {
                Text('账号').fontSize(14 * this.fontScale).fontColor(this.cLabel()).layoutWeight(1)
                Text(this.account.length > 0 ? this.account : '—')
                  .fontSize(14 * this.fontScale).fontColor(this.cSub())
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .width('100%')
            }
            .alignItems(HorizontalAlign.Start)
            .padding(16)
            .borderRadius(18)
            .backgroundColor(this.cCard())
            .border({ width: 1, color: this.cBorder() })
            .width('100%')
            .margin({ bottom: 16 })

            // 操作卡：去登录 / 退出登录
            Column() {
              if (this.loggedOut) {
                Button('去登录')
                  .width('100%')
                  .height(44)
                  .fontSize(15 * this.fontScale)
                  .fontColor(AppTheme.onAccent())
                  .backgroundColor(this.cAccent())
                  .borderRadius(22)
                  .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
                  .onClick(() => {
                    replaceWithFade('pages/ConnectPage', { manual: true } as PageNavParams);
                  })
              } else {
                Button('退出登录')
                  .width('100%')
                  .height(44)
                  .fontSize(15 * this.fontScale)
                  .fontColor(this.dark ? '#F87171' : '#B42318')
                  .backgroundColor(this.dark ? '#2A1F24' : '#FDECEC')
                  .borderRadius(22)
                  .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
                  .onClick(() => {
                    this.confirmLogout = true;
                  })
                Text('退出后需要重新输入账号登录；收藏的地址与别名不会丢。')
                  .fontSize(11.5 * this.fontScale)
                  .fontColor(this.cSub())
                  .margin({ top: 10 })
                  .width('100%')
                  .textAlign(TextAlign.Center)
              }
            }
            .alignItems(HorizontalAlign.Center)
            .padding(16)
            .borderRadius(18)
            .backgroundColor(this.cCard())
            .border({ width: 1, color: this.cBorder() })
            .width('100%')
          }
          .padding({ left: 12, right: 12, top: 12, bottom: 24 + this.sysBottom() })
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

      if (this.confirmLogout) {
        Column() {
          Column({ space: 8 }) {
            Text('退出登录')
              .fontSize(17)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.cMain())
            Text('退出后需要重新输入账号登录，确定退出吗？')
              .fontSize(14 * this.fontScale)
              .fontColor(this.cSub())
              .lineHeight(20)
            Row({ space: 10 }) {
              Button('取消')
                .fontSize(15)
                .fontColor(this.dark ? '#D1D5DB' : '#374151')
                .backgroundColor(this.dark ? '#2A3142' : '#EEF0F3')
                .layoutWeight(1)
                .height(42)
                .borderRadius(21)
                .onClick(() => {
                  this.confirmLogout = false;
                })
              Button('退出登录')
                .fontSize(15)
                .fontColor('#FFFFFF')
                .backgroundColor('#DC2626')
                .layoutWeight(1)
                .height(42)
                .borderRadius(21)
                .onClick(() => {
                  this.confirmLogout = false;
                  this.logout();
                })
            }
            .width('100%')
            .margin({ top: 8 })
          }
          .padding(20)
          .width('84%')
          .constraintSize({ maxWidth: 420 })
          .borderRadius(18)
          .backgroundColor(this.cCard())
          .border({ width: 1, color: this.cBorder() })
          .shadow({ radius: 16, color: this.dark ? '#00000066' : '#00000026', offsetY: 4 })
          .onClick(() => {
          })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor(this.dark ? '#88000000' : '#66000000')
        .onClick(() => {
          this.confirmLogout = false;
        })
        .transition(TransitionEffect.OPACITY.animation({ duration: 320, curve: curves.springMotion(0.32, 0.85) }))
      }
    }
    .width('100%')
    .height('100%')
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}