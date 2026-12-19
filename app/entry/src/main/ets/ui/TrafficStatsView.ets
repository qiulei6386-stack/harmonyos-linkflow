import type { AppThemeMode } from '../core/AppSettingsStore';
import { LocaleManager } from '../core/LocaleManager';
import type { LocalizedStringsBundle, ResolvedAppLocale } from '../core/LocaleManager';
import { ResponsiveLayoutPolicy } from '../core/ResponsiveLayoutPolicy';
import type { ResponsiveLayoutMetrics } from '../core/ResponsiveLayoutPolicy';
import type { TrafficChartPoint, TrafficPeriodView, TrafficSessionRecord } from '../core/TrafficHistoryStore';
import { ClientFormatters, ThemeColors, ThemeMetrics } from './ThemeTokens';
import type { ThemePalette } from './ThemeTokens';

@Component
export struct TrafficStatsView {
  @Prop @Watch('onThemeModeChanged') themeMode: AppThemeMode = 'dark';
  @Prop locale: ResolvedAppLocale = 'zh-Hans';
  @Prop layoutMetrics: ResponsiveLayoutMetrics = ResponsiveLayoutPolicy.compute({
    windowWidthVp: 360,
    windowHeightVp: 780,
    fontScale: 1.0,
    bottomSafeInsetVp: 0
  });
  @Prop @Watch('onPeriodViewChanged') periodView: TrafficPeriodView = {
    periodKind: 'daily',
    titleLabel: '',
    hasData: false,
    totalRxBytes: 0,
    totalTxBytes: 0,
    totalDurationMs: 0,
    points: [],
    sessions: []
  };
  @Prop activeSessionDurationMs: number = 0;
  @Prop canStepForward: boolean = false;

  onBack: () => void = () => {};
  onSwitchPeriod: (kind: 'daily' | 'weekly') => void = () => {};
  onStepDate: (deltaDays: number) => void = () => {};

  private readonly chartSettings: RenderingContextSettings = new RenderingContextSettings(true);
  private readonly chartCtx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.chartSettings);
  private canvasReady: boolean = false;

  private palette(): ThemePalette {
    return ThemeColors.getPalette(this.themeMode);
  }

  private t(): LocalizedStringsBundle {
    return LocaleManager.getBundle(this.locale);
  }

  onThemeModeChanged(): void {
    if (this.canvasReady) {
      this.redrawChart();
    }
  }

  onPeriodViewChanged(): void {
    if (this.canvasReady) {
      this.redrawChart();
    }
  }

  private redrawChart(): void {
    const w: number = this.chartCtx.width;
    const h: number = this.chartCtx.height;
    if (w <= 0 || h <= 0) {
      return;
    }
    const p: ThemePalette = this.palette();
    const ctx: CanvasRenderingContext2D = this.chartCtx;
    ctx.clearRect(0, 0, w, h);

    const padLeft: number = 44;
    const padRight: number = 14;
    const padTop: number = 16;
    const padBottom: number = 28;
    const plotW: number = Math.max(1, w - padLeft - padRight);
    const plotH: number = Math.max(1, h - padTop - padBottom);

    const pts: Array<TrafficChartPoint> = this.periodView.points;
    let maxVal: number = 0;
    let observedCount: number = 0;
    for (let i = 0; i < pts.length; i++) {
      if (pts[i].isFuture === true) {
        continue;
      }
      observedCount += 1;
      if (pts[i].rxBytes > maxVal) {
        maxVal = pts[i].rxBytes;
      }
      if (pts[i].txBytes > maxVal) {
        maxVal = pts[i].txBytes;
      }
    }
    const scaleMax: number = maxVal > 0 ? maxVal * 1.15 : 1024;

    // Subtle dashed horizontal gridlines + crisp Y-axis labels (theme-adaptive contrast)
    ctx.strokeStyle = p.chartGrid;
    ctx.lineWidth = 1;
    ctx.fillStyle = p.chartAxis;
    ctx.font = '10px sans-serif';
    ctx.textAlign = 'right';
    ctx.textBaseline = 'middle';

    const solidDash: Array<number> = [];
    const gridDash: Array<number> = [4, 4];
    for (let g = 0; g <= 4; g++) {
      const y: number = padTop + (plotH * g) / 4;
      ctx.setLineDash(g === 4 ? solidDash : gridDash);
      ctx.beginPath();
      ctx.moveTo(padLeft, y);
      ctx.lineTo(w - padRight, y);
      ctx.stroke();

      const tickBytes: number = maxVal > 0 ? scaleMax * (1 - g / 4) : 0;
      const tickLabel: string = maxVal > 0 ? this.formatCompactAxis(tickBytes) : (g === 4 ? '0' : '');
      if (tickLabel.length > 0) {
        ctx.fillText(tickLabel, padLeft - 7, y);
      }
    }
    ctx.setLineDash(solidDash);

    // X-axis labels (future slots subtly dimmed to indicate unelapsed intervals)
    if (pts.length > 0) {
      ctx.textAlign = 'center';
      ctx.textBaseline = 'top';
      for (let i = 0; i < pts.length; i++) {
        const x: number = pts.length === 1
          ? padLeft + plotW / 2
          : padLeft + (plotW * i) / (pts.length - 1);
        ctx.fillStyle = pts[i].isFuture === true ? p.textHint : p.chartAxis;
        ctx.fillText(pts[i].label, x, padTop + plotH + 9);
      }
    }

    // Only draw real traffic curves for observed non-future intervals (future slots remain blank!)
    if (!this.periodView.hasData || maxVal <= 0 || observedCount === 0 || pts.length === 0) {
      return;
    }

    // Draw RX (Download) vertical gradient area + Tech Blue smooth curve
    this.drawSmoothSeries(
      ctx,
      pts,
      true,
      scaleMax,
      padLeft,
      padTop,
      plotW,
      plotH,
      p.chartRxStroke,
      p.chartRxFillTop,
      p.chartRxFillBottom,
      p.bgCard
    );
    // Draw TX (Upload) subtle vertical gradient area + indigo-violet smooth curve
    this.drawSmoothSeries(
      ctx,
      pts,
      false,
      scaleMax,
      padLeft,
      padTop,
      plotW,
      plotH,
      p.chartTxStroke,
      p.chartTxFillTop,
      p.chartTxFillBottom,
      p.bgCard
    );
  }

  private drawSmoothSeries(
    ctx: CanvasRenderingContext2D,
    pts: Array<TrafficChartPoint>,
    isRx: boolean,
    scaleMax: number,
    padLeft: number,
    padTop: number,
    plotW: number,
    plotH: number,
    strokeColor: string,
    fillTopColor: string,
    fillBottomColor: string,
    dotRingColor: string
  ): void {
    const xs: Array<number> = [];
    const ys: Array<number> = [];
    const denom: number = pts.length > 1 ? pts.length - 1 : 1;
    for (let i = 0; i < pts.length; i++) {
      // Strictly stop at / skip future intervals so future hours remain blank on the chart!
      if (pts[i].isFuture === true) {
        continue;
      }
      const val: number = isRx ? pts[i].rxBytes : pts[i].txBytes;
      const x: number = pts.length === 1 ? padLeft + plotW / 2 : padLeft + (plotW * i) / denom;
      const ratio: number = Math.min(1, Math.max(0, val / scaleMax));
      const y: number = padTop + plotH * (1 - ratio);
      xs.push(x);
      ys.push(y);
    }

    if (xs.length === 0) {
      return;
    }
    if (xs.length === 1) {
      ctx.beginPath();
      ctx.arc(xs[0], ys[0], 4.5, 0, Math.PI * 2);
      ctx.fillStyle = strokeColor;
      ctx.fill();
      return;
    }

    // Smooth vertical gradient area fill under observed curve only
    const grad: CanvasGradient = ctx.createLinearGradient(0, padTop, 0, padTop + plotH);
    grad.addColorStop(0.0, fillTopColor);
    grad.addColorStop(1.0, fillBottomColor);

    ctx.beginPath();
    ctx.moveTo(xs[0], padTop + plotH);
    ctx.lineTo(xs[0], ys[0]);
    for (let i = 0; i < xs.length - 1; i++) {
      const midX: number = (xs[i] + xs[i + 1]) / 2;
      ctx.bezierCurveTo(midX, ys[i], midX, ys[i + 1], xs[i + 1], ys[i + 1]);
    }
    ctx.lineTo(xs[xs.length - 1], padTop + plotH);
    ctx.closePath();
    ctx.fillStyle = grad;
    ctx.fill();

    // Smooth curve stroke across observed points only
    ctx.beginPath();
    ctx.moveTo(xs[0], ys[0]);
    for (let i = 0; i < xs.length - 1; i++) {
      const midX: number = (xs[i] + xs[i + 1]) / 2;
      ctx.bezierCurveTo(midX, ys[i], midX, ys[i + 1], xs[i + 1], ys[i + 1]);
    }
    ctx.strokeStyle = strokeColor;
    ctx.lineWidth = 2.5;
    ctx.lineCap = 'round';
    ctx.lineJoin = 'round';
    ctx.stroke();

    // Crisp endpoint highlight marker on latest observed bucket
    const lastIdx: number = xs.length - 1;
    ctx.beginPath();
    ctx.arc(xs[lastIdx], ys[lastIdx], 4.5, 0, Math.PI * 2);
    ctx.fillStyle = dotRingColor;
    ctx.fill();
    ctx.beginPath();
    ctx.arc(xs[lastIdx], ys[lastIdx], 3, 0, Math.PI * 2);
    ctx.fillStyle = strokeColor;
    ctx.fill();
  }

  private formatCompactAxis(bytes: number): string {
    if (bytes < 1024) {
      return `${Math.round(bytes)}B`;
    }
    if (bytes < 1048576) {
      return `${Math.round(bytes / 1024)}K`;
    }
    if (bytes < 1073741824) {
      return `${(bytes / 1048576).toFixed(0)}M`;
    }
    return `${(bytes / 1073741824).toFixed(1)}G`;
  }

  @Builder
  private buildRxSummaryCard() {
    Row({ space: 10 }) {
      Row() {
        Image($r('app.media.ic_arrow_down'))
          .width(17)
          .height(17)
          .objectFit(ImageFit.Contain)
          .fillColor(this.palette().primaryBlue)
      }
      .width(ThemeMetrics.ICON_WELL)
      .height(ThemeMetrics.ICON_WELL)
      .borderRadius(18)
      .justifyContent(FlexAlign.Center)
      .alignItems(VerticalAlign.Center)
      .backgroundColor(this.palette().iconWellBlueBg)

      Column({ space: 3 }) {
        Text(this.t().statsTotalRx).fontSize(11).fontColor(this.palette().textMuted)
        Text(this.periodView.hasData ? ClientFormatters.formatBytes(this.periodView.totalRxBytes) : this.t().homeNoDataLabel)
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.periodView.hasData ? this.palette().textPrimary : this.palette().textHint)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .padding(ThemeMetrics.CARD_PAD_COMPACT)
    .backgroundColor(this.palette().bgCard)
    .border({ width: 1, color: this.palette().borderHairline })
    .borderRadius(ThemeMetrics.CARD_RADIUS)
    .shadow({ radius: 10, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  private buildTxSummaryCard() {
    Row({ space: 10 }) {
      Row() {
        Image($r('app.media.ic_arrow_up'))
          .width(17)
          .height(17)
          .objectFit(ImageFit.Contain)
          .fillColor(this.palette().txAccent)
      }
      .width(ThemeMetrics.ICON_WELL)
      .height(ThemeMetrics.ICON_WELL)
      .borderRadius(18)
      .justifyContent(FlexAlign.Center)
      .alignItems(VerticalAlign.Center)
      .backgroundColor(this.palette().iconWellPurpleBg)

      Column({ space: 3 }) {
        Text(this.t().statsTotalTx).fontSize(11).fontColor(this.palette().textMuted)
        Text(this.periodView.hasData ? ClientFormatters.formatBytes(this.periodView.totalTxBytes) : this.t().homeNoDataLabel)
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.periodView.hasData ? this.palette().textPrimary : this.palette().textHint)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .padding(ThemeMetrics.CARD_PAD_COMPACT)
    .backgroundColor(this.palette().bgCard)
    .border({ width: 1, color: this.palette().borderHairline })
    .borderRadius(ThemeMetrics.CARD_RADIUS)
    .shadow({ radius: 10, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })
    .alignItems(VerticalAlign.Center)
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
        .accessibilityText(this.t().statsBackLabel)
        .onClick(() => {
          this.onBack();
        })

        Text(this.t().statsTitle)
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: this.layoutMetrics.horizontalPaddingVp, right: this.layoutMetrics.horizontalPaddingVp, top: ThemeMetrics.HEADER_TOP, bottom: 10 })

      // Flush-Aligned Segmented Daily / Weekly Toggle Track
      Column() {
        Row({ space: 4 }) {
          Text(this.t().statsDailyTab)
            .fontSize(13)
            .fontWeight(this.periodView.periodKind === 'daily' ? 600 : FontWeight.Normal)
            .fontColor(this.periodView.periodKind === 'daily' ? this.palette().textOnAccent : this.palette().textMuted)
            .textAlign(TextAlign.Center)
            .constraintSize({ minHeight: this.layoutMetrics.minTouchTargetVp })
            .backgroundColor(this.periodView.periodKind === 'daily' ? this.palette().segmentedActiveBg : Color.Transparent)
            .borderRadius(ThemeMetrics.PILL_RADIUS)
            .layoutWeight(1)
            .animation({ duration: 200, curve: Curve.FastOutSlowIn })
            .accessibilityText(this.t().statsDailyTab)
            .onClick(() => {
              this.onSwitchPeriod('daily');
            })

          Text(this.t().statsWeeklyTab)
            .fontSize(13)
            .fontWeight(this.periodView.periodKind === 'weekly' ? 600 : FontWeight.Normal)
            .fontColor(this.periodView.periodKind === 'weekly' ? this.palette().textOnAccent : this.palette().textMuted)
            .textAlign(TextAlign.Center)
            .constraintSize({ minHeight: this.layoutMetrics.minTouchTargetVp })
            .backgroundColor(this.periodView.periodKind === 'weekly' ? this.palette().segmentedActiveBg : Color.Transparent)
            .borderRadius(ThemeMetrics.PILL_RADIUS)
            .layoutWeight(1)
            .animation({ duration: 200, curve: Curve.FastOutSlowIn })
            .accessibilityText(this.t().statsWeeklyTab)
            .onClick(() => {
              this.onSwitchPeriod('weekly');
            })
        }
        .width('100%')
        .padding(4)
        .backgroundColor(this.palette().segmentedTrackBg)
        .borderRadius(14)
      }
      .width('100%')
      .padding({ left: this.layoutMetrics.horizontalPaddingVp, right: this.layoutMetrics.horizontalPaddingVp, bottom: 6 })

      // Refined Date / Week Pager
      Row() {
        Button('‹')
          .width(this.layoutMetrics.minTouchTargetVp)
          .height(this.layoutMetrics.minTouchTargetVp)
          .fontSize(20)
          .fontColor(this.palette().textSecondary)
          .backgroundColor(Color.Transparent)
          .accessibilityText(this.periodView.periodKind === 'daily' ? this.t().statsPrevDay : this.t().statsPrevWeek)
          .onClick(() => {
            this.onStepDate(this.periodView.periodKind === 'daily' ? -1 : -7);
          })

        Text(this.periodView.titleLabel.length > 0 ? this.periodView.titleLabel : this.t().statsDailyTab)
          .fontSize(15)
          .fontWeight(600)
          .fontColor(this.palette().textPrimary)
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })

        Button('›')
          .width(this.layoutMetrics.minTouchTargetVp)
          .height(this.layoutMetrics.minTouchTargetVp)
          .fontSize(20)
          .fontColor(this.canStepForward ? this.palette().textSecondary : this.palette().textHint)
          .backgroundColor(Color.Transparent)
          .enabled(this.canStepForward)
          .accessibilityText(this.periodView.periodKind === 'daily' ? this.t().statsNextDay : this.t().statsNextWeek)
          .onClick(() => {
            this.onStepDate(this.periodView.periodKind === 'daily' ? 1 : 7);
          })
      }
      .width('100%')
      .padding({ left: this.layoutMetrics.horizontalPaddingVp, right: this.layoutMetrics.horizontalPaddingVp, bottom: 8 })
      .alignItems(VerticalAlign.Center)

      Scroll() {
        Column({ space: ThemeMetrics.CARD_GAP }) {
          // Adaptive Summary Cards: 2-column normally, 1-column stacked on 320vp narrow or 1.5x large font
          if (this.layoutMetrics.isLargeFont || this.layoutMetrics.isNarrowPhone) {
            Column({ space: 10 }) {
              this.buildRxSummaryCard()
              this.buildTxSummaryCard()
            }
            .width('100%')
          } else {
            Row({ space: 12 }) {
              Column() {
                this.buildRxSummaryCard()
              }
              .layoutWeight(1)
              Column() {
                this.buildTxSummaryCard()
              }
              .layoutWeight(1)
            }
            .width('100%')
          }

          // Dual-Curve Gradient Canvas Chart Card
          Column({ space: 10 }) {
            Stack() {
              Canvas(this.chartCtx)
                .width('100%')
                .height(192)
                .onReady(() => {
                  this.canvasReady = true;
                  this.redrawChart();
                })

              if (!this.periodView.hasData) {
                Column({ space: 5 }) {
                  Text(this.t().statsNoDataHint)
                    .fontSize(13)
                    .fontWeight(600)
                    .fontColor(this.palette().textSecondary)
                  Text(this.t().statsChartEmptySub)
                    .fontSize(11)
                    .lineHeight(16)
                    .fontColor(this.palette().textMuted)
                    .textAlign(TextAlign.Center)
                }
                .padding({ left: 16, right: 16, top: 12, bottom: 12 })
                .backgroundColor(this.palette().chartEmptyScrim)
                .border({ width: 1, color: this.palette().borderHairline })
                .borderRadius(ThemeMetrics.INNER_RADIUS)
              }
            }
            .width('100%')
            .height(192)
            .alignContent(Alignment.Center)

            // Crisp geometric legend (zero raw Unicode dots)
            Row({ space: 22 }) {
              Row({ space: 6 }) {
                Column()
                  .width(8)
                  .height(8)
                  .borderRadius(4)
                  .backgroundColor(this.palette().chartRxStroke)
                Text(this.t().homeDownloadLabel).fontSize(12).fontColor(this.palette().textMuted)
              }
              .alignItems(VerticalAlign.Center)

              Row({ space: 6 }) {
                Column()
                  .width(8)
                  .height(8)
                  .borderRadius(4)
                  .backgroundColor(this.palette().chartTxStroke)
                Text(this.t().homeUploadLabel).fontSize(12).fontColor(this.palette().textMuted)
              }
              .alignItems(VerticalAlign.Center)
            }
            .width('100%')
            .justifyContent(FlexAlign.Center)
          }
          .width('100%')
          .padding(ThemeMetrics.CARD_PAD_COMPACT)
          .backgroundColor(this.palette().bgCard)
          .border({ width: 1, color: this.palette().borderHairline })
          .borderRadius(ThemeMetrics.CARD_RADIUS)
          .shadow({ radius: 10, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })

          // Period Total Duration + Current Continuous Tunnel Duration Card
          Column({ space: 12 }) {
            Row({ space: 12 }) {
              Row() {
                Image($r('app.media.ic_clock'))
                  .width(19)
                  .height(19)
                  .objectFit(ImageFit.Contain)
                  .fillColor(this.palette().primaryBlue)
              }
              .width(ThemeMetrics.ICON_WELL)
              .height(ThemeMetrics.ICON_WELL)
              .borderRadius(ThemeMetrics.ICON_WELL_RADIUS)
              .justifyContent(FlexAlign.Center)
              .alignItems(VerticalAlign.Center)
              .backgroundColor(this.palette().iconWellBlueBg)

              Column({ space: 10 }) {
                Row() {
                  Text(this.periodView.periodKind === 'daily' ? this.t().statsDailyDurationLabel : this.t().statsWeeklyDurationLabel)
                    .fontSize(13)
                    .fontColor(this.palette().textMuted)
                    .layoutWeight(1)
                  Text(this.periodView.totalDurationMs > 0
                    ? ClientFormatters.formatDurationHms(this.periodView.totalDurationMs)
                    : this.t().statsNoRecordLabel)
                    .fontSize(15)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(this.periodView.totalDurationMs > 0 ? this.palette().textPrimary : this.palette().textHint)
                }
                .width('100%')

                Divider().color(this.palette().dividerColor).strokeWidth(0.5)

                Row() {
                  Text(this.t().statsActiveTunnelDurationLabel)
                    .fontSize(13)
                    .fontColor(this.palette().textMuted)
                    .layoutWeight(1)
                  Text(this.activeSessionDurationMs > 0
                    ? ClientFormatters.formatDurationHms(this.activeSessionDurationMs)
                    : this.t().statusDisconnected)
                    .fontSize(15)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(this.activeSessionDurationMs > 0 ? this.palette().textPrimary : this.palette().textHint)
                }
                .width('100%')
              }
              .layoutWeight(1)
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
          }
          .width('100%')
          .padding(ThemeMetrics.CARD_PAD)
          .backgroundColor(this.palette().bgCard)
          .border({ width: 1, color: this.palette().borderHairline })
          .borderRadius(ThemeMetrics.CARD_RADIUS)
          .shadow({ radius: 10, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })

          // Session History List
          Column({ space: 10 }) {
            Row() {
              Text(this.t().statsSessionHistoryTitle)
                .fontSize(14)
                .fontWeight(600)
                .fontColor(this.palette().textPrimary)
                .layoutWeight(1)
              Text(`${this.periodView.sessions.length}`)
                .fontSize(11)
                .fontWeight(600)
                .fontColor(this.palette().textMuted)
                .padding({ left: 8, right: 8, top: 2, bottom: 2 })
                .backgroundColor(this.palette().bgCardSubtle)
                .borderRadius(999)
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            if (this.periodView.sessions.length === 0) {
              Text(this.t().statsNoSessionHistory)
                .fontSize(12)
                .fontColor(this.palette().textHint)
                .padding(16)
                .width('100%')
                .textAlign(TextAlign.Center)
            } else {
              ForEach(this.periodView.sessions, (sess: TrafficSessionRecord) => {
                Row({ space: 10 }) {
                  Column({ space: 3 }) {
                    Row({ space: 6 }) {
                      Text(sess.profileName)
                        .fontSize(13)
                        .fontWeight(600)
                        .fontColor(this.palette().textPrimary)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      if (sess.active) {
                        Text(this.t().statsSessionActiveBadge)
                          .fontSize(10)
                          .fontWeight(600)
                          .fontColor(this.palette().successGreen)
                          .padding({ left: 6, right: 6, top: 1, bottom: 1 })
                          .backgroundColor(this.palette().successBg)
                          .borderRadius(999)
                      }
                    }
                    Text(`${ClientFormatters.formatDateTimeShort(sess.startedAtMs)} · ${ClientFormatters.formatDurationHms(sess.durationMs)}`)
                      .fontSize(11)
                      .fontColor(this.palette().textHint)
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  Column({ space: 3 }) {
                    Text(`↓ ${ClientFormatters.formatBytes(sess.rxBytes)}`)
                      .fontSize(11)
                      .fontWeight(600)
                      .fontColor(this.palette().chartRxStroke)
                    Text(`↑ ${ClientFormatters.formatBytes(sess.txBytes)}`)
                      .fontSize(11)
                      .fontWeight(600)
                      .fontColor(this.palette().chartTxStroke)
                  }
                  .alignItems(HorizontalAlign.End)
                }
                .width('100%')
                .padding(12)
                .backgroundColor(this.palette().bgCardSubtle)
                .borderRadius(ThemeMetrics.INNER_RADIUS)
              }, (sess: TrafficSessionRecord) => `${sess.sessionId}_${sess.rxBytes}_${sess.txBytes}_${sess.active}`)
            }
          }
          .width('100%')
          .padding(ThemeMetrics.CARD_PAD)
          .backgroundColor(this.palette().bgCard)
          .border({ width: 1, color: this.palette().borderHairline })
          .borderRadius(ThemeMetrics.CARD_RADIUS)
          .shadow({ radius: 10, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })
        }
        .width('100%')
        .padding({ left: ThemeMetrics.PAGE_H, right: ThemeMetrics.PAGE_H, bottom: ThemeMetrics.SCROLL_BOTTOM })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.palette().bgCanvas)
  }
}
