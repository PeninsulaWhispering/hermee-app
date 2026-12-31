import { ChatRow } from '../model/Reducer';
import { ToolCard } from './ToolCard';
import { MarkdownText } from './MarkdownText';
import { splitHighlight, HlSeg } from './MarkdownParser';
import { argb, over, shade } from '../common/theme';
import { pasteboard } from '@kit.BasicServicesKit';
import promptAction from '@ohos.promptAction';

/** 一组消息行：用户单行；助手=连续内容行（平铺，无气泡背板） */
export interface BubbleGroup {
  isUser: boolean;
  rows: Array<ChatRow>;
  startIdx: number;
  running: boolean;
  /** 回合级稳定键（前置用户消息 msgId/文本哈希），跨流式重建保持不变 */
  turnKey: string;
}

/** 思考/工具展开态：存模块级 Map（键=turnKey）。流式期间 ForEach 键变化会重建
 *  MessageBubble 组件，@State 会被重置——展开状态必须放在组件外才能「展开后不自动折叠」 */
const processOpenMap: Map<string, boolean> = new Map();

export function bubbleTurnKeyOf(grp: BubbleGroup | null): string {
  if (grp === null || grp.rows.length === 0) {
    return '';
  }
  if (grp.turnKey !== undefined && grp.turnKey.length > 0) {
    return grp.turnKey;
  }
  const r0 = grp.rows[0];
  if (r0.msgId !== undefined && r0.msgId > 0) {
    return 'm' + r0.msgId;
  }
  let h = 0;
  const s = r0.text.substring(0, 24);
  for (let i = 0; i < s.length; i++) {
    h = (h * 31 + s.charCodeAt(i)) % 1000003;
  }
  return (grp.isUser ? 'u' : 't') + h + '-' + (r0.ts !== undefined ? r0.ts : 0);
}

/** M123：正文占位——三点脉冲（当前点放大+全亮，其余小+半透明），替代静态「…」 */
@Component
struct TypingDots {
  @Prop dotColor: string = '#5B8DEF';
  @State phase: number = 0;
  private timer: number = -1;

  aboutToAppear(): void {
    this.timer = setInterval(() => {
      this.phase = (this.phase + 1) % 3;
    }, 320);
  }

  aboutToDisappear(): void {
    if (this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
  }

  build() {
    Row({ space: 6 }) {
      Circle({ width: 7, height: 7 })
        .fill(this.dotColor)
        .opacity(this.phase === 0 ? 0.95 : 0.22)
        .scale({ x: this.phase === 0 ? 1.15 : 0.8, y: this.phase === 0 ? 1.15 : 0.8 })
        .animation({ duration: 300, curve: Curve.EaseInOut })
      Circle({ width: 7, height: 7 })
        .fill(this.dotColor)
        .opacity(this.phase === 1 ? 0.95 : 0.22)
        .scale({ x: this.phase === 1 ? 1.15 : 0.8, y: this.phase === 1 ? 1.15 : 0.8 })
        .animation({ duration: 300, curve: Curve.EaseInOut })
      Circle({ width: 7, height: 7 })
        .fill(this.dotColor)
        .opacity(this.phase === 2 ? 0.95 : 0.22)
        .scale({ x: this.phase === 2 ? 1.15 : 0.8, y: this.phase === 2 ? 1.15 : 0.8 })
        .animation({ duration: 300, curve: Curve.EaseInOut })
    }
    .alignItems(VerticalAlign.Center)
  }
}

/**
 * 消息渲染（对齐 dsh-go / webapp）：
 * - 助手：正文直接平铺在页面底色上（不套卡片、不描边、不打徽标），思考与工具收成一行安静的小字。
 * - 用户：右对齐 accent 低饱和圆角气泡。
 */
@Component
export struct MessageBubble {
  group: BubbleGroup | null = null;
  hlQuery: string = '';
  dark: boolean = false;
  fontScale: number = 1.0;
  userBg: string = '#2A3550';
  userFg: string = '#E8ECF4';
  accent: string = '#5B8DEF';
  // M163：聊天气泡美化（移植桌面端 chat-bubbles 插件，按手机窄屏适配）
  bubbleOn: boolean = true;
  bubbleUser: string = '#34C759';
  bubbleAssistant: string = '#8E8E93';
  bubbleBadges: boolean = true;
  onToggleCollapse: ((idx: number) => void) | null = null;
  canRetry: boolean = false;
  onRetry: (() => void) | null = null;
  onFork: ((msgId: number) => void) | null = null;
  onEditUser: ((startIdx: number) => void) | null = null;
  @State processOpen: boolean = false;   // 思考/工具折叠区（默认收起；真实状态存 processOpenMap）

  aboutToAppear(): void {
    // 组件可能因流式更新被 ForEach 重建（键含 running/collapsed/行数），从模块级 Map 恢复展开态
    this.processOpen = processOpenMap.get(bubbleTurnKeyOf(this.group)) === true;
  }
  @State userTimeOpen: boolean = false;  // 轻点用户气泡显示时间（对齐 dsh-go）

  /** 组内是否有思考/工具过程行 */
  private hasProcess(): boolean {
    if (this.group === null) {
      return false;
    }
    for (let i = 0; i < this.group.rows.length; i++) {
      const k = this.group.rows[i].kind;
      if (k === 'reasoning' || k === 'tool') {
        return true;
      }
    }
    return false;
  }

  /** M116：思考段数——连续 reasoning 行合并算 1 段（工具调用打断后重新计数） */
  private reasonSegs(): number {
    if (this.group === null) {
      return 0;
    }
    let segs = 0;
    let prev = '';
    for (let i = 0; i < this.group.rows.length; i++) {
      const k = this.group.rows[i].kind;
      if (k !== 'reasoning' && k !== 'tool') {
        continue;
      }
      if (k === 'reasoning' && prev !== 'r') {
        segs++;
        prev = 'r';
      } else if (k === 'tool') {
        prev = 't';
      }
    }
    return segs;
  }

  /** M116：工具调用次数=工具行数（M17.2 曾把一批连续工具压成 1 项，用户看到的「调了很多轮却只有 1 项」即此） */
  private toolCalls(): number {
    if (this.group === null) {
      return 0;
    }
    let n = 0;
    for (let i = 0; i < this.group.rows.length; i++) {
      if (this.group.rows[i].kind === 'tool') {
        n++;
      }
    }
    return n;
  }

  private processTitle(): string {
    const rs = this.reasonSegs();
    const tc = this.toolCalls();
    if (rs > 0 || tc > 0) {
      const parts: Array<string> = [];
      if (rs > 0) {
        parts.push(rs + ' 段思考');
      }
      if (tc > 0) {
        parts.push(tc + ' 次工具');
      }
      return '思考与工具 · ' + parts.join(' · ');
    }
    const anyRunning = this.group !== null && this.group.running;
    return anyRunning ? '思考中…' : '思考过程';
  }

  private rowText(r: ChatRow): string {
    if (r.kind === 'assistant' && r.text.length === 0) {
      return r.running ? '…' : '';
    }
    return r.text;
  }

  /** 本轮助手正文（复制用） */
  private assistantText(): string {
    let all = '';
    if (this.group !== null) {
      for (let i = 0; i < this.group.rows.length; i++) {
        const r = this.group.rows[i];
        if (r.kind === 'assistant' && r.text.length > 0) {
          all = all + (all.length > 0 ? '\n\n' : '') + r.text;
        }
      }
    }
    return all;
  }

  /** 长按复制全文 */
  private copyText(text: string): void {
    const data = pasteboard.createPlainTextData(text);
    pasteboard.getSystemPasteboard().setData(data, () => {
      promptAction.showToast({ message: '已复制', duration: 1500 });
    });
  }

  /** 用户消息纯文本高亮分段（不用 Markdown 解析，防误伤用户输入语法） */
  private hlSegs(text: string): Array<HlSeg> {
    const out: Array<HlSeg> = [];
    if (this.hlQuery.length === 0) {
      out.push({ t: text, hl: false } as HlSeg);
      return out;
    }
    const lower = text.toLowerCase();
    const q = this.hlQuery.toLowerCase();
    let from = 0;
    while (from <= text.length) {
      const at = lower.indexOf(q, from);
      if (at < 0) {
        out.push({ t: text.substring(from), hl: false } as HlSeg);
        break;
      }
      if (at > from) {
        out.push({ t: text.substring(from, at), hl: false } as HlSeg);
      }
      out.push({ t: text.substring(at, at + q.length), hl: true } as HlSeg);
      from = at + q.length;
    }
    return out;
  }

  @Builder
  userHlText(text: string) {
    ForEach(this.hlSegs(text), (seg: HlSeg) => {
      Span(seg.t)
        .fontSize(15 * this.fontScale)
        .fontColor(this.userTextColor())
        .textBackgroundStyle({ color: seg.hl ? (this.dark ? '#854D0E' : '#FDE68A') : Color.Transparent, radius: 4 })
    }, (seg: HlSeg, k: number) => k + '-' + seg.t.length + '-' + seg.hl)
  }

  /** M163：气泡内文字色——气泡开启时为主题正文色混 14% 气泡基色（对齐桌面插件 color-mix(base 86%, cb 14%)） */
  private userTextColor(): string {
    if (!this.bubbleOn) {
      return this.userFg;
    }
    const base = this.dark ? '#F3F4F6' : '#182431';
    return over(base, this.bubbleUser, 0.14);
  }

  build() {
    if (this.group !== null && this.group.isUser) {
      this.buildUser()
    } else if (this.group !== null) {
      this.buildAssistant()
    }
  }

  /** 用户消息时间 HH:MM（无 ts 返回空） */
  private userTime(): string {
    if (this.group === null || this.group.rows.length === 0) {
      return '';
    }
    const ts = this.group.rows[0].ts;
    if (ts === undefined || ts <= 0) {
      return '';
    }
    const d = new Date(ts);
    const hh = d.getHours() < 10 ? '0' + d.getHours() : '' + d.getHours();
    const mm = d.getMinutes() < 10 ? '0' + d.getMinutes() : '' + d.getMinutes();
    return hh + ':' + mm;
  }

  /** 复制按钮（用户消息） */
  @Builder
  copyBtn() {
    SymbolGlyph($r('sys.symbol.doc_text_on_doc_text'))
      .fontSize(16 * this.fontScale)
      .fontColor([this.dark ? '#8B93A3' : '#55606E'])
      .padding(6)
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.92 })
      .onClick(() => {
        if (this.group !== null && this.group.rows.length > 0) {
          this.copyText(this.group.rows[0].text);
        }
      })
  }

  /** 编辑按钮（用户消息，编辑后重发） */
  @Builder
  editBtn() {
    if (this.onEditUser !== null) {
      SymbolGlyph($r('sys.symbol.square_and_pencil'))
        .fontSize(16 * this.fontScale)
        .fontColor([this.dark ? '#8B93A3' : '#55606E'])
        .padding(6)
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.92 })
        .onClick(() => {
          if (this.group !== null && this.onEditUser !== null) {
            this.onEditUser(this.group.startIdx);
          }
        })
    }
  }

  /** 原生样式：气泡外下方操作行（占满行、图标靠右） */
  @Builder
  userActionsOutside() {
    Row({ space: 2 }) {
      Blank().layoutWeight(1)
      this.copyBtn()
      this.editBtn()
    }
    .width('100%')
  }

  /** 气泡美化：气泡内底部操作行（靠右、宽度自适应内容，不撑宽气泡） */
  @Builder
  userActionsInline() {
    Row({ space: 2 }) {
      this.copyBtn()
      this.editBtn()
    }
    .alignSelf(ItemAlign.End)
  }

  /**
   * 用户消息：M163 气泡美化开启 = 玻璃气泡（宽度自适应内容，最长与 HERMES 气泡同宽）+ 气泡上方「我」徽标 + 气泡内复制/编辑行；
   * 关闭 = 原生 accent 低饱和圆角条 + 气泡外操作行
   */
  @Builder
  buildUser() {
    Column() {
      if (this.bubbleOn) {
        // 「我」徽标：与 HERMES 徽标同形态（气泡头部行），靠右保留「我的消息在右」的方位感；M163d 可整体隐藏
        if (this.bubbleBadges) {
          Row() {
            Blank()
            Text('我')
              .fontSize(11 * this.fontScale)
              .fontWeight(FontWeight.Bold)
              .fontColor('#FFFFFF')
              .padding({ left: 10, right: 10, top: 2, bottom: 2 })
              .borderRadius(999)
              .linearGradient({
                angle: 180,
                colors: [[over(this.bubbleUser, '#FFFFFF', 0.22), 0], [this.bubbleUser, 1]]
              })
              .border({ width: 1, color: {
                left: argb(this.bubbleUser, 0.55), right: argb(this.bubbleUser, 0.55),
                bottom: argb(this.bubbleUser, 0.45), top: argb(shade(this.bubbleUser, 0.40), 0.60)
              } })
              .shadow({ radius: 6, color: argb(this.bubbleUser, 0.35), offsetX: 0, offsetY: 2 })
          }
          .width('100%')
          .margin({ bottom: 6 })
        }

        // 气泡宽度自适应内容（短消息不占满整行），最长可到整行与 HERMES 气泡同宽
        Row() {
          Blank().layoutWeight(1)
          Column() {
            Text() {
              this.userHlText(this.group!.rows[0].text)
            }
            .lineHeight(22 * this.fontScale)
            .copyOption(CopyOptions.LocalDevice)
            .onClick(() => {
              this.userTimeOpen = !this.userTimeOpen;
            })
            // M163：复制 / 编辑操作行移入气泡内（和 HERMES 气泡一致）
            this.userActionsInline()
            if (this.userTimeOpen && this.userTime().length > 0) {
              Text(this.userTime())
                .fontSize(11 * this.fontScale)
                .fontColor(this.dark ? '#99EBEEF5' : '#55606E')
                .textAlign(TextAlign.End)
                .alignSelf(ItemAlign.End)
                .margin({ top: 2 })
            }
          }
          .alignItems(HorizontalAlign.Start)
          .constraintSize({ maxWidth: '100%' })
          .padding({ left: 13, right: 13, top: 10, bottom: 8 })
          .borderRadius(16)
          .linearGradient({
            angle: 180,
            colors: [[argb(this.bubbleUser, 0.44), 0], [argb(this.bubbleUser, 0.28), 1]]
          })
          .border({ width: 1, color: {
            left: argb(this.bubbleUser, 0.50), right: argb(this.bubbleUser, 0.50),
            bottom: argb(this.bubbleUser, 0.42), top: argb(shade(this.bubbleUser, 0.35), 0.60)
          } })
          .shadow({ radius: this.dark ? 16 : 10, color: argb(this.bubbleUser, this.dark ? 0.28 : 0.18), offsetX: 0, offsetY: 4 })
        }
        .width('100%')
      } else {
        Row() {
          Blank().layoutWeight(1)
          Text() {
            this.userHlText(this.group!.rows[0].text)
          }
          .lineHeight(22 * this.fontScale)
          .copyOption(CopyOptions.LocalDevice)
          .padding({ left: 14, right: 14, top: 9, bottom: 9 })
          .borderRadius(18)
          .backgroundColor(this.userBg)
          .constraintSize({ maxWidth: '82%' })
          .onClick(() => {
            this.userTimeOpen = !this.userTimeOpen;
          })
        }
        .width('100%')
        // M22：用户消息也有操作图标（对齐桌面端：复制 / 编辑后重发）
        Row() {
          this.userActionsOutside()
        }
        .width('100%')
        .padding({ right: 2 })
        .margin({ top: 2 })
        if (this.userTimeOpen && this.userTime().length > 0) {
          Text(this.userTime())
            .fontSize(11 * this.fontScale)
            .fontColor(this.dark ? '#99EBEEF5' : '#55606E')
            .width('100%')
            .textAlign(TextAlign.End)
            .margin({ top: 4, right: 4 })
        }
      }
    }
    .width('100%')
    .padding({ top: 4 })
  }

  /** 助手正文内容（思考过程 + 正文 + 底部操作行）：气泡开/关共用 */
  @Builder
  assistantBody() {
    Column() {
      // 思考 + 工具：一行安静小字（默认收起），展开显示思考文本与工具步骤
      if (this.hasProcess()) {
        Column() {
          Row({ space: 5 }) {
            // M121：进行中用系统原生 LoadingProgress（自带流畅动画渲染线程），替代 JS 定时器转 30° 的箭头（帧率不够显卡）；结束仍是静态 ✔
            if (this.group!.running) {
              LoadingProgress()
                .width(13)
                .height(13)
                .color(this.accent)
            } else {
              SymbolGlyph($r('sys.symbol.checkmark'))
                .fontSize(12)
                .fontColor([this.dark ? '#99EBEEF5' : '#55606E'])
            }
            Text(this.processTitle())
              .fontSize(12 * this.fontScale)
              .fontColor(this.dark ? '#8B93A3' : '#55606E')
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            SymbolGlyph($r('sys.symbol.chevron_right'))
              .fontSize(11)
              .fontColor([this.dark ? '#99EBEEF5' : '#55606E'])
              .rotate({ angle: this.processOpen ? 90 : 0 })
          }
          .alignItems(VerticalAlign.Center)
          .width('100%')
          .padding({ top: 6, bottom: 6 })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          .onClick(() => {
            this.processOpen = !this.processOpen;
            const tk = bubbleTurnKeyOf(this.group);
            if (tk.length > 0) {
              processOpenMap.set(tk, this.processOpen);
            }
          })
          if (this.processOpen) {
            Column() {
              ForEach(this.group!.rows, (r: ChatRow, k: number) => {
                if (r.kind === 'reasoning') {
                  Text(r.text.length > 0 ? r.text : '…')
                    .fontSize(12 * this.fontScale)
                    .fontColor(this.dark ? '#8B93A3' : '#55606E')
                    .lineHeight(19 * this.fontScale)
                    .width('100%')
                    .margin({ top: 4, bottom: 4 })
                } else if (r.kind === 'tool') {
                  Column() {
                    ToolCard({ row: r, dark: this.dark, fontScale: this.fontScale,
                      onToggle: (idx: number): void => {
                        if (this.onToggleCollapse !== null) {
                          this.onToggleCollapse!(idx);
                        }
                      }, rowIdx: this.group!.startIdx + k })
                  }
                  .width('100%')
                  .margin({ top: 2, bottom: 2 })
                }
              }, (r: ChatRow, k: number) => 'p-' + this.group!.startIdx + '-' + k + '-' + r.kind + '-' + r.tag + '-' + r.running + '-' + r.collapsed)
            }
            .alignItems(HorizontalAlign.Start)
            .width('100%')
            .padding({ left: 9, right: 2, top: 2, bottom: 4 })
            .margin({ bottom: 4 })
            .border({ width: { left: 2 }, color: this.dark ? '#2E3340' : '#14182431' })
          }
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
        .margin({ bottom: 2 })
      }

      // 正文与提示行（按时间顺序，平铺）
      ForEach(this.group!.rows, (r: ChatRow, k: number) => {
        if (r.kind === 'assistant') {
          if (r.text.length > 0 || r.running) {
            if (r.text.length > 0) {
              Column() {
                MarkdownText({
                  src: r.text,
                  hlQuery: this.hlQuery,
                  dark: this.dark,
                  fontScale: this.fontScale
                })
              }
              .alignItems(HorizontalAlign.Start)
              .width('100%')
              .margin({ bottom: 2 })
            } else {
              // M123：正文未出时不再显示单个「…」，改三点脉冲动画（呼吸波纹）
              Row() {
                TypingDots({ dotColor: this.accent })
              }
              .width('100%')
              .padding({ left: 2, top: 6, bottom: 8 })
            }
          }
        } else if (r.kind === 'notice') {
          Row({ space: 5 }) {
            SymbolGlyph($r('sys.symbol.info_circle'))
              .fontSize(13).fontColor([this.dark ? '#8B93A3' : '#55606E'])
            Text(this.rowText(r))
              .fontSize(13 * this.fontScale)
              .fontColor(this.dark ? '#8B93A3' : '#55606E')
              .layoutWeight(1)
          }
          .alignItems(VerticalAlign.Center)
          .width('100%')
          .margin({ bottom: 6 })
        } else if (r.kind === 'error') {
          Row({ space: 5 }) {
            SymbolGlyph($r('sys.symbol.exclamationmark_triangle'))
              .fontSize(13).fontColor([this.dark ? '#F87171' : '#B42318'])
            Text(this.rowText(r))
              .fontSize(13 * this.fontScale)
              .fontColor(this.dark ? '#F87171' : '#B42318')
              .layoutWeight(1)
          }
          .alignItems(VerticalAlign.Center)
          .width('100%')
          .margin({ bottom: 6 })
        }
      }, (r: ChatRow, k: number) => 'b-' + this.group!.startIdx + '-' + k + '-' + r.kind + '-' + r.tag + '-' + r.running)

      // 底部操作行（对齐 dsh-go）：复制 / 重新回答 / 分叉 + 元信息
      if (!this.group!.running && (this.assistantText().length > 0 || this.lastMeta().length > 0)) {
        Column() {
          // M22：图标化（对齐桌面端 codicon：copy / refresh / repo-fork），不再用文字按钮
          Row({ space: 2 }) {
            if (this.assistantText().length > 0) {
              SymbolGlyph($r('sys.symbol.doc_text_on_doc_text'))
                .fontSize(16 * this.fontScale)
                .fontColor([this.dark ? '#8B93A3' : '#55606E'])
                .padding(6)
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.92 })
                .onClick(() => {
                  this.copyText(this.assistantText());
                })
            }
            if (this.canRetry && this.onRetry !== null) {
              SymbolGlyph($r('sys.symbol.arrow_clockwise'))
                .fontSize(16 * this.fontScale)
                .fontColor([this.dark ? '#8B93A3' : '#55606E'])
                .padding(6)
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.92 })
                .onClick(() => {
                  if (this.onRetry !== null) {
                    this.onRetry();
                  }
                })
            }
            if (this.forkMsgId() > 0 && this.onFork !== null) {
              // 原来是 arrow_triangle_divide 但箭头朝下；旋转 90° 保持分叉图形、方向朝右
              SymbolGlyph($r('sys.symbol.arrow_triangle_divide'))
                .fontSize(16 * this.fontScale)
                .fontColor([this.dark ? '#8B93A3' : '#55606E'])
                .rotate({ angle: -90 })
                .padding(6)
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.92 })
                .onClick(() => {
                  if (this.onFork !== null) {
                    this.onFork(this.forkMsgId());
                  }
                })
            }
            // M117：耗时 · 步数 · tokens 小字挪到操作图标右侧同一行（原来另起一行）
            if (this.lastMeta().length > 0) {
              Text(this.lastMeta())
                .fontSize(11 * this.fontScale)
                .fontColor(this.dark ? '#99EBEEF5' : '#55606E')
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
                .margin({ left: 6 })
            }
          }
          .alignItems(VerticalAlign.Center)
          .width('100%')
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
        .margin({ top: 6 })
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
  }

  /**
   * 助手：M163 气泡美化开启 = 「HERMES」徽标作气泡头部行 + 玻璃气泡包裹正文
   * （手机窄屏适配：徽标不占左侧 76px 徽标列，正文气泡全宽，对齐桌面插件 ≤640px 布局）；
   * 关闭 = 正文平铺，过程收成一行安静小字，底部一行操作（复制）+ 元信息
   */
  @Builder
  buildAssistant() {
    Column() {
      if (this.bubbleOn) {
        if (this.bubbleBadges) {
          Row() {
            Text('HERMES')
              .fontSize(11 * this.fontScale)
              .fontWeight(FontWeight.Bold)
              .letterSpacing(0.8)
              .fontColor('#FFFFFF')
              .padding({ left: 10, right: 10, top: 2, bottom: 2 })
              .borderRadius(999)
              .linearGradient({
                angle: 180,
                colors: [[over(this.bubbleAssistant, '#FFFFFF', 0.22), 0], [this.bubbleAssistant, 1]]
              })
              .border({ width: 1, color: {
                left: argb(this.bubbleAssistant, 0.55), right: argb(this.bubbleAssistant, 0.55),
                bottom: argb(this.bubbleAssistant, 0.45), top: argb(shade(this.bubbleAssistant, 0.40), 0.60)
              } })
              .shadow({ radius: 6, color: argb(this.bubbleAssistant, 0.35), offsetX: 0, offsetY: 2 })
          }
          .width('100%')
          .margin({ bottom: 6 })
        }

        Column() {
          this.assistantBody()
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
        .padding({ left: 13, right: 13, top: 10, bottom: 8 })
        .borderRadius(16)
        .linearGradient({
          angle: 180,
          colors: [[argb(this.bubbleAssistant, this.dark ? 0.20 : 0.18), 0],
            [argb(this.bubbleAssistant, this.dark ? 0.10 : 0.09), 1]]
        })
        .border({ width: 1, color: {
          left: argb(this.bubbleAssistant, 0.38), right: argb(this.bubbleAssistant, 0.38),
          bottom: argb(this.bubbleAssistant, 0.32), top: argb(shade(this.bubbleAssistant, 0.45), 0.55)
        } })
        .shadow({ radius: this.dark ? 16 : 10, color: argb(this.bubbleAssistant, this.dark ? 0.24 : 0.14), offsetX: 0, offsetY: 4 })
      } else {
        Column() {
          this.assistantBody()
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
        .padding({ left: 4, right: 4, top: 2, bottom: 2 })
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
  }

  /** 组内用于分叉的消息 id（优先最后一个 assistant 行） */
  private forkMsgId(): number {
    if (this.group === null) {
      return 0;
    }
    let any = 0;
    for (let i = this.group.rows.length - 1; i >= 0; i--) {
      const r = this.group.rows[i];
      const id = r.msgId !== undefined ? r.msgId : 0;
      if (id > 0) {
        if (r.kind === 'assistant') {
          return id;
        }
        if (any === 0) {
          any = id;
        }
      }
    }
    return any;
  }

  /** 组内最后一个 assistant 行的 meta（无则空） */
  private lastMeta(): string {
    if (this.group === null) {
      return '';
    }
    for (let i = this.group.rows.length - 1; i >= 0; i--) {
      if (this.group.rows[i].kind === 'assistant') {
        const m = this.group.rows[i].meta;
        return m !== undefined ? m : '';
      }
    }
    return '';
  }
}
