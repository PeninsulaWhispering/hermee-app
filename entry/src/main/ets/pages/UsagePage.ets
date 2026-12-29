import common from '@ohos.app.ability.common';
import router from '@ohos.router';
import promptAction from '@ohos.promptAction';
import { AppTheme } from '../common/AppTheme';
import { getServer, getCookie } from '../common/Prefs';
import { ApiClient, UsageReport, UsageDay, UsageModel } from '../net/HttpClient';
import { curves } from '@kit.ArkUI';
import { navEnterPushX, navExitPushX, navEnterPopX, navExitPopX, screenWidthVp } from '../common/PageNav';

/** M136：费用按 1 USD ≈ 7.1 CNY 折算展示（后端只给美元估算，桌面端也是 $） */
const USD_CNY: number = 7.1;

function pad2(n: number): string {
  return n < 10 ? '0' + n : '' + n;
}

/**
 * M135：用量统计页——照桌面端 设置 → 用量（app/settings/usage + api/analytics/usage）：
 * 周期 7/30/90 天，总计卡（会话数 / API 调用 / 输入 / 输出 / 缓存读取 / 思考 / 估算费用 / 实际费用）、
 * 每日柱状（按日 tokens）、按模型用量榜（tokens 排序，含会话数与估算费用）。
 */
@Entry
@Component
struct UsagePage {
  @State dark: boolean = AppTheme.isDark();
  @State fontScale: number = 1.0;
  @State acc: string = AppTheme.accent();
  @State days: number = 30;
  @State loading: boolean = true;
  @State errText: string = '';
  @State report: UsageReport | null = null;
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
    await this.load();
  }

  private async load(): Promise<void> {
    if (this.client === null) {
      return;
    }
    this.loading = true;
    this.errText = '';
    try {
      this.report = await this.client.usageAnalytics(this.days);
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

  private cLabel(): string {
    return this.dark ? '#D1D5DB' : '#374151';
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

  /** 数字缩写：1.2万 / 3.45亿 */
  private fmtNum(n: number): string {
    if (n >= 100000000) {
      return (n / 100000000).toFixed(2) + '亿';
    }
    if (n >= 10000) {
      return (n / 10000).toFixed(1) + '万';
    }
    return Math.round(n).toString();
  }

  private fmtCost(v: number): string {
    const cny = v * USD_CNY;
    if (cny <= 0) {
      return '¥0';
    }
    if (cny < 1) {
      return '¥' + cny.toFixed(4);
    }
    return '¥' + cny.toFixed(2);
  }

  private dayTokens(d: UsageDay): number {
    return d.input + d.output + d.cacheRead + d.reasoning;
  }

  /** M136：后端只返回有用量的日子 → 补零填满整个周期坐标轴（7/30/90 天） */
  private axis(): Array<UsageDay> {
    const out: Array<UsageDay> = [];
    const r = this.report;
    if (r === null) {
      return out;
    }
    const have: Map<string, UsageDay> = new Map();
    for (const d of r.daily) {
      have.set(d.day, d);
    }
    let end = new Date();
    if (r.daily.length > 0) {
      const p = r.daily[r.daily.length - 1].day.split('-');
      if (p.length === 3) {
        end = new Date(parseInt(p[0]), parseInt(p[1]) - 1, parseInt(p[2]));
      }
    }
    const n = this.days;
    for (let i = n - 1; i >= 0; i--) {
      const d = new Date(end.getFullYear(), end.getMonth(), end.getDate() - i);
      const key = d.getFullYear() + '-' + pad2(d.getMonth() + 1) + '-' + pad2(d.getDate());
      const hit = have.get(key);
      if (hit !== undefined) {
        out.push(hit);
      } else {
        out.push({
          day: key, input: 0, output: 0, cacheRead: 0, reasoning: 0,
          estimatedCost: 0, apiCalls: 0, sessions: 0
        } as UsageDay);
      }
    }
    return out;
  }

  private maxDayTokens(): number {
    let mx = 1;
    for (const d of this.axis()) {
      const t = this.dayTokens(d);
      if (t > mx) {
        mx = t;
      }
    }
    return mx;
  }

  private md(day: string): string {
    // '2026-12-25' → '12-25'
    return day.length >= 10 ? day.substring(5) : day;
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
        Text('用量统计')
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
            this.load();
          })
        }
      }
      .width('100%')
      .padding({ left: 10, right: 8, top: this.sysTop() + 6, bottom: 6 })
      .alignItems(VerticalAlign.Center)

      Scroll() {
        Column() {
          // 周期
          Row({ space: 8 }) {
            ForEach([7, 30, 90], (d: number) => {
              Text('近 ' + d + ' 天')
                .fontSize(13 * this.fontScale)
                .fontWeight(this.days === d ? FontWeight.Medium : FontWeight.Normal)
                .fontColor(this.days === d ? this.acc : this.cSub())
                .padding({ left: 14, right: 14, top: 7, bottom: 7 })
                .borderRadius(16)
                .backgroundColor(this.days === d ? (this.dark ? '#22333A' : '#E3F3F0') : this.cCard())
                .border({ width: 1, color: this.days === d ? this.acc : this.cBorder() })
                .onClick(() => {
                  if (this.days !== d) {
                    this.days = d;
                    this.load();
                  }
                })
            }, (d: number) => 'p' + d)
          }
          .width('100%')
          .margin({ bottom: 12 })

          if (this.errText.length > 0) {
            Column({ space: 8 }) {
              Text('用量统计获取失败').fontSize(14 * this.fontScale).fontColor(this.cMain())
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
          } else if (this.report !== null) {
            // 总计卡（M136：不用 @Builder 传值（按值传参不重渲染，切周期后总计不刷新）→ 直接内联绑定 this.report.totals）
            Column({ space: 14 }) {
              Text('总计').fontSize(15 * this.fontScale).fontWeight(FontWeight.Bold).fontColor(this.cMain())
                .width('100%')
              Row({ space: 8 }) {
                Column({ space: 2 }) {
                  Text('会话').fontSize(11.5 * this.fontScale).fontColor(this.cSub())
                  Text(this.fmtNum(this.report.totals.sessions)).fontSize(17 * this.fontScale)
                    .fontWeight(FontWeight.Bold).fontColor(this.cMain())
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                Column({ space: 2 }) {
                  Text('API 调用').fontSize(11.5 * this.fontScale).fontColor(this.cSub())
                  Text(this.fmtNum(this.report.totals.apiCalls)).fontSize(17 * this.fontScale)
                    .fontWeight(FontWeight.Bold).fontColor(this.cMain())
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                Column({ space: 2 }) {
                  Text('估算费用').fontSize(11.5 * this.fontScale).fontColor(this.cSub())
                  Text(this.fmtCost(this.report.totals.estimatedCost)).fontSize(17 * this.fontScale)
                    .fontWeight(FontWeight.Bold).fontColor(this.cMain())
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
              }
              .width('100%')
              Row({ space: 8 }) {
                Column({ space: 2 }) {
                  Text('输入').fontSize(11.5 * this.fontScale).fontColor(this.cSub())
                  Text(this.fmtNum(this.report.totals.input)).fontSize(17 * this.fontScale)
                    .fontWeight(FontWeight.Bold).fontColor(this.cMain())
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                Column({ space: 2 }) {
                  Text('输出').fontSize(11.5 * this.fontScale).fontColor(this.cSub())
                  Text(this.fmtNum(this.report.totals.output)).fontSize(17 * this.fontScale)
                    .fontWeight(FontWeight.Bold).fontColor(this.cMain())
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                Column({ space: 2 }) {
                  Text('思考').fontSize(11.5 * this.fontScale).fontColor(this.cSub())
                  Text(this.fmtNum(this.report.totals.reasoning)).fontSize(17 * this.fontScale)
                    .fontWeight(FontWeight.Bold).fontColor(this.cMain())
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
              }
              .width('100%')
              Row({ space: 8 }) {
                Column({ space: 2 }) {
                  Text('缓存读取').fontSize(11.5 * this.fontScale).fontColor(this.cSub())
                  Text(this.fmtNum(this.report.totals.cacheRead)).fontSize(17 * this.fontScale)
                    .fontWeight(FontWeight.Bold).fontColor(this.cMain())
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                Column({ space: 2 }) {
                  Text('实际费用').fontSize(11.5 * this.fontScale).fontColor(this.cSub())
                  Text(this.fmtCost(this.report.totals.actualCost)).fontSize(17 * this.fontScale)
                    .fontWeight(FontWeight.Bold).fontColor(this.cMain())
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                Column().layoutWeight(1)
              }
              .width('100%')
              Text('费用为本地估算（美元价格表按 1 USD ≈ ' + USD_CNY + ' CNY 折算），实际扣费以服务商账单为准')
                .fontSize(11 * this.fontScale)
                .fontColor(this.cSub())
                .width('100%')
            }
            .alignItems(HorizontalAlign.Start)
            .padding(16)
            .borderRadius(18)
            .backgroundColor(this.cCard())
            .border({ width: 1, color: this.cBorder() })
            .width('100%')
            .margin({ bottom: 12 })

            // 每日柱状图（按日 tokens）
            Column({ space: 10 }) {
              Text('按日用量（tokens）').fontSize(15 * this.fontScale).fontWeight(FontWeight.Bold)
                .fontColor(this.cMain()).width('100%')
              if (this.report.daily.length === 0) {
                Text('该周期内没有用量记录').fontSize(12.5 * this.fontScale).fontColor(this.cSub())
                  .width('100%')
              } else {
                Row({ space: this.days <= 7 ? 6 : (this.days <= 30 ? 2 : 1) }) {
                  ForEach(this.axis(), (d: UsageDay) => {
                    Column({ space: 4 }) {
                      Column()
                        .width('100%')
                        .height(this.dayTokens(d) > 0
                          ? Math.max(3, Math.round(this.dayTokens(d) / this.maxDayTokens() * 120))
                          : 1)
                        .borderRadius({ topLeft: 3, topRight: 3 })
                        .backgroundColor(this.dayTokens(d) > 0 ? this.acc : this.cBorder())
                        .opacity(this.dayTokens(d) > 0 ? 0.85 : 1)
                      Text(this.days <= 7 ? this.md(d.day) : '')
                        .fontSize(9 * this.fontScale)
                        .fontColor(this.cSub())
                        .maxLines(1)
                    }
                    .layoutWeight(1)
                    .justifyContent(FlexAlign.End)
                  }, (d: UsageDay) => d.day + '-' + this.dayTokens(d))
                }
                .width('100%')
                .height(150)
                .alignItems(VerticalAlign.Bottom)
                if (this.days > 7) {
                  Row() {
                    Text(this.md(this.axis()[0].day)).fontSize(9 * this.fontScale).fontColor(this.cSub())
                    Text(this.md(this.axis()[this.days - 1].day))
                      .fontSize(9 * this.fontScale).fontColor(this.cSub())
                  }
                  .width('100%')
                  .justifyContent(FlexAlign.SpaceBetween)
                }
                Text('峰值 ' + this.fmtNum(this.maxDayTokens()) + ' tokens/天')
                  .fontSize(11 * this.fontScale)
                  .fontColor(this.cSub())
                  .width('100%')
              }
            }
            .alignItems(HorizontalAlign.Start)
            .padding(16)
            .borderRadius(18)
            .backgroundColor(this.cCard())
            .border({ width: 1, color: this.cBorder() })
            .width('100%')
            .margin({ bottom: 12 })

            // 按模型
            Column({ space: 10 }) {
              Text('按模型').fontSize(15 * this.fontScale).fontWeight(FontWeight.Bold)
                .fontColor(this.cMain()).width('100%')
              if (this.report.byModel.length === 0) {
                Text('没有模型用量').fontSize(12.5 * this.fontScale).fontColor(this.cSub()).width('100%')
              } else {
                ForEach(this.report.byModel, (m: UsageModel, idx: number) => {
                  Column({ space: 4 }) {
                    Row({ space: 6 }) {
                      Text((idx + 1) + '. ' + m.model)
                        .fontSize(13.5 * this.fontScale)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(this.cMain())
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .layoutWeight(1)
                      Text(this.fmtCost(m.estimatedCost))
                        .fontSize(13 * this.fontScale)
                        .fontColor(this.acc)
                    }
                    .width('100%')
                    .alignItems(VerticalAlign.Center)
                    Text('输入 ' + this.fmtNum(m.input) + ' · 输出 ' + this.fmtNum(m.output)
                      + ' · ' + this.fmtNum(m.apiCalls) + ' 次调用 · ' + this.fmtNum(m.sessions) + ' 会话')
                      .fontSize(11.5 * this.fontScale)
                      .fontColor(this.cSub())
                      .width('100%')
                  }
                  .width('100%')
                  .padding({ top: 4, bottom: 4 })
                }, (m: UsageModel, idx: number) => idx + ':' + m.model)
              }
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
    .backgroundColor(this.dark ? '#0B0C0F' : '#F1F3F5')
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}
