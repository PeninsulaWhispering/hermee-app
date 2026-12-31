import common from '@ohos.app.ability.common';
import { VisualFx } from '../common/VisualFx';
import router from '@ohos.router';
import promptAction from '@ohos.promptAction';
import { AppTheme } from '../common/AppTheme';
import { getServer, getCookie, getDefaultEffort, setDefaultEffort } from '../common/Prefs';
import { ApiClient, ModelOption, FallbackEntry, ModelConfigState, ModelSetResult } from '../net/HttpClient';
import { curves } from '@kit.ArkUI';
import { navEnterPushX, navExitPushX, navEnterPopX, navExitPopX, screenWidthVp } from '../common/PageNav';

/** 新会话默认思考深度选项（''=跟随模型默认；canonical reasoning 不含 none，「关闭」由会话内胶囊控制） */
const DEFAULT_EFFORTS: Array<string> = ['', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max', 'ultra'] as Array<string>;

function effortLabelOf(v: string): string {
  if (v.length === 0) {
    return '跟随模型默认';
  }
  if (v === 'minimal') {
    return '极低';
  }
  if (v === 'low') {
    return '低';
  }
  if (v === 'medium') {
    return '中';
  }
  if (v === 'high') {
    return '高';
  }
  if (v === 'xhigh') {
    return '超高';
  }
  if (v === 'max') {
    return '最高';
  }
  if (v === 'ultra') {
    return '极致';
  }
  return v;
}

/** M135：模型设置选择器的行 */
interface PickerRow {
  key: string;
  kind: string;      // 'head' | 'opt'
  label: string;
  sub: string;
  opt: ModelOption | null;
}

/**
 * M135：模型设置页——照桌面端 设置 → 模型（app/settings/model-settings.tsx + fallback-models-field.tsx）：
 * 主模型（全局默认，POST /api/model/set scope=main，写入 config.yaml，从下一条新会话生效）
 * 备用模型链（fallback_providers，按顺序在主模型失败时尝试；PUT /api/config 深合并保存）。
 */
@Entry
@Component
struct ModelSettingsPage {
  @State dark: boolean = AppTheme.isDark();
  @State fontScale: number = 1.0;
  @State acc: string = AppTheme.accent();
  @State loading: boolean = true;
  @State errText: string = '';
  @State mainModel: string = '';
  @State defaultEffort: string = '';
  @State effortOpen: boolean = false;
  @State fallbacks: Array<FallbackEntry> = [];
  @State options: Array<ModelOption> = [];
  @State saving: boolean = false;
  // 选择器
  @State pickerOpen: boolean = false;
  @State pickerMode: string = '';   // 'main' | 'fallback'
  @State pickerQuery: string = '';
  // M136：两级选择（照桌面端 model-select：先选提供商，再选模型）
  @State pickerStep: string = 'provider';   // 'provider' | 'model'
  @State pickerProv: string = '';
  @State pickerProvName: string = '';
  // 选择守卫确认
  @State confirmOpen: boolean = false;
  @State confirmTitle: string = '';
  @State confirmMsg: string = '';
  private pendingOpt: ModelOption | null = null;
  private client: ApiClient | null = null;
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
    await AppTheme.load(this.ctx!);
    this.dark = AppTheme.isDark();
    this.fontScale = AppTheme.fontScale();
    this.acc = AppTheme.accent();
    const server = await getServer(this.ctx!);
    const cookie = await getCookie(this.ctx!);
    this.client = new ApiClient(server, cookie);
    try {
      this.defaultEffort = await getDefaultEffort(this.ctx!);
    } catch (e) {
      this.defaultEffort = '';
    }
    await this.loadAll();
  }

  private async pickDefaultEffort(v: string): Promise<void> {
    this.effortOpen = false;
    try {
      await setDefaultEffort(this.ctx!, v);
      this.defaultEffort = v;
      promptAction.showToast({ message: '新会话默认思考深度：' + effortLabelOf(v), duration: 2000 });
    } catch (e) {
      const err = e as Error;
      promptAction.showToast({ message: '保存失败: ' + err.message, duration: 3000 });
    }
  }

  private async loadAll(): Promise<void> {
    if (this.client === null) {
      return;
    }
    this.loading = true;
    this.errText = '';
    try {
      const cfg: ModelConfigState = await this.client.modelConfig();
      this.mainModel = cfg.main;
      this.fallbacks = cfg.fallbacks;
      if (this.options.length === 0) {
        this.options = await this.client.modelOptions();
      }
    } catch (e) {
      const err = e as Error;
      this.errText = err.message;
    } finally {
      this.loading = false;
    }
  }

  private cMain(): string {
    return this.dark ? '#F3F4F6' : '#182431';
  }

  private cSub(): string {
    return this.dark ? '#99EBEEF5' : '#55606E';
  }

  private cCard(): string {
    return this.dark ? '#1A1C22' : '#FFFFFF';
  }

  private cBorder(): string {
    return this.dark ? '#2A3242' : '#14182431';
  }

  private sysTop(): number {
    const h = AppStorage.get<number>('statusBarHeight');
    return h !== undefined ? h : 0;
  }

  private sysBottom(): number {
    const h = AppStorage.get<number>('navBarHeight');
    return h !== undefined ? h : 0;
  }

  private modelTitle(id: string): string {
    const parts = id.replace(/_/g, '-').split('-');
    const out: Array<string> = [];
    for (const p of parts) {
      if (p.length === 0) {
        continue;
      }
      const c = p.charAt(0);
      const up = c.toUpperCase();
      out.push(c === up ? p : up + p.substring(1));
    }
    return out.length > 0 ? out.join(' ') : id;
  }

  /** provider slug → 展示名（未知原样） */
  private provName(slug: string): string {
    for (const o of this.options) {
      if (o.provider === slug && o.providerName.length > 0) {
        return o.providerName;
      }
    }
    return slug;
  }

  /** M136：第一级=提供商列表；第二级=该提供商的模型列表（仍支持搜索） */
  private pickerRows(): Array<PickerRow> {
    const out: Array<PickerRow> = [];
    const q = this.pickerQuery.trim().toLowerCase();
    if (this.pickerStep === 'provider') {
      const slugs: Array<string> = [];
      for (const o of this.options) {
        const hit = q.length === 0 || o.providerName.toLowerCase().indexOf(q) >= 0
          || o.provider.toLowerCase().indexOf(q) >= 0;
        if (hit && slugs.indexOf(o.provider) < 0) {
          slugs.push(o.provider);
        }
      }
      for (const sl of slugs) {
        let name = sl;
        let cnt = 0;
        for (const o of this.options) {
          if (o.provider === sl) {
            name = o.providerName.length > 0 ? o.providerName : sl;
            cnt++;
          }
        }
        out.push({
          key: 'p|' + sl + '|' + cnt,
          kind: 'prov',
          label: name,
          sub: cnt + ' 个模型',
          opt: null
        } as PickerRow);
      }
      return out;
    }
    for (const o of this.options) {
      if (o.provider !== this.pickerProv) {
        continue;
      }
      const hit = q.length === 0 || o.model.toLowerCase().indexOf(q) >= 0;
      if (!hit) {
        continue;
      }
      const isCur = o.model === this.mainModel;
      out.push({
        key: 'o|' + o.provider + '/' + o.model + (isCur ? 'c' : '-') + (o.free ? 'f' : '-'),
        kind: 'opt',
        label: this.modelTitle(o.model),
        sub: isCur ? '当前' : (o.free ? '免费' : ''),
        opt: o
      } as PickerRow);
    }
    return out;
  }

  private openPicker(mode: string): void {
    this.pickerMode = mode;
    this.pickerQuery = '';
    this.pickerStep = 'provider';
    this.pickerProv = '';
    this.pickerProvName = '';
    this.pickerOpen = true;
  }

  /** M136：进入某提供商的模型列表 */
  private openProvider(slug: string, name: string): void {
    this.pickerProv = slug;
    this.pickerProvName = name;
    this.pickerStep = 'model';
    this.pickerQuery = '';
  }

  /** 主模型：POST /api/model/set scope=main；守卫 confirm_required 时弹确认再带 confirm_expensive_model 重发 */
  private async setMain(opt: ModelOption, confirmed: boolean): Promise<void> {
    if (this.client === null) {
      return;
    }
    if (this.saving) {
      return;
    }
    this.saving = true;
    try {
      const r: ModelSetResult = await this.client.modelSetResult(opt.provider, opt.model, confirmed);
      if (r.confirmRequired && !confirmed) {
        this.pendingOpt = opt;
        this.confirmTitle = '切换到 ' + this.modelTitle(opt.model) + '？';
        this.confirmMsg = r.confirmMessage.length > 0 ? r.confirmMessage : '此模型切换需要确认。';
        this.confirmOpen = true;
        return;
      }
      if (!r.ok) {
        promptAction.showToast({ message: '保存失败: ' + r.error, duration: 3000 });
        return;
      }
      this.pickerOpen = false;
      await this.loadAll();
      promptAction.showToast({ message: '主模型已设为 ' + opt.model + '，从下一条新会话开始生效', duration: 2500 });
    } catch (e) {
      const err = e as Error;
      promptAction.showToast({ message: '保存失败: ' + err.message, duration: 3000 });
    } finally {
      this.saving = false;
    }
  }

  private async confirmMainSwitch(): Promise<void> {
    this.confirmOpen = false;
    const o = this.pendingOpt;
    this.pendingOpt = null;
    if (o === null) {
      return;
    }
    await this.setMain(o, true);
  }

  private cancelMainSwitch(): void {
    this.confirmOpen = false;
    this.pendingOpt = null;
    promptAction.showToast({ message: '已保留当前主模型', duration: 1600 });
  }

  /** 备用模型链整理：去掉 provider/model 同时为空的条目 */
  private cleanFallbacks(list: Array<FallbackEntry>): Array<FallbackEntry> {
    const out: Array<FallbackEntry> = [];
    for (const f of list) {
      if (f.provider.length > 0 && f.model.length > 0) {
        out.push(f);
      }
    }
    return out;
  }

  private async saveFallbacks(next: Array<FallbackEntry>): Promise<void> {
    if (this.client === null) {
      return;
    }
    const clean = this.cleanFallbacks(next);
    const payload: Array<Object> = [];
    for (const f of clean) {
      const rec: Record<string, Object> = {};
      rec['provider'] = f.provider;
      rec['model'] = f.model;
      payload.push(rec);
    }
    const partial: Record<string, Object> = {};
    partial['fallback_providers'] = payload;
    try {
      await this.client.configPut(partial);
      this.fallbacks = clean;
      promptAction.showToast({ message: '备用模型已保存', duration: 1600 });
    } catch (e) {
      const err = e as Error;
      promptAction.showToast({ message: '保存失败: ' + err.message, duration: 3000 });
    }
  }

  private addFallback(opt: ModelOption): void {
    const next: Array<FallbackEntry> = [];
    for (const f of this.fallbacks) {
      next.push(f);
    }
    let dup = false;
    for (const f of next) {
      if (f.provider === opt.provider && f.model === opt.model) {
        dup = true;
      }
    }
    if (dup) {
      promptAction.showToast({ message: '已在备用链中', duration: 1600 });
      this.pickerOpen = false;
      return;
    }
    next.push({ provider: opt.provider, model: opt.model } as FallbackEntry);
    this.pickerOpen = false;
    this.saveFallbacks(next);
  }

  private removeFallback(idx: number): void {
    if (idx < 0 || idx >= this.fallbacks.length) {
      return;
    }
    const next: Array<FallbackEntry> = [];
    for (let i = 0; i < this.fallbacks.length; i++) {
      if (i !== idx) {
        next.push(this.fallbacks[i]);
      }
    }
    this.saveFallbacks(next);
  }

  private moveFallback(idx: number, dir: number): void {
    const j = idx + dir;
    if (idx < 0 || j < 0 || idx >= this.fallbacks.length || j >= this.fallbacks.length) {
      return;
    }
    const next: Array<FallbackEntry> = [];
    for (const f of this.fallbacks) {
      next.push(f);
    }
    const tmp = next[idx];
    next[idx] = next[j];
    next[j] = tmp;
    this.saveFallbacks(next);
  }

  @Builder
  pickerSheet() {
    Column() {
      Column() {
        Row() {
          Column().width(36).height(4).borderRadius(2)
            .backgroundColor(this.dark ? '#4B5563' : '#D1D5DB')
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .padding({ top: 8, bottom: 2 })
        Row({ space: 2 }) {
          if (this.pickerStep === 'model') {
            Row() {
              SymbolGlyph($r('sys.symbol.chevron_left')).fontSize(18).fontColor([this.cSub()])
            }
            .width(32).height(36).justifyContent(FlexAlign.Center)
            .accessibilityText('返回')
            .accessibilityGroup(true)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
            .onClick(() => {
              this.pickerStep = 'provider';
              this.pickerQuery = '';
            })
          }
          Column({ space: 1 }) {
            Text(this.pickerMode === 'main' ? '选择主模型' : '添加备用模型')
              .fontSize(16 * this.fontScale).fontWeight(FontWeight.Bold).fontColor(this.cMain())
            Text(this.pickerStep === 'provider' ? '第 1 步：选择提供商'
              : '第 2 步：' + this.pickerProvName + ' 的模型')
              .fontSize(11.5 * this.fontScale).fontColor(this.cSub())
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          Row() {
            SymbolGlyph($r('sys.symbol.xmark')).accessibilityText('关闭').fontSize(18).fontColor([this.cSub()])
          }
          .width(36).height(36).justifyContent(FlexAlign.Center)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          .onClick(() => {
            this.pickerOpen = false;
          })
        }
        .width('100%')
        .padding({ left: 4, right: 0, top: 2, bottom: 4 })
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.magnifyingglass')).fontSize(15).fontColor([this.cSub()])
          TextInput({ text: $$this.pickerQuery, placeholder: this.pickerStep === 'provider' ? '搜索提供商' : '搜索模型' })
            .fontSize(14 * this.fontScale)
            .fontColor(this.cMain())
            .placeholderColor(this.cSub())
            .backgroundColor(Color.Transparent)
            .padding({ left: 0, right: 0 })
            .height(36)
            .layoutWeight(1)
        }
        .width('100%')
        .padding({ left: 12, right: 12 })
        .borderRadius(12)
        .backgroundColor(this.dark ? '#232838' : '#F1F3F7')
        .border({ width: 1, color: this.dark ? '#2E3546' : '#E3E7EE' })
        .alignItems(VerticalAlign.Center)
        .margin({ bottom: 6 })
        List({ space: 0 }) {
          ForEach(this.pickerRows(), (r: PickerRow) => {
            ListItem() {
              if (r.kind === 'prov') {
                Row({ space: 8 }) {
                  Text(r.label)
                    .fontSize(14.5 * this.fontScale)
                    .fontColor(this.cMain())
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)
                  Text(r.sub)
                    .fontSize(11.5 * this.fontScale)
                    .fontColor(this.cSub())
                  SymbolGlyph($r('sys.symbol.chevron_right'))
                    .fontSize(14)
                    .fontColor([this.cSub()])
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)
                .padding({ left: 10, right: 8, top: 14, bottom: 14 })
                .borderRadius(10)
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
                .onClick(() => {
                  // 提供商 slug：从 options 反查（PickerRow 只带了展示名）
                  let slug = '';
                  for (const o of this.options) {
                    if (o.providerName === r.label || o.provider === r.label) {
                      slug = o.provider;
                      break;
                    }
                  }
                  this.openProvider(slug, r.label);
                })
              } else {
                Row({ space: 8 }) {
                  Text(r.label)
                    .fontSize(14.5 * this.fontScale)
                    .fontColor(this.cMain())
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)
                  if (r.sub.length > 0) {
                    Text(r.sub)
                      .fontSize(10.5 * this.fontScale)
                      .fontColor(this.dark ? '#34D399' : '#1E7A52')
                      .padding({ left: 5, right: 5, top: 2, bottom: 2 })
                      .borderRadius(5)
                      .border({ width: 1, color: '#2F9E6E66' })
                  }
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)
                .padding({ left: 10, right: 8, top: 11, bottom: 11 })
                .borderRadius(10)
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
                .onClick(() => {
                  if (r.opt === null) {
                    return;
                  }
                  const o = r.opt as ModelOption;
                  if (this.pickerMode === 'main') {
                    this.setMain(o, false);
                  } else {
                    this.addFallback(o);
                  }
                })
              }
            }
          }, (r: PickerRow) => r.key)
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .constraintSize({ maxHeight: '82%' })
      .padding({ left: 14, right: 14, top: 2, bottom: this.sysBottom() + 12 })
      .borderRadius({ topLeft: 20, topRight: 20 })
      .backgroundColor(this.dark ? '#1A1C22' : '#FFFFFF')
      .systemMaterial(VisualFx.popupMaterial())
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
      .onClick(() => {
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#00000066')
    .justifyContent(FlexAlign.End)
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
    .onClick(() => {
      this.pickerOpen = false;
    })
    .transition(TransitionEffect.OPACITY.animation({ duration: 320, curve: curves.springMotion(0.32, 0.85) }))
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
    Stack({ alignContent: Alignment.Center }) {
      Column() {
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
          Text('模型设置')
            .fontSize(22 * this.fontScale)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.cMain())
            .layoutWeight(1)
          if (this.loading) {
            LoadingProgress().width(20).height(20)
          } else {
            Row() {
              SymbolGlyph($r('sys.symbol.arrow_clockwise'))
                .fontSize(18)
                .fontColor([this.cSub()])
            }
            .width(40)
            .height(40)
            .justifyContent(FlexAlign.Center)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
            .onClick(() => {
              this.loadAll();
            })
          }
        }
        .width('100%')
        .padding({ left: 10, right: 8, top: this.sysTop() + 6, bottom: 6 })
        .alignItems(VerticalAlign.Center)

        Scroll() {
          Column() {
            if (this.errText.length > 0) {
              Column({ space: 8 }) {
                Text('模型设置读取失败').fontSize(14 * this.fontScale).fontColor(this.cMain())
                Text(this.errText).fontSize(12 * this.fontScale).fontColor(this.cSub())
                Text('重试')
                  .fontSize(13 * this.fontScale)
                  .fontColor(this.acc)
                  .padding({ top: 6, bottom: 6 })
                  .onClick(() => {
                    this.loadAll();
                  })
              }
              .width('100%')
              .padding(16)
              .borderRadius(18)
              .backgroundColor(this.cCard())
              .border({ width: 1, color: this.cBorder() })
            } else {
              // 主模型
              Column({ space: 8 }) {
                Text('主模型').fontSize(15 * this.fontScale).fontWeight(FontWeight.Bold)
                  .fontColor(this.cMain()).width('100%')
                Row() {
                  Column({ space: 2 }) {
                    Text(this.mainModel.length > 0 ? this.modelTitle(this.mainModel) : '未设置')
                      .fontSize(15 * this.fontScale)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.cMain())
                    Text(this.mainModel.length > 0 ? this.mainModel : '全局默认模型')
                      .fontSize(11.5 * this.fontScale)
                      .fontColor(this.cSub())
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                  Text('更改')
                    .fontSize(13.5 * this.fontScale)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.acc)
                    .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                    .borderRadius(18)
                    .backgroundColor(this.dark ? '#22333A' : '#E3F3F0')
                    .onClick(() => {
                      this.openPicker('main');
                    })
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)
                Text('新会话默认使用的模型；保存后写入服务器配置，从下一条新会话开始生效（当前已打开的会话不受影响）')
                  .fontSize(11 * this.fontScale)
                  .fontColor(this.cSub())
                  .lineHeight(17)
                  .width('100%')
              }
              .alignItems(HorizontalAlign.Start)
              .padding(16)
              .borderRadius(18)
              .backgroundColor(this.cCard())
              .border({ width: 1, color: this.cBorder() })
              .width('100%')
              .margin({ bottom: 12 })

              // 思考深度（新会话默认；存本机，创建会话时作为 reasoning 覆盖）
              Column({ space: 8 }) {
                Row() {
                  Column({ space: 2 }) {
                    Text('思考深度').fontSize(15 * this.fontScale).fontWeight(FontWeight.Bold)
                      .fontColor(this.cMain())
                    Text('新会话默认档：' + effortLabelOf(this.defaultEffort))
                      .fontSize(11.5 * this.fontScale)
                      .fontColor(this.cSub())
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                  Text(this.effortOpen ? '▴' : '▾')
                    .fontSize(14 * this.fontScale)
                    .fontColor(this.cSub())
                    .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                }
                .width('100%')
                .onClick(() => {
                  this.effortOpen = !this.effortOpen;
                })

                if (this.effortOpen) {
                  Column({ space: 2 }) {
                    ForEach(DEFAULT_EFFORTS, (ev: string) => {
                      Row() {
                        Text(effortLabelOf(ev))
                          .fontSize(14 * this.fontScale)
                          .fontColor(this.defaultEffort === ev ? this.acc : this.cMain())
                          .layoutWeight(1)
                        if (this.defaultEffort === ev) {
                          Text('✓').fontSize(14 * this.fontScale).fontColor(this.acc)
                        }
                      }
                      .width('100%')
                      .padding({ left: 10, right: 10, top: 9, bottom: 9 })
                      .borderRadius(10)
                      .backgroundColor(this.defaultEffort === ev ? (this.dark ? '#22333A' : '#E3F3F0') : Color.Transparent)
                      .onClick(() => {
                        this.pickDefaultEffort(ev);
                      })
                    }, (ev: string) => ev)
                  }
                  .width('100%')
                  .transition(TransitionEffect.OPACITY.animation({ duration: 240, curve: curves.springMotion(0.3, 0.9) }))
                }

                Text('新会话默认使用的思考深度档（极低～极致）；「跟随模型默认」时沿用上次会话内胶囊选择的档位')
                  .fontSize(11.5 * this.fontScale)
                  .fontColor(this.cSub())
              }
              .alignItems(HorizontalAlign.Start)
              .width('100%')
              .padding(16)
              .borderRadius(18)
              .backgroundColor(this.cCard())
              .border({ width: 1, color: this.cBorder() })
              .margin({ bottom: 12 })

              // 备用模型链
              Column({ space: 8 }) {
                Row() {
                  Text('备用模型').fontSize(15 * this.fontScale).fontWeight(FontWeight.Bold)
                    .fontColor(this.cMain()).layoutWeight(1)
                  Text(this.fallbacks.length + ' 个')
                    .fontSize(12 * this.fontScale)
                    .fontColor(this.cSub())
                }
                .width('100%')
                Text('主模型调用失败时按顺序尝试的模型链（fallback_providers）')
                  .fontSize(11 * this.fontScale)
                  .fontColor(this.cSub())
                  .width('100%')
                if (this.fallbacks.length === 0) {
                  Text('还没有备用模型')
                    .fontSize(12.5 * this.fontScale)
                    .fontColor(this.cSub())
                    .padding({ top: 6, bottom: 6 })
                    .width('100%')
                }
                ForEach(this.fallbacks, (f: FallbackEntry, idx: number) => {
                  Row({ space: 8 }) {
                    Text((idx + 1) + '.')
                      .fontSize(13 * this.fontScale)
                      .fontColor(this.cSub())
                      .width(20)
                    Column({ space: 2 }) {
                      Text(this.modelTitle(f.model))
                        .fontSize(14 * this.fontScale)
                        .fontColor(this.cMain())
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text(this.provName(f.provider) + ' · ' + f.provider)
                        .fontSize(11 * this.fontScale)
                        .fontColor(this.cSub())
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)
                    Row({ space: 2 }) {
                      Text('↑')
                        .fontSize(15 * this.fontScale)
                        .fontColor(idx > 0 ? this.cSub() : (this.dark ? '#8B93A3' : '#6B7280'))
                        .padding({ left: 6, right: 6, top: 6, bottom: 6 })
                        .onClick(() => {
                          this.moveFallback(idx, -1);
                        })
                      Text('↓')
                        .fontSize(15 * this.fontScale)
                        .fontColor(idx < this.fallbacks.length - 1 ? this.cSub() : (this.dark ? '#8B93A3' : '#6B7280'))
                        .padding({ left: 6, right: 6, top: 6, bottom: 6 })
                        .onClick(() => {
                          this.moveFallback(idx, 1);
                        })
                      Text('✕')
                        .fontSize(13 * this.fontScale)
                        .fontColor(this.dark ? '#F87171' : '#B42318')
                        .padding({ left: 6, right: 6, top: 6, bottom: 6 })
                        .onClick(() => {
                          this.removeFallback(idx);
                        })
                    }
                    .alignItems(VerticalAlign.Center)
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)
                  .padding({ top: 8, bottom: 8 })
                  .border({ width: { top: 1 }, color: this.cBorder() })
                }, (f: FallbackEntry, idx: number) => idx + ':' + f.provider + '/' + f.model)
                Row({ space: 6 }) {
                  SymbolGlyph($r('sys.symbol.plus'))
                    .fontSize(15)
                    .fontColor([this.acc])
                  Text('添加备用模型')
                    .fontSize(13.5 * this.fontScale)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.acc)
                }
                .width('100%')
                .justifyContent(FlexAlign.Center)
                .padding({ top: 11, bottom: 11 })
                .borderRadius(12)
                .backgroundColor(this.dark ? '#22333A' : '#E3F3F0')
                .margin({ top: 4 })
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
                .onClick(() => {
                  this.openPicker('fallback');
                })
              }
              .alignItems(HorizontalAlign.Start)
              .padding(16)
              .borderRadius(18)
              .backgroundColor(this.cCard())
              .border({ width: 1, color: this.cBorder() })
              .width('100%')
              .margin({ bottom: 12 })
            }
          }
          .padding({ left: 12, right: 12, top: 6, bottom: 24 + this.sysBottom() })
          .width('100%')
          .constraintSize({ maxWidth: 640 })
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .layoutWeight(1)
        .align(Alignment.Top)
        .edgeEffect(EdgeEffect.Spring)
      }
      .width('100%')
      .height('100%')

      if (this.pickerOpen) {
        this.pickerSheet()
      }

      if (this.confirmOpen) {
        Column() {
          Column({ space: 10 }) {
            Text(this.confirmTitle)
              .fontSize(16 * this.fontScale)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.cMain())
              .width('100%')
            Text(this.confirmMsg)
              .fontSize(13.5 * this.fontScale)
              .fontColor(this.cSub())
              .lineHeight(20 * this.fontScale)
              .width('100%')
            Row({ space: 10 }) {
              Text('保留当前模型')
                .fontSize(14 * this.fontScale)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.cMain())
                .textAlign(TextAlign.Center)
                .padding({ top: 11, bottom: 11 })
                .layoutWeight(1)
                .borderRadius(12)
                .backgroundColor(this.dark ? '#232838' : '#F1F3F7')
                .onClick(() => {
                  this.cancelMainSwitch();
                })
              Text('仍然切换')
                .fontSize(14 * this.fontScale)
                .fontWeight(FontWeight.Medium)
                .fontColor(AppTheme.onAccent())
                .textAlign(TextAlign.Center)
                .padding({ top: 11, bottom: 11 })
                .layoutWeight(1)
                .borderRadius(12)
                .backgroundColor(this.acc)
                .onClick(() => {
                  this.confirmMainSwitch();
                })
            }
            .width('100%')
            .margin({ top: 6 })
          }
          .padding(18)
          .borderRadius(18)
          .backgroundColor(this.cCard())
          .systemMaterial(VisualFx.popupMaterial(true))
          .width('86%')
          .constraintSize({ maxWidth: 420 })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          .onClick(() => {
          })
        }
        .width('100%')
        .height('100%')
        .backgroundColor('#00000066')
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
        .onClick(() => {
          this.cancelMainSwitch();
        })
        .transition(TransitionEffect.OPACITY.animation({ duration: 320, curve: curves.springMotion(0.32, 0.85) }))
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.dark ? '#0B0C0F' : '#F1F3F5')
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}
