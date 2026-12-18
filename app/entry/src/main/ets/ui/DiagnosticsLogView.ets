import type { ProbeEvent } from '../common/ProbeModels';
import { Sanitizer } from '../common/Sanitizer';
import { ClientFormatters, ThemeColors } from './ThemeTokens';

export type DiagnosticsFilterKind = 'all' | 'connection' | 'network' | 'power';

@Component
export struct DiagnosticsLogView {
  @Prop events: Array<ProbeEvent> = [];
  @Prop exportedPath: string = '';
  @Prop exportedPreviewJson: string = '';

  onBack: () => void = () => {};
  onExportAnonymous: () => void = () => {};
  onRefreshLogs: () => void = () => {};

  @State private activeFilter: DiagnosticsFilterKind = 'all';
  @State private showExportPreview: boolean = false;

  private filteredEvents(): Array<ProbeEvent> {
    const out: Array<ProbeEvent> = [];
    for (let i = this.events.length - 1; i >= 0; i--) {
      const ev: ProbeEvent = this.events[i];
      if (this.activeFilter === 'connection' && ev.category !== 'vpn') {
        continue;
      }
      if (this.activeFilter === 'network' && ev.category !== 'network') {
        continue;
      }
      if (this.activeFilter === 'power' && ev.category !== 'power' && ev.category !== 'system') {
        continue;
      }
      out.push(ev);
      if (out.length >= 120) {
        break;
      }
    }
    return out;
  }

  private categoryTitle(cat: string): string {
    switch (cat) {
      case 'vpn':
        return '连接状态';
      case 'network':
        return '网络切换';
      case 'power':
        return '电池与省电';
      case 'system':
        return '系统事件';
      default:
        return '运行记录';
    }
  }

  private levelColor(level: string): string {
    if (level === 'error') {
      return ThemeColors.ERROR_RED;
    }
    if (level === 'warn') {
      return ThemeColors.WARN_AMBER;
    }
    return ThemeColors.SUCCESS_GREEN;
  }

  private levelSymbol(level: string): string {
    if (level === 'error') {
      return '✕';
    }
    if (level === 'warn') {
      return '!';
    }
    return '✓';
  }

  @Builder
  private buildFilterPill(label: string, kind: DiagnosticsFilterKind) {
    Text(label)
      .fontSize(12)
      .fontWeight(this.activeFilter === kind ? 600 : FontWeight.Normal)
      .fontColor(this.activeFilter === kind ? ThemeColors.TEXT_PRIMARY : ThemeColors.TEXT_MUTED)
      .textAlign(TextAlign.Center)
      .padding({ left: 10, right: 10, top: 7, bottom: 7 })
      .backgroundColor(this.activeFilter === kind ? ThemeColors.BUTTON_BLUE : ThemeColors.BG_CARD)
      .border({ width: 1, color: this.activeFilter === kind ? ThemeColors.PRIMARY_BLUE : ThemeColors.BORDER_SUBTLE })
      .borderRadius(10)
      .layoutWeight(1)
      .onClick(() => {
        this.activeFilter = kind;
      })
  }

  build() {
    Column() {
      // Top Navigation Bar
      Row({ space: 10 }) {
        Button('←')
          .width(36)
          .height(36)
          .fontSize(18)
          .fontColor(ThemeColors.TEXT_PRIMARY)
          .backgroundColor(ThemeColors.BG_ELEVATED)
          .borderRadius(18)
          .onClick(() => {
            this.onBack();
          })

        Text('诊断日志')
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .fontColor(ThemeColors.TEXT_PRIMARY)
          .layoutWeight(1)

        Button('刷新')
          .height(32)
          .fontSize(12)
          .fontColor(ThemeColors.GLOW_BLUE)
          .backgroundColor(ThemeColors.ACTIVE_BLUE_BG)
          .borderRadius(8)
          .onClick(() => {
            this.onRefreshLogs();
          })
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 14, bottom: 10 })

      // 4 Category Filter Pills matching design
      Row({ space: 8 }) {
        this.buildFilterPill('全部', 'all')
        this.buildFilterPill('连接状态', 'connection')
        this.buildFilterPill('网络切换', 'network')
        this.buildFilterPill('电池测试', 'power')
      }
      .width('100%')
      .padding({ left: 18, right: 18, bottom: 10 })

      // Timeline List
      Scroll() {
        Column({ space: 8 }) {
          if (this.filteredEvents().length === 0) {
            Column({ space: 6 }) {
              Text('暂无此类诊断日志')
                .fontSize(14).fontWeight(600).fontColor(ThemeColors.TEXT_MUTED)
              Text('所有运行日志均在本地自动脱敏，不包含密码、UUID、密钥或订阅链接。')
                .fontSize(11).fontColor(ThemeColors.TEXT_HINT).textAlign(TextAlign.Center)
            }
            .width('100%')
            .padding(24)
            .backgroundColor(ThemeColors.BG_CARD)
            .border({ width: 1, color: ThemeColors.BORDER_SUBTLE })
            .borderRadius(14)
            .alignItems(HorizontalAlign.Center)
          } else {
            ForEach(this.filteredEvents(), (ev: ProbeEvent) => {
              Row({ space: 10 }) {
                Text(ClientFormatters.formatClockTime(ev.timestampMs))
                  .fontSize(11)
                  .fontColor(ThemeColors.TEXT_HINT)
                  .width(56)

                Text(this.levelSymbol(ev.level))
                  .width(20)
                  .height(20)
                  .fontSize(11)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(ThemeColors.BG_CANVAS)
                  .textAlign(TextAlign.Center)
                  .backgroundColor(this.levelColor(ev.level))
                  .borderRadius(10)

                Column({ space: 3 }) {
                  Row({ space: 6 }) {
                    Text(this.categoryTitle(ev.category))
                      .fontSize(12)
                      .fontWeight(600)
                      .fontColor(ThemeColors.TEXT_PRIMARY)
                    if (ev.code !== 0) {
                      Text(`code=${ev.code}`)
                        .fontSize(10)
                        .fontColor(ThemeColors.WARN_AMBER)
                    }
                  }
                  Text(Sanitizer.redactText(ev.message))
                    .fontSize(11)
                    .fontColor(ThemeColors.TEXT_MUTED)
                    .width('100%')
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
              }
              .width('100%')
              .padding(12)
              .backgroundColor(ThemeColors.BG_CARD)
              .border({ width: 1, color: ThemeColors.BORDER_SUBTLE })
              .borderRadius(12)
              .alignItems(VerticalAlign.Top)
            }, (ev: ProbeEvent) => `${ev.id}_${ev.timestampMs}`)
          }

          // Export Result Banner & Optional Sanitized Preview
          if (this.exportedPath.length > 0) {
            Column({ space: 6 }) {
              Row() {
                Text('已生成匿名脱敏诊断文件')
                  .fontSize(12).fontWeight(600).fontColor(ThemeColors.SUCCESS_GREEN).layoutWeight(1)
                Text(this.showExportPreview ? '收起预览' : '查看脱敏预览')
                  .fontSize(11).fontColor(ThemeColors.GLOW_BLUE)
                  .onClick(() => {
                    this.showExportPreview = !this.showExportPreview;
                  })
              }
              .width('100%')

              Text(this.exportedPath)
                .fontSize(10)
                .fontColor(ThemeColors.TEXT_MUTED)
                .width('100%')

              if (this.showExportPreview && this.exportedPreviewJson.length > 0) {
                Text(this.exportedPreviewJson.substring(0, 1400))
                  .fontSize(10)
                  .fontColor(ThemeColors.TEXT_SECONDARY)
                  .padding(8)
                  .backgroundColor(ThemeColors.BG_CANVAS)
                  .borderRadius(8)
                  .width('100%')
              }
            }
            .width('100%')
            .padding(12)
            .backgroundColor(ThemeColors.SUCCESS_BG)
            .border({ width: 1, color: ThemeColors.SUCCESS_GREEN })
            .borderRadius(12)
          }
        }
        .width('100%')
        .padding({ left: 18, right: 18, bottom: 14 })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)

      // Bottom Export Button Card matching design
      Column({ space: 4 }) {
        Button('↓ 导出匿名诊断信息')
          .width('100%')
          .height(44)
          .fontSize(14)
          .fontWeight(600)
          .fontColor(ThemeColors.TEXT_PRIMARY)
          .backgroundColor(ThemeColors.BG_ELEVATED)
          .border({ width: 1, color: ThemeColors.BORDER_SUBTLE })
          .borderRadius(12)
          .onClick(() => {
            this.onExportAnonymous();
          })
        Text('导出时将自动脱敏，不包含个人身份信息、节点地址、UUID 或敏感内容')
          .fontSize(10)
          .fontColor(ThemeColors.TEXT_HINT)
          .textAlign(TextAlign.Center)
          .width('100%')
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 8, bottom: 14 })
      .backgroundColor(ThemeColors.BG_CANVAS)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(ThemeColors.BG_CANVAS)
  }
}
