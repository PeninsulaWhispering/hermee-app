import common from '@ohos.app.ability.common';
import router from '@ohos.router';
import { bundleManager } from '@kit.AbilityKit';
import { AppTheme } from '../common/AppTheme';
import { VisualFx } from '../common/VisualFx';
import { getServer } from '../common/Prefs';
import { curves } from '@kit.ArkUI';
import { navEnterPushX, navExitPushX, navEnterPopX, navExitPopX, screenWidthVp } from '../common/PageNav';

const FEATURES: Array<string> = [
  '实时流式对话，断线自动重连',
  '会话管理：搜索、置顶、归档、多选删除',
  '按会话切换模型与思考深度',
  '会话内搜索高亮、右侧时间线快速定位',
  '按住说话语音输入，图片与文件随消息发送',
  '后台回复完成、待审批、待回答通知提醒',
  '外观：浅色 / 深色 / 跟随系统，强调色与字号',
  '多服务器收藏，点一下直接连接'
];

/**
 * M156：关于二级页（设置 → 关于 进入）。
 * 版本与简介 / 服务器信息（/api/status 版本、网关在线）/ 协议文档与检查更新 / 主要特性。
 */
@Entry
@Component
struct AboutPage {
  @State srvAddr: string = '';
  @State srvVersion: string = '';
  @State srvRunning: boolean = false;
  @State srvProbed: boolean = false;
  /** M205：直接复用全局连接状态（对话页/M201 写入），进页面不再发探测请求 */
  @StorageProp('hermes.linkState') linkState: string = 'connecting';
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
    await AppTheme.load(this.ctx);
    this.dark = AppTheme.isDark();
    this.fontScale = AppTheme.fontScale();
    this.acc = AppTheme.accent();
    await this.loadServerInfo();
  }

  /** M205：服务器信息只读共享状态（Prefs 服务器地址 + AppStorage connVersion/linkState），不发网络请求 */
  private async loadServerInfo(): Promise<void> {
    if (this.ctx === null) {
      return;
    }
    try {
      const server = await getServer(this.ctx!);
      this.srvAddr = server.replace('http://', '').replace('https://', '');
    } catch (e) {
      this.srvAddr = '';
    }
    const ver = AppStorage.Get<string>('hermes.connVersion');
    this.srvVersion = ver !== undefined && ver !== null ? ver : '';
    this.srvProbed = true;
  }

  /** 网关状态文案/颜色：复用 hermes.linkState（M201：ok/warn/connecting/off） */
  private linkLabel(): string {
    if (this.srvAddr.length === 0) {
      return '未设置';
    }
    if (this.linkState === 'ok') {
      return '已连接';
    }
    if (this.linkState === 'off') {
      return '已断开';
    }
    return '连接中…';
  }

  private linkLabelColor(): string {
    if (this.srvAddr.length === 0) {
      return this.cSub();
    }
    if (this.linkState === 'ok') {
      return '#22C55E';
    }
    if (this.linkState === 'off') {
      return '#E06040';
    }
    return this.cSub();
  }

  /** 打开协议/隐私正文页 */
  private openDoc(doc: string): void {
    router.pushUrl({ url: 'pages/LegalPage', params: { doc: doc } });
  }

  /** 应用版本号（取自安装包，不再硬编码） */
  private appVersion(): string {
    try {
      const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      return 'v' + info.versionName;
    } catch (e) {
      return '';
    }
  }

  private cMain(): string {
    return this.dark ? '#F3F4F6' : '#182431';
  }

  private cSub(): string {
    return this.dark ? '#99EBEEF5' : '#99182431';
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
          .onClick(() => {
            router.back();
          })
          Text('关于')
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
            // 版本与简介
            Column() {
              Row({ space: 8 }) {
                Text('鹤觅 Hermee')
                  .fontSize(17 * this.fontScale)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.cMain())
                Text(this.appVersion())
                  .fontSize(11 * this.fontScale)
                  .fontColor(this.cSub())
                  .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                  .borderRadius(8)
                  .backgroundColor(this.dark ? '#232936' : '#ECEFF3')
              }
              .alignItems(VerticalAlign.Center)
              .width('100%')

              Text('鹤觅 Hermee 是 Hermes Agent 的第三方鸿蒙客户端：在手机上连接你自己的 Hermes 网关，随时随地继续与 AI 助手对话。')
                .fontSize(12.5 * this.fontScale)
                .fontColor(this.cSub())
                .lineHeight(19)
                .margin({ top: 8 })
                .width('100%')
            }
            .alignItems(HorizontalAlign.Start)
            .padding(16)
            .borderRadius(18)
            .backgroundColor(this.cCard())
            .border({ width: 1, color: this.cBorder() })
            .width('100%')
            .margin({ bottom: 16 })

            // 服务器信息
            Column() {
              Text('服务器信息').fontSize(15 * this.fontScale).fontWeight(FontWeight.Bold)
                .fontColor(this.cMain()).width('100%')
              Row() {
                Text('服务器').fontSize(13.5 * this.fontScale).fontColor(this.cSub())
                Text(this.srvAddr.length > 0 ? this.srvAddr : '未设置')
                  .fontSize(13.5 * this.fontScale).fontColor(this.cMain())
                  .margin({ left: 8 }).layoutWeight(1).textAlign(TextAlign.End)
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .width('100%').alignItems(VerticalAlign.Center).padding({ top: 8, bottom: 8 })

              Row() {
                Text('服务器版本').fontSize(13.5 * this.fontScale).fontColor(this.cSub())
                Text(this.srvVersion.length > 0 ? 'v' + this.srvVersion : '—')
                  .fontSize(13.5 * this.fontScale).fontColor(this.cMain())
                  .margin({ left: 8 }).layoutWeight(1).textAlign(TextAlign.End)
              }
              .width('100%').alignItems(VerticalAlign.Center).padding({ top: 8, bottom: 8 })

              Row() {
                Text('连接状态').fontSize(13.5 * this.fontScale).fontColor(this.cSub())
                Text(this.linkLabel())
                  .fontSize(13.5 * this.fontScale)
                  .fontColor(this.linkLabelColor())
                  .margin({ left: 8 }).layoutWeight(1).textAlign(TextAlign.End)
              }
              .width('100%').alignItems(VerticalAlign.Center).padding({ top: 8, bottom: 8 })
            }
            .alignItems(HorizontalAlign.Start)
            .padding(16)
            .borderRadius(18)
            .backgroundColor(this.cCard())
            .border({ width: 1, color: this.cBorder() })
            .width('100%')
            .margin({ bottom: 16 })

            // 协议与隐私（上架合规：关于页内可随时查看）
            Column() {
              Row() {
                Column() {
                  Text('隐私政策').fontSize(15 * this.fontScale).fontWeight(FontWeight.Bold)
                    .fontColor(this.cMain())
                  Text('我们收集哪些信息、如何使用与删除')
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
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
              .onClick(() => {
                this.openDoc('privacy');
              })

              Divider()
                .color(this.cBorder())
                .margin({ top: 12, bottom: 12 })

              Row() {
                Column() {
                  Text('用户协议').fontSize(15 * this.fontScale).fontWeight(FontWeight.Bold)
                    .fontColor(this.cMain())
                  Text('服务说明、使用规范与 AI 生成内容标识')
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
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
              .onClick(() => {
                this.openDoc('agreement');
              })

              Divider()
                .color(this.cBorder())
                .margin({ top: 12, bottom: 12 })

              Row() {
                Column() {
                  Text('开源许可').fontSize(15 * this.fontScale).fontWeight(FontWeight.Bold)
                    .fontColor(this.cMain())
                  Text('Apache License 2.0')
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
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
              .onClick(() => {
                this.openDoc('license');
              })
            }
            .alignItems(HorizontalAlign.Start)
            .padding(16)
            .borderRadius(18)
            .backgroundColor(this.cCard())
            .border({ width: 1, color: this.cBorder() })
            .width('100%')
            .margin({ bottom: 16 })

            // 主要特性
            Column() {
              Text('主要特性').fontSize(15 * this.fontScale).fontWeight(FontWeight.Bold)
                .fontColor(this.cMain()).width('100%').margin({ bottom: 4 })
              ForEach(FEATURES, (line: string) => {
                Row({ space: 6 }) {
                  Text('·')
                    .fontSize(13 * this.fontScale)
                    .fontColor(this.cAccent())
                  Text(line)
                    .fontSize(12.5 * this.fontScale)
                    .fontColor(this.cSub())
                    .layoutWeight(1)
                }
                .width('100%')
                .margin({ top: 5 })
              }, (line: string) => line)
            }
            .alignItems(HorizontalAlign.Start)
            .padding(16)
            .borderRadius(18)
            .backgroundColor(this.cCard())
            .border({ width: 1, color: this.cBorder() })
            .width('100%')
            .margin({ bottom: 16 })

            // 关注公众号（M199：引流模块；M200：换成真实公众号二维码；M217：文案「关注我」，去「与自建 AI / NAS 折腾记录」）
            Column() {
              Text('关注我').fontSize(15 * this.fontScale).fontWeight(FontWeight.Bold)
                .fontColor(this.cMain()).width('100%').margin({ bottom: 10 })
              Row({ space: 14 }) {
                Column() {
                  Text('微信公众号').fontSize(12 * this.fontScale).fontColor(this.cSub())
                  Text('半岛呓语').fontSize(17 * this.fontScale).fontWeight(FontWeight.Bold)
                    .fontColor(this.cMain()).margin({ top: 4 })
                  Text('扫码关注，获取应用更新').fontSize(11.5 * this.fontScale)
                    .fontColor(this.cSub()).margin({ top: 6 })
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                // M200：微信公众号「半岛呓语」二维码（微信识别：不加圆角/遮罩，保留白底留白）
                Image($r('app.media.wechat_qr'))
                  .width(96)
                  .height(96)
                  .objectFit(ImageFit.Contain)
                  .interpolation(ImageInterpolation.High)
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