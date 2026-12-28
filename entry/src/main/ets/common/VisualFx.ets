import { uiMaterial } from '@kit.ArkUI';
import { AppTheme } from './AppTheme';
import { Translucency, TranslucencyState } from './Translucency';

/**
 * 视效层（§1.10 沉浸光感 + 粒子）运行态：
 * - 设备材质探测 isImmersiveMaterialSupported()：支持 → 顶栏/弹窗用 ImmersiveMaterial；
 *   不支持 → 回退空材质（系统按全局 MaterialLevel 走 SMOOTH 档，防卡顿发热；SDK 无 setGlobal 级别 API，
 *   回退实现=不再挂系统材质，视觉退回普通顶栏）。
 * - M148 窗口透明（对照桌面端 设置-外观-窗口透明）：
 *     clear 透明模式：栏用「底色 + 透明度」纯色（intensity 越高越透）；
 *     glass 玻璃模式：栏挂 ImmersiveMaterial（磨砂质感 4 档 + 色调叠色）+ 淡出降低底色不透明度；
 *     scope=sidebar（仅导航栏）时顶栏保持不透明。
 * - 粒子开关 fx.particles（preferences，默认开）；粒子色两套 token（深色备案批D 启用）。
 */
export class VisualFx {
  private static immersiveSupported: boolean | null = null;

  /** 探测一次，全局复用 */
  static isImmersiveSupported(): boolean {
    if (VisualFx.immersiveSupported === null) {
      try {
        VisualFx.immersiveSupported = uiMaterial.isImmersiveMaterialSupported();
      } catch (e) {
        VisualFx.immersiveSupported = false;
      }
    }
    return VisualFx.immersiveSupported;
  }

  /** 磨砂质感（桌面四档）→ 系统 ImmersiveStyle */
  private static styleOf(material: string): uiMaterial.ImmersiveStyle {
    if (material === 'under-window') {
      return uiMaterial.ImmersiveStyle.THICK;
    }
    if (material === 'titlebar') {
      return uiMaterial.ImmersiveStyle.THIN;
    }
    if (material === 'header') {
      return uiMaterial.ImmersiveStyle.ULTRA_THIN;
    }
    return uiMaterial.ImmersiveStyle.REGULAR;
  }

  /** 磨砂质感 → 回退 BlurStyle（不支持沉浸材质的设备用） */
  static blurStyleOf(material: string): BlurStyle {
    if (material === 'under-window') {
      return BlurStyle.BACKGROUND_THICK;
    }
    if (material === 'titlebar') {
      return BlurStyle.BACKGROUND_THIN;
    }
    if (material === 'header') {
      return BlurStyle.Thin;
    }
    return BlurStyle.BACKGROUND_REGULAR;
  }

  /** '#RRGGBB' 叠不透明度 op(0..1) → '#AARRGGBB' */
  private static withAlpha(base: string, op: number): string {
    let a = Math.round(Math.max(0, Math.min(1, op)) * 255);
    let hex = base;
    if (hex.length === 9) {
      // 已带 alpha：相乘
      const oldA = parseInt(hex.substring(1, 3), 16);
      a = Math.round(oldA * Math.max(0, Math.min(1, op)));
      hex = '#' + hex.substring(3);
    }
    const h = a.toString(16).toUpperCase();
    return '#' + (h.length < 2 ? '0' + h : h) + hex.substring(1);
  }

  /**
   * 栏系统材质（M148）：
   * - clear 模式 / 不支持沉浸材质 / scope=sidebar 且是顶栏 → undefined
   * - glass：ImmersiveMaterial(磨砂档, 色调叠色)
   */
  static barMaterial(isTop: boolean = true): uiMaterial.Material | undefined {
    const s: TranslucencyState = Translucency.current();
    if (s.mode !== 'glass') {
      return undefined;
    }
    if (isTop && s.scope === 'sidebar') {
      return undefined;
    }
    if (!VisualFx.isImmersiveSupported()) {
      return undefined;
    }
    const tint = Translucency.tintAlpha();
    const color: string | undefined = tint > 0.01 ? VisualFx.withAlpha(AppTheme.pageBg(), tint) : undefined;
    return new uiMaterial.ImmersiveMaterial({
      style: VisualFx.styleOf(s.material),
      materialColor: color
    });
  }

  /**
   * M209：按华为《沉浸光感》场景规范补的两类材质（仅 glass 模式且设备支持时生效；否则 undefined → 回退普通底色/模糊）：
   * - 底部悬浮组件（底栏）：THIN
   * - 非常驻弹出层（＋菜单/模型/深度/审批/子代理抽屉等）：THICK
   * - 面积较大的居中弹出框/确认框：ultra=true → ULTRA_THICK，保证复杂内容可读性
   * 叠一层卡片底色（半透明）保证明暗主题文字对比度；不支持设备完全不挂材质。
   */
  static popupMaterial(ultra: boolean = false): uiMaterial.Material | undefined {
    const s: TranslucencyState = Translucency.current();
    if (s.mode !== 'glass') {
      return undefined;
    }
    if (!VisualFx.isImmersiveSupported()) {
      return undefined;
    }
    const base = AppTheme.cardBg();
    const color = ultra ? VisualFx.withAlpha(base, 0.78) : VisualFx.withAlpha(base, 0.62);
    return new uiMaterial.ImmersiveMaterial({
      style: ultra ? uiMaterial.ImmersiveStyle.ULTRA_THICK : uiMaterial.ImmersiveStyle.THICK,
      materialColor: color,
      applyShadow: true
    });
  }

  /** M209：底部悬浮栏系统材质（规范推荐 THIN）；不支持/clear 模式返回 undefined（保留原底色与模糊回退） */
  static bottomMaterial(): uiMaterial.Material | undefined {
    const s: TranslucencyState = Translucency.current();
    if (s.mode !== 'glass') {
      return undefined;
    }
    if (!VisualFx.isImmersiveSupported()) {
      return undefined;
    }
    const tint = Translucency.tintAlpha();
    const color: string | undefined = tint > 0.01 ? VisualFx.withAlpha(AppTheme.pageBg(), tint) : undefined;
    return new uiMaterial.ImmersiveMaterial({
      style: uiMaterial.ImmersiveStyle.THIN,
      materialColor: color
    });
  }

  /** 两色线性混合 t=0→a, t=1→b */
  private static mix(a: string, b: string, t: number): string {
    const pa = parseInt(a.substring(a.length - 6), 16);
    const pb = parseInt(b.substring(b.length - 6), 16);
    const ch = (sa: number, sb: number): string => {
      const va = (pa >> sa) & 255;
      const vb = (pb >> sb) & 255;
      const h = Math.round(va + (vb - va) * t).toString(16).toUpperCase();
      return h.length < 2 ? '0' + h : h;
    };
    return '#' + ch(16, 16) + ch(8, 8) + ch(0, 0);
  }

  /**
   * 栏底色（M148）：按窗口透明状态给底色叠不透明度；scope=sidebar 时顶栏保持原样。
   * glass 模式在不支持沉浸材质的设备上，用「底色↔页面底色」混合近似色调叠色（否则色调滑块没反应）。
   */
  static barBg(base: string, isTop: boolean = true): string {
    const s: TranslucencyState = Translucency.current();
    if (isTop && s.scope === 'sidebar') {
      return base;
    }
    let c = base;
    if (s.mode === 'glass') {
      // 色调：不论设备是否支持沉浸材质，都把底色向页面底色混合 tintAlpha 比例（保证滑块有可见反馈）
      const t = Math.min(1, Translucency.tintAlpha() * 1.6);
      c = VisualFx.mix(base, AppTheme.pageBg(), t);
    }
    return VisualFx.withAlpha(c, Translucency.barOpacity());
  }

  /** 栏模糊（M148）：glass 按磨砂档给 BlurStyle，clear 不模糊 */
  static barBlur(isTop: boolean = true): BlurStyle {
    const s: TranslucencyState = Translucency.current();
    if (s.mode !== 'glass') {
      return BlurStyle.NONE;
    }
    if (isTop && s.scope === 'sidebar') {
      return BlurStyle.NONE;
    }
    return VisualFx.blurStyleOf(s.material);
  }

  /** 悬浮底部导航栏（底栏）底色与模糊（M148）：clear 不挂模糊仅撤底，glass 按磨砂档模糊 */
  static tabBg(dark: boolean): string {
    const s: TranslucencyState = Translucency.current();
    const base = dark ? '#9910141E' : '#B3FFFFFF';
    return VisualFx.withAlpha(base, Translucency.barOpacity());
  }

  static tabBlur(material: string): BlurStyle {
    const s: TranslucencyState = Translucency.current();
    if (s.mode !== 'glass') {
      return BlurStyle.NONE;
    }
    return VisualFx.blurStyleOf(material);
  }

  /** 粒子主题色（M15 §1.12：随 accent 派生） */
  static fxColor(): string {
    return AppTheme.accent();
  }
}
