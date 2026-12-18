import type { AppThemeMode } from '../core/AppSettingsStore';
import type { TrafficChartPoint, TrafficPeriodView, TrafficSessionRecord } from '../core/TrafficHistoryStore';
import { ClientFormatters, ThemeColors } from './ThemeTokens';
import type { ThemePalette } from './ThemeTokens';

@Component
export struct TrafficStatsView {
  @Prop @Watch('onThemeModeChanged') themeMode: AppThemeMode = 'dark';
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
    const padTop: number = 14;
    const padBottom: number = 26;
    const plotW: number = Math.max(1, w - padLeft - padRight);
    const plotH: number = Math.max(1, h - padTop - padBottom);

    const pts: Array<TrafficChartPoint> = this.periodView.points;
    let maxVal: number = 0;
    for (let i = 0; i < pts.length; i++) {
      if (pts[i].rxBytes > maxVal) {
        maxVal = pts[i].rxBytes;
      }
      if (pts[i].txBytes > maxVal) {
        maxVal = pts[i].txBytes;
      }
    }
    const scaleMax: number = maxVal > 0 ? maxVal * 1.15 : 1024;

    // Horizontal grid lines + Y-axis labels (theme-adaptive contrast)
    ctx.strokeStyle = p.chartGrid;
    ctx.lineWidth = 1;
    ctx.fillStyle = p.chartAxis;
    ctx.font = '10px sans-serif';
    ctx.textAlign = 'right';
    ctx.textBaseline = 'middle';

    for (let g = 0; g <= 4; g++) {
      const y: number = padTop + (plotH * g) / 4;
      ctx.beginPath();
      ctx.moveTo(padLeft, y);
      ctx.lineTo(w - padRight, y);
      ctx.stroke();

      const tickBytes: number = maxVal > 0 ? scaleMax * (1 - g / 4) : 0;
      const tickLabel: string = maxVal > 0 ? this.formatCompactAxis(tickBytes) : (g === 4 ? '0' : '');
      if (tickLabel.length > 0) {
        ctx.fillText(tickLabel, padLeft - 6, y);
      }
    }

    // X-axis labels
    if (pts.length > 0) {
      ctx.textAlign = 'center';
      ctx.textBaseline = 'top';
      for (let i = 0; i < pts.length; i++) {
        const x: number = pts.length === 1
          ? padLeft + plotW / 2
          : padLeft + (plotW * i) / (pts.length - 1);
        ctx.fillText(pts[i].label, x, padTop + plotH + 8);
      }
    }

    // Only draw real traffic curves when real data exists (never plot synthetic placeholder curves!)
    if (!this.periodView.hasData || maxVal <= 0 || pts.length < 2) {
      return;
    }

    // Draw RX (Download) filled area + Tech Blue curve
    this.drawSmoothSeries(ctx, pts, true, scaleMax, padLeft, padTop, plotW, plotH, p.chartRxStroke, p.chartRxFill);
    // Draw TX (Upload) subtle filled area + indigo-violet curve
    this.drawSmoothSeries(ctx, pts, false, scaleMax, padLeft, padTop, plotW, plotH, p.chartTxStroke, p.chartTxFill);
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
    fillColor: string
  ): void {
    const xs: Array<number> = [];
    const ys: Array<number> = [];
    for (let i = 0; i < pts.length; i++) {
      const val: number = isRx ? pts[i].rxBytes : pts[i].txBytes;
      const x: number = padLeft + (plotW * i) / (pts.length - 1);
      const ratio: number = Math.min(1, Math.max(0, val / scaleMax));
      const y: number = padTop + plotH * (1 - ratio);
      xs.push(x);
      ys.push(y);
    }

    // Area fill under curve
    ctx.beginPath();
    ctx.moveTo(xs[0], padTop + plotH);
    ctx.lineTo(xs[0], ys[0]);
    for (let i = 0; i < xs.length - 1; i++) {
      const midX: number = (xs[i] + xs[i + 1]) / 2;
      ctx.bezierCurveTo(midX, ys[i], midX, ys[i + 1], xs[i + 1], ys[i + 1]);
    }
    ctx.lineTo(xs[xs.length - 1], padTop + plotH);
    ctx.closePath();
    ctx.fillStyle = fillColor;
    ctx.fill();

    // Curve stroke
    ctx.beginPath();
    ctx.moveTo(xs[0], ys[0]);
    for (let i = 0; i < xs.length - 1; i++) {
      const midX: number = (xs[i] + xs[i + 1]) / 2;
      ctx.bezierCurveTo(midX, ys[i], midX, ys[i + 1], xs[i + 1], ys[i + 1]);
    }
    ctx.strokeStyle = strokeColor;
    ctx.lineWidth = 2.5;
    ctx.stroke();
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
        .width(36)
        .height(36)
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        .backgroundColor(this.palette().bgElevated)
        .borderRadius(18)
        .onClick(() => {
          this.onBack();
        })

        Text('流量统计')
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 14, bottom: 10 })

      // Segmented Daily / Weekly Toggle matching design
      Row() {
        Text('按日')
          .fontSize(13)
          .fontWeight(this.periodView.periodKind === 'daily' ? 600 : FontWeight.Normal)
          .fontColor(this.periodView.periodKind === 'daily' ? this.palette().textOnAccent : this.palette().textMuted)
          .textAlign(TextAlign.Center)
          .padding({ top: 9, bottom: 9 })
          .backgroundColor(this.periodView.periodKind === 'daily' ? this.palette().buttonBlue : Color.Transparent)
          .borderRadius(10)
          .layoutWeight(1)
          .onClick(() => {
            this.onSwitchPeriod('daily');
          })

        Text('按周')
          .fontSize(13)
          .fontWeight(this.periodView.periodKind === 'weekly' ? 600 : FontWeight.Normal)
          .fontColor(this.periodView.periodKind === 'weekly' ? this.palette().textOnAccent : this.palette().textMuted)
          .textAlign(TextAlign.Center)
          .padding({ top: 9, bottom: 9 })
          .backgroundColor(this.periodView.periodKind === 'weekly' ? this.palette().buttonBlue : Color.Transparent)
          .borderRadius(10)
          .layoutWeight(1)
          .onClick(() => {
            this.onSwitchPeriod('weekly');
          })
      }
      .width('90%')
      .padding(3)
      .backgroundColor(this.palette().bgCard)
      .border({ width: 1, color: this.palette().borderSubtle })
      .borderRadius(12)
      .margin({ bottom: 10 })

      // Date / Week Pager
      Row() {
        Button('‹')
          .width(36).height(32).fontSize(20).fontColor(this.palette().textSecondary)
          .backgroundColor(Color.Transparent)
          .onClick(() => {
            this.onStepDate(this.periodView.periodKind === 'daily' ? -1 : -7);
          })

        Text(this.periodView.titleLabel.length > 0 ? this.periodView.titleLabel : '今日')
          .fontSize(14)
          .fontWeight(600)
          .fontColor(this.palette().textPrimary)
          .layoutWeight(1)
          .textAlign(TextAlign.Center)

        Button('›')
          .width(36).height(32).fontSize(20)
          .fontColor(this.canStepForward ? this.palette().textSecondary : this.palette().textHint)
          .backgroundColor(Color.Transparent)
          .enabled(this.canStepForward)
          .onClick(() => {
            this.onStepDate(this.periodView.periodKind === 'daily' ? 1 : 7);
          })
      }
      .width('100%')
      .padding({ left: 18, right: 18, bottom: 10 })

      Scroll() {
        Column({ space: 12 }) {
          // 2-Column Summary Cards
          Row({ space: 12 }) {
            Column({ space: 6 }) {
              Row({ space: 6 }) {
                Image($r('app.media.ic_arrow_down'))
                  .width(15)
                  .height(15)
                  .objectFit(ImageFit.Contain)
                  .fillColor(this.palette().primaryBlue)
                Text('接收流量').fontSize(12).fontColor(this.palette().textMuted)
              }
              Text(this.periodView.hasData ? ClientFormatters.formatBytes(this.periodView.totalRxBytes) : '暂无数据')
                .fontSize(19)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.periodView.hasData ? this.palette().textPrimary : this.palette().textHint)
            }
            .alignItems(HorizontalAlign.Start)
            .padding(14)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderSubtle })
            .borderRadius(14)
            .layoutWeight(1)

            Column({ space: 6 }) {
              Row({ space: 6 }) {
                Image($r('app.media.ic_arrow_up'))
                  .width(15)
                  .height(15)
                  .objectFit(ImageFit.Contain)
                  .fillColor(this.palette().txAccent)
                Text('发送流量').fontSize(12).fontColor(this.palette().textMuted)
              }
              Text(this.periodView.hasData ? ClientFormatters.formatBytes(this.periodView.totalTxBytes) : '暂无数据')
                .fontSize(19)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.periodView.hasData ? this.palette().textPrimary : this.palette().textHint)
            }
            .alignItems(HorizontalAlign.Start)
            .padding(14)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderSubtle })
            .borderRadius(14)
            .layoutWeight(1)
          }
          .width('100%')

          // Dual-Curve Canvas Chart Card
          Column({ space: 8 }) {
            Stack() {
              Canvas(this.chartCtx)
                .width('100%')
                .height(180)
                .onReady(() => {
                  this.canvasReady = true;
                  this.redrawChart();
                })

              if (!this.periodView.hasData) {
                Column({ space: 4 }) {
                  Text('该时段暂无真实流量记录')
                    .fontSize(13)
                    .fontWeight(600)
                    .fontColor(this.palette().textSecondary)
                  Text('仅记录同会话真实 TUN 转发增量，不生成模拟曲线')
                    .fontSize(11)
                    .fontColor(this.palette().textMuted)
                }
                .padding(12)
                .backgroundColor(this.palette().chartEmptyScrim)
                .border({ width: 1, color: this.palette().borderSubtle })
                .borderRadius(10)
              }
            }
            .width('100%')
            .height(180)
            .alignContent(Alignment.Center)

            // Legend
            Row({ space: 18 }) {
              Row({ space: 6 }) {
                Text('●').fontSize(10).fontColor(this.palette().chartRxStroke)
                Text('接收').fontSize(12).fontColor(this.palette().textMuted)
              }
              Row({ space: 6 }) {
                Text('●').fontSize(10).fontColor(this.palette().chartTxStroke)
                Text('发送').fontSize(12).fontColor(this.palette().textMuted)
              }
            }
            .width('100%')
            .justifyContent(FlexAlign.Center)
          }
          .width('100%')
          .padding(12)
          .backgroundColor(this.palette().bgCard)
          .border({ width: 1, color: this.palette().borderSubtle })
          .borderRadius(14)

          // Current Continuous Tunnel Duration Card
          Row() {
            Text('本次隧道连续时长')
              .fontSize(13)
              .fontColor(this.palette().textMuted)
              .layoutWeight(1)
            Text(this.activeSessionDurationMs > 0
              ? ClientFormatters.formatDurationHms(this.activeSessionDurationMs)
              : '未连接')
              .fontSize(15)
              .fontWeight(600)
              .fontColor(this.activeSessionDurationMs > 0 ? this.palette().textPrimary : this.palette().textHint)
          }
          .width('100%')
          .padding(14)
          .backgroundColor(this.palette().bgCard)
          .border({ width: 1, color: this.palette().borderSubtle })
          .borderRadius(14)

          // Session History List
          Column({ space: 8 }) {
            Text(`会话历史（${this.periodView.sessions.length} 条）`)
              .fontSize(13)
              .fontWeight(600)
              .fontColor(this.palette().textSecondary)
              .width('100%')

            if (this.periodView.sessions.length === 0) {
              Text('暂无历史连接会话记录')
                .fontSize(12)
                .fontColor(this.palette().textHint)
                .padding(12)
                .width('100%')
                .textAlign(TextAlign.Center)
            } else {
              ForEach(this.periodView.sessions, (sess: TrafficSessionRecord) => {
                Row() {
                  Column({ space: 3 }) {
                    Row({ space: 6 }) {
                      Text(sess.profileName)
                        .fontSize(13).fontWeight(600).fontColor(this.palette().textPrimary)
                      if (sess.active) {
                        Text('进行中')
                          .fontSize(9).fontColor(this.palette().successGreen)
                          .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                          .backgroundColor(this.palette().successBg).borderRadius(4)
                      }
                    }
                    Text(`${ClientFormatters.formatDateTimeShort(sess.startedAtMs)} · 时长 ${ClientFormatters.formatDurationHms(sess.durationMs)}`)
                      .fontSize(11).fontColor(this.palette().textHint)
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  Column({ space: 2 }) {
                    Text(`↓ ${ClientFormatters.formatBytes(sess.rxBytes)}`)
                      .fontSize(11).fontColor(this.palette().chartRxStroke)
                    Text(`↑ ${ClientFormatters.formatBytes(sess.txBytes)}`)
                      .fontSize(11).fontColor(this.palette().chartTxStroke)
                  }
                  .alignItems(HorizontalAlign.End)
                }
                .width('100%')
                .padding(10)
                .backgroundColor(this.palette().bgElevated)
                .borderRadius(10)
              }, (sess: TrafficSessionRecord) => `${sess.sessionId}_${sess.rxBytes}_${sess.txBytes}_${sess.active}`)
            }
          }
          .width('100%')
          .padding(14)
          .backgroundColor(this.palette().bgCard)
          .border({ width: 1, color: this.palette().borderSubtle })
          .borderRadius(14)
        }
        .width('100%')
        .padding({ left: 18, right: 18, bottom: 20 })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.palette().bgCanvas)
  }
}
