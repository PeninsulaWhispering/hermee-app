import common from '@ohos.app.ability.common';
import router from '@ohos.router';
import promptAction from '@ohos.promptAction';
import { VisualFx } from '../common/VisualFx';
import { getServer, getUsername, clearSession, getCookie } from '../common/Prefs';
import { resetGateway, clearCachedSessions } from '../store/AppSession';
import { AuthManager } from '../net/AuthManager';
import { setBgTurnActive } from '../common/BgTask';
import { AppTheme } from '../common/AppTheme';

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
  private ctx: common.Context | null = null;
  @StorageProp('themeTick') @Watch('onThemeTick') themeTick: number = 0;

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
    await this.refreshState();
  }

  async onPageShow(): Promise<void> {
    await this.refreshState();
  }

  private async refreshState(): Promise<void> {
    if (this.ctx === null) {
      return;
    }
    const ck = await getCookie(this.ctx);
    this.loggedOut = ck.length === 0;
    this.serverLabel = (await getServer(this.ctx)).replace('http://', '').replace('https://', '');
    this.account = await getUsername(this.ctx);
  }

  private cMain(): string {
    return this.dark ? '#F3F4F6' : '#182431';
  }

  private cSub(): string {
    return this.dark ? '#99EBEEF5' : '#99182431';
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
    await router.replaceUrl({ url: 'pages/ConnectPage' });
  }

  private sysTop(): number {
    const h = AppStorage.get<number>('statusBarHeight');
    return h !== undefined ? h : 0;
  }

  private sysBottom(): number {
    const h = AppStorage.get<number>('navBarHeight');
    return h !== undefined ? h : 0;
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
                Text(this.loggedOut ? '已断开连接，请登录' : '已登录')
                  .fontSize(14 * this.fontScale)
                  .fontColor(this.loggedOut ? '#FF9F0A' : '#22C55E')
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
                  .fontColor('#FFFFFF')
                  .backgroundColor(this.cAccent())
                  .borderRadius(22)
                  .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
                  .onClick(() => {
                    router.replaceUrl({ url: 'pages/ConnectPage', params: { manual: true } });
                  })
              } else {
                Button('退出登录')
                  .width('100%')
                  .height(44)
                  .fontSize(15 * this.fontScale)
                  .fontColor('#DC2626')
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
      }
    }
    .width('100%')
    .height('100%')
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}