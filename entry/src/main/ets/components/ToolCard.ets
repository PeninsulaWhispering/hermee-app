import { ChatRow } from '../model/Reducer';

/**
 * 工具步骤行（对齐 dsh-go：安静的一行，不套卡片）：
 * 状态点（运行中=accent / 完成=灰）+ 摘要 + chevron；展开显示 mono 详情。
 */
@Component
export struct ToolCard {
  row: ChatRow = { kind: 'tool', text: '', running: false, collapsed: false, tag: '' } as ChatRow;
  dark: boolean = false;
  fontScale: number = 1.0;
  onToggle: (idx: number) => void = (idx: number): void => {};
  rowIdx: number = -1;

  build() {
    Column() {
      Row({ space: 7 }) {
        Circle({ width: 6, height: 6 })
          .fill(this.row.running ? (this.dark ? '#FBBF24' : '#D97706') : (this.dark ? '#34D399' : '#059669'))
        Text(this.row.text)
          .fontSize(12 * this.fontScale)
          .fontColor(this.dark ? '#8B93A3' : '#99182431')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(10)
          .fontColor([this.dark ? '#99EBEEF5' : '#99182431'])
          .rotate({ angle: this.row.collapsed ? 0 : 90 })
      }
      .alignItems(VerticalAlign.Center)
      .width('100%')
      .padding({ top: 4, bottom: 4 })
      if (!this.row.collapsed && !this.row.running && this.row.text.length > 0) {
        Text(this.row.text)
          .fontSize(11 * this.fontScale)
          .fontFamily('JetBrainsMono')
          .fontColor(this.dark ? '#8B93A3' : '#99182431')
          .maxLines(6)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .padding({ left: 13, top: 2, right: 2, bottom: 4 })
          .width('100%')
      }
    }
    .width('100%')
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
    .onClick(() => {
      if (this.rowIdx >= 0) {
        this.onToggle(this.rowIdx);
      }
    })
  }
}
