import common from '@ohos.app.ability.common';

/**
 * 全局应用上下文寄存（EntryAbility.onCreate 里塞进来）。
 * 供无 UI 上下文的模块（AuthManager / ApiClient 等）读写 preferences、做后台自动重登。
 */
export class AppCtx {
  private static ctx: common.Context | null = null;

  static set(c: common.Context): void {
    AppCtx.ctx = c;
  }

  static get(): common.Context | null {
    return AppCtx.ctx;
  }
}
