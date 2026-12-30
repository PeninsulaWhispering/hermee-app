@Entry
@Component
struct WidgetCard {
  @LocalStorageProp('online') online: boolean = false;
  @LocalStorageProp('statusText') statusText: string = '离线';
  @LocalStorageProp('todoText') todoText: string = '待办 --';
  @LocalStorageProp('timeText') timeText: string = '';
  @LocalStorageProp('bundleName') bundleName: string = '';

  build() {
    Column() {
      Text('家里 Hermes')
        .fontSize(13)
        .fontWeight(FontWeight.Bold)
        .fontColor('#182431')
        .maxLines(1)
        .width('100%')
      Row({ space: 4 }) {
        Text('●')
          .fontSize(9)
          .fontColor(this.online ? '#22C55E' : '#9CA3AF')
        Text(this.statusText)
          .fontSize(11)
          .fontColor(this.online ? '#15803D' : '#6B7280')
      }
      .alignItems(VerticalAlign.Center)
      .margin({ top: 2 })

      Blank()

      Text(this.todoText)
        .fontSize(22)
        .fontWeight(FontWeight.Bold)
        .fontColor('#182431')
        .maxLines(1)
        .width('100%')
      Text(this.timeText.length > 0 ? ('更新于 ' + this.timeText) : ' ')
        .fontSize(10)
        .fontColor('#8A93A3')
        .margin({ top: 2 })
        .width('100%')
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16, top: 14, bottom: 14 })
    .alignItems(HorizontalAlign.Start)
    .backgroundColor('#F7F9FC')
    .borderRadius(16)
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
