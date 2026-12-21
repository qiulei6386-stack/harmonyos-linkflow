import type { AppThemeMode } from '../../core/AppSettingsStore';
import { ThemeColors, ThemeMetrics } from '../ThemeTokens';
import type { ThemePalette } from '../ThemeTokens';

/**
 * The card shown when split settings are edited while connected: what runs now, what will run after a
 * reconnect, and the two actions. Layout only. Every text, every enabled condition and both actions come
 * from the split page, which keeps owning the state, so restyling this card cannot change connection,
 * recovery or power behaviour.
 */
@Component
export struct SplitPendingChangesCard {
  @Prop themeMode: AppThemeMode = 'dark';
  @Prop title: string = '';
  @Prop previousStateLabel: string = '';
  @Prop previousStateLine: string = '';
  @Prop nextImpactLabel: string = '';
  @Prop nextImpactLine: string = '';
  @Prop reconnectLabel: string = '';
  @Prop reconnectA11y: string = '';
  @Prop canReconnectApply: boolean = false;
  @Prop isReconnectingApply: boolean = false;
  @Prop canRevertDraft: boolean = false;
  @Prop revertLabel: string = '';
  @Prop revertA11y: string = '';
  onReconnectApply: () => void = () => {};
  onRevertDraft: () => void = () => {};

  private palette(): ThemePalette {
    return ThemeColors.getPalette(this.themeMode);
  }

  build() {
    Column({ space: 10 }) {
      Text(this.title)
        .fontSize(14)
        .fontWeight(600)
        .fontColor(this.palette().warnAmber)
        .width('100%')

      Column({ space: 4 }) {
        Text(this.previousStateLabel)
          .fontSize(11)
          .fontWeight(600)
          .fontColor(this.palette().textMuted)
          .width('100%')
        Text(this.previousStateLine)
          .fontSize(12)
          .lineHeight(18)
          .fontColor(this.palette().textSecondary)
          .width('100%')
      }
      .width('100%')
      .padding(10)
      .backgroundColor(this.palette().bgCard)
      .borderRadius(ThemeMetrics.PILL_RADIUS)

      Column({ space: 4 }) {
        Text(this.nextImpactLabel)
          .fontSize(11)
          .fontWeight(600)
          .fontColor(this.palette().glowBlue)
          .width('100%')
        Text(this.nextImpactLine)
          .fontSize(12)
          .lineHeight(18)
          .fontColor(this.palette().textPrimary)
          .width('100%')
      }
      .width('100%')
      .padding(10)
      .backgroundColor(this.palette().bgCard)
      .borderRadius(ThemeMetrics.PILL_RADIUS)

      Row({ space: 8 }) {
        Button(this.reconnectLabel)
          .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
          .fontSize(12)
          .fontWeight(600)
          .fontColor(this.palette().textOnAccent)
          .backgroundColor(this.palette().buttonBlue)
          .borderRadius(ThemeMetrics.PILL_RADIUS)
          .layoutWeight(1)
          .enabled(this.canReconnectApply && !this.isReconnectingApply)
          .accessibilityText(this.reconnectA11y)
          .onClick(() => {
            this.onReconnectApply();
          })

        if (this.canRevertDraft) {
          Button(this.revertLabel)
            .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
            .fontSize(12)
            .fontColor(this.palette().textSecondary)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderSubtle })
            .borderRadius(ThemeMetrics.PILL_RADIUS)
            .layoutWeight(1)
            .enabled(!this.isReconnectingApply)
            .accessibilityText(this.revertA11y)
            .onClick(() => {
              this.onRevertDraft();
            })
        }
      }
      .width('100%')
    }
    .width('100%')
    .padding(ThemeMetrics.CARD_PAD)
    .backgroundColor(this.palette().warnBg)
    .border({ width: 1, color: this.palette().warnBorder })
    .borderRadius(ThemeMetrics.CARD_RADIUS)
  }
}
