@Entry
@Component
struct Index {
  build() {
    Column({space: 12}) {
      Text('LinkFlow · FD 诊断').fontSize(24)
      Text('临时测试程序，仅统计本进程的文件描述符。').fontSize(16)
      Text('完成后将恢复原版。').fontSize(16)
    }.height('100%').width('100%').justifyContent(FlexAlign.Center).padding(28)
  }
}
