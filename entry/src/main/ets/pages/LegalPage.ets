import common from '@ohos.app.ability.common';
import router from '@ohos.router';
import { curves } from '@kit.ArkUI';
import { AppTheme } from '../common/AppTheme';
import { navEnterPushX, navExitPushX, navEnterPopX, navExitPopX, screenWidthVp } from '../common/PageNav';

/**
 * 上架合规：用户协议 / 隐私政策正文页。
 * 路由参数 doc = 'privacy' | 'agreement' | 'license'。仅作只读展示入口（关于页进入）；M202 起不再承担首次启动同意门。
 * 文案中的主体名称、联系邮箱、备案号在提交应用市场前替换为真实信息（见 LEGAL_* 常量）。
 */
const LEGAL_ENTITY: string = '半岛呓语';
const LEGAL_EMAIL: string = '358491654@qq.com';
const LEGAL_ICP: string = '待填写 APP 备案号';
const LEGAL_UPDATE: string = '2026-12-29';

interface Section {
  h: string;
  body: string;
}

const PRIVACY: Array<Section> = [
  {
    h: '一、适用范围与基本说明',
    body: '本政策适用于鹤觅（以下称「本应用」）。本应用是 Hermes 网关的第三方鸿蒙客户端，由' + LEGAL_ENTITY + '开发并提供。本应用不是模型服务提供者，不运营任何中转服务器：你需要在首次使用时填写你自己（或你所在组织）部署的 Hermes 网关地址，并用自己的账号登录。本应用没有自有服务器，本政策中的「我们」仅指本应用的开发者；你的信息在设备本地或你配置的网关之间处理，不会向我们汇总。'
  },
  {
    h: '二、信息的处理方式与使用目的',
    body: '1. 连接配置（服务器地址、端口、用户名）：仅保存在你的设备本地（应用私有首选项存储），用于连接你填写的网关并自动续登，不会上传给我们或任何第三方。\n2. 登录凭据（登录密码与会话 Cookie）：保存在系统安全存储（HarmonyOS Asset Store）中并加密保护，用于保持登录与断线后自动重新登录；不上传、不同步，也不做云备份导出。\n3. 对话内容与附件：由你输入或选择，经你填写的服务器地址直接发送到该网关；本应用不设服务器，不中转、不收集、不备份你的对话内容。\n4. 麦克风语音：仅在你按住说话时采集，交由系统语音识别能力转为文字后填入输入框；不保存录音，不将音频上传给我们。\n5. 外观与偏好设置（主题、字号、气泡颜色等）：仅保存在设备本地。\n6. 通知与后台运行：回复完成、待审批、待回答的提醒为本机本地通知；仅在「有回复正在生成且应用处于后台」时启用后台长时任务以维持连接，回合结束即停止。'
  },
  {
    h: '三、我们不收集的信息',
    body: '本应用不收集设备标识符、位置、通讯录、短信、剪贴板、相册等信息；不接入任何第三方统计、广告或推送 SDK；不追踪你在其他应用中的行为。'
  },
  {
    h: '四、权限说明',
    body: '1. 麦克风（ohos.permission.MICROPHONE）：用于按住说话的语音输入。仅在你主动按住说话时申请和使用；拒绝授权不影响文字输入，语音按钮会置灰。\n2. 网络（ohos.permission.INTERNET）：用于连接你填写的 Hermes 网关。\n3. 后台长时任务（ohos.permission.KEEP_BACKGROUND_RUNNING）：仅在有回复正在生成且应用切到后台时启用，保证回复不中断；回复结束、回到前台或退出登录后立即停止。\n4. 通知（系统通知权限）：用于在应用处于后台时提醒回复完成、待审批、待回答；你可以在系统设置或本应用「设置 → 通知」中随时关闭。'
  },
  {
    h: '五、信息的共享、转让与公开披露',
    body: '我们不会向任何第三方共享、转让或公开披露你的个人信息。你的对话内容只在你与你在本应用中填写的服务器之间传输；该服务器的数据处理规则由其部署者（你本人或你所在组织）负责。'
  },
  {
    h: '六、传输与存储安全',
    body: '登录密码、会话凭据等敏感信息保存在系统安全存储中加密保护，不以明文形式写入普通配置文件。与服务器通信时，服务器地址为 https:// 时全程使用 TLS 加密并按系统标准校验服务器证书；公网地址强制使用 HTTPS（禁止明文连接）；局域网等私网地址若使用 http:// 明文连接，应用会在连接前明确提示风险并由你确认。'
  },
  {
    h: '七、存储期限与删除方式',
    body: '本地数据保存在你的设备中，直至你在应用内退出登录、清除数据或卸载本应用；卸载即删除本机全部本地数据。服务器侧的对话记录、账号信息由该网关的管理员管理，本应用无法访问；如需删除服务器侧数据，请通过网关管理员或网关提供的功能处理。'
  },
  {
    h: '八、未成年人保护',
    body: '本应用面向具备完全民事行为能力的用户。若你是未成年人，请在监护人指导下阅读本政策并使用本应用。'
  },
  {
    h: '九、本政策的更新与联系',
    body: '本政策更新时我们会在应用内提示。更新日期：' + LEGAL_UPDATE + '。\n如对本政策有疑问或需行使个人信息相关权利，请联系：' + LEGAL_EMAIL + '。\nAPP 备案号：' + LEGAL_ICP + '。'
  }
];

const AGREEMENT: Array<Section> = [
  {
    h: '一、服务说明',
    body: '本应用是 Hermes 网关的第三方鸿蒙客户端，提供你与自建 Hermes 网关之间的对话界面。本应用不提供大模型服务、不提供模型推理算力，对话内容由你连接的网关及其上游模型生成。'
  },
  {
    h: '二、账号与使用',
    body: '你使用自己在所连接网关上的账号登录，账号的注册、权限与注销由该网关管理员管理。你应妥善保管账号与密码，并对通过你的账号进行的操作负责。'
  },
  {
    h: '三、使用规范',
    body: '你不得利用本应用制作、上传、传播违反法律法规的内容，不得侵害他人合法权益，不得干扰或破坏本应用及所连接网关的正常运行。'
  },
  {
    h: '四、人工智能生成内容说明',
    body: '1. 对话回复由人工智能模型生成，可能在界面中以「HERMES」气泡标识其来源，并在内容区域提示「内容由 AI 生成」。\n2. 当你复制、分享或导出 AI 生成内容时，请保留来源说明；不得删除、篡改或伪造生成合成内容的标识。\n3. AI 生成内容可能存在错误或不准确之处，仅供参考，不构成专业意见；请自行核实后使用。\n4. 本应用向你展示的显式标识方式为：助手消息气泡上的「HERMES」徽标，以及对话页底部的「内容由 AI 生成」提示。'
  },
  {
    h: '五、知识产权',
    body: '本应用的软件、界面与图标等知识产权归开发者所有；Hermes 网关 及相关名称归其权利人所有。你在本应用中输入的内容归你所有。'
  },
  {
    h: '六、免责声明与责任限制',
    body: '1. 本应用按「现状」与「现有」基础提供，不对其可用性、连续性、无错误或满足特定用途作出明示或默示保证。因你的设备、操作系统、网络环境、所连接的网关或上游模型服务的故障、中断、配置变更、费用或数据损失，以及不可抗力造成的损失，我们不承担责任；法律法规另有规定的除外。\n2. 对话、子智能体与定时任务的输出均由人工智能模型生成，可能存在错误、过时、遗漏或不准确，仅供参考，不构成医疗、法律、金融、投资等专业意见；请在依赖该内容前自行核实，因使用或依赖生成内容而产生的损失由你自行承担。\n3. 本应用可按你的指令执行操作（包括调用工具、修改文件、运行定时任务等），可能产生真实影响或第三方费用；是否执行、执行何种范围由你自行判断并承担相应后果。\n4. 会话记录、配置与凭据保存在你的设备本地或你连接的网关侧；卸载应用、清除数据、设备损坏或更换设备可能导致数据丢失，请自行做好备份。\n5. 本应用可能展示第三方服务、链接或开源组件；其内容、可用性与条款由相应第三方负责，我们不对其作任何保证。\n6. 你应依法使用本应用，不得利用其生成、存储、传播违反法律法规或侵害他人合法权益的内容；因你违反法律法规、监管要求或第三方平台规则而产生的责任由你自行承担。\n7. 在法律允许的范围内，我们对因使用或无法使用本应用而产生的间接损失、附带损失及利润损失不承担责任。'
  },
  {
    h: '七、协议变更与联系',
    body: '本协议更新时我们会在应用内提示。更新日期：' + LEGAL_UPDATE + '。\n联系邮箱：' + LEGAL_EMAIL + '。'
  }
];

const LICENSE_DOC: Array<Section> = [
  {
    h: '开源许可证',
    body: '鹤觅 以 Apache License 2.0 开源发布。你可以免费使用、复制、修改、分发本软件（包括商业用途），但须遵守许可证条款：保留版权与许可证声明；在修改过的文件中注明改动；如原项目附带 NOTICE 文件，需保留其中的声明；不得使用项目名称或商标暗示背书。\n\n许可证全文：https://www.apache.org/licenses/LICENSE-2.0\n\nCopyright (c) 2026 PeninsulaWhispering'
  },
  {
    h: '第三方组件与商标',
    body: '本应用使用 HarmonyOS SDK 提供的系统能力；内置字体 Mona Sans、JetBrains Mono 以 SIL Open Font License 1.1 授权。Hermes 网关 及相关名称归其权利人所有，本应用为其第三方客户端，与 Hermes 网关 项目无隶属关系，也未获其背书。'
  }
];

@Entry
@Component
struct LegalPage {
  @State doc: string = 'privacy';
  @State dark: boolean = AppTheme.isDark();
  @State fontScale: number = 1.0;
  private ctx: common.Context | null = null;
  @StorageProp('themeTick') @Watch('onThemeTick') themeTick: number = 0;

  async onThemeTick(): Promise<void> {
    if (this.ctx === null) {
      return;
    }
    await AppTheme.load(this.ctx);
    this.dark = AppTheme.isDark();
    this.fontScale = AppTheme.fontScale();
  }

  async aboutToAppear(): Promise<void> {
    this.ctx = getContext(this) as common.Context;
    await AppTheme.load(this.ctx);
    this.dark = AppTheme.isDark();
    this.fontScale = AppTheme.fontScale();
    try {
      const p = router.getParams() as Record<string, Object>;
      if (p !== undefined && p !== null) {
        const d = p['doc'] as string;
        if (d === 'agreement' || d === 'privacy' || d === 'license') {
          this.doc = d;
        }
      }
    } catch (e) {
      // 无参数默认隐私政策
    }
  }

  private title(): string {
    if (this.doc === 'agreement') {
      return '用户协议';
    }
    return this.doc === 'license' ? '开源许可' : '隐私政策';
  }

  private sections(): Array<Section> {
    if (this.doc === 'agreement') {
      return AGREEMENT;
    }
    return this.doc === 'license' ? LICENSE_DOC : PRIVACY;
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
    Column() {
      Row() {
        Row() {
          SymbolGlyph($r('sys.symbol.chevron_left'))
            .fontSize(22)
            .fontColor([AppTheme.textMain()])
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
        Text(this.title())
          .fontSize(22 * this.fontScale)
          .fontWeight(FontWeight.Bold)
          .fontColor(AppTheme.textMain())
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 10, right: 14, top: this.sysTop() + 6, bottom: 6 })
      .alignItems(VerticalAlign.Center)

      Scroll() {
        Column() {
          ForEach(this.sections(), (s: Section, idx: number) => {
            Column() {
              Text(s.h)
                .fontSize(15 * this.fontScale)
                .fontWeight(FontWeight.Bold)
                .fontColor(AppTheme.textMain())
                .width('100%')
              Text(s.body)
                .fontSize(13 * this.fontScale)
                .fontColor(AppTheme.textSub())
                .lineHeight(21)
                .margin({ top: 8 })
                .width('100%')
            }
            .alignItems(HorizontalAlign.Start)
            .padding(16)
            .borderRadius(18)
            .backgroundColor(AppTheme.cardBg())
            .border({ width: 1, color: AppTheme.cardBorder() })
            .width('100%')
            .margin({ bottom: 12 })
          }, (s: Section) => s.h)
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
    .backgroundColor(AppTheme.pageBg())
  }
}
