import common from '@ohos.app.ability.common';
import { window } from '@kit.ArkUI';
import {
  DARK_PAGE, DARK_CARD, DARK_CARD_BORDER, DARK_TEXT, DARK_TEXT_SUB, DARK_CHIP_BG, DARK_CHIP_TEXT,
  DARK_CODE_BG, DARK_CODE_TEXT, DARK_INPUT_BG, DARK_HL_BG,
  LIGHT_PAGE, LIGHT_CARD, LIGHT_CARD_BORDER, LIGHT_TEXT, LIGHT_TEXT_SUB, LIGHT_CHIP_BG,
  LIGHT_CHIP_TEXT, LIGHT_CODE_BG, LIGHT_CODE_TEXT, LIGHT_INPUT_BG, LIGHT_HL_BG,
  FONT_SCALE_SMALL, FONT_SCALE_STANDARD, FONT_SCALE_LARGE,
  DEFAULT_ACCENT, DerivedTokens, deriveTokens, hexOk, shade
} from './theme';
import {
  getAppearance, getFontScale, getAccent, getBubbleEnabled, getBubbleUserColor, getBubbleAssistantColor, getBubbleBadges
} from './Prefs';
import { Translucency } from './Translucency';

/**
 * 批D 运行态主题：外观三档（system/light/dark，深浅解析后全局复用）+ 字号因子。
 * 页面 aboutToAppear/onPageShow 调 load() 刷新；构建期静态取值（非响应式）。
 */
export class AppTheme {
  private static mode: string = 'system';
  private static dark: boolean = false;
  private static scale: number = FONT_SCALE_STANDARD;
  private static accentHex: string = DEFAULT_ACCENT;
  private static tokens: DerivedTokens = deriveTokens(DEFAULT_ACCENT, false);
  // M163：聊天气泡美化（移植桌面端 chat-bubbles 插件）：开关 + 我的/Hermes 气泡基色 + 徽标开关
  private static bubbleOn: boolean = true;
  private static bubbleUserHex: string = '#34C759';
  private static bubbleAssistantHex: string = '#8E8E93';
  private static bubbleBadgesOn: boolean = true;
  // M76：记住已同步过的窗口底色/系统栏色，避免每次切页重复设置窗口属性引发重绘闪烁
  private static lastBarColor: string = '';
  private static lastWinBg: string = '';

  /**
   * 同步应用外观档位（立即生效，不等异步读盘）：切深浅/跟随系统时先调用，再由调用方异步落盘。
   * 避免主题切换 + 底部悬浮玻璃等 @Prop 派生元素出现明显延迟。
   */
  static applyAppearanceSync(ctx: common.Context, appearance: string): void {
    AppTheme.mode = appearance;
    if (appearance === 'dark') {
      AppTheme.dark = true;
    } else if (appearance === 'light') {
      AppTheme.dark = false;
    } else {
      AppTheme.dark = AppTheme.readSystemDark(ctx);
    }
    AppTheme.tokens = deriveTokens(AppTheme.accentHex, AppTheme.dark);
    try {
      const c = AppTheme.dark ? '#FFFFFF' : '#000000';
      if (AppTheme.lastBarColor !== c) {
        AppTheme.lastBarColor = c;
        window.getLastWindow(ctx).then((win) => {
          win.setWindowSystemBarProperties({ statusBarContentColor: c, navigationBarContentColor: c });
          const bg = AppTheme.pageBg();
          if (AppTheme.lastWinBg !== bg) {
            AppTheme.lastWinBg = bg;
            win.setWindowBackgroundColor(bg);
          }
        }).catch(() => {});
      }
    } catch (e) {
      // 静默
    }
  }

  static async load(ctx: common.Context): Promise<void> {
    const appearance = await getAppearance(ctx);
    AppTheme.mode = appearance;
    if (appearance === 'dark') {
      AppTheme.dark = true;
    } else if (appearance === 'light') {
      AppTheme.dark = false;
    } else {
      // system：读系统深色设置（读取失败降级为浅色）
      AppTheme.dark = AppTheme.readSystemDark(ctx);
    }
    const fs = await getFontScale(ctx);
    AppTheme.scale = fs === 'small' ? FONT_SCALE_SMALL
      : (fs === 'large' ? FONT_SCALE_LARGE : FONT_SCALE_STANDARD);
    AppTheme.accentHex = await getAccent(ctx);
    AppTheme.tokens = deriveTokens(AppTheme.accentHex, AppTheme.dark);
    // M163：聊天气泡偏好随主题一起加载
    AppTheme.bubbleOn = await getBubbleEnabled(ctx);
    const bu = await getBubbleUserColor(ctx);
    AppTheme.bubbleUserHex = hexOk(bu) ? bu.toUpperCase() : '#34C759';
    const ba = await getBubbleAssistantColor(ctx);
    AppTheme.bubbleAssistantHex = hexOk(ba) ? ba.toUpperCase() : '#8E8E93';
    AppTheme.bubbleBadgesOn = await getBubbleBadges(ctx);
    // M148：窗口透明（栏材质/透明度）随主题一起加载
    await Translucency.load(ctx);
    // 全屏沉浸下同步状态栏/手势条图标明暗（浅底黑字/深底白字）；同时把窗口底色设为页面底色，
    // 避免 replaceUrl 切页的空白帧透出系统白底（深色下尤其明显，表现为闪烁）
    try {
      const win = await window.getLastWindow(ctx);
      const c = AppTheme.dark ? '#FFFFFF' : '#000000';
      if (AppTheme.lastBarColor !== c) {
        AppTheme.lastBarColor = c;
        await win.setWindowSystemBarProperties({ statusBarContentColor: c, navigationBarContentColor: c });
      }
      const bg = AppTheme.pageBg();
      if (AppTheme.lastWinBg !== bg) {
        AppTheme.lastWinBg = bg;
        await win.setWindowBackgroundColor(bg);
      }
    } catch (e) {
      // 忽略：非窗口上下文（如服务）时无窗口
    }
  }

  /** 当前外观档位（system/light/dark），EntryAbility 判断配置变更是否需重刷主题 */
  static modeOf(): string {
    return AppTheme.mode;
  }

  /**
   * 读系统深浅：ColorMode 枚举数值为 NOT_SET=-1 / DARK=0 / LIGHT=1
   * （resourceManager.ColorMode 与 ConfigurationConstant.ColorMode 数值一致）。
   * 优先取 UIAbilityContext.config（随系统配置刷新），取不到再回退 resourceManager 配置。
   */
  private static readSystemDark(ctx: common.Context): boolean {
    try {
      const cfg = (ctx as common.UIAbilityContext).config;
      if (cfg !== undefined && cfg !== null) {
        const cm = cfg.colorMode as number;
        if (cm === 0) {
          return true;
        }
        if (cm === 1) {
          return false;
        }
      }
    } catch (e) {
      // 非 UIAbilityContext（如服务上下文）无 config，走回退
    }
    try {
      const rcfg = ctx.getApplicationContext().resourceManager.getConfigurationSync();
      return (rcfg.colorMode as number) === 0;
    } catch (e) {
      return false;
    }
  }

  static isDark(): boolean {
    return AppTheme.dark;
  }

  static fontScale(): number {
    return AppTheme.scale;
  }

  /** 字号：基准 × 因子（保留 1 位小数） */
  static fs(base: number): number {
    return Math.round(base * AppTheme.scale * 10) / 10;
  }

  static pageBg(): string {
    return AppTheme.dark ? DARK_PAGE : LIGHT_PAGE;
  }

  static cardBg(): string {
    return AppTheme.dark ? DARK_CARD : LIGHT_CARD;
  }

  static cardBorder(): string {
    return AppTheme.dark ? DARK_CARD_BORDER : LIGHT_CARD_BORDER;
  }

  static textMain(): string {
    return AppTheme.dark ? DARK_TEXT : LIGHT_TEXT;
  }

  static textSub(): string {
    return AppTheme.dark ? DARK_TEXT_SUB : LIGHT_TEXT_SUB;
  }

  static chipBg(): string {
    return AppTheme.dark ? DARK_CHIP_BG : LIGHT_CHIP_BG;
  }

  static chipText(): string {
    return AppTheme.dark ? DARK_CHIP_TEXT : LIGHT_CHIP_TEXT;
  }

  static codeBg(): string {
    return AppTheme.dark ? DARK_CODE_BG : LIGHT_CODE_BG;
  }

  static codeText(): string {
    return AppTheme.dark ? DARK_CODE_TEXT : LIGHT_CODE_TEXT;
  }

  static inputBg(): string {
    return AppTheme.dark ? DARK_INPUT_BG : LIGHT_INPUT_BG;
  }

  /** 强调色（当前 accent 派生，深色下提亮） */
  static accent(): string {
    return AppTheme.tokens.accent;
  }

  /** 强调色上的文字/图标色（亮色 accent 用深墨字） */
  static onAccent(): string {
    return AppTheme.tokens.onAccent;
  }

  /** 原始 accent 预设值（色板选中态比对用） */
  static accentRaw(): string {
    return AppTheme.accentHex;
  }

  /** 派生 token 层（M15 §1.12：用户气泡底/选中弱底/粒子等） */
  static derived(): DerivedTokens {
    return AppTheme.tokens;
  }

  /** 用指定 accent 即时派生一组 token（设置页选色预览用） */
  static deriveFor(accent: string): DerivedTokens {
    return deriveTokens(hexOk(accent) ? accent : DEFAULT_ACCENT, AppTheme.dark);
  }

  /** M163：聊天气泡开关（true = iMessage 玻璃气泡，false = 应用原生样式） */
  static bubbleEnabled(): boolean {
    return AppTheme.bubbleOn;
  }

  /** M163：我的消息气泡基色 */
  static bubbleUser(): string {
    return AppTheme.bubbleUserHex;
  }

  /** M163：Hermes 消息气泡基色 */
  static bubbleAssistant(): string {
    return AppTheme.bubbleAssistantHex;
  }

  /** M163d：气泡徽标开关（false = 隐藏「我」/ HERMES 徽标） */
  static bubbleBadges(): boolean {
    return AppTheme.bubbleBadgesOn;
  }

  /** M163：外观页改气泡偏好后立即同步内存态（切回对话页即时生效，不等下次 load） */
  static applyBubbleSync(on: boolean, user: string, assistant: string, badges: boolean): void {
    AppTheme.bubbleOn = on;
    AppTheme.bubbleUserHex = hexOk(user) ? user.toUpperCase() : '#34C759';
    AppTheme.bubbleAssistantHex = hexOk(assistant) ? assistant.toUpperCase() : '#8E8E93';
    AppTheme.bubbleBadgesOn = badges;
  }


  /** M221：多选框未选中轮廓色（深色下提亮一档——默认圆圈在深色卡片上太暗看不清） */
  static checkOutline(): string {
    return AppTheme.dark ? '#8F97A8' : '#6B7280';
  }

  /** M225：状态语义色（各页统一取用，深浅双套都满足 ≥4.5:1） */
  static okColor(): string {
    return AppTheme.dark ? '#22C55E' : '#15803D';
  }

  static warnColor(): string {
    return AppTheme.dark ? '#F59E0B' : '#B45309';
  }

  static dangerColor(): string {
    return AppTheme.dark ? '#F87171' : '#B42318';
  }

  static starColor(): string {
    return AppTheme.dark ? '#F5B800' : '#A16207';
  }

  /** M221：多选框选中底色（深色下在 accent 基础上再提亮，避免发暗） */
  static checkFill(): string {
    return AppTheme.dark ? shade(AppTheme.tokens.accent, 0.22) : AppTheme.tokens.accent;
  }

  static hlBg(): string {
    return AppTheme.dark ? DARK_HL_BG : LIGHT_HL_BG;
  }
}
