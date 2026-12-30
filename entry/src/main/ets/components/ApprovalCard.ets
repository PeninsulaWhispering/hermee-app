import { ApprovalItem } from '../model/Reducer';
import { AppTheme } from '../common/AppTheme';
import { curves } from '@kit.ArkUI';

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
      // 命令/说明可能很长：放进限高滚动区，底部审批按钮固定露出（原来长内容把按钮挤出屏幕且滑不动）
      Scroll() {
        Column() {
          if (this.approval !== null && this.approval!.command.length > 0) {
            Text(this.approval!.command).fontSize(13 * this.fontScale).fontColor(this.dark ? '#B8BEC9' : '#4B5563')
              .padding(6).borderRadius(6).backgroundColor(this.dark ? '#232936' : '#ECEFF3').width('100%')
          }
          if (this.approval !== null && this.approval!.description.length > 0) {
            Text(this.approval!.description).fontSize(12 * this.fontScale).fontColor(this.dark ? '#99EBEEF5' : '#55606E')
              .margin({ top: 4 }).width('100%')
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .constraintSize({ maxHeight: 300 })
      .scrollBar(BarState.Auto)
      .edgeEffect(EdgeEffect.Spring)
      .align(Alignment.TopStart)
      .margin({ top: 6 })

      Flex({ wrap: FlexWrap.Wrap }) {
        if (this.approval !== null) {
          ForEach(this.approval!.choices, (c: string, idx: number) => {
            Button(c).fontSize(13 * this.fontScale).height(34)
              // B6：首个选项 accent 主钮，其余灰底 chip
              .backgroundColor(idx === 0 ? this.accent() : (this.dark ? '#2E3340' : '#ECEFF3'))
              .fontColor(idx === 0 ? AppTheme.onAccent() : (this.dark ? '#B8BEC9' : '#4B5563'))
              .borderRadius(idx === 0 ? 8 : 999)
              .margin({ right: 8, top: 8 })
              .onClick(() => {
                if (this.onAnswer !== null) {
                  this.onAnswer!(c);
                }
              })
          }, (c: string) => c)
        }
      }
      .width('100%')
    }
    .padding(12)
    .borderRadius(12)
    .backgroundColor(this.dark ? '#1A1C22' : '#FFFFFF')
    .border({ width: 1, color: this.dark ? '#2E3340' : '#14182431' })
    .width('94%')
    .margin({ bottom: 6 })
    .transition(TransitionEffect.OPACITY.animation({ duration: 300, curve: curves.springMotion(0.32, 0.85) }))
  }
}
