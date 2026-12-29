import common from '@ohos.app.ability.common';
import router from '@ohos.router';
import promptAction from '@ohos.promptAction';
import { AppTheme } from '../common/AppTheme';
import { VisualFx } from '../common/VisualFx';
import {
  getAppearance, setAppearance, getFontScale, setFontScale,
  getAccent, setAccent,
  getWallpaperColors, setWallpaperColors, getSidebarView, setSidebarView,
  getBubbleEnabled, setBubbleEnabled, getBubbleUserColor, setBubbleUserColor,
  getBubbleAssistantColor, setBubbleAssistantColor, getBubbleBadges, setBubbleBadges
} from '../common/Prefs';
import { ACCENT_PRESETS, AccentPreset, DEFAULT_ACCENT, hexOk, argb, over } from '../common/theme';
import { Translucency, TranslucencyState } from '../common/Translucency';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { image } from '@kit.ImageKit';
import { fileIo } from '@kit.CoreFileKit';
import { curves } from '@kit.ArkUI';
import { navEnterPushX, navExitPushX, navEnterPopX, navExitPopX, screenWidthVp } from '../common/PageNav';

/** M50：两 hex 颜色线性插值（t=0→a，t=1→b） */
function mixHex(a: string, b: string, t: number): string {
  const pa = parseInt(a.substring(1), 16);
  const pb = parseInt(b.substring(1), 16);
  const ar = (pa >> 16) & 255;
  const ag = (pa >> 8) & 255;
  const ab = pa & 255;
  const br = (pb >> 16) & 255;
  const bg = (pb >> 8) & 255;
  const bb = pb & 255;
  const h2 = (v: number): string => {
    const s2 = Math.round(v).toString(16).toUpperCase();
    return s2.length < 2 ? '0' + s2 : s2;
  };
  return '#' + h2(ar + (br - ar) * t) + h2(ag + (bg - ag) * t) + h2(ab + (bb - ab) * t);
}

/** 外观预览卡参数 */
interface AppearanceCardSpec {
  value: string;
  label: string;
  previewBg: string;
  previewLine: string;
  previewSub: string;
  cur: string;
  accent: string;
  dark: boolean;
  scale: number;
  onPick: (v: string) => void;
}

/** 三档选择行参数（ArkTS 禁对象字面量类型 → 显式 interface；字面量按引用传给 @Builder） */
interface TriRowSpec {
  label: string;
  cur: string;
  opts: Array<string>;
  labels: Array<string>;
  dark: boolean;
  scale: number;
  onPick: (v: string) => void;
}

/** 侧边栏视图缩略图参数 */
interface SidebarThumbSpec {
  id: string;
  label: string;
  rows: number;
  cur: string;
  dark: boolean;
  scale: number;
  onPick: (v: string) => void;
}

interface TrOpt {
  id: string;
  label: string;
}

const TR_MODES: Array<TrOpt> = [
  { id: 'clear', label: '透明' } as TrOpt,
  { id: 'glass', label: '玻璃' } as TrOpt
];
const TR_MATERIALS: Array<TrOpt> = [
  { id: 'under-window', label: '深邃' } as TrOpt,
  { id: 'popover', label: '柔和' } as TrOpt,
  { id: 'titlebar', label: '明亮' } as TrOpt,
  { id: 'header', label: '透亮' } as TrOpt
];
const TR_SCOPES: Array<TrOpt> = [
  { id: 'window', label: '整个窗口' } as TrOpt,
  { id: 'sidebar', label: '仅导航栏' } as TrOpt
];
const SIDEBAR_VIEWS: Array<TrOpt> = [
  { id: 'cards', label: '默认' } as TrOpt,
  { id: 'slim', label: '紧凑' } as TrOpt,
  { id: 'rows', label: '超紧凑' } as TrOpt
];

/** M163：聊天气泡美化——双方气泡色板（对齐桌面端 chat-bubbles 插件） */
const BUBBLE_USER_SWATCHES: Array<string> = ['#34C759', '#30D158', '#0A84FF', '#64D2FF', '#BF5AF2', '#5E5CE6', '#FF9F0A', '#FF375F'];
const BUBBLE_ASSIST_SWATCHES: Array<string> = ['#8E8E93', '#48484A', '#636366', '#3A3A3C', '#5E5CE6', '#4763E0', '#64D2FF', '#FFD60A'];
const BUBBLE_USER_DEFAULT = '#34C759';
const BUBBLE_ASSIST_DEFAULT = '#8E8E93';

/** M178：hex → HSV（h 0-360，s/v 0-100）——自定义气泡色时让滑块位置跟当前颜色一致 */
function hexToHsv(hex: string): Array<number> {
  const p = parseInt(hex.replace('#', ''), 16);
  const r = ((p >> 16) & 255) / 255;
  const g = ((p >> 8) & 255) / 255;
  const b = (p & 255) / 255;
  const mx = Math.max(r, Math.max(g, b));
  const mn = Math.min(r, Math.min(g, b));
  const d = mx - mn;
  let h = 0;
  if (d > 0) {
    if (mx === r) {
      h = 60 * (((g - b) / d) % 6);
    } else if (mx === g) {
      h = 60 * ((b - r) / d + 2);
    } else {
      h = 60 * ((r - g) / d + 4);
    }
  }
  if (h < 0) {
    h += 360;
  }
  const s = mx === 0 ? 0 : d / mx;
  return [Math.round(h), Math.round(s * 100), Math.round(mx * 100)];
}

/** M178：HSV → hex（覆盖全色域：饱和度 0 可得灰阶，明度可控明暗） */
function hsvHex(h: number, sPct: number, vPct: number): string {
  const hh = ((h % 360) + 360) % 360;
  const s = Math.max(0, Math.min(100, sPct)) / 100;
  const v = Math.max(0, Math.min(100, vPct)) / 100;
  const c = v * s;
  const x = c * (1 - Math.abs(((hh / 60) % 2) - 1));
  const m = v - c;
  let r = 0;
  let g = 0;
  let b = 0;
  if (hh < 60) {
    r = c; g = x; b = 0;
  } else if (hh < 120) {
    r = x; g = c; b = 0;
  } else if (hh < 180) {
    r = 0; g = c; b = x;
  } else if (hh < 240) {
    r = 0; g = x; b = c;
  } else if (hh < 300) {
    r = x; g = 0; b = c;
  } else {
    r = c; g = 0; b = x;
  }
  const to = (n: number): string => {
    const s2 = Math.round((n + m) * 255).toString(16).toUpperCase();
    return s2.length === 1 ? '0' + s2 : s2;
  };
  return '#' + to(r) + to(g) + to(b);
}

/**
 * M148：外观页（对照桌面端 设置-外观-主题 + 设置-外观-窗口透明）：
 * - 主题：颜色模式（浅色/深色/跟随系统）+ 强调色（6 预设 + 自定义色相/填色 + 壁纸取色）+ 侧边栏视图（默认/紧凑/超紧凑）
 * - 窗口透明：透明（一个透明度滑块）| 玻璃（色调/淡出/磨砂质感 4 档/应用范围 2 档）
 */
@Entry
@Component
struct AppearancePage {
  @State appearance: string = 'system';
  @State accent: string = DEFAULT_ACCENT;
  @State hue: number = 220;
  @State customAccent: string = '';
  @State customOpen: boolean = false;
  private wheelCtx: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));
  @State wallpaperOn: boolean = false;
  @State dark: boolean = AppTheme.isDark();
  @State fontScale: number = 1.0;
  @State acc: string = DEFAULT_ACCENT;
  @State sidebarView: string = 'cards';
  @State fontScaleMode: string = 'standard';
  // 窗口透明（M148）
  @State trMode: string = 'glass';
  @State trIntensity: number = 30;
  @State trFade: number = 20;
  @State trMaterial: string = 'popover';
  @State trScope: string = 'window';
  // M163：聊天气泡美化（移植桌面端 chat-bubbles 插件）
  @State bubbleOn: boolean = true;
  @State bubbleUser: string = BUBBLE_USER_DEFAULT;
  @State bubbleAssistant: string = BUBBLE_ASSIST_DEFAULT;
  @State bubbleUserH: number = 137;
  @State bubbleUserS: number = 74;
  @State bubbleUserV: number = 88;
  @State bubbleAssistH: number = 0;
  @State bubbleAssistS: number = 0;
  @State bubbleAssistV: number = 58;
  // M163d：气泡徽标开关（「我」/ HERMES 徽标显示与否）
  @State bubbleBadges: boolean = true;
  // 偏好读完前忽略 Toggle 初始化回调（部分系统版本组件创建时会回调一次 onChange，会把默认开写成关）
  private bubbleLoaded: boolean = false;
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
    this.appearance = await getAppearance(this.ctx);
    this.accent = await getAccent(this.ctx);
    this.customOpen = !this.isPreset();
    this.wallpaperOn = await getWallpaperColors(this.ctx);
    this.sidebarView = await getSidebarView(this.ctx);
    this.fontScaleMode = await getFontScale(this.ctx);
    await AppTheme.load(this.ctx);
    const s: TranslucencyState = Translucency.current();
    this.trMode = s.mode;
    this.trIntensity = s.intensity;
    this.trFade = s.fade;
    this.trMaterial = s.material;
    this.trScope = s.scope;
    this.bubbleOn = await getBubbleEnabled(this.ctx);
    const bu = await getBubbleUserColor(this.ctx);
    this.bubbleUser = hexOk(bu) ? bu.toUpperCase() : BUBBLE_USER_DEFAULT;
    const ba = await getBubbleAssistantColor(this.ctx);
    this.bubbleAssistant = hexOk(ba) ? ba.toUpperCase() : BUBBLE_ASSIST_DEFAULT;
    this.bubbleBadges = await getBubbleBadges(this.ctx);
    const uh = hexToHsv(this.bubbleUser);
    this.bubbleUserH = uh[0]; this.bubbleUserS = uh[1]; this.bubbleUserV = uh[2];
    const ah = hexToHsv(this.bubbleAssistant);
    this.bubbleAssistH = ah[0]; this.bubbleAssistS = ah[1]; this.bubbleAssistV = ah[2];
    this.bubbleLoaded = true;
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

  private sysTop(): number {
    const h = AppStorage.get<number>('statusBarHeight');
    return h !== undefined ? h : 0;
  }

  private sysBottom(): number {
    const h = AppStorage.get<number>('navBarHeight');
    return h !== undefined ? h : 0;
  }

  /** 主题变更后通知所有已加载页面（含关于页等）即时重读主题重绘 */
  private bumpTheme(): void {
    AppStorage.setOrCreate('themeTick', Date.now());
  }

  private async saveAppearance(v: string): Promise<void> {
    this.appearance = v;
    if (this.ctx !== null) {
      // 先同步生效（页面与底部悬浮玻璃立即变色），再异步落盘与完整刷新
      AppTheme.applyAppearanceSync(this.ctx, v);
      this.dark = AppTheme.isDark();
      this.fontScale = AppTheme.fontScale();
      this.acc = AppTheme.accent();
      await setAppearance(this.ctx!, v);
      await AppTheme.load(this.ctx!);
      this.dark = AppTheme.isDark();
      this.fontScale = AppTheme.fontScale();
      this.acc = AppTheme.accent();
      this.bumpTheme();
    }
  }

  /** M19：色相 → 收敛后的强调色（S=0.55 V=0.86，保证深/浅底下都还能看） */
  /** M48/M49/M50：画饼状色盘——七色等分锚点 + 相邻色之间插值细分，既有七彩均分又有平滑过渡 */
  private drawWheel(): void {
    const c = this.wheelCtx;
    c.clearRect(0, 0, 30, 30);
    const cols: Array<string> = ['#FF3B30', '#FF9500', '#FFCC00', '#34C759', '#00C7BE', '#007AFF', '#AF52DE'];
    const n = cols.length;
    const steps = 6;   // 每段细分扇区数
    const total = n * steps;
    for (let k = 0; k < total; k++) {
      const seg = Math.floor(k / steps);
      const t0 = (k % steps) / steps;
      const t1 = (k % steps + 1) / steps;
      const a0 = (k / total) * Math.PI * 2 - Math.PI / 2;
      const a1 = ((k + 1) / total) * Math.PI * 2 - Math.PI / 2 + 0.03;
      c.beginPath();
      c.moveTo(15, 15);
      c.arc(15, 15, 15, a0, a1);
      c.closePath();
      c.fillStyle = mixHex(cols[seg], cols[(seg + 1) % n], (t0 + t1) / 2);
      c.fill();
    }
  }

  private hueHex(h: number): string {
    const c = Math.max(0, Math.min(360, h)) / 60;
    const s = 0.55;
    const v = 0.86;
    const x = v * (1 - Math.abs((c % 2) - 1) * s);
    const m = v * (1 - s);
    let r = 0;
    let g = 0;
    let b = 0;
    if (c < 1) {
      r = v; g = x; b = m;
    } else if (c < 2) {
      r = x; g = v; b = m;
    } else if (c < 3) {
      r = m; g = v; b = x;
    } else if (c < 4) {
      r = m; g = x; b = v;
    } else if (c < 5) {
      r = x; g = m; b = v;
    } else {
      r = v; g = m; b = x;
    }
    const hx = (n: number): string => {
      const t = Math.round(n * 255).toString(16).toUpperCase();
      return t.length < 2 ? '0' + t : t;
    };
    return '#' + hx(r) + hx(g) + hx(b);
  }

  /** M15 §1.12：强调色选择 → 落盘 + 重载主题（全 App token 随 accent 派生） */
  private async saveAccent(hex: string): Promise<void> {
    if (!hexOk(hex)) {
      promptAction.showToast({ message: '颜色格式无效，请输入 #RRGGBB（如 #5B8DEF）', duration: 2500 });
      return;
    }
    this.accent = hex.toUpperCase();
    if (this.ctx !== null) {
      await setAccent(this.ctx!, this.accent);
      await AppTheme.load(this.ctx!);
      this.dark = AppTheme.isDark();
      this.acc = AppTheme.accent();
      this.bumpTheme();
    }
  }

  private async saveWallpaper(v: boolean): Promise<void> {
    this.wallpaperOn = v;
    if (this.ctx !== null) {
      await setWallpaperColors(this.ctx!, v);
    }
  }

  /** 壁纸取色：开关打开 → 选一张壁纸图 → 提取主色调 → 写为强调色；关闭直接落盘 */
  private async enableWallpaper(): Promise<void> {
    // 先置 true 再回落：取消选图时状态要经历 true→false 才会触发开关 UI 复位
    this.wallpaperOn = true;
    const ok = await this.pickWallpaperColor();
    this.wallpaperOn = ok;
    if (ok) {
      promptAction.showToast({ message: '已从图片提取强调色', duration: 1800 });
    }
    if (this.ctx !== null) {
      await setWallpaperColors(this.ctx!, ok);
    }
  }

  /** 选图并提取主色（跳过近黑/近白/低饱和像素，按饱和度加权取平均） */
  private async pickWallpaperColor(): Promise<boolean> {
    try {
      const picker = new photoAccessHelper.PhotoViewPicker();
      const opts = new photoAccessHelper.PhotoSelectOptions();
      opts.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
      opts.maxSelectNumber = 1;
      const res = await picker.select(opts);
      if (res.photoUris === undefined || res.photoUris.length === 0) {
        return false;
      }
      const file = fileIo.openSync(res.photoUris[0], fileIo.OpenMode.READ_ONLY);
      let pm: image.PixelMap | undefined = undefined;
      try {
        const src = image.createImageSource(file.fd);
        const dec: image.DecodingOptions = { desiredSize: { width: 40, height: 40 } };
        pm = await src.createPixelMap(dec);
        const buf = new ArrayBuffer(40 * 40 * 4);
        await pm.readPixelsToBuffer(buf);
        const px = new Uint8Array(buf);
        let sr = 0;
        let sg = 0;
        let sb = 0;
        let sw = 0;
        for (let i = 0; i + 3 < px.length; i += 4) {
          const r = px[i];
          const g = px[i + 1];
          const b = px[i + 2];
          const mx = Math.max(r, Math.max(g, b));
          const mn = Math.min(r, Math.min(g, b));
          if (mx < 30 || mn > 240) {
            continue;
          }
          const sat = (mx - mn) / (mx + 1);
          const w = 0.12 + sat * sat;
          sr += r * w;
          sg += g * w;
          sb += b * w;
          sw += w;
        }
        if (sw <= 0) {
          promptAction.showToast({ message: '无法从该图片提取颜色，换一张试试', duration: 2200 });
          return false;
        }
        let r = Math.round(sr / sw);
        let g = Math.round(sg / sw);
        let b = Math.round(sb / sw);
        // 保证深色底上也看得清：最大通道至少提到 110
        const mx2 = Math.max(r, Math.max(g, b));
        if (mx2 < 110) {
          const k = 110 / Math.max(mx2, 1);
          r = Math.min(255, Math.round(r * k));
          g = Math.min(255, Math.round(g * k));
          b = Math.min(255, Math.round(b * k));
        }
        const hex = '#' + r.toString(16).padStart(2, '0').toUpperCase()
          + g.toString(16).padStart(2, '0').toUpperCase()
          + b.toString(16).padStart(2, '0').toUpperCase();
        await this.saveAccent(hex);
        return true;
      } finally {
        try {
          if (pm !== undefined) {
            await pm.release();
          }
        } catch (e) {
          // 释放失败忽略
        }
        try {
          fileIo.closeSync(file);
        } catch (e) {
          // 关闭失败忽略
        }
      }
    } catch (e) {
      promptAction.showToast({ message: '打开相册失败，请重试', duration: 2000 });
      return false;
    }
  }

  private isPreset(): boolean {
    for (const p of ACCENT_PRESETS) {
      if (p.hex === this.accent) {
        return true;
      }
    }
    return false;
  }
  private async saveFontScale(v: string): Promise<void> {
    this.fontScaleMode = v;
    if (this.ctx !== null) {
      await setFontScale(this.ctx!, v);
      await AppTheme.load(this.ctx!);
      this.dark = AppTheme.isDark();
      this.fontScale = AppTheme.fontScale();
      this.acc = AppTheme.accent();
      this.bumpTheme();
    }
  }

  /** 三档选择行（label × 3 胶囊） */
  @Builder
  triRow($$: TriRowSpec) {
    Row() {
      Text($$.label).fontSize(13 * $$.scale).fontColor($$.dark ? '#D1D5DB' : '#374151').layoutWeight(1)
      ForEach($$.opts, (opt: string, i: number) => {
        Text($$.labels[i])
          .fontSize(13 * $$.scale)
          .fontColor($$.cur === opt ? AppTheme.onAccent() : ($$.dark ? '#B8BEC9' : '#4B5563'))
          .textAlign(TextAlign.Center)
          .width(60 * $$.scale)
          .padding({ left: 12, right: 12, top: 5, bottom: 5 })
          .borderRadius(12)
          .backgroundColor($$.cur === opt ? this.acc : ($$.dark ? '#232936' : '#ECEFF3'))
          .margin({ left: 8 })
          .onClick(() => {
            $$.onPick(opt);
          })
      }, (opt: string) => opt)
    }
    .width('100%')
    .margin({ top: 10 })
  }

  /** M148：侧边栏视图（对话列表密度：cards 默认 / slim 紧凑 / rows 超紧凑） */
  private async saveSidebarView(v: string): Promise<void> {
    this.sidebarView = v;
    if (this.ctx !== null) {
      await setSidebarView(this.ctx!, v);
      promptAction.showToast({ message: '侧边栏视图已切换', duration: 1600 });
    }
  }

  // ── M163 聊天气泡美化（移植桌面端 chat-bubbles 插件）──
  /** 内存态同步（切回对话页即时生效，不等下次 AppTheme.load） */
  private syncBubble(): void {
    AppTheme.applyBubbleSync(this.bubbleOn, this.bubbleUser, this.bubbleAssistant, this.bubbleBadges);
  }

  private async saveBubbleOn(v: boolean): Promise<void> {
    this.bubbleOn = v;
    this.syncBubble();
    if (this.ctx !== null) {
      await setBubbleEnabled(this.ctx!, v);
    }
  }

  private async saveBubbleBadges(v: boolean): Promise<void> {
    this.bubbleBadges = v;
    this.syncBubble();
    if (this.ctx !== null) {
      await setBubbleBadges(this.ctx!, v);
    }
  }

  private async saveBubbleUser(c: string): Promise<void> {
    this.bubbleUser = c.toUpperCase();
    const hsv = hexToHsv(this.bubbleUser);
    this.bubbleUserH = hsv[0]; this.bubbleUserS = hsv[1]; this.bubbleUserV = hsv[2];
    this.syncBubble();
    if (this.ctx !== null) {
      await setBubbleUserColor(this.ctx!, this.bubbleUser);
    }
  }

  private async saveBubbleAssistant(c: string): Promise<void> {
    this.bubbleAssistant = c.toUpperCase();
    const hsv = hexToHsv(this.bubbleAssistant);
    this.bubbleAssistH = hsv[0]; this.bubbleAssistS = hsv[1]; this.bubbleAssistV = hsv[2];
    this.syncBubble();
    if (this.ctx !== null) {
      await setBubbleAssistantColor(this.ctx!, this.bubbleAssistant);
    }
  }

  /** M178：我的气泡自定义滑块变化 → 合成颜色 / 实时预览 / 松手落盘 */
  private applyBubbleUser(mode: SliderChangeMode): void {
    this.bubbleUser = hsvHex(this.bubbleUserH, this.bubbleUserS, this.bubbleUserV);
    this.syncBubble();
    if (mode === SliderChangeMode.End && this.ctx !== null) {
      setBubbleUserColor(this.ctx!, this.bubbleUser);
    }
  }

  /** M178：Hermes 气泡自定义滑块变化 */
  private applyBubbleAssistant(mode: SliderChangeMode): void {
    this.bubbleAssistant = hsvHex(this.bubbleAssistH, this.bubbleAssistS, this.bubbleAssistV);
    this.syncBubble();
    if (mode === SliderChangeMode.End && this.ctx !== null) {
      setBubbleAssistantColor(this.ctx!, this.bubbleAssistant);
    }
  }

  // ── M148 窗口透明 ──
  private async applyTrChange(): Promise<void> {
    if (this.ctx !== null) {
      // 重新走一遍主题加载，让栏材质（VisualFx.barMaterial）取最新状态
      await AppTheme.load(this.ctx!);
      this.dark = AppTheme.isDark();
      this.fontScale = AppTheme.fontScale();
      this.acc = AppTheme.accent();
    }
  }

  private async setTrMode(v: string): Promise<void> {
    this.trMode = v;
    if (this.ctx !== null) {
      await Translucency.setMode(this.ctx!, v);
      await this.applyTrChange();
    }
  }

  private async commitTrIntensity(v: number): Promise<void> {
    this.trIntensity = v;
    if (this.ctx !== null) {
      await Translucency.setIntensity(this.ctx!, v);
    }
  }

  private async commitTrFade(v: number): Promise<void> {
    this.trFade = v;
    if (this.ctx !== null) {
      await Translucency.setFade(this.ctx!, v);
    }
  }

  private async setTrMaterial(v: string): Promise<void> {
    this.trMaterial = v;
    if (this.ctx !== null) {
      await Translucency.setMaterial(this.ctx!, v);
      await this.applyTrChange();
    }
  }

  private async setTrScope(v: string): Promise<void> {
    this.trScope = v;
    if (this.ctx !== null) {
      await Translucency.setScope(this.ctx!, v);
      await this.applyTrChange();
    }
  }

  private thumbRows(n: number): Array<number> {
    const a: Array<number> = [];
    for (let i = 0; i < n; i++) {
      a.push(i);
    }
    return a;
  }

  private sidebarRowsOf(id: string): number {
    return id === 'rows' ? 6 : (id === 'slim' ? 4 : 2);
  }

  private sidebarDescOf(id: string): string {
    if (id === 'rows') {
      return '超紧凑：只留标题一行，尽量多塞对话';
    }
    if (id === 'slim') {
      return '紧凑：更窄的行，仍保留预览与留白';
    }
    return '默认：宽敞的卡片，预览与时间都显示';
  }

  private trDesc(): string {
    if (this.trMode === 'clear') {
      return '透明：顶栏与底部导航用纯半透明底透出下面内容，透明度越高越透';
    }
    return '玻璃：栏挂毛玻璃材质。色调=叠色浓度，淡出=整体通透度，磨砂质感=玻璃厚度，应用范围=哪些栏透出';
  }

  /** 侧边栏视图缩略图：用小横条示意列表行密度 */
  @Builder
  sidebarThumb($$: SidebarThumbSpec) {
    Column({ space: 6 }) {
      Column({ space: $$.rows >= 6 ? 3 : 5 }) {
        ForEach(this.thumbRows($$.rows), (i: number) => {
          Row({ space: 4 }) {
            Circle().width(5).height(5).fill(i === 0 ? this.cAccent() : ($$.dark ? '#8B93A3' : '#6B7280'))
            Column()
              .layoutWeight(1)
              .height($$.rows >= 6 ? 4 : 6)
              .borderRadius(2)
              .backgroundColor(i === 0 ? this.cAccent() : ($$.dark ? '#39415A' : '#DDE3EC'))
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
        }, (i: number) => $$.id + '-' + i)
      }
      .justifyContent(FlexAlign.Center)
      .width('100%')
      .height(56)
      .padding({ left: 8, right: 8 })
      .borderRadius(10)
      .backgroundColor($$.dark ? '#0B0C0F' : '#F3F5F8')
      .border({ width: 1, color: this.cBorder() })
      Text($$.label)
        .fontSize(12 * $$.scale)
        .fontColor($$.cur === $$.id ? this.acc : this.cSub())
        .fontWeight($$.cur === $$.id ? FontWeight.Bold : FontWeight.Regular)
    }
    .layoutWeight(1)
    .padding(6)
    .borderRadius(18)
    .border({ width: $$.cur === $$.id ? 2 : 1, color: $$.cur === $$.id ? this.acc : this.cBorder() })
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
    .onClick(() => {
      $$.onPick($$.id);
    })
  }

  /** M15 §1.12：外观预览卡（浅色/深色/跟随系统），选中态 accent 描边 */
  @Builder
  appearanceCard($$: AppearanceCardSpec) {
    Column({ space: 8 }) {
      if ($$.value === 'system') {
        // M51：跟随系统预览——左半浅色、右半深色（对半分割）
        Row() {
          Column({ space: 5 }) {
            Row({ space: 4 }) {
              Column().width(14).height(4).borderRadius(2).backgroundColor('#6B7280')
              Column().layoutWeight(1).height(4).borderRadius(2).backgroundColor('#8B93A3')
            }
            .width('100%')
            Column().width('82%').height(4).borderRadius(2).backgroundColor('#8B93A3')
            Column().width('56%').height(4).borderRadius(2).backgroundColor('#8B93A3')
            Column().width('70%').height(4).borderRadius(2).backgroundColor('#6B7280')
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          .height('100%')
          .padding(6)
          .backgroundColor('#F1F3F5')
          Column({ space: 5 }) {
            Row({ space: 4 }) {
              Column().width(14).height(4).borderRadius(2).backgroundColor('#A7B1C2')
              Column().layoutWeight(1).height(4).borderRadius(2).backgroundColor('#8B93A3')
            }
            .width('100%')
            Column().width('82%').height(4).borderRadius(2).backgroundColor('#8B93A3')
            Column().width('56%').height(4).borderRadius(2).backgroundColor('#8B93A3')
            Column().width('70%').height(4).borderRadius(2).backgroundColor('#A7B1C2')
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          .height('100%')
          .padding(6)
          .backgroundColor('#1A1C22')
        }
        .width('100%')
        .height(64)
        .borderRadius(10)
        .clip(true)
        .border({ width: 1, color: $$.dark ? '#2A3242' : '#14182431' })
      } else {
        Column({ space: 5 }) {
          Row({ space: 4 }) {
            Column().width(14).height(4).borderRadius(2).backgroundColor($$.previewSub)
            Column().layoutWeight(1).height(4).borderRadius(2).backgroundColor($$.previewLine)
          }
          .width('100%')
          Column().width('82%').height(4).borderRadius(2).backgroundColor($$.previewLine)
          Column().width('56%').height(4).borderRadius(2).backgroundColor($$.previewLine)
          Column().width('70%').height(4).borderRadius(2).backgroundColor($$.previewSub)
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
        .height(64)
        .padding(8)
        .borderRadius(10)
        .backgroundColor($$.previewBg)
        .border({ width: 1, color: $$.dark ? '#2A3242' : '#14182431' })
      }
      Text($$.label)
        .fontSize(12 * $$.scale)
        .fontColor($$.cur === $$.value ? this.acc : $$.dark ? '#99EBEEF5' : '#55606E')
        .fontWeight($$.cur === $$.value ? FontWeight.Bold : FontWeight.Regular)
    }
    .layoutWeight(1)
    .padding(6)
    .borderRadius(18)
    .border({ width: $$.cur === $$.value ? 2 : 1,
      color: $$.cur === $$.value ? this.acc : $$.dark ? '#2A3040' : '#EEF0F3' })
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
    .onClick(() => {
      $$.onPick($$.value);
    })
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
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          .accessibilityText('返回')
          .accessibilityGroup(true)
          .onClick(() => {
            router.back();
          })
          Text('外观')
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

          // 外观：三张预览卡（M15 §1.12，对齐 dsh-go Theme 页）
          Column() {
            Text('颜色模式').fontSize(15 * this.fontScale).fontWeight(FontWeight.Bold)
              .fontColor(this.cMain()).width('100%')
            Row({ space: 10 }) {
              this.appearanceCard({ value: 'light', label: '浅色', previewBg: '#F1F3F5',
                previewLine: '#8B93A3', previewSub: '#6B7280', cur: this.appearance,
                accent: this.cAccent(), dark: this.dark, scale: this.fontScale,
                onPick: (v: string): void => {
                  this.saveAppearance(v);
                } })
              this.appearanceCard({ value: 'dark', label: '深色', previewBg: '#1A1C22',
                previewLine: '#8B93A3', previewSub: '#A7B1C2', cur: this.appearance,
                accent: this.cAccent(), dark: this.dark, scale: this.fontScale,
                onPick: (v: string): void => {
                  this.saveAppearance(v);
                } })
              this.appearanceCard({ value: 'system', label: '跟随系统', previewBg: this.dark ? '#1A1C22' : '#F1F3F5',
                previewLine: '#5B8DEF', previewSub: '#9AA3B5', cur: this.appearance,
                accent: this.cAccent(), dark: this.dark, scale: this.fontScale,
                onPick: (v: string): void => {
                  this.saveAppearance(v);
                } })
            }
            .width('100%')
            .margin({ top: 12 })
          }
          .alignItems(HorizontalAlign.Start)
          .padding(16)
          .borderRadius(18)
          .backgroundColor(this.cCard())
          .border({ width: 1, color: this.cBorder() })
          .width('100%')
          .margin({ bottom: 24 })

          // 强调色 Colors：6 预设 + 自定义（M15 §1.12）
          Column() {
            Text('强调色').fontSize(15 * this.fontScale).fontWeight(FontWeight.Bold)
              .fontColor(this.cMain()).width('100%')
            Row() {
              ForEach(ACCENT_PRESETS, (p: AccentPreset) => {
                Column({ space: 5 }) {
                  Row() {
                    Circle().width(30).height(30)
                      .fill(p.hex)
                  }
                  .width(44).height(44)
                  .justifyContent(FlexAlign.Center)
                  .borderRadius(22)
                  .border({ width: this.accent === p.hex ? 2 : 0,
                    color: this.accent === p.hex ? this.cMain() : Color.Transparent })
                  .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
                  .onClick(() => {
                    this.saveAccent(p.hex);
                  })
                  Text(p.name)
                    .fontSize(10 * this.fontScale)
                    .fontColor(this.accent === p.hex ? this.cMain() : this.cSub())
                    .fontWeight(this.accent === p.hex ? FontWeight.Bold : FontWeight.Regular)
                }
                .layoutWeight(1)
              }, (p: AccentPreset) => p.hex)
              // 自定义（七彩圆色标；点击展开/收起自定义面板）
              Column({ space: 5 }) {
                // M48：饼状色盘（Canvas 画 24 等分扇形彩虹色轮，真机 sweepGradient 不生效）
                Row() {
                  Canvas(this.wheelCtx)
                    .width(30)
                    .height(30)
                    .clip(true)
                    .borderRadius(15)
                    .onReady(() => {
                      this.drawWheel();
                    })
                }
                .width(44).height(44)
                .justifyContent(FlexAlign.Center)
                .borderRadius(22)
                .border({ width: (!this.isPreset()) ? 2 : 0,
                  color: (!this.isPreset()) ? this.cMain() : Color.Transparent })
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
                .onClick(() => {
                  this.customOpen = !this.customOpen;
                })
                Text('自定义')
                  .fontSize(10 * this.fontScale)
                  .fontColor((!this.isPreset()) ? this.cMain() : this.cSub())
                  .fontWeight((!this.isPreset()) ? FontWeight.Bold : FontWeight.Regular)
              }
              .layoutWeight(1)
            }
            .width('100%')
            .margin({ top: 10 })
            if (this.customOpen) {
            Row({ space: 8 }) {
              TextInput({ text: this.customAccent, placeholder: '#RRGGBB 自定义' })
                .fontSize(13 * this.fontScale)
                .height(36)
                .layoutWeight(1)
                .fontColor(this.cMain())
                .placeholderColor(this.cSub())
                .caretColor(this.cAccent())
                .backgroundColor(this.dark ? '#2A3142' : '#FFFFFF')
                .border({ width: 1, color: this.dark ? '#5B6472' : '#8B93A3' })
                .onChange((v: string) => {
                  this.customAccent = v;
                })
              Button('应用')
                .fontSize(13 * this.fontScale).height(36)
                .backgroundColor(this.cAccent())
                .onClick(() => {
                  this.saveAccent(this.customAccent.trim().toUpperCase());
                })
            }
            .margin({ top: 10 })
            .width('100%')

            // M19：色相条（对齐 dsh-go 主题工坊：任意色相，饱和度/亮度收敛保证对比）
            Column({ space: 4 }) {
              Row({ space: 8 }) {
                Text('色相').fontSize(13 * this.fontScale).fontColor(this.cSub())
                Slider({ value: this.hue, min: 0, max: 360, style: SliderStyle.OutSet })
                  .layoutWeight(1)
                  .selectedColor(this.hueHex(this.hue))
                  .trackColor(this.dark ? '#2A3142' : '#14182431')
                  .blockColor(this.hueHex(this.hue))
                  .onChange((v: number, mode: SliderChangeMode) => {
                    this.hue = Math.round(v);
                    this.customAccent = this.hueHex(this.hue);
                    if (mode === SliderChangeMode.End) {
                      this.saveAccent(this.customAccent);
                    }
                  })
                Circle().width(18).height(18).fill(this.hueHex(this.hue))
              }
              .alignItems(VerticalAlign.Center)
              .width('100%')
              Text('拖动色相条微调强调色，松手应用（饱和度/亮度自动收敛，保持文字对比度）')
                .fontSize(11 * this.fontScale)
                .fontColor(this.cSub())
                .width('100%')
            }
            .margin({ top: 8 })
            .width('100%')
            }

            // 壁纸取色开关（M15 占位：关闭态，TODO 鸿蒙壁纸取色 API）
            Row() {
              Column({ space: 2 }) {
                Text('使用壁纸取色').fontSize(14 * this.fontScale).fontColor(this.cMain())
                Text('开启后选一张壁纸图，自动提取主色作为强调色')
                  .fontSize(11 * this.fontScale).fontColor(this.cSub())
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.wallpaperOn })
                .selectedColor(this.cAccent())
                .switchStyle({ pointColor: '#FFFFFF', unselectedColor: this.dark ? '#6B7280' : '#7C8798' })
                .onChange((v: boolean) => {
                  if (v) {
                    this.enableWallpaper();
                  } else {
                    this.saveWallpaper(false);
                  }
                })
            }
            .width('100%')
            .margin({ top: 14 })
          }
          .alignItems(HorizontalAlign.Start)
          .padding(16)
          .borderRadius(18)
          .backgroundColor(this.cCard())
          .border({ width: 1, color: this.cBorder() })
          .width('100%')
          .margin({ bottom: 24 })

          // M163：聊天气泡美化（移植桌面端 chat-bubbles 插件，适配手机界面）
          Column({ space: 10 }) {
            Column({ space: 2 }) {
              Text('聊天气泡').fontSize(15 * this.fontScale).fontWeight(FontWeight.Bold)
                .fontColor(this.cMain())
              Text('玻璃风格气泡：「我」/ HERMES 徽标，双方气泡颜色可自定义')
                .fontSize(11 * this.fontScale).fontColor(this.cSub())
            }
            .alignItems(HorizontalAlign.Start)
            .width('100%')

            Row() {
              Column({ space: 2 }) {
                Text('开启聊天气泡').fontSize(14 * this.fontScale).fontColor(this.cMain())
                Text('关闭后恢复应用原生对话样式').fontSize(11 * this.fontScale).fontColor(this.cSub())
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.bubbleOn })
                .selectedColor(this.cAccent())
                .switchStyle({ pointColor: '#FFFFFF', unselectedColor: this.dark ? '#6B7280' : '#7C8798' })
                .onChange((v: boolean) => {
                  if (this.bubbleLoaded) {
                    this.saveBubbleOn(v);
                  }
                })
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            // M163d：徽标开关（「我」/ HERMES 徽标显示与否）
            if (this.bubbleOn) {
              Row() {
                Column({ space: 2 }) {
                  Text('显示气泡徽标').fontSize(14 * this.fontScale).fontColor(this.cMain())
                  Text('关闭后隐藏气泡上方的「我」/ HERMES 徽标').fontSize(11 * this.fontScale).fontColor(this.cSub())
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: this.bubbleBadges })
                  .selectedColor(this.cAccent())
                  .switchStyle({ pointColor: '#FFFFFF', unselectedColor: this.dark ? '#6B7280' : '#7C8798' })
                  .onChange((v: boolean) => {
                    if (this.bubbleLoaded) {
                      this.saveBubbleBadges(v);
                    }
                  })
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
            }

            if (this.bubbleOn) {
              // 实时预览（手机窄屏：「我」/ HERMES 徽标作气泡头部行；我的气泡宽度自适应内容、靠右）
              Column({ space: 8 }) {
                // 对话示例顺序：我的气泡在上、Hermes 的回复气泡在下（与真实对话的上下关系相反，
                // 真实对话是「我」先发问、Hermes 后回复）
                Column({ space: 4 }) {
                  if (this.bubbleBadges) {
                    Row() {
                      Blank()
                      Text('我')
                        .fontSize(9.5 * this.fontScale)
                        .fontWeight(FontWeight.Bold)
                        .fontColor('#FFFFFF')
                        .padding({ left: 8, right: 8, top: 2, bottom: 2 })
                        .borderRadius(999)
                        .linearGradient({ angle: 180, colors: [[over(this.bubbleUser, '#FFFFFF', 0.22), 0], [this.bubbleUser, 1]] })
                        .border({ width: 1, color: argb(this.bubbleUser, 0.50) })
                    }
                    .width('100%')
                  }
                  Row() {
                    Blank()
                    Text('今晚一起看电影？')
                      .fontSize(13 * this.fontScale)
                      .fontColor(over(this.dark ? '#F3F4F6' : '#182431', this.bubbleUser, 0.14))
                      .constraintSize({ maxWidth: '100%' })
                      .padding({ left: 12, right: 12, top: 7, bottom: 8 })
                      .borderRadius(14)
                      .linearGradient({ angle: 180, colors: [[argb(this.bubbleUser, 0.44), 0], [argb(this.bubbleUser, 0.28), 1]] })
                      .border({ width: 1, color: argb(this.bubbleUser, 0.48) })
                      .shadow({ radius: 8, color: argb(this.bubbleUser, this.dark ? 0.26 : 0.18), offsetX: 0, offsetY: 3 })
                  }
                  .width('100%')
                }
                .width('100%')

                Column({ space: 4 }) {
                  if (this.bubbleBadges) {
                    Text('HERMES')
                      .fontSize(9.5 * this.fontScale)
                      .fontWeight(FontWeight.Bold)
                      .letterSpacing(0.6)
                      .fontColor('#FFFFFF')
                      .padding({ left: 8, right: 8, top: 2, bottom: 2 })
                      .borderRadius(999)
                      .linearGradient({ angle: 180, colors: [[over(this.bubbleAssistant, '#FFFFFF', 0.22), 0], [this.bubbleAssistant, 1]] })
                      .border({ width: 1, color: argb(this.bubbleAssistant, 0.50) })
                  }
                  Text('好呀，几点出发？')
                    .fontSize(13 * this.fontScale)
                    .fontColor(this.cMain())
                    .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                    .borderRadius(14)
                    .linearGradient({
                      angle: 180,
                      colors: [[argb(this.bubbleAssistant, this.dark ? 0.20 : 0.18), 0],
                        [argb(this.bubbleAssistant, this.dark ? 0.10 : 0.09), 1]]
                    })
                    .border({ width: 1, color: argb(this.bubbleAssistant, 0.38) })
                    .shadow({ radius: 8, color: argb(this.bubbleAssistant, this.dark ? 0.22 : 0.14), offsetX: 0, offsetY: 3 })
                }
                .alignItems(HorizontalAlign.Start)
                .width('100%')
              }
              .width('100%')
              .padding(10)
              .borderRadius(12)
              .backgroundColor(this.dark ? '#0B0C0F' : '#F1F3F5')
              .border({ width: 1, color: this.cBorder() })

              // 我的消息气泡颜色
              Column({ space: 8 }) {
                Text('我的消息气泡').fontSize(13 * this.fontScale).fontColor(this.cLabel())
                  .width('100%')
                Row({ space: 4 }) {
                  ForEach(BUBBLE_USER_SWATCHES, (c: string) => {
                    Column() {
                      Circle().width(20).height(20).fill(c)
                    }
                    .width(30)
                    .height(30)
                    .justifyContent(FlexAlign.Center)
                    .borderRadius(15)
                    .border({ width: this.bubbleUser === c ? 2 : 0, color: this.bubbleUser === c ? this.cMain() : Color.Transparent })
                    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.92 })
                    .onClick(() => {
                      this.saveBubbleUser(c);
                    })
                  }, (c: string) => c + (this.bubbleUser === c ? '-on' : ''))
                }
                .width('100%')
                Column({ space: 2 }) {
                  Row({ space: 8 }) {
                    Text('色相').fontSize(12 * this.fontScale).fontColor(this.cSub()).width(34)
                    Slider({ value: this.bubbleUserH, min: 0, max: 360, style: SliderStyle.OutSet })
                      .layoutWeight(1)
                      .selectedColor(this.bubbleUser)
                      .trackColor(this.dark ? '#2A3142' : '#14182431')
                      .blockColor(this.bubbleUser)
                      .onChange((v: number, mode: SliderChangeMode) => {
                        this.bubbleUserH = Math.round(v);
                        this.applyBubbleUser(mode);
                      })
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)

                  Row({ space: 8 }) {
                    Text('饱和').fontSize(12 * this.fontScale).fontColor(this.cSub()).width(34)
                    Slider({ value: this.bubbleUserS, min: 0, max: 100, style: SliderStyle.OutSet })
                      .layoutWeight(1)
                      .selectedColor(this.bubbleUser)
                      .trackColor(this.dark ? '#2A3142' : '#14182431')
                      .blockColor(this.bubbleUser)
                      .onChange((v: number, mode: SliderChangeMode) => {
                        this.bubbleUserS = Math.round(v);
                        this.applyBubbleUser(mode);
                      })
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)

                  Row({ space: 8 }) {
                    Text('明度').fontSize(12 * this.fontScale).fontColor(this.cSub()).width(34)
                    Slider({ value: this.bubbleUserV, min: 10, max: 95, style: SliderStyle.OutSet })
                      .layoutWeight(1)
                      .selectedColor(this.bubbleUser)
                      .trackColor(this.dark ? '#2A3142' : '#14182431')
                      .blockColor(this.bubbleUser)
                      .onChange((v: number, mode: SliderChangeMode) => {
                        this.bubbleUserV = Math.round(v);
                        this.applyBubbleUser(mode);
                      })
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)
                }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
              }
              .alignItems(HorizontalAlign.Start)
              .width('100%')

              // Hermes 消息气泡颜色
              Column({ space: 8 }) {
                Text('Hermes 消息气泡').fontSize(13 * this.fontScale).fontColor(this.cLabel())
                  .width('100%')
                Row({ space: 4 }) {
                  ForEach(BUBBLE_ASSIST_SWATCHES, (c: string) => {
                    Column() {
                      Circle().width(20).height(20).fill(c)
                    }
                    .width(30)
                    .height(30)
                    .justifyContent(FlexAlign.Center)
                    .borderRadius(15)
                    .border({ width: this.bubbleAssistant === c ? 2 : 0, color: this.bubbleAssistant === c ? this.cMain() : Color.Transparent })
                    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.92 })
                    .onClick(() => {
                      this.saveBubbleAssistant(c);
                    })
                  }, (c: string) => c + (this.bubbleAssistant === c ? '-on' : ''))
                }
                .width('100%')
                Column({ space: 2 }) {
                  Row({ space: 8 }) {
                    Text('色相').fontSize(12 * this.fontScale).fontColor(this.cSub()).width(34)
                    Slider({ value: this.bubbleAssistH, min: 0, max: 360, style: SliderStyle.OutSet })
                      .layoutWeight(1)
                      .selectedColor(this.bubbleAssistant)
                      .trackColor(this.dark ? '#2A3142' : '#14182431')
                      .blockColor(this.bubbleAssistant)
                      .onChange((v: number, mode: SliderChangeMode) => {
                        this.bubbleAssistH = Math.round(v);
                        this.applyBubbleAssistant(mode);
                      })
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)

                  Row({ space: 8 }) {
                    Text('饱和').fontSize(12 * this.fontScale).fontColor(this.cSub()).width(34)
                    Slider({ value: this.bubbleAssistS, min: 0, max: 100, style: SliderStyle.OutSet })
                      .layoutWeight(1)
                      .selectedColor(this.bubbleAssistant)
                      .trackColor(this.dark ? '#2A3142' : '#14182431')
                      .blockColor(this.bubbleAssistant)
                      .onChange((v: number, mode: SliderChangeMode) => {
                        this.bubbleAssistS = Math.round(v);
                        this.applyBubbleAssistant(mode);
                      })
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)

                  Row({ space: 8 }) {
                    Text('明度').fontSize(12 * this.fontScale).fontColor(this.cSub()).width(34)
                    Slider({ value: this.bubbleAssistV, min: 10, max: 95, style: SliderStyle.OutSet })
                      .layoutWeight(1)
                      .selectedColor(this.bubbleAssistant)
                      .trackColor(this.dark ? '#2A3142' : '#14182431')
                      .blockColor(this.bubbleAssistant)
                      .onChange((v: number, mode: SliderChangeMode) => {
                        this.bubbleAssistV = Math.round(v);
                        this.applyBubbleAssistant(mode);
                      })
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)
                }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
              }
              .alignItems(HorizontalAlign.Start)
              .width('100%')
            }
          }
          .alignItems(HorizontalAlign.Start)
          .padding(16)
          .borderRadius(18)
          .backgroundColor(this.cCard())
          .border({ width: 1, color: this.cBorder() })
          .width('100%')
          .margin({ bottom: 24 })

          // 字号卡片
          Column() {
            Row() {
              Text('字号').fontSize(15 * this.fontScale).fontWeight(FontWeight.Bold)
                .fontColor(this.cMain()).layoutWeight(1)
            }
            .width('100%')
            Text('正文、列表与设置统一缩放')
              .fontSize(11 * this.fontScale)
              .fontColor(this.cSub())
              .margin({ top: 2 })
            this.triRow({ label: '字号', cur: this.fontScaleMode, dark: this.dark, scale: this.fontScale,
              opts: ['small', 'standard', 'large'] as Array<string>,
              labels: ['小', '中', '大'] as Array<string>,
              onPick: (v: string): void => {
                this.saveFontScale(v);
              } })
            Text('预览：这是一条示例消息的正文')
              .fontSize(15 * this.fontScale)
              .fontColor(this.cMain())
              .margin({ top: 8 })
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
          .padding({ left: 14, right: 14, top: 10, bottom: this.sysBottom() + 28 })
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
