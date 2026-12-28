import { replaceWithFade, PageNavParams, setNavDir } from '../common/PageNav';
import { AppTheme } from '../common/AppTheme';
import { VisualFx } from '../common/VisualFx';
import { Translucency } from '../common/Translucency';

/**
 * M35：悬浮式沉浸光感底部三键（连接 / 对话 / 设置）
 * 对齐 HarmonyOS 6 沉浸光感（API 26）：
 * - 背景通透：胶囊自身不铺不透明底色，直接挂系统 ImmersiveMaterial（THIN 档毛玻璃，背景透出）；
 * - 按压光效：材质开启 interactive（按压形变）+ lightEffect（触点光感，色随 accent）；
 * - 选中项用主题色 + 低饱和柔光底（半透明仍可见玻璃），未选中次级灰；
 * - 悬浮不贴边，底部避让手势条；不支持沉浸材质的设备回退半透明底 + 描边。
 */
@Component
export struct BottomTabs {
  @Prop active: string = 'chat';
  @Prop dark: boolean = false;
  @State pressed: string = '';   // M35：按压中的按键（自绘触点光感，叠加系统材质光效）
  /** M173：切换页签前的回调（连接页用它关掉系统自动填充，避免非登录跳转触发保存密码提示） */
  onBeforeSwitch: () => void = () => {};


  private nav(key: string): void {
    if (key === this.active) {
      return;
    }
    try {
      this.onBeforeSwitch();
    } catch (e) {
      // 忽略回调异常
    }
    // M173：等 enableAutoFill(false) 重新渲染生效后再跳转（同步跳转时系统仍按旧值弹「保存密码」）
    setTimeout(() => {
      this.goPage(key);
    }, 150);
  }

  private goPage(key: string): void {
    // M222：按页签左右位置定转场方向——目标在左 → 自左滑入，目标在右 → 自右滑入
    const order: Array<string> = ['connect', 'chat', 'settings'];
    const from = order.indexOf(this.active);
    const to = order.indexOf(key);
    setNavDir(to >= 0 && from >= 0 && to < from ? 'left' : 'right');
    // 顶层三页之间用 replaceUrl 切换（不堆返回栈，返回键行为与系统页签一致）
    if (key === 'connect') {
      replaceWithFade('pages/ConnectPage', { manual: true } as PageNavParams);
    } else if (key === 'settings') {
      replaceWithFade('pages/SettingsPage');
    } else {
      replaceWithFade('pages/SessionsPage');
    }
  }

  private isDark(): boolean {
    return this.dark;
  }

  private itemColor(key: string): string {
    // 选中主题色；未选中随主题（浅色玻璃用次级灰、深色玻璃用白）
    if (this.active === key) {
      return AppTheme.accent();
    }
    return this.isDark() ? '#E6FFFFFF' : AppTheme.textSub();
  }

  private selBg(): string {
    // 选中项：内嵌更深一档的半透明药丸（浅色=淡墨、深色=黑）
    return this.isDark() ? '#B3000000' : '#1F000000';
  }

  private fallbackBg(): string {
    return this.isDark() ? '#CC1E222D' : '#D9FFFFFF';
  }

  @Builder
  tabItem(key: string, icon: Resource, label: string) {
    Column({ space: 2 }) {
      SymbolGlyph(icon)
        .fontSize(22)
        .fontColor([this.itemColor(key)])
      Text(label)
        .fontSize(10.5 * AppTheme.fontScale())
        .fontWeight(this.active === key ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.itemColor(key))
    }
    .layoutWeight(1)
    .height(46)
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .borderRadius(23)
    .backgroundColor(this.active === key ? this.selBg()
      : (this.pressed === key ? '#40' + AppTheme.accent().substring(1) : Color.Transparent))
    .shadow(this.pressed === key
      ? { radius: 24, color: '#99' + AppTheme.accent().substring(1), offsetY: 0 }
      : (this.active === key
        ? { radius: 10, color: this.isDark() ? '#33000000' : '#14000000', offsetY: 0 }
        : { radius: 0, color: Color.Transparent, offsetY: 0 }))
    .animation({ duration: 180, curve: Curve.EaseOut })
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
    .onTouch((ev: TouchEvent) => {
      if (ev.type === TouchType.Down) {
        this.pressed = key;
      } else if (ev.type === TouchType.Up || ev.type === TouchType.Cancel) {
        this.pressed = '';
      }
    })
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
    .onClick(() => {
      this.pressed = '';
      this.nav(key);
    })
  }

  @Builder
  tabsContent() {
    this.tabItem('connect', $r('sys.symbol.link'), '连接')
    this.tabItem('chat', $r('sys.symbol.ellipsis_bubble'), '对话')
    this.tabItem('settings', $r('sys.symbol.gearshape'), '设置')
  }

  build() {
    // 外层只负责悬浮定位与底部避让；按钮是烟熏深色玻璃胶囊（对齐系统相册底栏观感）
    Column() {
      Row({ space: 4 }) {
        this.tabsContent()
      }
      .width('88%')
      .constraintSize({ maxWidth: 380 })
      .height(58)
      .padding({ left: 6, right: 6 })
      .alignItems(VerticalAlign.Center)
      .borderRadius(29)
      // M148：窗口透明——底栏底色/模糊随 设置-外观-窗口透明（glass 磨砂档 / clear 仅半透底不挂模糊）
      .backgroundColor(VisualFx.tabBg(this.isDark()))
      // M209：底部悬浮栏按沉浸光感规范挂 THIN 系统材质（不支持/clear 模式自动回退原底色+模糊）
      .systemMaterial(VisualFx.bottomMaterial())
      .backgroundBlurStyle(VisualFx.tabBlur(Translucency.current().material),
        { colorMode: this.isDark() ? ThemeColorMode.DARK : ThemeColorMode.LIGHT })
      .border({ width: 1, color: this.isDark() ? '#33FFFFFF' : '#80FFFFFF' })
      .shadow({ radius: 22, color: this.isDark() ? '#59000000' : '#26000000', offsetY: 6 })
    }
    .width('100%')
    .padding({ top: 4, bottom: this.sysBottom() + 8 })
    .alignItems(HorizontalAlign.Center)
    .backgroundColor(Color.Transparent)
    .hitTestBehavior(HitTestMode.Transparent)
  }

  private sysBottom(): number {
    const h = AppStorage.get<number>('navBarHeight');
    return h !== undefined ? h : 0;
  }
}
