import common from '@ohos.app.ability.common';
import router from '@ohos.router';
import promptAction from '@ohos.promptAction';
import { AppTheme } from '../common/AppTheme';
import { VisualFx } from '../common/VisualFx';
import { getServer, getCookie } from '../common/Prefs';
import { ApiClient, CronJob, CronRun, CronTarget } from '../net/HttpClient';
import { curves } from '@kit.ArkUI';
import { navEnterPushX, navExitPushX, navEnterPopX, navExitPopX, screenWidthVp } from '../common/PageNav';

/**
 * M143：例行任务详情/编辑页——从列表点卡片进入（不再用底部抽屉）。
 * 概要 + 操作（暂停/恢复、立即运行、停止运行、删除）+ 编辑（名称/提示词/频率/投递，PUT /api/cron/jobs/{id}）+ 运行记录。
 */

function pad2(n: number): string {
  return n < 10 ? '0' + n : '' + n;
}

function fmtClock(ms: number): string {
  if (ms <= 0) {
    return '—';
  }
  const d = new Date(ms);
  const now = new Date();
  const hm = pad2(d.getHours()) + ':' + pad2(d.getMinutes());
  const sameDay = d.getFullYear() === now.getFullYear() && d.getMonth() === now.getMonth()
    && d.getDate() === now.getDate();
  if (sameDay) {
    return '今天 ' + hm;
  }
  const y = new Date(now.getFullYear(), now.getMonth(), now.getDate() - 1);
  if (d.getFullYear() === y.getFullYear() && d.getMonth() === y.getMonth() && d.getDate() === y.getDate()) {
    return '昨天 ' + hm;
  }
  const md = (d.getMonth() + 1) + '-' + d.getDate() + ' ' + hm;
  if (d.getFullYear() !== now.getFullYear()) {
    return d.getFullYear() + '-' + md;
  }
  return md;
}

function fmtAgo(ms: number): string {
  if (ms <= 0) {
    return '';
  }
  const s = Math.max(0, Math.round((Date.now() - ms) / 1000));
  if (s < 60) {
    return s + ' 秒前';
  }
  if (s < 3600) {
    return Math.floor(s / 60) + ' 分钟前';
  }
  if (s < 86400) {
    return Math.floor(s / 3600) + ' 小时前';
  }
  return Math.floor(s / 86400) + ' 天前';
}

interface Preset {
  label: string;
  schedule: string;
}

const PRESETS: Array<Preset> = [
  { label: '每 30 分钟', schedule: 'every 30m' } as Preset,
  { label: '每小时', schedule: 'every 1h' } as Preset,
  { label: '每天 9:00', schedule: '0 9 * * *' } as Preset,
  { label: '每周一 9:00', schedule: '0 9 * * 1' } as Preset
];

@Entry
@Component
struct CronDetailPage {
  @State dark: boolean = AppTheme.isDark();
  @State fontScale: number = 1.0;
  @State acc: string = AppTheme.accent();
  @State jobId: string = '';
  @State loading: boolean = true;
  @State errText: string = '';
  @State job: CronJob | null = null;
  @State runs: Array<CronRun> = [];
  @State runsLoading: boolean = false;
  @State runsErr: string = '';
  @State busy: boolean = false;
  @State confirmDelete: boolean = false;
  @State confirmStop: boolean = false;
  // 编辑态
  @State editing: boolean = false;
  // M158：从列表页「+」进入时 = 新建模式（同页复用编辑表单，保存走 cronCreate）
  @State isNew: boolean = false;
  @State eName: string = '';
  @State ePrompt: string = '';
  @State eSchedule: string = '';
  @State ePresetIdx: number = -1;
  @State eDeliver: string = 'local';
  @State saving: boolean = false;
  @State targets: Array<CronTarget> = [];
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
    try {
      const params = router.getParams() as Record<string, Object>;
      if (params !== undefined && params !== null && typeof params['jobId'] === 'string') {
        this.jobId = params['jobId'] as string;
      }
      if (params !== undefined && params !== null && params['newJob'] === true) {
        this.isNew = true;
      }
    } catch (e) {
      // 无参数
    }
    const server = await getServer(this.ctx!);
    const cookie = await getCookie(this.ctx!);
    this.client = new ApiClient(server, cookie);
    if (this.isNew) {
      // M158：新建模式直接进表单，默认预选第一个频率预设
      this.eName = '';
      this.ePrompt = '';
      this.eSchedule = PRESETS[0].schedule;
      this.ePresetIdx = 0;
      this.eDeliver = 'local';
      this.isNew = true;
      this.editing = true;
      this.loading = false;
      this.loadTargets();
      return;
    }
    await this.load();
    this.loadRuns();
    this.loadTargets();
  }

  private async load(): Promise<void> {
    if (this.client === null || this.jobId.length === 0) {
      this.loading = false;
      return;
    }
    this.errText = '';
    try {
      this.job = await this.client.cronJob(this.jobId);
    } catch (e) {
      const err = e as Error;
      this.errText = err.message;
    } finally {
      this.loading = false;
    }
  }

  private async loadTargets(): Promise<void> {
    if (this.client === null) {
      return;
    }
    try {
      const ts = await this.client.cronTargets();
      if (ts.length > 0) {
        this.targets = ts;
      }
    } catch (e) {
      // 投递目标读取失败不阻塞
    }
  }

  private async loadRuns(): Promise<void> {
    if (this.client === null || this.jobId.length === 0) {
      return;
    }
    this.runsLoading = true;
    this.runsErr = '';
    try {
      this.runs = await this.client.cronRuns(this.jobId, 20);
    } catch (e) {
      const err = e as Error;
      this.runsErr = err.message;
      this.runs = [];
    } finally {
      this.runsLoading = false;
    }
  }

  private async doAction(action: string): Promise<void> {
    if (this.client === null || this.busy) {
      return;
    }
    this.busy = true;
    try {
      const updated = await this.client.cronAction(this.jobId, action);
      this.job = updated;
      if (action === 'trigger') {
        promptAction.showToast({ message: '已触发运行', duration: 2000 });
      } else if (action === 'pause') {
        promptAction.showToast({ message: '已暂停', duration: 2000 });
      } else if (action === 'resume') {
        promptAction.showToast({ message: '已恢复', duration: 2000 });
      }
      this.loadRuns();
    } catch (e) {
      const err = e as Error;
      promptAction.showToast({ message: err.message, duration: 3000 });
    } finally {
      this.busy = false;
    }
  }

  private async doCancelRun(): Promise<void> {
    if (this.client === null || this.busy) {
      return;
    }
    this.busy = true;
    this.confirmStop = false;
    try {
      const ok = await this.client.cronCancel(this.jobId);
      promptAction.showToast({ message: ok ? '已停止运行' : '当前没有进行中的运行', duration: 2200 });
      await this.load();
      this.loadRuns();
    } catch (e) {
      const err = e as Error;
      promptAction.showToast({ message: err.message, duration: 3000 });
    } finally {
      this.busy = false;
    }
  }

  private async doDelete(): Promise<void> {
    if (this.client === null || this.busy) {
      return;
    }
    this.busy = true;
    try {
      await this.client.cronDelete(this.jobId);
      this.confirmDelete = false;
      promptAction.showToast({ message: '已删除', duration: 2000 });
      router.back();
    } catch (e) {
      const err = e as Error;
      this.confirmDelete = false;
      promptAction.showToast({ message: err.message, duration: 3000 });
    } finally {
      this.busy = false;
    }
  }

  private startEdit(): void {
    const j = this.job;
    if (j === null) {
      return;
    }
    this.eName = j.name;
    this.ePrompt = j.prompt;
    this.eSchedule = j.scheduleDisplay.length > 0 ? j.scheduleDisplay : '';
    this.eDeliver = j.deliver.length > 0 ? j.deliver : 'local';
    this.ePresetIdx = -1;
    for (let i = 0; i < PRESETS.length; i++) {
      if (PRESETS[i].schedule === this.eSchedule) {
        this.ePresetIdx = i;
      }
    }
    this.editing = true;
  }

  private async saveEdit(): Promise<void> {
    if (this.client === null || this.saving) {
      return;
    }
    const schedule = this.eSchedule.trim();
    if (this.isNew && this.ePrompt.trim().length === 0) {
      promptAction.showToast({ message: '请填提示词（例：总结今天的公众号数据）', duration: 2500 });
      return;
    }
    if (schedule.length === 0) {
      promptAction.showToast({ message: '请填频率（例：every 30m 或 0 9 * * *）', duration: 2500 });
      return;
    }
    if (this.isNew) {
      // M158：新建 → cronCreate，成功后回列表页（列表 onPageShow 自动重拉）
      this.saving = true;
      try {
        await this.client.cronCreate(this.eName.trim(), this.ePrompt, schedule, this.eDeliver);
        promptAction.showToast({ message: '已创建', duration: 2000 });
        router.back();
      } catch (e) {
        const err = e as Error;
        promptAction.showToast({ message: '创建失败: ' + err.message, duration: 3000 });
      } finally {
        this.saving = false;
      }
      return;
    }
    this.saving = true;
    try {
      const updates: Record<string, Object> = {};
      updates['name'] = this.eName.trim();
      updates['prompt'] = this.ePrompt;
      updates['schedule'] = schedule;
      updates['deliver'] = this.eDeliver;
      const updated = await this.client.cronUpdate(this.jobId, updates);
      this.job = updated;
      this.editing = false;
      promptAction.showToast({ message: '已保存', duration: 2000 });
      this.loadRuns();
    } catch (e) {
      const err = e as Error;
      promptAction.showToast({ message: '保存失败: ' + err.message, duration: 3000 });
    } finally {
      this.saving = false;
    }
  }

  // ── 文案 ──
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

  private cInner(): string {
    return this.dark ? '#20263A' : '#F7F8FA';
  }

  /** M144：输入框/次级按钮底色加深 + 描边——原来 #F3F4F6 在白卡上几乎看不出边界 */
  private cInputBg(): string {
    return this.dark ? '#2A3146' : '#E7EBF1';
  }

  private cInputBorder(): string {
    return this.dark ? '#4A5470' : '#C3CBD8';
  }

  private cBtnGhost(): string {
    return this.dark ? '#323A50' : '#DDE3EC';
  }

  private sysTop(): number {
    const h = AppStorage.get<number>('statusBarHeight');
    return h !== undefined ? h : 0;
  }

  private sysBottom(): number {
    const h = AppStorage.get<number>('navBarHeight');
    return h !== undefined ? h : 0;
  }

  private jobTitle(): string {
    const j = this.job;
    if (j === null) {
      return '例行任务';
    }
    return j.name.length > 0 ? j.name : (j.prompt.length > 0 ? j.prompt.substring(0, 16) : j.id);
  }

  private statusText(): string {
    const j = this.job;
    if (j === null) {
      return '';
    }
    if (j.live) {
      return '运行中';
    }
    if (j.lastStatus === 'ok') {
      return '上次成功';
    }
    if (j.lastStatus === 'error' || j.lastStatus === 'failed') {
      return '上次失败';
    }
    if (j.lastRunAt <= 0) {
      return '尚未运行';
    }
    return '已运行';
  }

  private statusTone(): string {
    const j = this.job;
    if (j === null) {
      return this.cSub();
    }
    if (j.live) {
      return this.acc;
    }
    if (j.lastStatus === 'error' || j.lastStatus === 'failed' || j.failureStreak > 0) {
      return this.dark ? '#F87171' : '#B42318';
    }
    if (j.lastStatus === 'ok') {
      return this.dark ? '#34D399' : '#0F7A57';
    }
    return this.cSub();
  }

  private outcomeLabel(r: CronRun): string {
    if (r.active) {
      return '运行中';
    }
    if (r.outcome === 'completed' || r.outcome === 'ok' || r.outcome === 'succeeded' || r.outcome === 'success') {
      return '成功';
    }
    if (r.outcome === 'failed' || r.outcome === 'error' || r.outcome === 'timeout') {
      return '失败';
    }
    if (r.outcome === 'missed') {
      return '错过';
    }
    if (r.outcome === 'cancelled' || r.outcome === 'canceled') {
      return '已取消';
    }
    return r.endedAt > 0 ? '已结束' : '进行中';
  }

  private outcomeTone(r: CronRun): string {
    if (r.active) {
      return this.acc;
    }
    if (r.outcome === 'failed' || r.outcome === 'error' || r.outcome === 'timeout' || r.outcome === 'missed') {
      return this.dark ? '#F87171' : '#B42318';
    }
    if (r.outcome === 'cancelled' || r.outcome === 'canceled') {
      return this.cSub();
    }
    if (r.outcome === 'completed' || r.outcome === 'ok' || r.outcome === 'succeeded' || r.outcome === 'success') {
      return this.dark ? '#34D399' : '#0F7A57';
    }
    return this.cSub();
  }

  private deliverTargets(): Array<CronTarget> {
    const list: Array<CronTarget> = this.targets.slice();
    let has = false;
    for (const t of list) {
      if (t.id === this.eDeliver) {
        has = true;
      }
    }
    if (!has && this.eDeliver.length > 0) {
      list.push({ id: this.eDeliver, name: this.eDeliver, homeTargetSet: true } as CronTarget);
    }
    if (list.length === 0) {
      list.push({ id: 'local', name: 'Local', homeTargetSet: true } as CronTarget);
    }
    return list;
  }

  @Builder
  editForm() {
    Column({ space: 12 }) {
      Column({ space: 5 }) {
        Text('名称（可选）').fontSize(12 * this.fontScale).fontColor(this.cSub()).width('100%')
        TextInput({ text: this.eName, placeholder: '例：牧场值守提醒' })
          .fontSize(14 * this.fontScale)
          .height(40)
          .borderRadius(10)
          .backgroundColor(this.cInputBg())
          .border({ width: 1, color: this.cInputBorder() })
          .fontColor(this.cMain())
          .placeholderColor(this.cSub())
          .onChange((v: string) => {
            this.eName = v;
          })
      }
      .width('100%')

      Column({ space: 5 }) {
        Text('提示词').fontSize(12 * this.fontScale).fontColor(this.cSub()).width('100%')
        TextArea({ text: this.ePrompt, placeholder: '到点时让智能体做什么…' })
          .fontSize(14 * this.fontScale)
          .height(120)
          .borderRadius(10)
          .backgroundColor(this.cInputBg())
          .border({ width: 1, color: this.cInputBorder() })
          .fontColor(this.cMain())
          .placeholderColor(this.cSub())
          .onChange((v: string) => {
            this.ePrompt = v;
          })
      }
      .width('100%')

      Column({ space: 5 }) {
        Text('频率').fontSize(12 * this.fontScale).fontColor(this.cSub()).width('100%')
        Row({ space: 6 }) {
          ForEach(PRESETS, (p: Preset, i: number) => {
            Text(p.label)
              .fontSize(12 * this.fontScale)
              .fontColor(this.ePresetIdx === i ? this.acc : this.cSub())
              .padding({ left: 10, right: 10, top: 6, bottom: 6 })
              .borderRadius(18)
              .backgroundColor(this.ePresetIdx === i ? (this.dark ? '#22333A' : '#E3F3F0') : this.cInputBg())
              .onClick(() => {
                this.ePresetIdx = i;
                this.eSchedule = p.schedule;
              })
          }, (p: Preset, i: number) => p.schedule + '-' + i)
        }
        .width('100%')
        TextInput({ text: this.eSchedule, placeholder: 'every 30m / 0 9 * * * / every monday 9am' })
          .fontSize(13.5 * this.fontScale)
          .height(40)
          .borderRadius(10)
          .backgroundColor(this.cInputBg())
          .border({ width: 1, color: this.cInputBorder() })
          .fontColor(this.cMain())
          .placeholderColor(this.cSub())
          .onChange((v: string) => {
            this.eSchedule = v;
            this.ePresetIdx = -1;
          })
        Text('语法：every 30m（间隔）· 0 9 * * *（每天 9 点）· every monday 9am · ISO 时间（一次性）')
          .fontSize(10.5 * this.fontScale).fontColor(this.cSub()).width('100%')
      }
      .width('100%')

      Column({ space: 5 }) {
        Text('结果投递').fontSize(12 * this.fontScale).fontColor(this.cSub()).width('100%')
        Row({ space: 6 }) {
          ForEach(this.deliverTargets(), (t: CronTarget) => {
            Text(t.name)
              .fontSize(12 * this.fontScale)
              .fontColor(this.eDeliver === t.id ? this.acc : this.cSub())
              .padding({ left: 10, right: 10, top: 6, bottom: 6 })
              .borderRadius(18)
              .backgroundColor(this.eDeliver === t.id ? (this.dark ? '#22333A' : '#E3F3F0') : this.cInputBg())
              .onClick(() => {
                this.eDeliver = t.id;
              })
          }, (t: CronTarget) => t.id)
        }
        .width('100%')
      }
      .width('100%')

      Row({ space: 10 }) {
        Button('取消')
          .fontSize(14.5 * this.fontScale)
          .fontColor(this.cMain())
          .backgroundColor(this.cBtnGhost())
          .border({ width: 1, color: this.cInputBorder() })
          .height(42)
          .borderRadius(21)
          .layoutWeight(1)
          .enabled(!this.saving)
          .onClick(() => {
            if (this.isNew) {
              router.back();
            } else {
              this.editing = false;
            }
          })
        Button(this.saving ? (this.isNew ? '创建中…' : '保存中…') : (this.isNew ? '创建' : '保存'))
          .fontSize(14.5 * this.fontScale)
          .fontColor(AppTheme.onAccent())
          .backgroundColor(this.acc)
          .height(42)
          .borderRadius(21)
          .layoutWeight(1)
          .enabled(!this.saving)
          .onClick(() => {
            this.saveEdit();
          })
      }
      .width('100%')
    }
    .width('100%')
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
            if (this.editing && !this.isNew) {
              this.editing = false;
            } else {
              router.back();
            }
          })
          Text(this.editing ? (this.isNew ? '新建例行任务' : '编辑例行任务') : this.jobTitle())
            .fontSize(22 * this.fontScale)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.cMain())
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          if (this.job !== null && !this.loading) {
            Text(this.editing ? '取消' : '编辑')
              .fontSize(14 * this.fontScale)
              .fontColor(this.editing ? this.cSub() : this.acc)
              .padding({ left: 10, right: 14, top: 8, bottom: 8 })
              .onClick(() => {
                if (this.editing) {
                  this.editing = false;
                } else {
                  this.startEdit();
                }
              })
          }
        }
        .width('100%')
        .padding({ left: 10, right: 6, top: this.sysTop() + 6, bottom: 6 })
        .alignItems(VerticalAlign.Center)
        // M148：窗口透明——顶栏跟外观页设置
        .backgroundColor(VisualFx.barBg(this.cCard()))
        .systemMaterial(VisualFx.barMaterial())
        .backgroundBlurStyle(VisualFx.barBlur())

        Scroll() {
          Column({ space: 12 }) {
            if (this.errText.length > 0) {
              Column({ space: 8 }) {
                Text('读取失败').fontSize(14 * this.fontScale).fontColor(this.cMain())
                Text(this.errText).fontSize(12 * this.fontScale).fontColor(this.cSub())
                Text('重试').fontSize(13 * this.fontScale).fontColor(this.acc)
                  .padding({ top: 6, bottom: 6 })
                  .onClick(() => {
                    this.loading = true;
                    this.load();
                  })
              }
              .width('100%')
              .padding(16)
              .borderRadius(18)
              .backgroundColor(this.cCard())
              .border({ width: 1, color: this.cBorder() })
              .alignItems(HorizontalAlign.Start)
            } else if (this.loading) {
              Column() {
                LoadingProgress().width(36).height(36)
              }
              .width('100%')
              .padding({ top: 80 })
            } else if (this.editing) {
              this.editForm()
            } else if (this.job !== null) {
              // 概要（不抽 @Builder 传值——按值传参不随状态刷新，直接内联绑定 this.job）
              Column({ space: 8 }) {
                Row({ space: 8 }) {
                  Text('状态').fontSize(12.5 * this.fontScale).fontColor(this.cSub()).width(64)
                  Text(this.statusText() + ' · ' + this.job!.state)
                    .fontSize(12.5 * this.fontScale).fontColor(this.statusTone()).layoutWeight(1)
                }
                .width('100%')
                Row({ space: 8 }) {
                  Text('频率').fontSize(12.5 * this.fontScale).fontColor(this.cSub()).width(64)
                  Text(this.job!.scheduleDisplay.length > 0 ? this.job!.scheduleDisplay : '—')
                    .fontSize(12.5 * this.fontScale).fontColor(this.cMain()).layoutWeight(1)
                }
                .width('100%')
                Row({ space: 8 }) {
                  Text('下次').fontSize(12.5 * this.fontScale).fontColor(this.cSub()).width(64)
                  Text(this.job!.enabled && this.job!.nextRunAt > 0 ? fmtClock(this.job!.nextRunAt) : '—')
                    .fontSize(12.5 * this.fontScale).fontColor(this.cMain()).layoutWeight(1)
                }
                .width('100%')
                Row({ space: 8 }) {
                  Text('上次').fontSize(12.5 * this.fontScale).fontColor(this.cSub()).width(64)
                  Text(this.job!.lastRunAt > 0
                    ? fmtClock(this.job!.lastRunAt) + '（' + fmtAgo(this.job!.lastRunAt) + '）' : '尚未运行')
                    .fontSize(12.5 * this.fontScale).fontColor(this.cMain()).layoutWeight(1)
                }
                .width('100%')
                Row({ space: 8 }) {
                  Text('投递').fontSize(12.5 * this.fontScale).fontColor(this.cSub()).width(64)
                  Text(this.job!.deliver.length > 0 ? this.job!.deliver : 'local')
                    .fontSize(12.5 * this.fontScale).fontColor(this.cMain()).layoutWeight(1)
                }
                .width('100%')
                if (this.job!.failureStreak > 0) {
                  Row({ space: 8 }) {
                    Text('失败').fontSize(12.5 * this.fontScale).fontColor(this.dark ? '#F87171' : '#B42318').width(64)
                    Text('连续 ' + this.job!.failureStreak + ' 次')
                      .fontSize(12.5 * this.fontScale).fontColor(this.dark ? '#F87171' : '#B42318').layoutWeight(1)
                  }
                  .width('100%')
                }
                if (this.job!.lastError.length > 0) {
                  Row({ space: 8 }) {
                    Text('错误').fontSize(12.5 * this.fontScale).fontColor(this.dark ? '#F87171' : '#B42318').width(64)
                    Text(this.job!.lastError)
                      .fontSize(12.5 * this.fontScale).fontColor(this.dark ? '#F87171' : '#B42318').layoutWeight(1)
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Top)
                }
              }
              .padding(16)
              .borderRadius(18)
              .backgroundColor(this.cCard())
              .border({ width: 1, color: this.cBorder() })
              .width('100%')

              // 操作
              Column({ space: 8 }) {
                Row({ space: 8 }) {
                  Button(this.job!.enabled ? '暂停' : '恢复')
                    .fontSize(14 * this.fontScale)
                    // 与「立即运行」同底色同字色，用户要求两个按钮一致
                    .fontColor(AppTheme.onAccent())
                    .backgroundColor(this.acc)
                    .height(40)
                    .borderRadius(20)
                    .layoutWeight(1)
                    .enabled(!this.busy && this.job!.state !== 'completed')
                    .onClick(() => {
                      this.doAction(this.job!.enabled ? 'pause' : 'resume');
                    })
                  Button('立即运行')
                    .fontSize(14 * this.fontScale)
                    .fontColor(AppTheme.onAccent())
                    .backgroundColor(this.acc)
                    .height(40)
                    .borderRadius(20)
                    .layoutWeight(1)
                    .enabled(!this.busy)
                    .onClick(() => {
                      this.doAction('trigger');
                    })
                  if (this.job!.live) {
                    Button('停止运行')
                      .fontSize(14 * this.fontScale)
                      .fontColor(this.dark ? '#F87171' : '#B42318')
                      .backgroundColor(this.dark ? '#2A1F24' : '#FDECEC')
                      .height(40)
                      .borderRadius(20)
                      .layoutWeight(1)
                      .enabled(!this.busy)
                      .onClick(() => {
                        this.confirmStop = true;
                      })
                  }
                }
                .width('100%')
              }
              .width('100%')

              // 提示词
              Column({ space: 6 }) {
                Text('提示词').fontSize(12.5 * this.fontScale).fontWeight(FontWeight.Medium).fontColor(this.cSub())
                  .width('100%')
                Text(this.job!.prompt.length > 0 ? this.job!.prompt : '（无提示词：脚本/外部任务）')
                  .fontSize(13 * this.fontScale).fontColor(this.cMain()).lineHeight(19)
                  .width('100%')
              }
              .padding(16)
              .borderRadius(18)
              .backgroundColor(this.cCard())
              .border({ width: 1, color: this.cBorder() })
              .width('100%')
              .alignItems(HorizontalAlign.Start)

              // 运行记录
              Column({ space: 8 }) {
                Row() {
                  Text('运行记录').fontSize(12.5 * this.fontScale).fontWeight(FontWeight.Medium).fontColor(this.cSub())
                    .layoutWeight(1)
                  if (this.runsLoading) {
                    LoadingProgress().width(16).height(16)
                  } else {
                    Row() {
                      SymbolGlyph($r('sys.symbol.arrow_clockwise'))
                        .fontSize(15).fontColor([this.cSub()])
                    }
                    .width(30).height(30).justifyContent(FlexAlign.Center)
                    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
                    .onClick(() => {
                      this.loadRuns();
                    })
                  }
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)
                if (this.runsErr.length > 0) {
                  Text(this.runsErr).fontSize(12 * this.fontScale).fontColor(this.dark ? '#F87171' : '#B42318').width('100%')
                } else if (!this.runsLoading && this.runs.length === 0) {
                  Text('还没有运行记录').fontSize(12 * this.fontScale).fontColor(this.cSub()).width('100%')
                } else {
                  ForEach(this.runs, (r: CronRun) => {
                    Column({ space: 3 }) {
                      Row({ space: 8 }) {
                        Text(r.startedAt > 0 ? fmtClock(r.startedAt) : '—')
                          .fontSize(12 * this.fontScale).fontColor(this.cSub())
                        Text(this.outcomeLabel(r))
                          .fontSize(11.5 * this.fontScale).fontColor(this.outcomeTone(r))
                        if (r.inputTokens + r.outputTokens > 0) {
                          Text((r.inputTokens + r.outputTokens) + ' tok')
                            .fontSize(11 * this.fontScale).fontColor(this.cSub()).layoutWeight(1)
                            .textAlign(TextAlign.End)
                        } else {
                          Row().layoutWeight(1)
                        }
                      }
                      .width('100%')
                      if (r.title.length > 0) {
                        Text(r.title).fontSize(12.5 * this.fontScale).fontColor(this.cMain())
                          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
                      }
                      if (r.preview.length > 0) {
                        Text(r.preview.split('**').join('')).fontSize(12 * this.fontScale).fontColor(this.cLabel())
                          .maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
                      }
                    }
                    .alignItems(HorizontalAlign.Start)
                    .padding({ top: 8, bottom: 8 })
                    .width('100%')
                    .border({ width: { bottom: 1 }, color: this.cBorder() })
                  }, (r: CronRun) => r.id + '|' + r.outcome + '|' + r.active + '|' + r.endedAt)
                }
              }
              .padding(16)
              .borderRadius(18)
              .backgroundColor(this.cCard())
              .border({ width: 1, color: this.cBorder() })
              .width('100%')

              // 删除
              Button('删除此例行任务')
                .fontSize(14 * this.fontScale)
                .fontColor(this.dark ? '#F87171' : '#B42318')
                .backgroundColor(this.dark ? '#2A1F24' : '#FDECEC')
                .height(42)
                .borderRadius(21)
                .width('100%')
                .enabled(!this.busy)
                .onClick(() => {
                  this.confirmDelete = true;
                })
            }
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 4, bottom: this.sysBottom() + 28 })
        }
        .width('100%')
        .layoutWeight(1)
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
      }
      .width('100%')
      .height('100%')

      if (this.confirmDelete) {
        Column() {
          Column({ space: 8 }) {
            Text('删除例行任务')
              .fontSize(17)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.cMain())
            Text('确定删除「' + this.jobTitle() + '」吗？删除后不再按计划运行。')
              .fontSize(14 * this.fontScale)
              .fontColor(this.cSub())
              .lineHeight(20)
            Row({ space: 10 }) {
              Button('取消')
                .fontSize(15)
                .fontColor(this.dark ? '#D1D5DB' : '#374151')
                .backgroundColor(this.dark ? '#2A3142' : '#EEF0F3')
                .layoutWeight(1)
                .height(42)
                .borderRadius(21)
                .onClick(() => {
                  this.confirmDelete = false;
                })
              Button('删除')
                .fontSize(15)
                .fontColor('#FFFFFF')
                .backgroundColor('#DC2626')
                .layoutWeight(1)
                .height(42)
                .borderRadius(21)
                .enabled(!this.busy)
                .onClick(() => {
                  this.doDelete();
                })
            }
            .width('100%')
            .margin({ top: 8 })
          }
          .padding(20)
          .width('84%')
          .constraintSize({ maxWidth: 420 })
          .borderRadius(18)
          .backgroundColor(this.cCard())
          .border({ width: 1, color: this.cBorder() })
          .shadow({ radius: 16, color: this.dark ? '#00000066' : '#00000026', offsetY: 4 })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          .onClick(() => {
          })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor(this.dark ? '#88000000' : '#66000000')
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
        .onClick(() => {
          this.confirmDelete = false;
        })
        .transition(TransitionEffect.OPACITY.animation({ duration: 320, curve: curves.springMotion(0.32, 0.85) }))
      }

      if (this.confirmStop) {
        Column() {
          Column({ space: 8 }) {
            Text('停止正在进行的运行')
              .fontSize(17)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.cMain())
            Text('只停掉这一次运行，计划保留不动。')
              .fontSize(14 * this.fontScale)
              .fontColor(this.cSub())
              .lineHeight(20)
            Row({ space: 10 }) {
              Button('取消')
                .fontSize(15)
                .fontColor(this.dark ? '#D1D5DB' : '#374151')
                .backgroundColor(this.dark ? '#2A3142' : '#EEF0F3')
                .layoutWeight(1)
                .height(42)
                .borderRadius(21)
                .onClick(() => {
                  this.confirmStop = false;
                })
              Button('停止')
                .fontSize(15)
                .fontColor('#FFFFFF')
                .backgroundColor('#DC2626')
                .layoutWeight(1)
                .height(42)
                .borderRadius(21)
                .enabled(!this.busy)
                .onClick(() => {
                  this.doCancelRun();
                })
            }
            .width('100%')
            .margin({ top: 8 })
          }
          .padding(20)
          .width('84%')
          .constraintSize({ maxWidth: 420 })
          .borderRadius(18)
          .backgroundColor(this.cCard())
          .border({ width: 1, color: this.cBorder() })
          .shadow({ radius: 16, color: this.dark ? '#00000066' : '#00000026', offsetY: 4 })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          .onClick(() => {
          })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor(this.dark ? '#88000000' : '#66000000')
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
        .onClick(() => {
          this.confirmStop = false;
        })
        .transition(TransitionEffect.OPACITY.animation({ duration: 320, curve: curves.springMotion(0.32, 0.85) }))
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.dark ? '#0B0C0F' : '#F1F3F5')
  }
}
