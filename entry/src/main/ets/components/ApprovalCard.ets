import { ApprovalItem } from '../model/Reducer';
import { AppTheme } from '../common/AppTheme';

/** 审批卡（§8.1）：批D 深色化——白卡/深卡，蓝主钮灰次钮随主题换色 */
@Component
export struct ApprovalCard {
  approval: ApprovalItem | null = null;
  dark: boolean = false;
  fontScale: number = 1.0;
  onAnswer: ((choice: string) => void) | null = null;

  private accent(): string {
    return AppTheme.accent();
  }

  build() {
    Column() {
      Text('需要审批').fontSize(14 * this.fontScale).fontWeight(FontWeight.Bold)
        .fontColor(this.dark ? '#F3F4F6' : '#182431')
      if (this.approval !== null && this.approval!.command.length > 0) {
        Text(this.approval!.command).fontSize(13 * this.fontScale).fontColor(this.dark ? '#B8BEC9' : '#4B5563')
          .padding(6).borderRadius(6).backgroundColor(this.dark ? '#232936' : '#ECEFF3').width('100%')
          .margin({ top: 6 })
      }
      if (this.approval !== null && this.approval!.description.length > 0) {
        Text(this.approval!.description).fontSize(12 * this.fontScale).fontColor(this.dark ? '#99EBEEF5' : '#55606E')
          .margin({ top: 4 })
      }
      Row({ space: 8 }) {
        if (this.approval !== null) {
          ForEach(this.approval!.choices, (c: string, idx: number) => {
            Button(c).fontSize(13 * this.fontScale).height(34)
              // B6：首个选项 accent 主钮，其余灰底 chip
              .backgroundColor(idx === 0 ? this.accent() : (this.dark ? '#2E3340' : '#ECEFF3'))
              .fontColor(idx === 0 ? AppTheme.onAccent() : (this.dark ? '#B8BEC9' : '#4B5563'))
              .borderRadius(idx === 0 ? 8 : 999)
              .onClick(() => {
                if (this.onAnswer !== null) {
                  this.onAnswer!(c);
                }
              })
          }, (c: string) => c)
        }
      }
      .margin({ top: 10 })
    }
    .padding(12)
    .borderRadius(12)
    .backgroundColor(this.dark ? '#1A1C22' : '#FFFFFF')
    .border({ width: 1, color: this.dark ? '#2E3340' : '#14182431' })
    .width('94%')
    .margin({ bottom: 6 })
  }
}
