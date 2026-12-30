import common from '@ohos.app.ability.common';
import router from '@ohos.router';
import promptAction from '@ohos.promptAction';
import { AppTheme } from '../common/AppTheme';
import { VisualFx } from '../common/VisualFx';
import { getServer, getCookie } from '../common/Prefs';
import { ApiClient, CronJob, CronTarget } from '../net/HttpClient';
import { curves } from '@kit.ArkUI';
import { navEnterPushX, navExitPushX, navEnterPopX, navExitPopX, screenWidthVp } from '../common/PageNav';

/**
 * M143：例行任务列表页。点卡片进入详情/编辑页（CronDetailPage，不再用底部抽屉）；
 * 卡片左滑出「暂停/恢复 + 删除」两个动作（照对话列表的 swipeAction 样式），删除二次确认。
 * M158：新建改为进 CronDetailPage 新建模式（二级页），不再底部抽屉。后端 /api/cron/*（网关 web_routers/cron.py）。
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

interface CronSection {
  key: string;
  title: string;
  list: Array<CronJob>;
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

/**
 * M146：左滑动作里的「暂停/恢复」按钮做成独立子组件——
 * 滑动面板打开期间点它不重建 ListItem（重建会让面板弹回），按钮要就地换图标/文字，
 * 所以通过 AppStorage('cronSwipeMap'，形如 "id1:0|id2:1") 的 @StorageLink 订阅：
 * 页面改这个字符串，子组件自己重渲染，滑动面板保持展开。
 */
@Component
struct CronSwipeToggle {
  @Prop jobId: string = '';
  @Prop active: boolean = true;
  @StorageLink('cronSwipeMap') swipeMap: string = '';
  onTap: () => void = () => {
  };

  private isEnabled(): boolean {
    const parts = this.swipeMap.split('|');
    for (const part of parts) {
      const kv = part.split(':');
      if (kv.length === 2 && kv[0] === this.jobId) {
        return kv[1] === '1';
      }
    }
    return this.active;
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
    Column() {
      SymbolGlyph(this.isEnabled() ? $r('sys.symbol.pause_fill') : $r('sys.symbol.play_fill'))
        .fontSize(16)
        .fontColor(['#FFFFFF'])
      Text(this.isEnabled() ? '暂停' : '恢复')
        .fontSize(11)
        .fontColor('#FFFFFF')
        .margin({ top: 3 })
    }
    .justifyContent(FlexAlign.Center)
    .width(60)
    .height(60)
    .borderRadius(18)
    .backgroundColor(this.isEnabled() ? '#1D4ED8' : '#5B6472')
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
    .onClick(() => {
      this.onTap();
    })
  }
}

@Entry
@Component
struct CronPage {
  @State dark: boolean = AppTheme.isDark();
  @State fontScale: number = 1.0;
  @State acc: string = AppTheme.accent();
  @State loading: boolean = true;
  @State refreshing: boolean = false;
  @State errText: string = '';
  @State jobs: Array<CronJob> = [];
  @State targets: Array<CronTarget> = [];
  @State busy: boolean = false;
  // 滑动面板打开期间点过暂停/恢复的暂态开关（id → 最新 enabled），面板滑回后清空并刷新
  private swipeOver: Map<string, boolean> = new Map<string, boolean>();
  // 滑动删除确认
  @State confirmDeleteId: string = '';
  @State confirmDeleteTitle: string = '';
  private client: ApiClient | null = null;
  private ctx: common.Context | null = null;
  private shownOnce: boolean = false;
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
    AppStorage.setOrCreate('cronSwipeMap', '');
    this.ctx = getContext(this) as common.Context;
    await AppTheme.load(this.ctx!);
    this.dark = AppTheme.isDark();
    this.fontScale = AppTheme.fontScale();
    this.acc = AppTheme.accent();
    const server = await getServer(this.ctx!);
    const cookie = await getCookie(this.ctx!);
    this.client = new ApiClient(server, cookie);
    await this.load();
    this.loadTargets();
  }

  /** 从详情/编辑页返回时重新拉列表（编辑、删除后保持一致） */
  onPageShow(): void {
    if (this.shownOnce && this.client !== null) {
      this.load();
    }
    this.shownOnce = true;
  }

  private async load(): Promise<void> {
    if (this.client === null) {
      return;
    }
    this.errText = '';
    this.swipeOver.clear();
    this.syncSwipeMap();
    try {
      this.jobs = await this.client.cronJobs();
    } catch (e) {
      const err = e as Error;
      this.errText = err.message;
    } finally {
      this.loading = false;
      this.refreshing = false;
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
      // 投递目标读取失败不阻塞（默认 local）
    }
  }

  /** 左滑「暂停/恢复」：直接调接口并就地更新该行 */
  /**
   * 左滑「暂停/恢复」：M145 用户要求——点完不重建该行，滑动面板保持打开，用户自己滑回去才刷新列表。
   * 做法：只调接口+toast，不改 this.jobs（改了就重建 ListItem、滑动面板会弹回）；
   * 本次没关面板前的开关状态记在 swipeOver，面板滑回（offset→0）时清空并重新 load() 让分组/标签归位。
   */
  private async swipeToggle(j: CronJob): Promise<void> {
    if (this.client === null || this.busy) {
      return;
    }
    const cur: boolean = this.swipeOver.has(j.id) ? this.swipeOver.get(j.id)! : j.enabled;
    this.busy = true;
    try {
      await this.client.cronAction(j.id, cur ? 'pause' : 'resume');
      this.swipeOver.set(j.id, !cur);
      this.syncSwipeMap();
      promptAction.showToast({ message: cur ? '已暂停' : '已恢复', duration: 1800 });
    } catch (e) {
      const err = e as Error;
      promptAction.showToast({ message: err.message, duration: 3000 });
    } finally {
      this.busy = false;
    }
  }

  /** 把 swipeOver 同步到 AppStorage，让滑动面板里的 CronSwipeToggle 就地换「暂停/恢复」 */
  private syncSwipeMap(): void {
    let s = '';
    this.swipeOver.forEach((v: boolean, k: string) => {
      s += (s.length > 0 ? '|' : '') + k + ':' + (v ? '1' : '0');
    });
    AppStorage.setOrCreate('cronSwipeMap', s);
  }

  private askDelete(j: CronJob): void {
    this.confirmDeleteId = j.id;
    this.confirmDeleteTitle = this.jobTitle(j);
  }

  private async doDelete(): Promise<void> {
    const id = this.confirmDeleteId;
    this.confirmDeleteId = '';
    if (this.client === null || this.busy || id.length === 0) {
      return;
    }
    this.busy = true;
    try {
      await this.client.cronDelete(id);
      const next: Array<CronJob> = [];
      for (const j of this.jobs) {
        if (j.id !== id) {
          next.push(j);
        }
      }
      this.jobs = next;
      promptAction.showToast({ message: '已删除', duration: 2000 });
    } catch (e) {
      const err = e as Error;
      promptAction.showToast({ message: err.message, duration: 3000 });
    } finally {
      this.busy = false;
    }
  }

  private replaceJob(updated: CronJob): void {
    const out: Array<CronJob> = [];
    let hit = false;
    for (const j of this.jobs) {
      if (j.id === updated.id) {
        out.push(updated);
        hit = true;
      } else {
        out.push(j);
      }
    }
    if (!hit) {
      out.push(updated);
    }
    this.jobs = out;
  }

  // ── 分组 ──
  private attentionJobs(): Array<CronJob> {
    const out: Array<CronJob> = [];
    for (const j of this.jobs) {
      if (j.state !== 'completed' && (j.lastStatus === 'error' || j.lastStatus === 'failed' || j.failureStreak > 0)) {
        out.push(j);
      }
    }
    return out;
  }

  private activeJobs(): Array<CronJob> {
    const out: Array<CronJob> = [];
    for (const j of this.jobs) {
      const bad = j.lastStatus === 'error' || j.lastStatus === 'failed' || j.failureStreak > 0;
      if (j.enabled && j.state !== 'paused' && j.state !== 'completed' && !bad) {
        out.push(j);
      }
    }
    return out;
  }

  private pausedJobs(): Array<CronJob> {
    const out: Array<CronJob> = [];
    for (const j of this.jobs) {
      if (!j.enabled && j.state !== 'completed') {
        out.push(j);
      }
    }
    return out;
  }

  private finishedJobs(): Array<CronJob> {
    const out: Array<CronJob> = [];
    for (const j of this.jobs) {
      if (j.state === 'completed') {
        out.push(j);
      }
    }
    return out;
  }

  private sections(): Array<CronSection> {
    const out: Array<CronSection> = [];
    out.push({ key: 'att', title: '需处理', list: this.attentionJobs() } as CronSection);
    out.push({ key: 'act', title: '已排期', list: this.activeJobs() } as CronSection);
    out.push({ key: 'pau', title: '已暂停', list: this.pausedJobs() } as CronSection);
    out.push({ key: 'fin', title: '已结束', list: this.finishedJobs() } as CronSection);
    return out;
  }

  private secKey(sec: CronSection): string {
    let k = sec.key + ':' + sec.list.length;
    for (const j of sec.list) {
      k += '|' + j.id + j.state + j.enabled + j.lastRunAt + j.live + j.failureStreak;
    }
    return k;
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

  /** M144：输入框底色加深 + 描边（原来白卡上几乎看不出边界） */
  private cInputBg(): string {
    return this.dark ? '#2A3146' : '#E7EBF1';
  }

  private cInputBorder(): string {
    return this.dark ? '#4A5470' : '#C3CBD8';
  }

  private sysTop(): number {
    const h = AppStorage.get<number>('statusBarHeight');
    return h !== undefined ? h : 0;
  }

  private sysBottom(): number {
    const h = AppStorage.get<number>('navBarHeight');
    return h !== undefined ? h : 0;
  }

  private jobTitle(j: CronJob): string {
    return j.name.length > 0 ? j.name : (j.prompt.length > 0 ? j.prompt.substring(0, 16) : j.id);
  }

  private statusChip(j: CronJob): string {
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

  private statusTone(j: CronJob): string {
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


  /** M143：左滑双动作（暂停/恢复 + 删除）——样式照对话列表 swipeActions（60×60 圆角按钮，height 100% 贴合卡片） */
  @Builder
  swipeActions(j: CronJob) {
    Row({ space: 4 }) {
      if (j.state !== 'completed') {
        CronSwipeToggle({
          jobId: j.id,
          active: j.enabled,
          onTap: (): void => {
            this.swipeToggle(j);
          }
        })
      }
      Column() {
        SymbolGlyph($r('sys.symbol.trash'))
          .fontSize(16)
          .fontColor(['#FFFFFF'])
        Text('删除')
          .fontSize(11)
          .fontColor('#FFFFFF')
          .margin({ top: 3 })
      }
      .justifyContent(FlexAlign.Center)
      .width(60)
      .height(60)
      .borderRadius(18)
      .backgroundColor('#DC2626')
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
      .onClick(() => {
        this.askDelete(j);
      })
    }
    .height('100%')
    .alignItems(VerticalAlign.Center)
    .padding({ left: 4, right: 4 })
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
            router.back();
          })
          Text('例行任务')
            .fontSize(22 * this.fontScale)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.cMain())
            .layoutWeight(1)
          Row() {
            SymbolGlyph($r('sys.symbol.plus'))
              .fontSize(21)
              .fontColor([this.cMain()])
          }
          .width(42)
          .height(42)
          .justifyContent(FlexAlign.Center)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          .onClick(() => {
            // M158：新建改为跳二级页（CronDetailPage 新建模式），不再弹底部抽屉
            router.pushUrl({ url: 'pages/CronDetailPage', params: { newJob: true } });
          })
          if (this.loading) {
            LoadingProgress().width(20).height(20).margin({ right: 6 })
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
              this.refreshing = true;
              this.load();
            })
          }
        }
        .width('100%')
        .padding({ left: 10, right: 8, top: this.sysTop() + 6, bottom: 6 })
        .alignItems(VerticalAlign.Center)
        // M148：窗口透明——顶栏跟外观页设置
        .backgroundColor(VisualFx.barBg(this.cCard()))
        .systemMaterial(VisualFx.barMaterial())
        .backgroundBlurStyle(VisualFx.barBlur())

        Refresh({ refreshing: this.refreshing }) {
          List({ space: 10 }) {
            if (this.errText.length > 0 || this.loading || this.jobs.length === 0) {
              ListItem() {
                Column() {
                  if (this.errText.length > 0) {
                    Column({ space: 8 }) {
                      Text('例行任务获取失败').fontSize(14 * this.fontScale).fontColor(this.cMain())
                      Text(this.errText).fontSize(12 * this.fontScale).fontColor(this.cSub())
                      Text('重试')
                        .fontSize(13 * this.fontScale)
                        .fontColor(this.acc)
                        .padding({ top: 6, bottom: 6 })
                        .onClick(() => {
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
                    .padding({ top: 60 })
                  } else {
                    Column({ space: 8 }) {
                      Text('还没有例行任务').fontSize(15 * this.fontScale).fontColor(this.cMain())
                      Text('到点让智能体自动干活并把结果送回来。点右上角 + 新建。')
                        .fontSize(12.5 * this.fontScale).fontColor(this.cSub()).textAlign(TextAlign.Center)
                    }
                    .width('100%')
                    .padding({ top: 70, left: 24, right: 24 })
                  }
                }
                .width('100%')
              }
            } else {
              ForEach(this.sections(), (sec: CronSection) => {
                if (sec.list.length > 0) {
                  ListItem() {
                    Text(sec.title + ' · ' + sec.list.length)
                      .fontSize(12.5 * this.fontScale)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.cSub())
                      .width('100%')
                      .padding({ top: 4 })
                  }
                  ForEach(sec.list, (j: CronJob) => {
                    ListItem() {
                      Column() {
                        Row({ space: 8 }) {
                          Text(this.jobTitle(j))
                            .fontSize(14.5 * this.fontScale)
                            .fontWeight(FontWeight.Medium)
                            .fontColor(this.cMain())
                            .maxLines(1)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                            .layoutWeight(1)
                          Text(this.statusChip(j))
                            .fontSize(10.5 * this.fontScale)
                            .fontColor(this.statusTone(j))
                            .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                            .borderRadius(9)
                            .backgroundColor(this.dark ? '#232936' : '#F1F3F6')
                        }
                        .width('100%')
                        .alignItems(VerticalAlign.Center)

                        Row({ space: 8 }) {
                          Text(j.scheduleDisplay.length > 0 ? j.scheduleDisplay
                            : (j.scheduleKind.length > 0 ? j.scheduleKind : '—'))
                            .fontSize(11.5 * this.fontScale)
                            .fontColor(this.cSub())
                          if (j.nextRunAt > 0 && j.enabled) {
                            Text('· 下次 ' + fmtClock(j.nextRunAt))
                              .fontSize(11.5 * this.fontScale)
                              .fontColor(this.cSub())
                              .layoutWeight(1)
                              .maxLines(1)
                              .textOverflow({ overflow: TextOverflow.Ellipsis })
                          } else {
                            Row().layoutWeight(1)
                          }
                          if (j.lastRunAt > 0) {
                            Text(fmtAgo(j.lastRunAt))
                              .fontSize(11 * this.fontScale)
                              .fontColor(this.cSub())
                          }
                        }
                        .width('100%')
                        .alignItems(VerticalAlign.Center)
                      }
                      .alignItems(HorizontalAlign.Start)
                      .justifyContent(FlexAlign.Center)
                      .padding({ left: 14, right: 14 })
                      .height(60)
                      .borderRadius(18)
                      .backgroundColor(this.cCard())
                      .border({ width: 1, color: this.cBorder() })
                      .width('100%')
                      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
                      .onClick(() => {
                        router.pushUrl({ url: 'pages/CronDetailPage', params: { jobId: j.id } });
                      })
                    }
                    // M143：左滑动作（照对话列表：builder 必须传引用，不能立即调用）
                    // M145：onOffsetChange——面板滑回（offset 归 0）时，若其间点过暂停/恢复，就重新拉列表归位
                    .swipeAction({
                      end: {
                        builder: (): void => {
                          this.swipeActions(j);
                        }
                      } as SwipeActionItem,
                      onOffsetChange: (offset: number): void => {
                        if (Math.abs(offset) < 0.5 && this.swipeOver.size > 0) {
                          this.swipeOver.clear();
                          this.syncSwipeMap();
                          this.load();
                        }
                      }
                    } as SwipeActionOptions)
                  }, (j: CronJob) => sec.key + '-' + j.id + '-' + j.state + '-' + j.enabled + '-' + j.lastRunAt
                    + '-' + j.live + '-' + j.nextRunAt + '-' + j.failureStreak)
                }
              }, (sec: CronSection) => this.secKey(sec))
            }
          }
          .width('100%')
          .height('100%')
          .padding({ left: 14, right: 14 })
          .contentEndOffset(this.sysBottom() + 24)
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
        }
        .onRefreshing(() => {
          this.load();
        })
        .width('100%')
        .layoutWeight(1)
      }
      .width('100%')
      .height('100%')

      if (this.confirmDeleteId.length > 0) {
        Column() {
          Column({ space: 8 }) {
            Text('删除例行任务')
              .fontSize(17)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.cMain())
            Text('确定删除「' + this.confirmDeleteTitle + '」吗？删除后不再按计划运行。')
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
                  this.confirmDeleteId = '';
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
          this.confirmDeleteId = '';
        })
        .transition(TransitionEffect.OPACITY.animation({ duration: 320, curve: curves.springMotion(0.32, 0.85) }))
      }

    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.dark ? '#0B0C0F' : '#F1F3F5')
  }
}
