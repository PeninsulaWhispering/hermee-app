import common from '@ohos.app.ability.common';
import router from '@ohos.router';
import { replaceWithFade } from '../common/PageNav';
import { AppTheme } from '../common/AppTheme';
import { getPrivacyAgreed, setPrivacyAgreed } from '../common/Prefs';

/**
 * ⚠ M202 已停用（接入华为隐私托管）：隐私声明/首次授权弹窗由系统托管弹出，应用内不得再自建隐私同意门；
 * 本文件不再作为启动页，也已从 main_pages.json 移除路由，保留仅为历史记录，禁止重新启用。
 * （原逻辑：首次启动隐私同意门，同意前不联网/不申请权限，同意后进 ConnectPage。）
 */
@Entry
@Component
struct ConsentPage {
  @State checked: boolean = false;
  @State ready: boolean = false;
  @State dark: boolean = AppTheme.isDark();
  @State fontScale: number = 1.0;
  @State acc: string = AppTheme.accent();
  @StorageProp('themeTick') @Watch('onThemeTick') themeTick: number = 0;
  private ctx: common.Context | null = null;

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
    const agreed = await getPrivacyAgreed(this.ctx);
    if (agreed) {
      replaceWithFade('pages/ConnectPage');
      return;
    }
    this.ready = true;
  }

  private async agree(): Promise<void> {
    if (this.ctx === null) {
      return;
    }
    if (!this.checked) {
      return;
    }
    await setPrivacyAgreed(this.ctx, true);
    replaceWithFade('pages/ConnectPage');
  }

  private disagree(): void {
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      ctx.terminateSelf();
    } catch (e) {
      // 忽略
    }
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
    Column() {
      // 品牌区
      Column() {
        Image($r('app.media.hermeshi_fg'))
          .width(112)
          .height(112)
          .objectFit(ImageFit.Contain)
          .margin({ bottom: 6 })
        Text('鹤觅 Hermee')
          .fontSize(28 * this.fontScale)
          .fontWeight(FontWeight.Bold)
          .fontColor(AppTheme.textMain())
        Text('Hermes Agent 第三方鸿蒙客户端')
          .fontSize(13 * this.fontScale)
          .fontColor(AppTheme.textSub())
          .margin({ top: 6 })
      }
      .width('100%')
      .margin({ top: this.sysTop() + 72, bottom: 28 })
      .alignItems(HorizontalAlign.Center)

      Scroll() {
        Column() {
          Text('欢迎使用鹤觅 Hermee')
            .fontSize(17 * this.fontScale)
            .fontWeight(FontWeight.Bold)
            .fontColor(AppTheme.textMain())
            .width('100%')
          Text('在使用前，请阅读并同意以下条款：')
            .fontSize(13 * this.fontScale)
            .fontColor(AppTheme.textSub())
            .margin({ top: 10 })
            .width('100%')
          Row() {
            Text('《用户协议》')
              .fontSize(13 * this.fontScale)
              .fontColor(AppTheme.accent())
              .onClick(() => {
                router.pushUrl({ url: 'pages/LegalPage', params: { doc: 'agreement' } });
              })
            Text('和')
              .fontSize(13 * this.fontScale)
              .fontColor(AppTheme.textSub())
              .margin({ left: 2, right: 2 })
            Text('《隐私政策》')
              .fontSize(13 * this.fontScale)
              .fontColor(AppTheme.accent())
              .onClick(() => {
                router.pushUrl({ url: 'pages/LegalPage', params: { doc: 'privacy' } });
              })
          }
          .margin({ top: 6 })
          .width('100%')

          Column() {
            Text('· 本应用是连接你自己（或你所在组织）Hermes 网关的客户端，不提供模型服务，也不设中转服务器。')
              .fontSize(12.5 * this.fontScale)
              .fontColor(AppTheme.textSub())
              .lineHeight(19)
              .width('100%')
            Text('· 麦克风仅在你按住说话时用于语音转文字；拒绝授权不影响文字输入。')
              .fontSize(12.5 * this.fontScale)
              .fontColor(AppTheme.textSub())
              .lineHeight(19)
              .width('100%')
              .margin({ top: 6 })
            Text('· 对话内容仅在你填写的服务器之间传输，我们不收集、不存储、不共享。')
              .fontSize(12.5 * this.fontScale)
              .fontColor(AppTheme.textSub())
              .lineHeight(19)
              .width('100%')
              .margin({ top: 6 })
          }
          .width('100%')
          .padding(14)
          .borderRadius(14)
          .backgroundColor(AppTheme.cardBg())
          .border({ width: 1, color: AppTheme.cardBorder() })
          .margin({ top: 16 })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      .layoutWeight(1)
      .width('100%')
      .scrollBar(BarState.Off)
      .align(Alignment.Top)

      // 底部操作
      Column() {
        Row() {
          Checkbox()
            .select(this.checked)
            .selectedColor(AppTheme.accent())
            .onChange((v: boolean) => {
              this.checked = v;
            })
          Text('我已阅读并同意《用户协议》和《隐私政策》')
            .fontSize(12.5 * this.fontScale)
            .fontColor(AppTheme.textMain())
            .layoutWeight(1)
            .margin({ left: 6 })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Button('同意并继续')
          .fontSize(15 * this.fontScale)
          .fontColor(AppTheme.onAccent())
          .backgroundColor(AppTheme.accent())
          .enabled(this.checked)
          .opacity(this.checked ? 1 : 0.4)
          .width('100%')
          .height(46)
          .borderRadius(23)
          .margin({ top: 14 })
          .onClick(() => {
            this.agree();
          })

        Text('不同意并退出')
          .fontSize(13 * this.fontScale)
          .fontColor(AppTheme.textSub())
          .padding({ top: 14, bottom: 6 })
          .onClick(() => {
            this.disagree();
          })
      }
      .width('100%')
      .padding({ bottom: this.sysBottom() + 16 })
    }
    .width('100%')
    .height('100%')
    .padding({ left: 20, right: 20 })
    .backgroundColor(AppTheme.pageBg())
  }
}
