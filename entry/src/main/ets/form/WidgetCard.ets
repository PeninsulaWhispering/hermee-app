@Entry
@Component
struct WidgetCard {
  @LocalStorageProp('online') online: boolean = false;
  @LocalStorageProp('statusText') statusText: string = '离线';
  @LocalStorageProp('unreadText') unreadText: string = '未读 --';
  @LocalStorageProp('pendingText') pendingText: string = '待审批 -- · 待回答 --';
  @LocalStorageProp('timeText') timeText: string = '';
  @LocalStorageProp('bundleName') bundleName: string = '';

  build() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      // 淡化纸鹤水印：融进卡片右下角背景，不挡文字
      Image($r('app.media.hermeshi_fg'))
        .width(104)
        .height(104)
        .objectFit(ImageFit.Contain)
        .opacity(0.13)
        .rotate({ angle: -8 })
        .offset({ x: -12, y: -10 })
        .hitTestBehavior(HitTestMode.None)

      Column() {
        Row() {
          Text('我的 Hermes')
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor('#1F2937')
            .maxLines(1)
          Blank()
          Row() {
            Circle({ width: 7, height: 7 })
              .fill(this.online ? '#22C55E' : '#9CA3AF')
            Text(this.statusText)
              .fontSize(11)
              .fontColor(this.online ? '#16A34A' : '#6B7280')
              .margin({ left: 3 })
              .maxLines(1)
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Blank()

        Text(this.unreadText)
          .fontSize(24)
          .fontWeight(FontWeight.Bold)
          .fontColor('#111827')
          .maxLines(1)

        Text(this.pendingText)
          .fontSize(11)
          .fontColor('#4B5563')
          .maxLines(1)
          .margin({ top: 4 })

        Text(this.timeText.length > 0 ? '更新于 ' + this.timeText : '')
          .fontSize(9)
          .fontColor('#9CA3AF')
          .maxLines(1)
          .margin({ top: 5 })
      }
      .width('100%')
      .height('100%')
      .padding(14)
      .alignItems(HorizontalAlign.Start)
      .justifyContent(FlexAlign.Start)
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#FFFFFF')
    .onClick(() => {
      postCardAction(this, {
        action: 'router',
        bundleName: this.bundleName,
        moduleName: 'entry',
        abilityName: 'EntryAbility',
        params: { message: 'card' }
      });
    })
  }
}
