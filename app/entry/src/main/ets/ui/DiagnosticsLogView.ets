import type { ProbeEvent } from '../common/ProbeModels';
import { Sanitizer } from '../common/Sanitizer';
import type { AppThemeMode } from '../core/AppSettingsStore';
import { ClientFormatters, ThemeColors, ThemeMetrics } from './ThemeTokens';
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

  private levelSoftBg(level: string): string {
    const p: ThemePalette = this.palette();
    if (level === 'error') {
      return p.errorBg;
    }
    if (level === 'warn') {
      return p.warnBg;
    }
    return p.successBg;
  }

  @Builder
  private buildLevelBadge(level: string) {
    Row() {
      if (level === 'error') {
        Text('×')
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().errorRed)
      } else if (level === 'warn') {
        Text('!')
          .fontSize(12)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().warnAmber)
      } else {
        Image($r('app.media.ic_check'))
          .width(12)
          .height(12)
          .objectFit(ImageFit.Contain)
          .fillColor(this.palette().successGreen)
      }
    }
    .width(24)
    .height(24)
    .borderRadius(12)
    .justifyContent(FlexAlign.Center)
    .alignItems(VerticalAlign.Center)
    .backgroundColor(this.levelSoftBg(level))
    .border({ width: 1, color: this.levelColor(level) })
  }

  @Builder
  private buildFilterPill(label: string, kind: DiagnosticsFilterKind) {
    Text(label)
      .fontSize(12)
      .fontWeight(this.activeFilter === kind ? 600 : FontWeight.Normal)
      .fontColor(this.activeFilter === kind ? this.palette().textOnAccent : this.palette().textMuted)
      .textAlign(TextAlign.Center)
      .constraintSize({ minHeight: 40 })
      .backgroundColor(this.activeFilter === kind ? this.palette().segmentedActiveBg : Color.Transparent)
      .borderRadius(ThemeMetrics.PILL_RADIUS)
      .layoutWeight(1)
      .animation({ duration: 200, curve: Curve.FastOutSlowIn })
      .accessibilityText(`筛选${label}日志`)
      .onClick(() => {
        this.activeFilter = kind;
      })
  }

  build() {
    Column() {
      // Flagship Top Navigation Bar
      Row({ space: 12 }) {
        Row() {
          Image($r('app.media.ic_arrow_back'))
            .width(18)
            .height(18)
            .objectFit(ImageFit.Contain)
            .fillColor(this.palette().textPrimary)
        }
        .width(ThemeMetrics.TOUCH_MIN)
        .height(ThemeMetrics.TOUCH_MIN)
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        .backgroundColor(this.palette().bgCard)
        .border({ width: 1, color: this.palette().borderHairline })
        .borderRadius(22)
        .shadow({ radius: 8, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })
        .accessibilityText('返回上一页')
        .onClick(() => {
          this.onBack();
        })

        Text('诊断日志')
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)
          .layoutWeight(1)

        Button('刷新')
          .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN, minWidth: 64 })
          .fontSize(12)
          .fontWeight(600)
          .fontColor(this.palette().glowBlue)
          .backgroundColor(this.palette().activeBlueBg)
          .borderRadius(999)
          .accessibilityText('刷新脱敏诊断日志')
          .onClick(() => {
            this.onRefreshLogs();
          })
      }
      .width('100%')
      .padding({ left: ThemeMetrics.PAGE_H, right: ThemeMetrics.PAGE_H, top: ThemeMetrics.HEADER_TOP, bottom: 10 })

      // Unified Segmented 4-Category Filter Bar
      Column() {
        Row({ space: 4 }) {
          this.buildFilterPill('全部', 'all')
          this.buildFilterPill('连接状态', 'connection')
          this.buildFilterPill('网络切换', 'network')
          this.buildFilterPill('电池与系统', 'power')
        }
        .width('100%')
        .padding(4)
        .backgroundColor(this.palette().segmentedTrackBg)
        .borderRadius(14)
      }
      .width('100%')
      .padding({ left: ThemeMetrics.PAGE_H, right: ThemeMetrics.PAGE_H, bottom: 10 })

      // Timeline List (flush 16vp grid)
      Scroll() {
        Column({ space: 10 }) {
          if (this.filteredEvents().length === 0) {
            Column({ space: 8 }) {
              Row() {
                Image($r('app.media.ic_activity_pulse'))
                  .width(22)
                  .height(22)
                  .objectFit(ImageFit.Contain)
                  .fillColor(this.palette().glowBlue)
              }
              .width(44)
              .height(44)
              .borderRadius(14)
              .justifyContent(FlexAlign.Center)
              .alignItems(VerticalAlign.Center)
              .backgroundColor(this.palette().iconWellBlueBg)

              Text('暂无此类诊断日志')
                .fontSize(15).fontWeight(600).fontColor(this.palette().textPrimary)
              Text('所有运行日志均在本地自动脱敏，不包含密码、UUID、密钥或订阅链接。')
                .fontSize(12).lineHeight(18).fontColor(this.palette().textMuted).textAlign(TextAlign.Center)
            }
            .width('100%')
            .padding(28)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderHairline })
            .borderRadius(ThemeMetrics.CARD_RADIUS)
            .shadow({ radius: 10, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })
            .alignItems(HorizontalAlign.Center)
          } else {
            ForEach(this.filteredEvents(), (ev: ProbeEvent) => {
              Row({ space: 10 }) {
                Text(ClientFormatters.formatClockTime(ev.timestampMs))
                  .fontSize(11)
                  .fontColor(this.palette().textHint)
                  .width(56)
                  .margin({ top: 3 })

                this.buildLevelBadge(ev.level)

                Column({ space: 4 }) {
                  Row({ space: 6 }) {
                    Text(this.categoryTitle(ev.category))
                      .fontSize(13)
                      .fontWeight(600)
                      .fontColor(this.palette().textPrimary)
                    if (ev.code !== 0) {
                      Text(`code=${ev.code}`)
                        .fontSize(10)
                        .fontWeight(600)
                        .fontColor(this.palette().warnAmber)
                        .padding({ left: 6, right: 6, top: 1, bottom: 1 })
                        .backgroundColor(this.palette().warnBg)
                        .borderRadius(999)
                    }
                  }
                  .alignItems(VerticalAlign.Center)

                  Text(Sanitizer.redactText(ev.message))
                    .fontSize(12)
                    .lineHeight(18)
                    .fontColor(this.palette().textSecondary)
                    .width('100%')
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
              }
              .width('100%')
              .padding(ThemeMetrics.CARD_PAD_COMPACT)
              .backgroundColor(this.palette().bgCard)
              .border({ width: 1, color: this.palette().borderHairline })
              .borderRadius(16)
              .shadow({ radius: 8, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })
              .alignItems(VerticalAlign.Top)
            }, (ev: ProbeEvent) => `${ev.id}_${ev.timestampMs}`)
          }

          // Export Result Banner & Optional Sanitized Preview
          if (this.exportedPath.length > 0) {
            Column({ space: 8 }) {
              Row() {
                Text('已生成匿名脱敏诊断文件')
                  .fontSize(13).fontWeight(600).fontColor(this.palette().successGreen).layoutWeight(1)
                Text(this.showExportPreview ? '收起预览 ▴' : '查看脱敏预览 ▾')
                  .fontSize(12).fontWeight(600).fontColor(this.palette().glowBlue)
                  .onClick(() => {
                    this.showExportPreview = !this.showExportPreview;
                  })
              }
              .width('100%')

              Text(this.exportedPath)
                .fontSize(11)
                .lineHeight(16)
                .fontColor(this.palette().textMuted)
                .width('100%')

              if (this.showExportPreview && this.exportedPreviewJson.length > 0) {
                Text(this.exportedPreviewJson.substring(0, 1400))
                  .fontSize(10)
                  .lineHeight(16)
                  .fontColor(this.palette().textSecondary)
                  .padding(10)
                  .backgroundColor(this.palette().bgCard)
                  .borderRadius(ThemeMetrics.PILL_RADIUS)
                  .width('100%')
              }
            }
            .width('100%')
            .padding(ThemeMetrics.CARD_PAD_COMPACT)
            .backgroundColor(this.palette().successBg)
            .border({ width: 1, color: this.palette().successGreen })
            .borderRadius(16)
          }
        }
        .width('100%')
        .padding({ left: ThemeMetrics.PAGE_H, right: ThemeMetrics.PAGE_H, bottom: 16 })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)

      // Sticky Bottom Export Dock with top hairline & tactile button
      Column({ space: 6 }) {
        Row({ space: 8 }) {
          Image($r('app.media.ic_arrow_down'))
            .width(17)
            .height(17)
            .objectFit(ImageFit.Contain)
            .fillColor(this.palette().textPrimary)
          Text('导出匿名诊断信息')
            .fontSize(14)
            .fontWeight(600)
            .fontColor(this.palette().textPrimary)
        }
        .width('100%')
        .height(48)
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        .backgroundColor(this.palette().bgCard)
        .border({ width: 1, color: this.palette().borderSubtle })
        .borderRadius(14)
        .shadow({ radius: 8, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })
        .accessibilityText('导出匿名脱敏诊断信息')
        .onClick(() => {
          this.onExportAnonymous();
        })

        Text('导出时将自动脱敏，不包含个人身份信息、节点地址、UUID 或敏感内容')
          .fontSize(11)
          .lineHeight(16)
          .fontColor(this.palette().textHint)
          .textAlign(TextAlign.Center)
          .width('100%')
      }
      .width('100%')
      .padding({ left: ThemeMetrics.PAGE_H, right: ThemeMetrics.PAGE_H, top: 10, bottom: 14 })
      .backgroundColor(this.palette().tabBarBg)
      .border({ width: { top: 0.5 }, color: this.palette().borderHairline })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.palette().bgCanvas)
  }
}
