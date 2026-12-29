import { parseMarkdown, parseInline, fileUri } from './MarkdownParser';
import { AppTheme } from '../common/AppTheme';
import { MdBlock, MdSpan } from './MarkdownParser';
import { pasteboard } from '@kit.BasicServicesKit';
import promptAction from '@ohos.promptAction';
import { common, Want } from '@kit.AbilityKit';

/** Markdown 渲染组件（M18 对齐 dsh-go）：标题分级 / 段落间距 / 列表分级 / 任务勾选 / 引用 / 分隔线 / 代码块带语言头 / 表格 */
@Component
export struct MarkdownText {
  src: string = '';
  hlQuery: string = '';
  textColor: string = '#182431';
  dark: boolean = false;
  fontScale: number = 1.0;
  // C3：按 src/hlQuery 缓存解析结果，src 变才重算
  private lastSrc: string = '';
  private lastQuery: string = '';
  private cachedBlocks: Array<MdBlock> = [];

  private inkColor(): string {
    return this.dark ? '#F3F4F6' : '#182431';
  }

  private subColor(): string {
    return this.dark ? '#99EBEEF5' : '#99182431';
  }

  private linkColor(): string {
    const acc = AppTheme.accent();
    if (this.dark) {
      return acc;
    }
    // M20b：浅色底上直接画 accent（如 #2FB8A6/#5B8DEF）对比度太低，链接颜色按比例压暗再画
    const hex = acc.length === 7 && acc.startsWith('#') ? acc : '#5B8DEF';
    const r = Math.round(parseInt(hex.substring(1, 3), 16) * 0.70);
    const g = Math.round(parseInt(hex.substring(3, 5), 16) * 0.70);
    const b = Math.round(parseInt(hex.substring(5, 7), 16) * 0.70);
    const h = (n: number): string => {
      const t = n.toString(16).toUpperCase();
      return t.length < 2 ? '0' + t : t;
    };
    return '#' + h(r) + h(g) + h(b);
  }

  private hlColor(): ResourceColor {
    return this.dark ? '#854D0E' : '#FDE68A';
  }

  private inlineCodeBg(): string {
    return this.dark ? '#323B4E' : '#D9DFE8';
  }

  private lineColor(): string {
    return this.dark ? '#2A3242' : '#14182431';
  }

  private codeBg(): string {
    return this.dark ? '#1E2534' : '#F3F4F6';
  }

  private codeFg(): string {
    return this.dark ? '#D1D5DB' : '#374151';
  }

  private fontSizeOf(level: number): number {
    const s = this.fontScale;
    if (level === 1) {
      return Math.round(20 * s * 10) / 10;
    }
    if (level === 2) {
      return Math.round(18 * s * 10) / 10;
    }
    if (level === 3) {
      return Math.round(16.5 * s * 10) / 10;
    }
    return Math.round(15.5 * s * 10) / 10;
  }

  /** C3：解析缓存——仅 src/hlQuery 变化时重算，流式 delta 不再全量重解析 */
  private parsedBlocks(): Array<MdBlock> {
    if (this.src !== this.lastSrc || this.hlQuery !== this.lastQuery) {
      this.lastSrc = this.src;
      this.lastQuery = this.hlQuery;
      this.cachedBlocks = parseMarkdown(this.src, this.hlQuery);
    }
    return this.cachedBlocks;
  }

  /** C1：打开链接——getHostContext + viewData want；失败降级 toast */
  private openUrl(url: string): void {
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const want: Want = {
        action: 'ohos.want.action.viewData',
        uri: url
      };
      ctx.startAbility(want).catch(() => {
        promptAction.showToast({ message: '无法打开链接', duration: 1500 });
      });
    } catch (err) {
      promptAction.showToast({ message: '无法打开链接', duration: 1500 });
    }
  }

  /** C11：代码块原文（逐行 span 拼回） */
  private codeText(b: MdBlock): string {
    let out = '';
    for (let i = 0; i < b.lines.length; i++) {
      const line = b.lines[i];
      let lineText = '';
      for (let k = 0; k < line.length; k++) {
        lineText = lineText + line[k].text;
      }
      out = out + (i > 0 ? '\n' : '') + lineText;
    }
    return out;
  }

  /** C11：复制代码块全文 */
  private copyCode(text: string): void {
    const data = pasteboard.createPlainTextData(text);
    pasteboard.getSystemPasteboard().setData(data, () => {
      promptAction.showToast({ message: '已复制', duration: 1500 });
    });
  }

  /** 代码块语言标签 */
  private langLabel(b: MdBlock): string {
    return b.lang.length > 0 ? b.lang : '代码';
  }

  /** 表格列数 */
  private colCount(b: MdBlock): number {
    let n = 0;
    for (let i = 0; i < b.cells.length; i++) {
      if (b.cells[i].length > n) {
        n = b.cells[i].length;
      }
    }
    return n;
  }

  /** 估算显示宽度：CJK 记 2 列 */
  private textWidth(s: string): number {
    let w = 0;
    for (let i = 0; i < s.length; i++) {
      const c = s.charCodeAt(i);
      w += c > 0x2E80 ? 2 : 1;
    }
    return w;
  }

  /** 表格各列宽度（vp）：按最长单元格估算，限 64–220 */
  private colWidths(b: MdBlock): Array<number> {
    const cols = this.colCount(b);
    const out: Array<number> = [];
    for (let c = 0; c < cols; c++) {
      let maxW = 3;
      for (let r = 0; r < b.cells.length; r++) {
        const row = b.cells[r];
        if (c < row.length) {
          const w = this.textWidth(row[c]);
          if (w > maxW) {
            maxW = w;
          }
        }
      }
      let px = maxW * 7.2 * this.fontScale + 20;
      if (px < 64) {
        px = 64;
      }
      if (px > 220) {
        px = 220;
      }
      out.push(Math.round(px));
    }
    return out;
  }

  /** 表格单元格 */
  private cellOf(b: MdBlock, r: number, c: number): string {
    const row = b.cells[r];
    return c < row.length ? row[c] : '';
  }

  @Builder
  spanView(spans: Array<MdSpan>, baseSize: number, bold: boolean, color: string) {
    Text() {
      ForEach(spans, (s: MdSpan, k: number) => {
        if (s.text.length > 0) {
          Span(s.text)
            .fontSize(baseSize)
            .fontWeight(s.bold || bold ? FontWeight.Bold : FontWeight.Normal)
            .fontStyle(s.italic ? FontStyle.Italic : FontStyle.Normal)
            .fontFamily(s.code ? 'JetBrainsMono' : 'MonaSans')
            .fontColor(s.link ? this.linkColor() : color)
            .decoration(s.link ? { type: TextDecorationType.Underline } : { type: TextDecorationType.None })
            .textBackgroundStyle({ color: s.hl ? this.hlColor() : (s.code ? this.inlineCodeBg() : Color.Transparent), radius: 4 })
            .onClick(() => {
              if (s.link && s.url.length > 0) {
                this.openUrl(s.url);
              }
            })
        }
      }, (s: MdSpan, k: number) => k + '-' + s.text.length + '-' + s.hl + '-' + s.code + '-' + s.url)
    }
    .lineHeight(baseSize * 1.55)
    .copyOption(CopyOptions.LocalDevice)
  }

  /** 表格单元格（支持行内 markdown：`code` / **粗体** / [链接](url)） */
  @Builder
  cellView(cell: string, bold: boolean, w: number, r: number, c: number) {
    Text() {
      ForEach(parseInline(cell, ''), (s: MdSpan) => {
        if (s.text.length > 0) {
          Span(s.text)
            .fontSize(13 * this.fontScale)
            .fontWeight(s.bold || bold ? FontWeight.Bold : FontWeight.Normal)
            .fontStyle(s.italic ? FontStyle.Italic : FontStyle.Normal)
            .fontFamily(s.code ? 'JetBrainsMono' : 'MonaSans')
            .fontColor(s.link ? this.linkColor() : this.inkColor())
            .decoration(s.link ? { type: TextDecorationType.Underline } : { type: TextDecorationType.None })
            .textBackgroundStyle({ color: s.code ? this.inlineCodeBg() : Color.Transparent, radius: 4 })
            .onClick(() => {
              if (s.link && s.url.length > 0) {
                this.openUrl(s.url);
              }
            })
        }
      }, (s: MdSpan, k: number) => k + '-' + s.text.length + '-' + s.code + '-' + s.url)
    }
    .lineHeight(18 * this.fontScale)
    .copyOption(CopyOptions.LocalDevice)
    .width(w)
    .maxLines(4)
    .textOverflow({ overflow: TextOverflow.Ellipsis })
    .padding({ left: 10, right: 10, top: 7, bottom: 7 })
    .border({ width: { right: 1 }, color: this.lineColor() })
    .backgroundColor(r === 0 ? (this.dark ? '#262D3C' : '#F1F3F7')
      : (r % 2 === 0 ? (this.dark ? '#1B2029' : '#FAFBFC') : Color.Transparent))
  }

  @Builder
  tableBlock(b: MdBlock) {
    Scroll() {
      Column() {
        ForEach(b.cells, (row: Array<string>, r: number) => {
          Row() {
            ForEach(this.colWidths(b), (w: number, c: number) => {
              this.cellView(this.cellOf(b, r, c), r === 0, w, r, c)
            }, (w: number, c: number) => r + '-' + c + '-' + w)
          }
          .alignItems(VerticalAlign.Top)
          .border({ width: { bottom: 1 }, color: this.lineColor() })
        }, (row: Array<string>, r: number) => 'tr-' + r + '-' + row.length + '-' + row.join('|').length)
      }
      .alignItems(HorizontalAlign.Start)
      .borderRadius(10)
      .border({ width: 1, color: this.lineColor() })
      .clip(true)
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .width('100%')
    .margin({ top: 6, bottom: 8 })
  }

  @Builder
  codeBlock(b: MdBlock) {
    Column() {
      // 代码块头：语言标签 + 复制
      Row() {
        Text(this.langLabel(b))
          .fontSize(11 * this.fontScale)
          .fontColor(this.subColor())
          .maxLines(1)
          .layoutWeight(1)
        Text('复制')
          .fontSize(11.5 * this.fontScale)
          .fontColor(this.dark ? '#D1D5DB' : '#4B5563')
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .borderRadius(6)
          .backgroundColor(this.dark ? '#374151' : '#14182431')
          .onClick(() => {
            this.copyCode(this.codeText(b));
          })
      }
      .alignItems(VerticalAlign.Center)
      .width('100%')
      .padding({ left: 12, right: 8, top: 6, bottom: 6 })

      Scroll() {
        Column() {
          ForEach(b.lines, (line: Array<MdSpan>, k: number) => {
            Text() {
              ForEach(line, (s: MdSpan) => {
                if (s.text.length > 0) {
                  Span(s.text)
                }
              }, (s: MdSpan, k2: number) => k2 + '-' + s.text.length)
            }
            .fontSize(13 * this.fontScale)
            .fontFamily('JetBrainsMono')
            .fontColor(this.codeFg())
            .lineHeight(20 * this.fontScale)
            .copyOption(CopyOptions.LocalDevice)
            .maxLines(1)
          }, (line: Array<MdSpan>, k: number) => k + '-' + line.length)
        }
        .alignItems(HorizontalAlign.Start)
        .padding({ left: 12, right: 12, top: 8, bottom: 10 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
    }
    .width('100%')
    .backgroundColor(this.codeBg())
    .borderRadius(10)
    .border({ width: 1, color: this.lineColor() })
    .margin({ top: 6, bottom: 8 })
    .clip(true)
  }

  @Builder
  blockView(b: MdBlock) {
    if (b.type === 'code') {
      this.codeBlock(b)
    } else if (b.type === 'tbl') {
      this.tableBlock(b)
    } else if (b.type === 'img') {
      Column() {
        Image(fileUri(b.imgPath))
          .width('100%')
          .objectFit(ImageFit.Contain)
          .borderRadius(8)
          .alt($r('app.media.app_icon'))
        if (b.imgAlt.length > 0) {
          Text(b.imgAlt)
            .fontSize(11)
            .fontColor(this.subColor())
            .margin({ top: 2 })
        }
      }
      .width('100%')
      .margin({ top: 6, bottom: 6 })
    } else if (b.type === 'h') {
      Text() {
        ForEach(b.spans, (s: MdSpan) => {
          if (s.text.length > 0) {
            Span(s.text)
              .fontSize(this.fontSizeOf(b.level))
              .fontWeight(FontWeight.Bold)
              .fontColor(s.link ? this.linkColor() : this.inkColor())
              .decoration(s.link ? { type: TextDecorationType.Underline } : { type: TextDecorationType.None })
              .textBackgroundStyle({ color: s.hl ? this.hlColor() : (s.code ? this.inlineCodeBg() : Color.Transparent), radius: 4 })
              .onClick(() => {
                if (s.link && s.url.length > 0) {
                  this.openUrl(s.url);
                }
              })
          }
        }, (s: MdSpan, k: number) => k + '-' + s.text.length + '-' + s.url)
      }
      .width('100%')
      .lineHeight(this.fontSizeOf(b.level) * 1.4)
      .textAlign(TextAlign.Start)
      .copyOption(CopyOptions.LocalDevice)
      .margin({ top: b.level <= 2 ? 12 : 8, bottom: b.level <= 2 ? 4 : 2 })
    } else if (b.type === 'li' || b.type === 'oli') {
      Row() {
        Text(b.type === 'li' ? (b.indent === 1 ? '•' : (b.indent === 2 ? '◦' : '▪')) : b.level + '.')
          .fontSize(15 * this.fontScale)
          .fontColor(this.inkColor())
          .width(b.type === 'li' ? 14 : 28)
          .textAlign(TextAlign.Start)
        Column() {
          this.spanView(b.spans, 15 * this.fontScale, false, this.inkColor())
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .alignItems(VerticalAlign.Top)
      .width('100%')
      .margin({ top: 2, bottom: 2 })
      .padding({ left: 4 + (b.indent - 1) * 16 })
    } else if (b.type === 'task') {
      Row({ space: 8 }) {
        Row() {
          if (b.checked) {
            SymbolGlyph($r('sys.symbol.checkmark'))
              .fontSize(10)
              .fontColor([AppTheme.onAccent()])
          }
        }
        .width(16)
        .height(16)
        .justifyContent(FlexAlign.Center)
        .borderRadius(4)
        .border({ width: 1.5, color: b.checked ? AppTheme.accent() : this.subColor() })
        .backgroundColor(b.checked ? AppTheme.accent() : Color.Transparent)
        .margin({ top: 3 })
        Column() {
          this.spanView(b.spans, 15 * this.fontScale, false, this.inkColor())
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .alignItems(VerticalAlign.Top)
      .width('100%')
      .margin({ top: 2, bottom: 2 })
      .padding({ left: 4 + (b.indent - 1) * 16 })
    } else if (b.type === 'quote') {
      Column() {
        this.spanView(b.spans, 14.5 * this.fontScale, false, this.subColor())
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')
      .padding({ left: 10, top: 2, bottom: 2 })
      .border({ width: { left: 3 }, color: this.dark ? '#3B4458' : '#D5DAE2' })
      .margin({ top: 6, bottom: 6 })
    } else if (b.type === 'hr') {
      Column() {
        Column().width('100%').height(1).backgroundColor(this.lineColor())
      }
      .width('100%')
      .padding({ top: 10, bottom: 10 })
    } else {
      // 段落（含 \n 多行）
      Text() {
        ForEach(b.spans, (s: MdSpan) => {
          if (s.text.length > 0) {
            Span(s.text)
              .fontSize(15 * this.fontScale)
              .fontWeight(s.bold ? FontWeight.Bold : FontWeight.Normal)
              .fontStyle(s.italic ? FontStyle.Italic : FontStyle.Normal)
              .fontFamily(s.code ? 'JetBrainsMono' : 'MonaSans')
              .fontColor(s.link ? this.linkColor() : this.inkColor())
              .decoration(s.link ? { type: TextDecorationType.Underline } : { type: TextDecorationType.None })
              .textBackgroundStyle({ color: s.hl ? this.hlColor() : (s.code ? this.inlineCodeBg() : Color.Transparent), radius: 4 })
              .onClick(() => {
                if (s.link && s.url.length > 0) {
                  this.openUrl(s.url);
                }
              })
          }
        }, (s: MdSpan, k: number) => k + '-' + s.text.length + '-' + s.hl + '-' + s.url)
      }
      .width('100%')
      .lineHeight(23 * this.fontScale)
      .textAlign(TextAlign.Start)
      .copyOption(CopyOptions.LocalDevice)
      .margin({ top: 2, bottom: 6 })
    }
  }

  build() {
    Column() {
      ForEach(this.parsedBlocks(), (b: MdBlock) => {
        this.blockView(b)
      }, (b: MdBlock, k: number) => k + '-' + b.type + '-' + b.text.length + '-' + b.lines.length + '-' + b.cells.length)
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
  }
}
