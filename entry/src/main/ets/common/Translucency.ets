import common from '@ohos.app.ability.common';
import { getTranslucency, setTranslucency } from './Prefs';

/**
 * M148：窗口透明（对照桌面端 设置-外观-窗口透明，逻辑照搬、参数名对齐）：
 * - mode: 'clear'（透明：一个「透明度」强度）| 'glass'（玻璃：色调/淡出/磨砂质感/应用范围四项）
 * - intensity: 0..100  clear=透明度；glass=色调（叠色浓度）
 * - fade: 0..100       glass=淡出（栏整体不透明度随 fade 降低）
 * - material: 'under-window'(深邃)|'popover'(柔和)|'titlebar'(明亮)|'header'(透亮)  —— 对应桌面四档磨砂
 * - scope: 'window'(整个窗口：顶栏+底栏都透) | 'sidebar'(仅导航栏：顶栏保持不透明)
 * 持久化：Prefs 'fx.translucency'（JSON 字符串）。
 */
export interface TranslucencyState {
  mode: string;
  intensity: number;
  fade: number;
  material: string;
  scope: string;
}

export class Translucency {
  private static state: TranslucencyState = Translucency.defaults();

  static defaults(): TranslucencyState {
    return { mode: 'glass', intensity: 30, fade: 20, material: 'popover', scope: 'window' } as TranslucencyState;
  }

  static current(): TranslucencyState {
    return Translucency.state;
  }

  private static clamp(n: number): number {
    if (n < 0) {
      return 0;
    }
    return n > 100 ? 100 : Math.round(n);
  }

  static async load(ctx: common.Context): Promise<void> {
    const raw = await getTranslucency(ctx);
    const st = Translucency.defaults();
    if (raw.length > 0) {
      try {
        const o = JSON.parse(raw) as Record<string, Object>;
        if (typeof o['mode'] === 'string') {
          st.mode = o['mode'] as string;
        }
        if (typeof o['intensity'] === 'number') {
          st.intensity = Translucency.clamp(o['intensity'] as number);
        }
        if (typeof o['fade'] === 'number') {
          st.fade = Translucency.clamp(o['fade'] as number);
        }
        if (typeof o['material'] === 'string') {
          st.material = o['material'] as string;
        }
        if (typeof o['scope'] === 'string') {
          st.scope = o['scope'] as string;
        }
      } catch (e) {
        // 坏 JSON 用默认
      }
    }
    Translucency.state = st;
  }

  private static async persist(ctx: common.Context): Promise<void> {
    await setTranslucency(ctx, JSON.stringify(Translucency.state));
  }

  static async setMode(ctx: common.Context, v: string): Promise<void> {
    Translucency.state.mode = v;
    await Translucency.persist(ctx);
  }

  static async setIntensity(ctx: common.Context, v: number): Promise<void> {
    Translucency.state.intensity = Translucency.clamp(v);
    await Translucency.persist(ctx);
  }

  static async setFade(ctx: common.Context, v: number): Promise<void> {
    Translucency.state.fade = Translucency.clamp(v);
    await Translucency.persist(ctx);
  }

  static async setMaterial(ctx: common.Context, v: string): Promise<void> {
    Translucency.state.material = v;
    await Translucency.persist(ctx);
  }

  static async setScope(ctx: common.Context, v: string): Promise<void> {
    Translucency.state.scope = v;
    await Translucency.persist(ctx);
  }

  /** 栏底不透明度 0..1（1=不透明）。clear：透明度越高越透；glass：淡出越高越透 */
  static barOpacity(): number {
    const s = Translucency.state;
    if (s.mode === 'clear') {
      return 1 - 0.92 * s.intensity / 100;
    }
    return 1 - 0.70 * s.fade / 100;
  }

  /** 玻璃叠色浓度 0..1（只 glass 用） */
  static tintAlpha(): number {
    const s = Translucency.state;
    if (s.mode !== 'glass') {
      return 0;
    }
    return 0.55 * s.intensity / 100;
  }
}
