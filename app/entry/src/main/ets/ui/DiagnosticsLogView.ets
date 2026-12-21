import type { ProbeEvent } from '../common/ProbeModels';
import { Sanitizer } from '../common/Sanitizer';
import type { AppThemeMode } from '../core/AppSettingsStore';
import { DIAGNOSTICS_PREVIEW_MAX_CHARS } from '../core/DiagnosticsReportExport';
import type { DiagnosticsExportStatus } from '../core/DiagnosticsReportExport';
import { LocaleManager } from '../core/LocaleManager';
import type { LocalizedStringsBundle, ResolvedAppLocale } from '../core/LocaleManager';
import { ResponsiveLayoutPolicy } from '../core/ResponsiveLayoutPolicy';
import type { ResponsiveLayoutMetrics } from '../core/ResponsiveLayoutPolicy';
import { RoutingDecisionPresenter } from '../core/RoutingDecisionPresenter';
import type { RoutingDecisionLine, RoutingDecisionView } from '../core/RoutingDecisionPresenter';
import { ClientFormatters, ThemeColors, ThemeMetrics } from './ThemeTokens';
import type { ThemePalette } from './ThemeTokens';

export type DiagnosticsFilterKind = 'all' | 'connection' | 'network' | 'power';

@Component
export struct DiagnosticsLogView {
  @Prop themeMode: AppThemeMode = 'dark';
  @Prop locale: ResolvedAppLocale = 'zh-Hans';
  @Prop layoutMetrics: ResponsiveLayoutMetrics = ResponsiveLayoutPolicy.compute({
    windowWidthVp: 360,
    windowHeightVp: 780,
    fontScale: 1.0,
    bottomSafeInsetVp: 0
  });
  @Prop events: Array<ProbeEvent> = [];
  // Result of the last export. Only 'saved' means a complete report is in the file the user chose.
  @Prop @Watch('onExportStateChanged') exportStatus: DiagnosticsExportStatus = 'idle';
  @Prop exportMessage: string = '';
  // Page preview only (already cut by the report builder); the saved file is the complete report.
  @Prop exportedPreviewJson: string = '';
  @Prop exportPreviewTruncated: boolean = false;
  @Prop ipv6CoverageNote: string = '';
  // Routing decision counts of a mini-box instance that routes each flow by name; empty for any other core.
  @Prop routingDecisions: RoutingDecisionView = RoutingDecisionPresenter.empty();

  onBack: () => void = () => {};
  onExportAnonymous: () => void = () => {};
  onRefreshLogs: () => void = () => {};

  @State private activeFilter: DiagnosticsFilterKind = 'all';
  @State private showExportPreview: boolean = false;

  aboutToAppear(): void {
    this.onExportStateChanged();
  }

  onExportStateChanged(): void {
    if (this.exportStatus === 'saved' && this.exportedPreviewJson.length > 0) {
      this.showExportPreview = true;
    } else if (this.exportStatus === 'cancelled' || this.exportStatus === 'saving' || this.exportStatus === 'idle') {
      this.showExportPreview = false;
    }
  }

  private exportBannerColor(): string {
    const p: ThemePalette = this.palette();
    if (this.exportStatus === 'saved') {
      return p.successGreen;
    }
    if (this.exportStatus === 'cancelled') {
      return p.warnAmber;
    }
    if (this.exportStatus === 'failed' || this.exportStatus === 'incomplete' || this.exportStatus === 'blocked') {
      return p.errorRed;
    }
    return p.glowBlue;
  }

  private exportBannerBg(): string {
    const p: ThemePalette = this.palette();
    if (this.exportStatus === 'saved') {
      return p.successBg;
    }
    if (this.exportStatus === 'cancelled') {
      return p.warnBg;
    }
    if (this.exportStatus === 'failed' || this.exportStatus === 'incomplete' || this.exportStatus === 'blocked') {
      return p.errorBg;
    }
    return p.activeBlueBg;
  }

  private exportBannerIcon(): string {
    if (this.exportStatus === 'saved') {
      return '✓';
    }
    if (this.exportStatus === 'cancelled') {
      return '!';
    }
    if (this.exportStatus === 'saving') {
      return '…';
    }
    return '×';
  }

  private palette(): ThemePalette {
    return ThemeColors.getPalette(this.themeMode);
  }

  private t(): LocalizedStringsBundle {
    return LocaleManager.getBundle(this.locale);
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
    const b: LocalizedStringsBundle = this.t();
    switch (cat) {
      case 'vpn':
        return b.diagFilterConn;
      case 'network':
        return b.diagFilterNet;
      case 'power':
        return b.diagFilterPower;
      case 'system':
        return b.diagFilterPower;
      default:
        return b.diagTitle;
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
      .constraintSize({ minHeight: this.layoutMetrics.minTouchTargetVp, minWidth: 64 })
      .padding({ left: 10, right: 10 })
      .backgroundColor(this.activeFilter === kind ? this.palette().segmentedActiveBg : Color.Transparent)
      .borderRadius(ThemeMetrics.PILL_RADIUS)
      .layoutWeight(this.layoutMetrics.shouldWrapActionRow ? 0 : 1)
      .animation({ duration: 200, curve: Curve.FastOutSlowIn })
      .accessibilityText(label)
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
        .width(this.layoutMetrics.minTouchTargetVp)
        .height(this.layoutMetrics.minTouchTargetVp)
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        .backgroundColor(this.palette().bgCard)
        .border({ width: 1, color: this.palette().borderHairline })
        .borderRadius(22)
        .shadow({ radius: 8, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })
        .accessibilityText(this.t().diagBackLabel)
        .onClick(() => {
          this.onBack();
        })

        Text(this.t().diagTitle)
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)

        Button(this.t().diagRefreshBtn)
          .constraintSize({ minHeight: this.layoutMetrics.minTouchTargetVp, minWidth: 64 })
          .fontSize(12)
          .fontWeight(600)
          .fontColor(this.palette().glowBlue)
          .backgroundColor(this.palette().activeBlueBg)
          .borderRadius(999)
          .accessibilityText(this.t().diagRefreshBtn)
          .onClick(() => {
            this.onRefreshLogs();
          })
      }
      .width('100%')
      .padding({ left: this.layoutMetrics.horizontalPaddingVp, right: this.layoutMetrics.horizontalPaddingVp, top: ThemeMetrics.HEADER_TOP, bottom: 10 })

      // Unified Segmented 4-Category Filter Bar (wraps gracefully at 320vp / 1.5x large font)
      Column() {
        if (this.layoutMetrics.shouldWrapActionRow) {
          Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Center }) {
            this.buildFilterPill(this.t().diagFilterAll, 'all')
            this.buildFilterPill(this.t().diagFilterConn, 'connection')
            this.buildFilterPill(this.t().diagFilterNet, 'network')
            this.buildFilterPill(this.t().diagFilterPower, 'power')
          }
          .width('100%')
          .padding(4)
          .backgroundColor(this.palette().segmentedTrackBg)
          .borderRadius(14)
        } else {
          Row({ space: 4 }) {
            this.buildFilterPill(this.t().diagFilterAll, 'all')
            this.buildFilterPill(this.t().diagFilterConn, 'connection')
            this.buildFilterPill(this.t().diagFilterNet, 'network')
            this.buildFilterPill(this.t().diagFilterPower, 'power')
          }
          .width('100%')
          .padding(4)
          .backgroundColor(this.palette().segmentedTrackBg)
          .borderRadius(14)
        }
      }
      .width('100%')
      .padding({ left: this.layoutMetrics.horizontalPaddingVp, right: this.layoutMetrics.horizontalPaddingVp, bottom: 10 })

      // Pinned Export Result Banner (always visible immediately above the timeline without scrolling
      // past 120 logs; high-contrast amber styling for cancelled saves so feedback is unmistakable).
      if (this.exportStatus !== 'idle') {
        Column({ space: 8 }) {
          Row({ space: 8 }) {
            Text(this.exportBannerIcon())
              .fontSize(12)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.exportBannerColor())
              .width(22)
              .height(22)
              .textAlign(TextAlign.Center)
              .borderRadius(11)
              .backgroundColor(this.palette().bgCard)
              .border({ width: 1, color: this.exportBannerColor() })

            if (this.exportStatus === 'saved') {
              Text(this.t().diagExportedReady)
                .fontSize(13).fontWeight(600).fontColor(this.exportBannerColor()).layoutWeight(1)
            } else {
              Text(this.exportStatus === 'saving' ? this.t().diagSaving : this.exportMessage)
                .fontSize(13).fontWeight(600).lineHeight(19).fontColor(this.exportBannerColor()).layoutWeight(1)
            }
            if (this.exportedPreviewJson.length > 0 && this.exportStatus !== 'saving') {
              Text(this.showExportPreview ? this.t().diagHidePreview : this.t().diagShowPreview)
                .fontSize(12)
                .fontWeight(600)
                .fontColor(this.palette().glowBlue)
                .constraintSize({ minHeight: this.layoutMetrics.minTouchTargetVp })
                .accessibilityText(this.showExportPreview ? this.t().diagHidePreview : this.t().diagShowPreview)
                .onClick(() => {
                  this.showExportPreview = !this.showExportPreview;
                })
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          if (this.exportStatus === 'saved' && this.exportMessage.length > 0) {
            Text(this.exportMessage)
              .fontSize(11)
              .lineHeight(16)
              .fontColor(this.palette().textSecondary)
              .width('100%')
          }

          if (this.showExportPreview && this.exportedPreviewJson.length > 0 && this.exportStatus !== 'saving') {
            Scroll() {
              Text(this.exportedPreviewJson)
                .fontSize(10)
                .lineHeight(16)
                .fontColor(this.palette().textSecondary)
                .width('100%')
            }
            .constraintSize({ maxHeight: 180 })
            .padding(10)
            .backgroundColor(this.palette().bgCard)
            .borderRadius(ThemeMetrics.PILL_RADIUS)
            .width('100%')
            if (this.exportPreviewTruncated) {
              Text(LocaleManager.fillCount(this.t().diagPreviewTruncatedNote, DIAGNOSTICS_PREVIEW_MAX_CHARS))
                .fontSize(11)
                .lineHeight(16)
                .fontColor(this.palette().textMuted)
                .width('100%')
            }
          }
        }
        .width('100%')
        .padding(ThemeMetrics.CARD_PAD_COMPACT)
        .backgroundColor(this.exportBannerBg())
        .border({ width: 1.5, color: this.exportBannerColor() })
        .borderRadius(16)
        .margin({ left: this.layoutMetrics.horizontalPaddingVp, right: this.layoutMetrics.horizontalPaddingVp, bottom: 10 })
        .accessibilityText(this.exportMessage)
      }

      // Timeline List
      Scroll() {
        Column({ space: 10 }) {
          if (this.ipv6CoverageNote.length > 0) {
            Column({ space: 4 }) {
              Text(this.t().diagIpv6CoverageTitle)
                .fontSize(12)
                .fontWeight(600)
                .fontColor(this.palette().textPrimary)
                .width('100%')
              Text(this.ipv6CoverageNote)
                .fontSize(11)
                .lineHeight(17)
                .fontColor(this.palette().textSecondary)
                .width('100%')
            }
            .width('100%')
            .padding(ThemeMetrics.CARD_PAD_COMPACT)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderHairline })
            .borderRadius(ThemeMetrics.CARD_RADIUS)
          }

          if (this.routingDecisions.lines.length > 0) {
            Column({ space: 4 }) {
              Text(this.t().diagRoutingTitle)
                .fontSize(12)
                .fontWeight(600)
                .fontColor(this.palette().textPrimary)
                .width('100%')
              ForEach(this.routingDecisions.lines, (line: RoutingDecisionLine) => {
                // Undetermined requests sit below a hairline with their explanation, apart from the decided ones.
                Column({ space: 2 }) {
                  Text(line.text)
                    .fontSize(11)
                    .fontWeight(line.undetermined ? 600 : FontWeight.Normal)
                    .lineHeight(17)
                    .fontColor(line.undetermined && line.count > 0 ? this.palette().warnAmber : this.palette().textSecondary)
                    .width('100%')
                  if (line.undetermined) {
                    Text(this.t().diagRoutingUndeterminedNote)
                      .fontSize(10)
                      .lineHeight(15)
                      .fontColor(this.palette().textMuted)
                      .width('100%')
                  }
                }
                .width('100%')
                .padding({ top: line.undetermined ? 6 : 0 })
                .margin({ top: line.undetermined ? 2 : 0 })
                .border({ width: { top: line.undetermined ? 0.5 : 0 }, color: this.palette().borderHairline })
              }, (line: RoutingDecisionLine) => `${line.key}:${line.text}`)
              if (this.routingDecisions.sampledAtMs > 0) {
                Text(LocaleManager.fillTemplate(this.t().diagRoutingSampledAt, ['time'],
                  [ClientFormatters.formatClockTime(this.routingDecisions.sampledAtMs)]))
                  .fontSize(10)
                  .lineHeight(15)
                  .fontColor(this.palette().textHint)
                  .width('100%')
              }
            }
            .width('100%')
            .padding(ThemeMetrics.CARD_PAD_COMPACT)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderHairline })
            .borderRadius(ThemeMetrics.CARD_RADIUS)
          }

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

              Text(this.t().diagEmptyHint)
                .fontSize(15).fontWeight(600).fontColor(this.palette().textPrimary)
              Text(this.t().diagEmptyPrivacySub)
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
        }
        .width('100%')
        .padding({ left: this.layoutMetrics.horizontalPaddingVp, right: this.layoutMetrics.horizontalPaddingVp, bottom: 16 })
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
          Text(this.exportStatus === 'saving' ? this.t().diagSaving : this.t().diagExportBtn)
            .fontSize(14)
            .fontWeight(600)
            .fontColor(this.palette().textPrimary)
        }
        .width('100%')
        .constraintSize({ minHeight: 48 })
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        .backgroundColor(this.palette().bgCard)
        .border({ width: 1, color: this.palette().borderSubtle })
        .borderRadius(14)
        .shadow({ radius: 8, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })
        .enabled(this.exportStatus !== 'saving')
        .opacity(this.exportStatus === 'saving' ? 0.6 : 1)
        .accessibilityText(`${this.t().diagExportBtn}. ${this.t().diagPrivacyFooter}`)
        .onClick(() => {
          this.onExportAnonymous();
        })

        Text(this.t().diagPrivacyFooter)
          .fontSize(11)
          .lineHeight(16)
          .fontColor(this.palette().textHint)
          .textAlign(TextAlign.Center)
          .width('100%')
      }
      .width('100%')
      .padding({ left: this.layoutMetrics.horizontalPaddingVp, right: this.layoutMetrics.horizontalPaddingVp, top: 10, bottom: 14 })
      .backgroundColor(this.palette().tabBarBg)
      .border({ width: { top: 0.5 }, color: this.palette().borderHairline })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.palette().bgCanvas)
  }
}
