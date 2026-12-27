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
export const LIGHT_TEXT_SUB = '#99182431';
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

/** M15 §1.12：deriveTokens(accent, dark) —— 全 App 强调色语义层 */
export function deriveTokens(accent: string, dark: boolean): DerivedTokens {
  const page = dark ? DARK_PAGE : LIGHT_PAGE;
  const base = hexOk(accent) ? accent.toUpperCase() : DEFAULT_ACCENT;
  // 深色底上 accent 提亮一档（对比度），浅色直接用 preset
  const acc = dark ? shade(base, 0.18) : base;
  return {
    accent: acc,
    // 强调色上的字：亮 accent（青/琥珀）上白字对比度不够，改深墨字（dsh-go 对比度守卫）
    onAccent: isLightColor(acc) ? '#0B1020' : '#FFFFFF',
    // 用户消息圆角条：accent 低饱和（深色 0.26 / 浅色 0.14 叠页底）
    userBubbleBg: over(page, base, dark ? 0.26 : 0.14),
    userBubbleFg: dark ? '#E8ECF4' : '#182431',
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
