import type { ProbeEvent } from '../common/ProbeModels';
import { Sanitizer } from '../common/Sanitizer';
import type { AppThemeMode } from '../core/AppSettingsStore';
import { ClientFormatters, ThemeColors } from './ThemeTokens';
import type { ThemePalette } from './ThemeTokens';

export type DiagnosticsFilterKind = 'all' | 'connection' | 'network' | 'power';

@Component
export struct DiagnosticsLogView {
  @Prop themeMode: AppThemeMode = 'dark';
  @Prop events: Array<ProbeEvent> = [];
  @Prop @Watch('onExportedPathChanged') exportedPath: string = '';
  @Prop exportedPreviewJson: string = '';

  onBack: () => void = () => {};
  onExportAnonymous: () => void = () => {};
  onRefreshLogs: () => void = () => {};

  @State private activeFilter: DiagnosticsFilterKind = 'all';
  @State private showExportPreview: boolean = false;

  aboutToAppear(): void {
    if (this.exportedPath.length > 0 && this.exportedPreviewJson.length > 0) {
      this.showExportPreview = true;
    }
  }

  onExportedPathChanged(): void {
    if (this.exportedPath.length > 0 && this.exportedPreviewJson.length > 0) {
      this.showExportPreview = true;
    }
  }

  private palette(): ThemePalette {
    return ThemeColors.getPalette(this.themeMode);
  }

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
    const p: ThemePalette = this.palette();
    if (level === 'error') {
      return p.errorRed;
    }
    if (level === 'warn') {
      return p.warnAmber;
    }
    return p.successGreen;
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
      .fontColor(this.activeFilter === kind ? this.palette().textOnAccent : this.palette().textMuted)
      .textAlign(TextAlign.Center)
      .constraintSize({ minHeight: 44 })
      .backgroundColor(this.activeFilter === kind ? this.palette().buttonBlue : this.palette().bgCard)
      .border({ width: 1, color: this.activeFilter === kind ? this.palette().primaryBlue : this.palette().borderSubtle })
      .borderRadius(10)
      .layoutWeight(1)
      .accessibilityText(`筛选${label}日志`)
      .onClick(() => {
        this.activeFilter = kind;
      })
  }

  build() {
    Column() {
      // Top Navigation Bar
      Row({ space: 10 }) {
        Row() {
          Image($r('app.media.ic_arrow_back'))
            .width(18)
            .height(18)
            .objectFit(ImageFit.Contain)
            .fillColor(this.palette().textPrimary)
        }
        .width(44)
        .height(44)
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        .backgroundColor(this.palette().bgElevated)
        .borderRadius(22)
        .accessibilityText('返回上一页')
        .onClick(() => {
          this.onBack();
        })

        Text('诊断日志')
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)
          .layoutWeight(1)

        Button('刷新')
          .constraintSize({ minHeight: 44, minWidth: 64 })
          .fontSize(12)
          .fontColor(this.palette().glowBlue)
          .backgroundColor(this.palette().activeBlueBg)
          .borderRadius(8)
          .accessibilityText('刷新脱敏诊断日志')
          .onClick(() => {
            this.onRefreshLogs();
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 10, bottom: 8 })

      // 4 Category Filter Pills matching design
      Row({ space: 6 }) {
        this.buildFilterPill('全部', 'all')
        this.buildFilterPill('连接状态', 'connection')
        this.buildFilterPill('网络切换', 'network')
        this.buildFilterPill('电池与系统', 'power')
      }
      .width('100%')
      .padding({ left: 16, right: 16, bottom: 8 })

      // Timeline List
      Scroll() {
        Column({ space: 8 }) {
          if (this.filteredEvents().length === 0) {
            Column({ space: 6 }) {
              Text('暂无此类诊断日志')
                .fontSize(14).fontWeight(600).fontColor(this.palette().textMuted)
              Text('所有运行日志均在本地自动脱敏，不包含密码、UUID、密钥或订阅链接。')
                .fontSize(11).fontColor(this.palette().textHint).textAlign(TextAlign.Center)
            }
            .width('100%')
            .padding(24)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderSubtle })
            .borderRadius(14)
            .alignItems(HorizontalAlign.Center)
          } else {
            ForEach(this.filteredEvents(), (ev: ProbeEvent) => {
              Row({ space: 10 }) {
                Text(ClientFormatters.formatClockTime(ev.timestampMs))
                  .fontSize(11)
                  .fontColor(this.palette().textHint)
                  .width(56)

                Text(this.levelSymbol(ev.level))
                  .width(20)
                  .height(20)
                  .fontSize(11)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.palette().textOnAccent)
                  .textAlign(TextAlign.Center)
                  .backgroundColor(this.levelColor(ev.level))
                  .borderRadius(10)

                Column({ space: 3 }) {
                  Row({ space: 6 }) {
                    Text(this.categoryTitle(ev.category))
                      .fontSize(12)
                      .fontWeight(600)
                      .fontColor(this.palette().textPrimary)
                    if (ev.code !== 0) {
                      Text(`code=${ev.code}`)
                        .fontSize(10)
                        .fontColor(this.palette().warnAmber)
                    }
                  }
                  Text(Sanitizer.redactText(ev.message))
                    .fontSize(11)
                    .fontColor(this.palette().textMuted)
                    .width('100%')
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
              }
              .width('100%')
              .padding(12)
              .backgroundColor(this.palette().bgCard)
              .border({ width: 1, color: this.palette().borderSubtle })
              .borderRadius(12)
              .alignItems(VerticalAlign.Top)
            }, (ev: ProbeEvent) => `${ev.id}_${ev.timestampMs}`)
          }

          // Export Result Banner & Optional Sanitized Preview
          if (this.exportedPath.length > 0) {
            Column({ space: 6 }) {
              Row() {
                Text('已生成匿名脱敏诊断文件')
                  .fontSize(12).fontWeight(600).fontColor(this.palette().successGreen).layoutWeight(1)
                Text(this.showExportPreview ? '收起预览' : '查看脱敏预览')
                  .fontSize(11).fontColor(this.palette().glowBlue)
                  .onClick(() => {
                    this.showExportPreview = !this.showExportPreview;
                  })
              }
              .width('100%')

              Text(this.exportedPath)
                .fontSize(10)
                .fontColor(this.palette().textMuted)
                .width('100%')

              if (this.showExportPreview && this.exportedPreviewJson.length > 0) {
                Text(this.exportedPreviewJson.substring(0, 1400))
                  .fontSize(10)
                  .fontColor(this.palette().textSecondary)
                  .padding(8)
                  .backgroundColor(this.palette().bgElevated)
                  .borderRadius(8)
                  .width('100%')
              }
            }
            .width('100%')
            .padding(12)
            .backgroundColor(this.palette().successBg)
            .border({ width: 1, color: this.palette().successGreen })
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
        Row({ space: 8 }) {
          Image($r('app.media.ic_arrow_down'))
            .width(16)
            .height(16)
            .objectFit(ImageFit.Contain)
            .fillColor(this.palette().textPrimary)
          Text('导出匿名诊断信息')
            .fontSize(14)
            .fontWeight(600)
            .fontColor(this.palette().textPrimary)
        }
        .width('100%')
        .height(44)
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        .backgroundColor(this.palette().bgElevated)
        .border({ width: 1, color: this.palette().borderSubtle })
        .borderRadius(12)
        .onClick(() => {
          this.onExportAnonymous();
        })

        Text('导出时将自动脱敏，不包含个人身份信息、节点地址、UUID 或敏感内容')
          .fontSize(10)
          .fontColor(this.palette().textHint)
          .textAlign(TextAlign.Center)
          .width('100%')
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 8, bottom: 14 })
      .backgroundColor(this.palette().bgCanvas)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.palette().bgCanvas)
  }
}
