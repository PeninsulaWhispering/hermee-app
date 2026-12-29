/**
 * 主题层（M15 §1.12 定稿）：浅/深语义 token + accent 派生体系。
 * §1.8 玻璃气泡 token 已全部废止删除；全 App 语义色由 accent 经 deriveTokens 派生。
 * 只产出颜色字符串（#RRGGBB / #AARRGGBB / #RRGGBBAA 不支持 → 用 argb/over 合成）。
 */

/** ── 深色语义色（M14 深海军蓝族） ── */
export const DARK_PAGE = '#0B0C0F';
export const DARK_CARD = '#1A1C22';
export const DARK_CARD_BORDER = '#2A3242';
export const DARK_TEXT = '#F3F4F6';
export const DARK_TEXT_SUB = '#99EBEEF5';
export const DARK_CHIP_BG = '#232936';
export const DARK_CHIP_TEXT = '#B8BEC9';
export const DARK_CODE_BG = '#1E2534';
export const DARK_CODE_TEXT = '#D1D5DB';
export const DARK_INPUT_BG = '#1D2230';
export const DARK_ACCENT = '#0A59F7';
export const DARK_HL_BG = '#A16207';

/** ── 浅色语义色 ── */
export const LIGHT_PAGE = '#F1F3F5';
export const LIGHT_CARD = '#FFFFFF';
export const LIGHT_CARD_BORDER = '#14182431';
export const LIGHT_TEXT = '#182431';
// 次级文字：浅色下用实色（原 #99182431 在白底/页底仅 4.1:1，低于 4.5:1 无障碍对比度要求）
export const LIGHT_TEXT_SUB = '#55606E';
export const LIGHT_CHIP_BG = '#ECEFF3';
export const LIGHT_CHIP_TEXT = '#4B5563';
export const LIGHT_CODE_BG = '#F3F4F6';
export const LIGHT_CODE_TEXT = '#374151';
export const LIGHT_INPUT_BG = '#FFFFFF';
export const LIGHT_ACCENT = '#0A59F7';
export const LIGHT_HL_BG = '#FDE68A';

/** ── accent 强调色预设（M15 §1.12：6 预设 + 自定义） ── */
export interface AccentPreset {
  name: string;
  hex: string;
}
export const DEFAULT_ACCENT = '#0A59F7';
export const ACCENT_PRESETS: Array<AccentPreset> = [
  { name: 'Harmony', hex: '#0A59F7' },
  { name: 'Teal', hex: '#2FB8A6' },
  { name: 'Dusk', hex: '#8B7BFF' },
  { name: 'Aqua', hex: '#3FC7E8' },
  { name: 'Amber', hex: '#F59E0B' },
  { name: 'Slate', hex: '#7C8798' }
];

/** 派生 token 集（页面从 AppTheme 取） */
export interface DerivedTokens {
  accent: string;       // 强调色（深色下提亮一档，保证对比度）
  onAccent: string;     // accent 上的文字/图标色
  userBubbleBg: string; // 用户消息圆角条底（accent 低饱和叠页底）
  userBubbleFg: string; // 用户消息文字
  accentSoft: string;   // 选中态/磁贴等弱底
  particle: string;     // 粒子色
}

/** '#RRGGBB' → [r, g, b] */
export function rgbOf(hex: string): Array<number> {
  const h = hex.length >= 7 ? hex.substring(1, 7) : '888888';
  return [
    parseInt(h.substring(0, 2), 16),
    parseInt(h.substring(2, 4), 16),
    parseInt(h.substring(4, 6), 16)
  ];
}

/** alpha(0-1) + '#RRGGBB' → '#AARRGGBB' */
export function argb(hex: string, alpha: number): string {
  const a = Math.max(0, Math.min(255, Math.round(alpha * 255)));
  const h = hex.length >= 7 ? hex.substring(1, 7) : '888888';
  const as = a.toString(16).toUpperCase();
  return '#' + (as.length < 2 ? '0' + as : as) + h.toUpperCase();
}

/** top(alpha) 叠在 below 上 → 合成不透明色 */
export function over(below: string, top: string, alpha: number): string {
  const b = rgbOf(below);
  const t = rgbOf(top);
  const out: Array<number> = [0, 0, 0];
  for (let i = 0; i < 3; i++) {
    out[i] = Math.round(t[i] * alpha + b[i] * (1 - alpha));
  }
  const hx = (v: number): string => {
    const s = v.toString(16).toUpperCase();
    return s.length < 2 ? '0' + s : s;
  };
  return '#' + hx(out[0]) + hx(out[1]) + hx(out[2]);
}

/** 与白/黑混合（t>0 提亮，t<0 压暗），用于派生 accent 的明暗变体 */
export function shade(hex: string, t: number): string {
  return t >= 0 ? over(hex, '#FFFFFF', t) : over(hex, '#000000', -t);
}

/** 相对亮度判断（0.299R+0.587G+0.114B > 150 视为亮色 → 上面用深色字） */
export function isLightColor(hex: string): boolean {
  const c = rgbOf(hex);
  return c[0] * 0.299 + c[1] * 0.587 + c[2] * 0.114 > 150;
}

/** ── 对比度守卫（M225：适配华为无障碍/上架测试：标题与图标 ≥3:1，正文 ≥4.5:1） ── */

/** WCAG 相对亮度 */
function relLum(c: Array<number>): number {
  const f = (v: number): number => {
    const s = v / 255;
    return s <= 0.03928 ? s / 12.92 : Math.pow((s + 0.055) / 1.055, 2.4);
  };
  return 0.2126 * f(c[0]) + 0.7152 * f(c[1]) + 0.0722 * f(c[2]);
}

function hexNN(v: number): string {
  const s = Math.max(0, Math.min(255, Math.round(v))).toString(16).toUpperCase();
  return s.length < 2 ? '0' + s : s;
}

function rgbHex(c: Array<number>): string {
  return '#' + hexNN(c[0]) + hexNN(c[1]) + hexNN(c[2]);
}

/** 前景（可带 alpha）与不透明背景的对比度（alpha 先合成到背景上） */
export function contrastRatio(fg: string, bg: string): number {
  const f = rgbOf(fg);
  const b = rgbOf(bg);
  const h = fg.length >= 9 ? fg.substring(1, 3) : '';
  const a = h.length === 2 ? parseInt(h, 16) / 255 : 1;
  const c: Array<number> = [0, 0, 0];
  for (let i = 0; i < 3; i++) {
    c[i] = f[i] * a + b[i] * (1 - a);
  }
  const l1 = relLum(c);
  const l2 = relLum(b);
  return (Math.max(l1, l2) + 0.05) / (Math.min(l1, l2) + 0.05);
}

/**
 * 让 fg 在 bg 上至少达到 minRatio：浅底往黑压暗、深底往白提亮。
 * 已达标原样返回（统一成 #RRGGBB）；否则二分混合到刚好达标。
 */
export function ensureContrast(fg: string, bg: string, minRatio: number): string {
  if (!/^#[0-9A-Fa-f]{6}([0-9A-Fa-f]{2})?$/.test(fg)) {
    return fg;
  }
  if (contrastRatio(fg, bg) >= minRatio) {
    return fg.length === 7 ? fg.toUpperCase() : rgbHex(rgbOf(fg));
  }
  const base = rgbOf(fg);
  const toward = relLum(rgbOf(bg)) > 0.5 ? [0, 0, 0] : [255, 255, 255];
  const mix = (t: number): Array<number> => [
    base[0] + (toward[0] - base[0]) * t,
    base[1] + (toward[1] - base[1]) * t,
    base[2] + (toward[2] - base[2]) * t
  ];
  let lo = 0;
  let hi = 1;
  for (let i = 0; i < 22; i++) {
    const mid = (lo + hi) / 2;
    if (contrastRatio(rgbHex(mix(mid)), bg) >= minRatio) {
      hi = mid;
    } else {
      lo = mid;
    }
  }
  return rgbHex(mix(hi));
}

/** M15 §1.12：deriveTokens(accent, dark) —— 全 App 强调色语义层（M225 加对比度守卫） */
export function deriveTokens(accent: string, dark: boolean): DerivedTokens {
  const page = dark ? DARK_PAGE : LIGHT_PAGE;
  const card = dark ? DARK_CARD : LIGHT_CARD;
  const base = hexOk(accent) ? accent.toUpperCase() : DEFAULT_ACCENT;
  // 强调色同时当「文字/图标色」和「按钮底色」用：
  // ① 在页底 / 卡片上 ≥4.5:1；② 作底色时其上的 onAccent 文字 ≥4.5:1。
  let acc = ensureContrast(base, page, 4.5);
  acc = ensureContrast(acc, card, 4.5);
  let onAcc = contrastRatio('#FFFFFF', acc) >= contrastRatio('#0B1020', acc) ? '#FFFFFF' : '#0B1020';
  for (let i = 0; i < 2; i++) {
    if (contrastRatio(onAcc, acc) < 4.5) {
      acc = ensureContrast(acc, onAcc, 4.5);
      onAcc = contrastRatio('#FFFFFF', acc) >= contrastRatio('#0B1020', acc) ? '#FFFFFF' : '#0B1020';
    }
    acc = ensureContrast(acc, page, 4.5);
    acc = ensureContrast(acc, card, 4.5);
  }
  // 用户消息圆角条：accent 低饱和（深色 0.26 / 浅色 0.14 叠页底）；其上文字同样守 4.5:1
  const userBubbleBg = over(page, base, dark ? 0.26 : 0.14);
  const userBubbleFg = ensureContrast(dark ? '#E8ECF4' : '#182431', userBubbleBg, 4.5);
  return {
    accent: acc,
    onAccent: onAcc,
    userBubbleBg: userBubbleBg,
    userBubbleFg: userBubbleFg,
    accentSoft: over(dark ? DARK_CARD : LIGHT_CARD, base, dark ? 0.20 : 0.12),
    particle: acc
  } as DerivedTokens;
}

/** 校验 '#RRGGBB' 格式 */
export function hexOk(v: string): boolean {
  return /^#[0-9A-Fa-f]{6}$/.test(v);
}

/** ── 字号缩放因子（批D 第 2 项） ── */
export const FONT_SCALE_SMALL = 0.9;
export const FONT_SCALE_STANDARD = 1.0;
export const FONT_SCALE_LARGE = 1.15;
