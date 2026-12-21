import { ConnectionState } from '../common/ProbeModels';
import type { ScopeSyncStatus } from '../core/ActiveScopeReceiptTracker';
import type { AppThemeMode } from '../core/AppSettingsStore';
import type { ConnectionVerificationStage } from '../core/ConnectionDiagnostics';
import { HomeConnectionUiPolicy } from '../core/HomeConnectionUiPolicy';
import type { HomePrimaryButtonState } from '../core/HomeConnectionUiPolicy';
import { LocaleManager } from '../core/LocaleManager';
import type { LocalizedStringsBundle, ResolvedAppLocale } from '../core/LocaleManager';
import type { StoredProfileMeta } from '../core/ProfileStore';
import { ResponsiveLayoutPolicy } from '../core/ResponsiveLayoutPolicy';
import type { ResponsiveLayoutMetrics } from '../core/ResponsiveLayoutPolicy';
import type { PendingChangePreview, PlainSplitSummary } from '../core/SplitPlainLanguagePresenter';
import { ClientFormatters, ThemeColors, ThemeMetrics } from './ThemeTokens';
import type { ThemePalette } from './ThemeTokens';

@Component
export struct HomeTabView {
  @Prop themeMode: AppThemeMode = 'dark';
  @Prop locale: ResolvedAppLocale = 'zh-Hans';
  @Prop layoutMetrics: ResponsiveLayoutMetrics = ResponsiveLayoutPolicy.compute({
    windowWidthVp: 360,
    windowHeightVp: 780,
    fontScale: 1.0,
    bottomSafeInsetVp: 0
  });
  @Prop @Watch('onUiVisibleChanged') uiVisible: boolean = true;
  @Prop @Watch('onConnectionStateChanged') connectionState: ConnectionState = ConnectionState.DISCONNECTED;
  @Prop @Watch('onConnectionStateChanged') isVerifyingConnection: boolean = false;
  @Prop isReattachTimedOut: boolean = false;
  @Prop verifyingConnectionDetail: string = '';
  @Prop verificationStage: ConnectionVerificationStage = 'DISCONNECTED';
  @Prop feedbackMessage: string = '';
  @Prop feedbackIsError: boolean = false;
  @Prop feedbackActionLabel: string = '';
  @Prop feedbackSecondaryActionLabel: string = '';
  @Prop hasProfiles: boolean = false;
  @Prop totalProfileCount: number = 0;
  @Prop selectedProfileId: string = '';
  @Prop activeProfileName: string = '';
  @Prop activeProfileMetaLine: string = '';
  @Prop quickSwitchProfiles: Array<StoredProfileMeta> = [];
  @Prop isSwitchingProfile: boolean = false;
  @Prop splitScopeSummary: string = '只管华为浏览器 · 按网站自动选择';
  @Prop scopeSyncStatus: ScopeSyncStatus = {
    isSessionActive: false,
    hasReceipt: false,
    hasPendingChanges: false,
    activeSummaryText: '已选择，连接后生效',
    draftSummaryText: '只管华为浏览器 · 按网站自动选择',
    activeFingerprint: '',
    draftFingerprint: '',
    canReconnectApply: false,
    canRevertDraft: false,
    pendingStatusBadgeZh: '已选择，连接后生效'
  };
  @Prop activePlainSummary: PlainSplitSummary = {
    headline: '自动选择（推荐）',
    compactTag: '只管华为浏览器 · 按网站自动选择',
    managedAppsLine: '连接后只管华为浏览器，其他 App 照常上网。',
    routingBehaviorLine: '按网站自动选择直连或 VPN（国内网站直接打开，其他网站用 VPN）。',
    explanation: '连接后只管华为浏览器。按网站自动选择直连或 VPN（国内网站直接打开，其他网站用 VPN）。其他 App 照常上网。',
    lifecycleBadge: '已选择，连接后生效',
    nextActionLine: '下一步：前往首页点击连接按钮即可生效；如需调整范围，可点下方「选择应用」。',
    accessibilitySummary: '已选择，连接后生效。连接后只管华为浏览器。按网站自动选择直连或 VPN。',
    isPureConservativeDefault: true,
    isUnverifiable: false
  };
  @Prop draftPlainSummary: PlainSplitSummary = {
    headline: '自动选择（推荐）',
    compactTag: '只管华为浏览器 · 按网站自动选择',
    managedAppsLine: '连接后只管华为浏览器，其他 App 照常上网。',
    routingBehaviorLine: '按网站自动选择直连或 VPN（国内网站直接打开，其他网站用 VPN）。',
    explanation: '连接后只管华为浏览器。按网站自动选择直连或 VPN（国内网站直接打开，其他网站用 VPN）。其他 App 照常上网。',
    lifecycleBadge: '已选择，连接后生效',
    nextActionLine: '下一步：前往首页点击连接按钮即可生效；如需调整范围，可点下方「选择应用」。',
    accessibilitySummary: '已选择，连接后生效。连接后只管华为浏览器。按网站自动选择直连或 VPN。',
    isPureConservativeDefault: true,
    isUnverifiable: false
  };
  @Prop pendingChangePreview: PendingChangePreview = {
    hasPendingChanges: false,
    previousStateLine: '',
    nextImpactLine: '',
    diffBullets: [],
    canReconnectApply: false,
    canRevertDraft: false
  };
  @Prop scopeNeedsConfirmation: boolean = false;
  @Prop isReconnectingApply: boolean = false;
  @Prop connectedDurationMs: number = 0;
  @Prop hasTrafficData: boolean = false;
  @Prop rxBytes: number = 0;
  @Prop txBytes: number = 0;
  @Prop rxRateBps: number = 0;
  @Prop txRateBps: number = 0;
  @Prop @Watch('onLowPowerModeChanged') lowPowerModeEnabled: boolean = true;
  @Prop isPhysicalOnline: boolean = true;
  @Prop isBusy: boolean = false;
  @Prop isStoppingBusy: boolean = false;
  @Prop ipv6CoverageNote: string = '';

  onToggleConnection: () => void = () => {};
  onOpenAddProfile: () => void = () => {};
  onOpenProfilesTab: () => void = () => {};
  onQuickSwitchProfile: (profileId: string) => void = () => {};
  onOpenSplitTab: () => void = () => {};
  onReconnectApplyChanges: () => void = () => {};
  onRevertPendingDraft: () => void = () => {};
  onOpenTrafficStats: () => void = () => {};
  onOpenDiagnostics: () => void = () => {};
  onToggleLowPower: (enabled: boolean) => void = () => {};
  onFeedbackAction: () => void = () => {};
  onFeedbackSecondaryAction: () => void = () => {};
  onDismissFeedback: () => void = () => {};
  onVerifyReachability: () => void = () => {};

  @State private showQuickMenu: boolean = false;

  // Living Hero Power Orb kinetic states (strictly gated by uiVisible & cleared in aboutToDisappear)
  @State private orbPressScale: number = 1.0;
  @State private orbIsPressed: boolean = false;
  @State private orbPulseScale: number = 1.0;
  @State private orbShakeX: number = 0;
  @State private orbitalAngle: number = 0;
  @State private wave1Scale: number = 0.96;
  @State private wave1Opacity: number = 0.0;
  @State private wave2Scale: number = 0.96;
  @State private wave2Opacity: number = 0.0;
  @State private burstScale: number = 0.98;
  @State private burstOpacity: number = 0.0;
  @State private haloBreathScale: number = 1.0;
  @State private haloBreathOpacity: number = 0.72;
  @State private liveDotScale: number = 1.0;

  private prevConnState: ConnectionState = ConnectionState.DISCONNECTED;
  private prevVerifying: boolean = false;
  private orbGeneration: number = 0;
  private orbCycleTimerId: number = -1;
  private orbStaggerTimerId: number = -1;
  private orbSubTimerIds: Array<number> = [];
  private breathExpanded: boolean = false;

  aboutToAppear(): void {
    this.prevConnState = this.connectionState;
    this.prevVerifying = this.isVerifyingConnection;
    this.syncOrbAnimations(false);
  }

  aboutToDisappear(): void {
    this.stopAllOrbAnimations();
  }

  private onUiVisibleChanged(): void {
    if (!this.uiVisible) {
      this.stopAllOrbAnimations();
    } else {
      this.syncOrbAnimations(false);
    }
  }

  private onLowPowerModeChanged(): void {
    if (this.uiVisible && this.isConnectedOrActive()) {
      this.syncOrbAnimations(false);
    }
  }

  private onConnectionStateChanged(): void {
    const prev: ConnectionState = this.prevConnState;
    const wasVerifying: boolean = this.prevVerifying;
    this.prevConnState = this.connectionState;
    this.prevVerifying = this.isVerifyingConnection;
    if (!this.uiVisible) {
      this.stopAllOrbAnimations();
      return;
    }
    const justConnected: boolean =
      !this.isVerifyingConnection &&
      !wasVerifying &&
      prev !== ConnectionState.CONNECTED &&
      this.connectionState === ConnectionState.CONNECTED;
    const justErrored: boolean =
      !this.isVerifyingConnection &&
      prev !== this.connectionState &&
      (this.connectionState === ConnectionState.FAILED || this.connectionState === ConnectionState.ACTION_REQUIRED);
    this.syncOrbAnimations(justConnected);
    if (justErrored) {
      this.triggerErrorShake();
    }
  }

  private animateSafe(durationMs: number, curve: Curve, updater: () => void): void {
    try {
      this.getUIContext().animateTo({ duration: durationMs, curve: curve }, updater);
    } catch (_err) {
      updater();
    }
  }

  private scheduleSubTimer(delayMs: number, task: () => void): void {
    const generation: number = this.orbGeneration;
    const tid: number = setTimeout(() => {
      if (generation !== this.orbGeneration) {
        return;
      }
      const idx: number = this.orbSubTimerIds.indexOf(tid);
      if (idx >= 0) {
        this.orbSubTimerIds.splice(idx, 1);
      }
      if (this.uiVisible) {
        task();
      }
    }, delayMs);
    this.orbSubTimerIds.push(tid);
  }

  private clearOrbTimers(): void {
    this.orbGeneration += 1;
    if (this.orbCycleTimerId >= 0) {
      clearInterval(this.orbCycleTimerId);
      this.orbCycleTimerId = -1;
    }
    if (this.orbStaggerTimerId >= 0) {
      clearTimeout(this.orbStaggerTimerId);
      this.orbStaggerTimerId = -1;
    }
    for (let i = 0; i < this.orbSubTimerIds.length; i++) {
      clearTimeout(this.orbSubTimerIds[i]);
    }
    this.orbSubTimerIds = [];
  }

  private stopAllOrbAnimations(): void {
    this.clearOrbTimers();
    this.orbIsPressed = false;
    this.orbPressScale = 1.0;
    this.orbPulseScale = 1.0;
    this.orbShakeX = 0;
    this.wave1Scale = 0.96;
    this.wave1Opacity = 0.0;
    this.wave2Scale = 0.96;
    this.wave2Opacity = 0.0;
    this.burstScale = 0.98;
    this.burstOpacity = 0.0;
    this.haloBreathScale = 1.0;
    this.haloBreathOpacity = this.isConnectedOrActive() ? 0.78 : 0.45;
    this.liveDotScale = 1.0;
    this.breathExpanded = false;
  }

  private syncOrbAnimations(playConnectedBurst: boolean): void {
    this.clearOrbTimers();
    const generation: number = this.orbGeneration;
    if (!this.uiVisible) {
      this.stopAllOrbAnimations();
      return;
    }

    if (
      this.isVerifyingConnection ||
      this.connectionState === ConnectionState.CONNECTING ||
      this.connectionState === ConnectionState.RETRYING
    ) {
      this.burstOpacity = 0.0;
      this.haloBreathScale = 1.02;
      this.haloBreathOpacity = 0.78;
      this.fireConnectingPulseCycle();
      this.orbCycleTimerId = setInterval(() => {
        if (generation !== this.orbGeneration) {
          return;
        }
        if (!this.uiVisible) {
          this.stopAllOrbAnimations();
          return;
        }
        this.fireConnectingPulseCycle();
      }, 1300);
      return;
    }

    if (this.connectionState === ConnectionState.DISCONNECTING) {
      this.wave2Opacity = 0.0;
      this.burstOpacity = 0.0;
      this.fireDisconnectingCycle();
      this.orbCycleTimerId = setInterval(() => {
        if (generation !== this.orbGeneration) {
          return;
        }
        if (!this.uiVisible) {
          this.stopAllOrbAnimations();
          return;
        }
        this.fireDisconnectingCycle();
      }, 1050);
      return;
    }

    if (this.connectionState === ConnectionState.CONNECTED) {
      // A stable low-power connection needs no decorative animation loop.
      // Verification and connecting/disconnecting still have visible progress.
      if (this.lowPowerModeEnabled) {
        this.stopAllOrbAnimations();
        return;
      }
      this.wave1Opacity = 0.0;
      this.wave2Opacity = 0.0;
      this.orbShakeX = 0;
      if (playConnectedBurst) {
        this.triggerConnectedCelebrationBurst();
      } else {
        this.animateSafe(320, Curve.EaseOut, () => {
          this.orbPulseScale = 1.0;
          this.haloBreathScale = 1.0;
          this.haloBreathOpacity = 0.72;
        });
      }
      this.breathExpanded = false;
      this.toggleConnectedBreath();
      this.orbCycleTimerId = setInterval(() => {
        if (generation !== this.orbGeneration) {
          return;
        }
        if (!this.uiVisible) {
          this.stopAllOrbAnimations();
          return;
        }
        this.toggleConnectedBreath();
      }, 2400);
      return;
    }

    // DISCONNECTED / FAILED / ACTION_REQUIRED: calm idle state with zero active timers!
    this.animateSafe(320, Curve.EaseOut, () => {
      this.orbPulseScale = 1.0;
      this.wave1Opacity = 0.0;
      this.wave2Opacity = 0.0;
      this.burstOpacity = 0.0;
      this.haloBreathScale = 1.0;
      this.haloBreathOpacity = 0.48;
      this.liveDotScale = 1.0;
    });
  }

  private fireConnectingPulseCycle(): void {
    // Wave 1: expand outward cleanly from orb perimeter
    this.wave1Scale = 0.94;
    this.wave1Opacity = 0.74;
    this.scheduleSubTimer(24, () => {
      this.animateSafe(1150, Curve.EaseOut, () => {
        this.wave1Scale = 1.48;
        this.wave1Opacity = 0.0;
      });
    });

    // Continuous orbital sweep arc rotation
    this.animateSafe(1240, Curve.Linear, () => {
      this.orbitalAngle = this.orbitalAngle + 360;
    });

    // Subtle heartbeat on core orb & status dot
    this.animateSafe(600, Curve.EaseInOut, () => {
      this.orbPulseScale = 1.028;
      this.liveDotScale = 1.38;
    });
    this.scheduleSubTimer(620, () => {
      this.animateSafe(600, Curve.EaseInOut, () => {
        this.orbPulseScale = 0.985;
        this.liveDotScale = 0.95;
      });
    });

    // Staggered Wave 2 half-cycle later for fluid dual-ripple radar effect
    if (this.orbStaggerTimerId >= 0) {
      clearTimeout(this.orbStaggerTimerId);
    }
    const generation: number = this.orbGeneration;
    this.orbStaggerTimerId = setTimeout(() => {
      if (generation !== this.orbGeneration) {
        return;
      }
      this.orbStaggerTimerId = -1;
      if (
        !this.uiVisible ||
        (!this.isVerifyingConnection &&
          this.connectionState !== ConnectionState.CONNECTING &&
          this.connectionState !== ConnectionState.RETRYING)
      ) {
        return;
      }
      this.wave2Scale = 0.94;
      this.wave2Opacity = 0.56;
      this.scheduleSubTimer(24, () => {
        this.animateSafe(1120, Curve.EaseOut, () => {
          this.wave2Scale = 1.48;
          this.wave2Opacity = 0.0;
        });
      });
    }, 640);
  }

  private fireDisconnectingCycle(): void {
    // Inward-contracting warm amber ring + reverse orbital sweep
    this.wave1Scale = 1.32;
    this.wave1Opacity = 0.64;
    this.scheduleSubTimer(24, () => {
      this.animateSafe(900, Curve.EaseIn, () => {
        this.wave1Scale = 0.88;
        this.wave1Opacity = 0.0;
      });
    });
    this.animateSafe(980, Curve.Linear, () => {
      this.orbitalAngle = this.orbitalAngle - 360;
    });
    this.animateSafe(450, Curve.EaseOut, () => {
      this.orbPulseScale = 0.965;
    });
  }

  private triggerConnectedCelebrationBurst(): void {
    this.burstScale = 0.96;
    this.burstOpacity = 0.86;
    this.animateSafe(180, Curve.FastOutSlowIn, () => {
      this.orbPulseScale = 1.055;
    });
    this.scheduleSubTimer(24, () => {
      this.animateSafe(760, Curve.EaseOut, () => {
        this.burstScale = 1.54;
        this.burstOpacity = 0.0;
      });
    });
    this.scheduleSubTimer(190, () => {
      this.animateSafe(280, Curve.EaseOut, () => {
        this.orbPulseScale = 1.0;
      });
    });
  }

  private toggleConnectedBreath(): void {
    this.breathExpanded = !this.breathExpanded;
    const expanded: boolean = this.breathExpanded;
    this.animateSafe(2250, Curve.EaseInOut, () => {
      this.haloBreathScale = expanded ? 1.075 : 0.99;
      this.haloBreathOpacity = expanded ? 0.94 : 0.52;
      this.liveDotScale = expanded ? 1.35 : 0.92;
    });
  }

  private triggerErrorShake(): void {
    this.animateSafe(60, Curve.EaseOut, () => {
      this.orbShakeX = -9;
    });
    this.scheduleSubTimer(65, () => {
      this.animateSafe(70, Curve.EaseInOut, () => {
        this.orbShakeX = 9;
      });
    });
    this.scheduleSubTimer(140, () => {
      this.animateSafe(70, Curve.EaseInOut, () => {
        this.orbShakeX = -6;
      });
    });
    this.scheduleSubTimer(215, () => {
      this.animateSafe(65, Curve.EaseInOut, () => {
        this.orbShakeX = 4;
      });
    });
    this.scheduleSubTimer(285, () => {
      this.animateSafe(65, Curve.EaseOut, () => {
        this.orbShakeX = 0;
      });
    });
  }

  private handleOrbTouch(ev: TouchEvent): void {
    if (!this.resolvePrimaryButtonState().canTap) {
      return;
    }
    if (ev.type === TouchType.Down) {
      this.orbIsPressed = true;
      this.animateSafe(110, Curve.FastOutSlowIn, () => {
        this.orbPressScale = 0.91;
      });
    } else if (ev.type === TouchType.Up || ev.type === TouchType.Cancel) {
      this.orbIsPressed = false;
      this.animateSafe(260, Curve.FastOutSlowIn, () => {
        this.orbPressScale = 1.0;
      });
    }
  }

  private palette(): ThemePalette {
    return ThemeColors.getPalette(this.themeMode);
  }

  private isConnectedOrActive(): boolean {
    return !this.isVerifyingConnection && this.connectionState === ConnectionState.CONNECTED;
  }

  private isConnectingLike(): boolean {
    return this.isVerifyingConnection ||
      this.connectionState === ConnectionState.CONNECTING ||
      this.connectionState === ConnectionState.RETRYING ||
      this.connectionState === ConnectionState.DISCONNECTING;
  }

  private effectiveTotalProfileCount(): number {
    if (this.totalProfileCount > 0) {
      return this.totalProfileCount;
    }
    return this.hasProfiles ? 1 : 0;
  }

  private resolvePrimaryButtonState(): HomePrimaryButtonState {
    return HomeConnectionUiPolicy.resolvePrimaryButton(
      this.connectionState,
      this.effectiveTotalProfileCount(),
      this.isPhysicalOnline,
      this.isBusy,
      this.isStoppingBusy,
      this.isVerifyingConnection,
      this.isReattachTimedOut
    );
  }

  private heroStageTopColor(): string {
    const p: ThemePalette = this.palette();
    if (this.isVerifyingConnection) {
      return p.heroStageConnectingTop;
    }
    if (this.connectionState === ConnectionState.CONNECTED) {
      return p.heroStageConnectedTop;
    }
    if (this.connectionState === ConnectionState.CONNECTING) {
      return p.heroStageConnectingTop;
    }
    if (this.connectionState === ConnectionState.RETRYING || this.connectionState === ConnectionState.DISCONNECTING) {
      return p.heroStageWarnTop;
    }
    if (this.connectionState === ConnectionState.FAILED || this.connectionState === ConnectionState.ACTION_REQUIRED) {
      return p.heroStageErrorTop;
    }
    return p.heroStageIdleTop;
  }

  private orbitalSweepColor(): string {
    const p: ThemePalette = this.palette();
    if (this.isVerifyingConnection) {
      return p.glowBlue;
    }
    if (this.connectionState === ConnectionState.CONNECTED) {
      return p.glowBlue;
    }
    if (this.connectionState === ConnectionState.RETRYING || this.connectionState === ConnectionState.DISCONNECTING) {
      return p.warnAmber;
    }
    if (this.connectionState === ConnectionState.FAILED || this.connectionState === ConnectionState.ACTION_REQUIRED) {
      return p.errorRed;
    }
    return p.primaryBlue;
  }

  private waveRingBorderColor(): string {
    const p: ThemePalette = this.palette();
    if (!this.isVerifyingConnection && (this.connectionState === ConnectionState.RETRYING || this.connectionState === ConnectionState.DISCONNECTING)) {
      return p.warnAmber;
    }
    return p.orbPulseWave;
  }

  private orbitalProgressValue(): number {
    if (this.isVerifyingConnection) {
      return 30;
    }
    if (this.connectionState === ConnectionState.CONNECTED) {
      return 100;
    }
    if (this.connectionState === ConnectionState.DISCONNECTING) {
      return 24;
    }
    if (this.connectionState === ConnectionState.CONNECTING || this.connectionState === ConnectionState.RETRYING) {
      return 30;
    }
    return 0;
  }

  private buttonRingColor(): string {
    const p: ThemePalette = this.palette();
    if (this.isVerifyingConnection || this.connectionState === ConnectionState.CONNECTED) {
      return p.glowBlue;
    }
    if (this.connectionState === ConnectionState.DISCONNECTED) {
      return p.borderSubtle;
    }
    return ClientFormatters.stateAccentColor(this.connectionState, this.themeMode);
  }

  private orbStartColor(): string {
    const p: ThemePalette = this.palette();
    if (this.isVerifyingConnection) {
      return p.connectingBg;
    }
    if (this.connectionState === ConnectionState.CONNECTED) {
      return p.heroGradStart;
    }
    if (this.connectionState === ConnectionState.CONNECTING) {
      return p.connectingBg;
    }
    if (this.connectionState === ConnectionState.FAILED || this.connectionState === ConnectionState.ACTION_REQUIRED) {
      return p.errorBg;
    }
    if (this.connectionState === ConnectionState.RETRYING || this.connectionState === ConnectionState.DISCONNECTING) {
      return p.warnBg;
    }
    return p.heroIdleStart;
  }

  private orbEndColor(): string {
    const p: ThemePalette = this.palette();
    if (this.isVerifyingConnection) {
      return p.activeBlueBg;
    }
    if (this.connectionState === ConnectionState.CONNECTED) {
      return p.heroGradEnd;
    }
    if (this.connectionState === ConnectionState.CONNECTING) {
      return p.activeBlueBg;
    }
    if (this.connectionState === ConnectionState.FAILED || this.connectionState === ConnectionState.ACTION_REQUIRED) {
      return p.errorBg;
    }
    if (this.connectionState === ConnectionState.RETRYING || this.connectionState === ConnectionState.DISCONNECTING) {
      return p.warnBg;
    }
    return p.heroIdleEnd;
  }

  private powerIconTint(): string {
    const p: ThemePalette = this.palette();
    if (this.isVerifyingConnection) {
      return p.glowBlue;
    }
    if (this.connectionState === ConnectionState.CONNECTED) {
      return p.textOnAccent;
    }
    if (this.connectionState === ConnectionState.FAILED || this.connectionState === ConnectionState.ACTION_REQUIRED) {
      return p.errorRed;
    }
    if (this.connectionState === ConnectionState.RETRYING || this.connectionState === ConnectionState.DISCONNECTING) {
      return p.warnAmber;
    }
    return p.primaryBlue;
  }

  private orbTitleColor(): string {
    const p: ThemePalette = this.palette();
    return this.isConnectedOrActive() ? p.textOnAccent : p.textPrimary;
  }

  private orbSubtitleColor(): string {
    const p: ThemePalette = this.palette();
    return this.isConnectedOrActive() ? p.textOnAccent : p.textMuted;
  }

  /**
   * Produces ONE authoritative, honest user-facing status summary matching ConnectionState & verificationStage.
   * Never reports "正在建立" while DISCONNECTING, never reports "业务可用" before verification,
   * never reports "断流" when ACTION_REQUIRED (auth denied / scope unconfirmed), and never leaks raw technical tags.
   */
  private resolveAuthoritativeStatusSummary(): string {
    const b: LocalizedStringsBundle = this.t();
    if (this.isVerifyingConnection) {
      return this.verifyingConnectionDetail.length > 0
        ? this.verifyingConnectionDetail
        : b.homeStatusVerifyingDefault;
    }
    if (this.connectionState === ConnectionState.DISCONNECTED) {
      return this.effectiveTotalProfileCount() > 0 ? b.homeStatusReady : b.homeStatusNeedProfile;
    }
    if (this.connectionState === ConnectionState.DISCONNECTING) {
      return b.homeStatusDisconnecting;
    }
    if (this.connectionState === ConnectionState.CONNECTING) {
      return b.homeStatusConnecting;
    }
    if (this.connectionState === ConnectionState.RETRYING) {
      return this.isPhysicalOnline
        ? b.homeStatusRetryingOnline
        : b.homeStatusRetryingOffline;
    }
    if (this.connectionState === ConnectionState.ACTION_REQUIRED) {
      if (this.isReattachTimedOut) {
        return b.homeStatusReattachTimeout;
      }
      return b.homeStatusActionRequired;
    }
    if (this.connectionState === ConnectionState.FAILED) {
      return b.homeStatusFailed;
    }
    // CONNECTED: strictly distinguish saved vs active rule vs verified internet reachability
    if (this.verificationStage === 'VERIFIED_USABLE') {
      return b.homeStatusVerifiedUsable;
    }
    if (this.verificationStage === 'VERIFYING') {
      return b.homeStatusVerifyingWeb;
    }
    if (this.verificationStage === 'IDLE_NO_TRAFFIC') {
      return b.homeStatusIdleNoTraffic;
    }
    if (this.verificationStage === 'CONFIRMED_STALLED') {
      return b.homeStatusStalledRecovering;
    }
    return this.scopeSyncStatus.hasReceipt
      ? b.homeStatusConnectedWithReceipt
      : b.homeStatusConnectedSyncing;
  }

  private resolveAuthoritativeStatusColor(): string {
    const p: ThemePalette = this.palette();
    if (this.isVerifyingConnection) {
      return p.glowBlue;
    }
    if (this.connectionState === ConnectionState.DISCONNECTED) {
      return p.textMuted;
    }
    if (this.connectionState === ConnectionState.DISCONNECTING || this.connectionState === ConnectionState.ACTION_REQUIRED) {
      return p.warnAmber;
    }
    if (this.connectionState === ConnectionState.FAILED || this.verificationStage === 'CONFIRMED_STALLED') {
      return p.errorRed;
    }
    if (this.connectionState === ConnectionState.CONNECTED && this.verificationStage === 'VERIFIED_USABLE') {
      return p.successGreen;
    }
    return p.glowBlue;
  }

  private t(): LocalizedStringsBundle {
    return LocaleManager.getBundle(this.locale);
  }

  build() {
    Stack({ alignContent: Alignment.TopEnd }) {
      // Dynamic atmospheric state-reactive backdrop canopy at top of Home screen
      Column()
        .width('100%')
        .height(340)
        .linearGradient({
          angle: 180,
          colors: [[this.heroStageTopColor(), 0.0], [this.palette().bgCanvas, 1.0]]
        })
        .animation({ duration: 450, curve: Curve.EaseInOut })

      Column() {
        // Refined Top Brand Header (airy balance while keeping primary orb above the fold)
        Row({ space: 10 }) {
          Row({ space: 10 }) {
            Image($r('app.media.startIcon'))
              .width(34)
              .height(34)
              .borderRadius(9)
              .objectFit(ImageFit.Contain)
              .alt($r('app.media.ic_app_generic'))

            Column({ space: 1 }) {
              Text('LinkFlow')
                .fontSize(19)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.palette().textPrimary)
                .lineHeight(23)
              Text(this.t().tabHome)
                .fontSize(11)
                .fontColor(this.palette().textMuted)
                .lineHeight(14)
            }
            .alignItems(HorizontalAlign.Start)
          }
          .layoutWeight(1)

          Row() {
            Image($r('app.media.ic_more_vert'))
              .width(20)
              .height(20)
              .objectFit(ImageFit.Contain)
              .fillColor(this.palette().textSecondary)
          }
          .width(this.layoutMetrics.minTouchTargetVp)
          .height(this.layoutMetrics.minTouchTargetVp)
          .justifyContent(FlexAlign.Center)
          .alignItems(VerticalAlign.Center)
          .backgroundColor(this.showQuickMenu ? this.palette().bgCard : Color.Transparent)
          .border({
            width: this.showQuickMenu ? 1 : 0,
            color: this.palette().borderHairline
          })
          .borderRadius(22)
          .accessibilityText(this.showQuickMenu ? this.t().homeMenuClose : this.t().homeMenuOpen)
          .onClick(() => {
            this.showQuickMenu = !this.showQuickMenu;
          })
        }
        .width('100%')
        .padding({ left: this.layoutMetrics.horizontalPaddingVp, right: 12, top: 8, bottom: 2 })

        Scroll() {
          Column({ space: ThemeMetrics.SECTION_GAP }) {
            // 1. Living 5-Layer Kinetic Power Orb (alerts & menus NEVER shift this centerpiece!)
            Column({ space: 12 }) {
              Stack() {
                // Layer 1: Expanding radar sonar ripple #1 (CONNECTING/RETRYING) or inward teardown ring (DISCONNECTING)
                Column()
                  .width(172)
                  .height(172)
                  .borderRadius(86)
                  .backgroundColor(Color.Transparent)
                  .border({ width: 2.5, color: this.waveRingBorderColor() })
                  .scale({ x: this.wave1Scale, y: this.wave1Scale })
                  .opacity(this.wave1Opacity)

                // Layer 2: Staggered radar sonar ripple #2 for fluid dual-wave connecting motion
                Column()
                  .width(172)
                  .height(172)
                  .borderRadius(86)
                  .backgroundColor(Color.Transparent)
                  .border({ width: 2, color: this.waveRingBorderColor() })
                  .scale({ x: this.wave2Scale, y: this.wave2Scale })
                  .opacity(this.wave2Opacity)

                // Layer 2b: One-shot celebration shockwave ring on entering CONNECTED
                Column()
                  .width(172)
                  .height(172)
                  .borderRadius(86)
                  .backgroundColor(Color.Transparent)
                  .border({ width: 3, color: this.palette().orbConnectedBurst })
                  .scale({ x: this.burstScale, y: this.burstScale })
                  .opacity(this.burstOpacity)

                // Layer 3: Atmospheric breathing outer halo (calm slow breath in CONNECTED, paused when hidden)
                Column()
                  .width(214)
                  .height(214)
                  .borderRadius(107)
                  .backgroundColor(this.isConnectedOrActive() ? this.palette().heroOuterGlow : Color.Transparent)
                  .border({
                    width: this.isConnectedOrActive() ? 1.5 : 1,
                    color: this.isConnectedOrActive() ? this.palette().haloActive : this.palette().haloIdle
                  })
                  .scale({ x: this.haloBreathScale, y: this.haloBreathScale })
                  .opacity(this.haloBreathOpacity)

                // Layer 4: Smooth rotating orbital Progress sweep arc (CONNECTING/RETRYING/DISCONNECTING) -> locked ring (CONNECTED)
                if (this.isConnectingLike() || this.isConnectedOrActive()) {
                  Progress({ value: this.orbitalProgressValue(), total: 100, type: ProgressType.Ring })
                    .width(192)
                    .height(192)
                    .color(this.orbitalSweepColor())
                    .backgroundColor(this.palette().orbSweepTrack)
                    .style({ strokeWidth: this.isConnectedOrActive() ? 3.5 : 4.5 })
                    .rotate({ angle: this.isConnectingLike() ? this.orbitalAngle : 0 })
                } else {
                  Column()
                    .width(192)
                    .height(192)
                    .borderRadius(96)
                    .backgroundColor(Color.Transparent)
                    .border({ width: 1, color: this.palette().borderHairline })
                }

                // Layer 5: Sculpted 3D-feel interactive Core Orb with tactile press rebound & error shake
                Stack() {
                  Column({ space: 5 }) {
                    Image($r('app.media.ic_power_core'))
                      .width(40)
                      .height(40)
                      .objectFit(ImageFit.Contain)
                      .fillColor(this.powerIconTint())
                      .scale({
                        x: this.isConnectedOrActive() ? 1.04 : 1.0,
                        y: this.isConnectedOrActive() ? 1.04 : 1.0
                      })
                      .opacity(this.isConnectingLike() ? 0.85 : 1.0)
                      .animation({ duration: 280, curve: Curve.EaseOut })
                    Text(ClientFormatters.stateDisplayTitle(this.connectionState, this.isVerifyingConnection))
                      .fontSize(20)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(this.orbTitleColor())
                      .lineHeight(26)
                    Text(this.resolvePrimaryButtonState().subtitleText)
                      .fontSize(11)
                      .fontColor(this.orbSubtitleColor())
                      .opacity(this.isConnectedOrActive() ? 0.90 : 1.0)
                      .textAlign(TextAlign.Center)
                      .lineHeight(15)
                      .maxLines(2)
                      .padding({ left: 12, right: 12 })
                  }
                  .width(168)
                  .height(168)
                  .borderRadius(84)
                  .justifyContent(FlexAlign.Center)
                  .alignItems(HorizontalAlign.Center)
                  .linearGradient({
                    angle: 140,
                    colors: [[this.orbStartColor(), 0.0], [this.orbEndColor(), 1.0]]
                  })
                  .border({
                    width: this.isConnectedOrActive() ? 2.5 : 2,
                    color: this.buttonRingColor()
                  })
                  .shadow({
                    radius: this.isConnectedOrActive() ? 34 : (this.isConnectingLike() ? 24 : 16),
                    color: this.isConnectedOrActive() ? this.palette().shadowActive : this.palette().shadowIdle,
                    offsetX: 0,
                    offsetY: this.isConnectedOrActive() ? 8 : 5
                  })
                  .animation({ duration: 340, curve: Curve.EaseInOut })

                  // Inner specular rim & tactile touch highlight overlay
                  Column()
                    .width(156)
                    .height(156)
                    .borderRadius(78)
                    .backgroundColor(this.orbIsPressed ? this.palette().orbPressedTint : Color.Transparent)
                    .border({
                      width: 1,
                      color: this.isConnectedOrActive()
                        ? this.palette().orbSpecularBorder
                        : this.palette().borderHairline
                    })
                    .hitTestBehavior(HitTestMode.None)
                }
                .width(168)
                .height(168)
                .alignContent(Alignment.Center)
                .scale({
                  x: this.orbPressScale * this.orbPulseScale,
                  y: this.orbPressScale * this.orbPulseScale
                })
                .translate({ x: this.orbShakeX, y: 0 })
                .enabled(this.resolvePrimaryButtonState().canTap)
                .accessibilityText(`${ClientFormatters.stateDisplayTitle(this.connectionState, this.isVerifyingConnection)}，${this.resolvePrimaryButtonState().subtitleText}`)
                .accessibilityDescription(this.resolveAuthoritativeStatusSummary())
                .onTouch((ev: TouchEvent) => {
                  this.handleOrbTouch(ev);
                })
                .onClick(() => {
                  const primary: HomePrimaryButtonState = this.resolvePrimaryButtonState();
                  if (primary.action === 'open_add_profile') {
                    this.onOpenAddProfile();
                  } else if (primary.action === 'disconnect' || primary.action === 'connect') {
                    this.onToggleConnection();
                  }
                })
              }
              .width(236)
              .height(236)
              .alignContent(Alignment.Center)

              // Single Authoritative Status Capsule (pulsing live status dot + honest status text)
              Row({ space: 8 }) {
                Column()
                  .width(8)
                  .height(8)
                  .borderRadius(4)
                  .backgroundColor(this.resolveAuthoritativeStatusColor())
                  .scale({ x: this.liveDotScale, y: this.liveDotScale })
                Text(this.resolveAuthoritativeStatusSummary())
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.resolveAuthoritativeStatusColor())
                  .lineHeight(17)
                  .textAlign(TextAlign.Center)
              }
              .padding({ left: 14, right: 14, top: 7, bottom: 7 })
              .backgroundColor(this.palette().bgCard)
              .border({ width: 1, color: this.palette().borderHairline })
              .borderRadius(999)
              .shadow({ radius: 8, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })
              .justifyContent(FlexAlign.Center)
              .alignItems(VerticalAlign.Center)

              // Compact Above-the-Fold Live Telemetry Bar (Real Go Core Continuous Duration + Live Rx/Tx Rates)
              Row({ space: 0 }) {
                Column({ space: 3 }) {
                  Row({ space: 4 }) {
                    Image($r('app.media.ic_clock'))
                      .width(12)
                      .height(12)
                      .objectFit(ImageFit.Contain)
                      .fillColor(this.isConnectedOrActive() ? this.palette().glowBlue : this.palette().textHint)
                    Text('隧道连续时长')
                      .fontSize(10)
                      .fontColor(this.palette().textMuted)
                  }
                  Text(this.isConnectedOrActive() && this.connectedDurationMs > 0
                    ? ClientFormatters.formatDurationHms(this.connectedDurationMs)
                    : '--:--:--')
                    .fontSize(14)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(this.isConnectedOrActive() ? this.palette().textPrimary : this.palette().textHint)
                    .maxLines(1)
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Center)

                Divider()
                  .vertical(true)
                  .height(26)
                  .color(this.palette().dividerColor)
                  .strokeWidth(0.5)

                Column({ space: 3 }) {
                  Row({ space: 3 }) {
                    Image($r('app.media.ic_arrow_down'))
                      .width(12)
                      .height(12)
                      .objectFit(ImageFit.Contain)
                      .fillColor(this.hasTrafficData ? this.palette().primaryBlue : this.palette().textHint)
                    Text(this.t().homeDownloadLabel)
                      .fontSize(10)
                      .fontColor(this.palette().textMuted)
                  }
                  Text(this.isConnectedOrActive() && this.hasTrafficData
                    ? ClientFormatters.formatRate(this.rxRateBps)
                    : '--')
                    .fontSize(13)
                    .fontWeight(600)
                    .fontColor(this.isConnectedOrActive() && this.hasTrafficData
                      ? this.palette().textPrimary
                      : this.palette().textHint)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Center)

                Divider()
                  .vertical(true)
                  .height(26)
                  .color(this.palette().dividerColor)
                  .strokeWidth(0.5)

                Column({ space: 3 }) {
                  Row({ space: 3 }) {
                    Image($r('app.media.ic_arrow_up'))
                      .width(12)
                      .height(12)
                      .objectFit(ImageFit.Contain)
                      .fillColor(this.hasTrafficData ? this.palette().txAccent : this.palette().textHint)
                    Text(this.t().homeUploadLabel)
                      .fontSize(10)
                      .fontColor(this.palette().textMuted)
                  }
                  Text(this.isConnectedOrActive() && this.hasTrafficData
                    ? ClientFormatters.formatRate(this.txRateBps)
                    : '--')
                    .fontSize(13)
                    .fontWeight(600)
                    .fontColor(this.isConnectedOrActive() && this.hasTrafficData
                      ? this.palette().textPrimary
                      : this.palette().textHint)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Center)
              }
              .width('100%')
              .padding({ left: 8, right: 8, top: 10, bottom: 10 })
              .backgroundColor(this.palette().bgCard)
              .border({ width: 1, color: this.palette().borderHairline })
              .borderRadius(ThemeMetrics.CARD_RADIUS)
              .shadow({ radius: 10, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })
              .alignItems(VerticalAlign.Center)
            }
            .width('100%')
            .alignItems(HorizontalAlign.Center)
            .padding({ top: 2, bottom: 2 })

            // 2. Non-Shifting Contextual Alerts (placed cleanly BELOW the orb!)
            if (!this.isPhysicalOnline) {
              Row({ space: 10 }) {
                Column()
                  .width(8)
                  .height(8)
                  .borderRadius(4)
                  .backgroundColor(this.palette().warnAmber)
                  .margin({ top: 5 })
                Text(this.t().homeOfflineBanner)
                  .fontSize(12)
                  .lineHeight(18)
                  .fontColor(this.palette().textSecondary)
                  .layoutWeight(1)
              }
              .width('100%')
              .alignItems(VerticalAlign.Top)
              .padding(ThemeMetrics.CARD_PAD_COMPACT)
              .backgroundColor(this.palette().warnBg)
              .border({ width: 1, color: this.palette().warnBorder })
              .borderRadius(ThemeMetrics.INNER_RADIUS)
            }

            if (this.feedbackMessage.length > 0) {
              Column({ space: 8 }) {
                Row() {
                  Text(this.feedbackIsError ? this.t().statusActionRequired : this.t().tabHome)
                    .fontSize(13)
                    .fontWeight(600)
                    .fontColor(this.feedbackIsError ? this.palette().errorRed : this.palette().glowBlue)
                    .layoutWeight(1)
                  Button('×')
                    .constraintSize({ minHeight: 36, minWidth: 36 })
                    .fontSize(14)
                    .fontColor(this.palette().textMuted)
                    .backgroundColor(Color.Transparent)
                    .accessibilityText('关闭状态提示')
                    .onClick(() => {
                      this.onDismissFeedback();
                    })
                }
                .width('100%')

                Text(this.feedbackMessage)
                  .fontSize(12)
                  .lineHeight(18)
                  .fontColor(this.palette().textSecondary)
                  .width('100%')

                if (this.feedbackActionLabel.length > 0 || this.feedbackSecondaryActionLabel.length > 0) {
                  Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Center }) {
                    if (this.feedbackActionLabel.length > 0) {
                      Button(this.feedbackActionLabel)
                        .constraintSize({ minHeight: this.layoutMetrics.minTouchTargetVp })
                        .fontSize(12)
                        .fontWeight(600)
                        .fontColor(this.palette().textOnAccent)
                        .backgroundColor(this.palette().buttonBlue)
                        .borderRadius(ThemeMetrics.PILL_RADIUS)
                        .margin({ right: 8, bottom: 4 })
                        .onClick(() => {
                          this.onFeedbackAction();
                        })
                    }
                    if (this.feedbackSecondaryActionLabel.length > 0) {
                      Button(this.feedbackSecondaryActionLabel)
                        .constraintSize({ minHeight: this.layoutMetrics.minTouchTargetVp })
                        .fontSize(12)
                        .fontWeight(600)
                        .fontColor(this.palette().errorRed)
                        .backgroundColor(this.palette().bgCard)
                        .border({ width: 1, color: this.palette().errorBorder })
                        .borderRadius(ThemeMetrics.PILL_RADIUS)
                        .margin({ bottom: 4 })
                        .onClick(() => {
                          this.onFeedbackSecondaryAction();
                        })
                    }
                  }
                  .width('100%')
                }
              }
              .width('100%')
              .padding(ThemeMetrics.CARD_PAD_COMPACT)
              .backgroundColor(this.feedbackIsError ? this.palette().errorBg : this.palette().activeBlueBg)
              .border({ width: 1, color: this.feedbackIsError ? this.palette().errorBorder : this.palette().primaryBlue })
              .borderRadius(ThemeMetrics.CARD_RADIUS)
            }

            // 3. First-Launch Empty State OR Elevated Config + Quick Switch + Active-vs-Draft Scope Card
            if (!this.hasProfiles && !this.resolvePrimaryButtonState().isActiveSession) {
              Column({ space: 12 }) {
                Row({ space: 12 }) {
                  Row() {
                    Image($r('app.media.ic_layers_node'))
                      .width(20)
                      .height(20)
                      .objectFit(ImageFit.Contain)
                      .fillColor(this.palette().primaryBlue)
                  }
                  .width(ThemeMetrics.ICON_WELL)
                  .height(ThemeMetrics.ICON_WELL)
                  .borderRadius(ThemeMetrics.ICON_WELL_RADIUS)
                  .justifyContent(FlexAlign.Center)
                  .alignItems(VerticalAlign.Center)
                  .backgroundColor(this.palette().iconWellBlueBg)

                  Column({ space: 2 }) {
                    Text(this.t().onboardingEmptyTitle)
                      .fontSize(15)
                      .fontWeight(600)
                      .fontColor(this.palette().textPrimary)
                    Text(this.t().profilesAddButton)
                      .fontSize(12)
                      .fontColor(this.palette().textMuted)
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                }
                .width('100%')

                Text(this.t().onboardingEmptyBody)
                  .fontSize(12)
                  .lineHeight(18)
                  .fontColor(this.palette().textMuted)
                  .width('100%')

                Button(`+ ${this.t().onboardingAddConfigButton}`)
                  .width('100%')
                  .constraintSize({ minHeight: 46 })
                  .fontSize(14)
                  .fontWeight(600)
                  .fontColor(this.palette().textOnAccent)
                  .backgroundColor(this.palette().buttonBlue)
                  .borderRadius(ThemeMetrics.INNER_RADIUS)
                  .onClick(() => {
                    this.onOpenAddProfile();
                  })
              }
              .width('100%')
              .padding(ThemeMetrics.CARD_PAD)
              .backgroundColor(this.palette().bgCard)
              .border({ width: 1, color: this.palette().borderHairline })
              .borderRadius(ThemeMetrics.CARD_RADIUS)
              .shadow({ radius: 12, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })
            } else {
              Column({ space: 12 }) {
                // Active Profile Row with left tinted icon well
                Row({ space: 12 }) {
                  Row() {
                    Image($r('app.media.ic_layers_node'))
                      .width(20)
                      .height(20)
                      .objectFit(ImageFit.Contain)
                      .fillColor(this.palette().primaryBlue)
                  }
                  .width(ThemeMetrics.ICON_WELL)
                  .height(ThemeMetrics.ICON_WELL)
                  .borderRadius(ThemeMetrics.ICON_WELL_RADIUS)
                  .justifyContent(FlexAlign.Center)
                  .alignItems(VerticalAlign.Center)
                  .backgroundColor(this.palette().iconWellBlueBg)

                  Column({ space: 2 }) {
                    Text(this.t().homeActiveNodeLabel)
                      .fontSize(11)
                      .fontColor(this.palette().textMuted)
                    Text(this.activeProfileName.length > 0 ? this.activeProfileName : '请选择连接配置')
                      .fontSize(15)
                      .fontWeight(600)
                      .fontColor(this.palette().textPrimary)
                      .lineHeight(20)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    if (this.activeProfileMetaLine.length > 0) {
                      Text(this.activeProfileMetaLine)
                        .fontSize(11)
                        .fontColor(this.palette().textHint)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  Image($r('app.media.ic_chevron_right'))
                    .width(18)
                    .height(18)
                    .objectFit(ImageFit.Contain)
                    .fillColor(this.palette().textHint)
                }
                .width('100%')
                .constraintSize({ minHeight: 48 })
                .alignItems(VerticalAlign.Center)
                .accessibilityText(`当前配置 ${this.activeProfileName}，点击管理全部配置`)
                .onClick(() => {
                  this.onOpenProfilesTab();
                })

                // Quick Node Switcher (Recent & Favorite nodes right on Home config card)
                if (this.quickSwitchProfiles.length > 1) {
                  Column({ space: 6 }) {
                    Text(this.isSwitchingProfile ? this.t().statusConnecting : this.t().homeQuickSwitchTitle)
                      .fontSize(11)
                      .fontColor(this.palette().textHint)
                      .width('100%')

                    Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Center }) {
                      ForEach(this.quickSwitchProfiles, (node: StoredProfileMeta) => {
                        Button(`${node.isFavorite === true ? '★ ' : ''}${node.name}`)
                          .constraintSize({ minHeight: 36, maxWidth: '48%' })
                          .fontSize(11)
                          .fontWeight(node.profileId === this.selectedProfileId ? 600 : FontWeight.Normal)
                          .fontColor(node.profileId === this.selectedProfileId
                            ? this.palette().textOnAccent
                            : this.palette().textSecondary)
                          .backgroundColor(node.profileId === this.selectedProfileId
                            ? this.palette().buttonBlue
                            : this.palette().bgCardSubtle)
                          .border({
                            width: node.profileId === this.selectedProfileId ? 0 : 1,
                            color: this.palette().borderHairline
                          })
                          .borderRadius(18)
                          .margin({ right: 6, bottom: 6 })
                          .enabled(!this.isSwitchingProfile && node.profileId !== this.selectedProfileId)
                          .accessibilityText(`快捷切换至节点 ${node.name}`)
                          .onClick(() => {
                            this.onQuickSwitchProfile(node.profileId);
                          })
                      }, (node: StoredProfileMeta) => `${node.profileId}_${node.isFavorite === true}_${node.profileId === this.selectedProfileId}`)
                    }
                    .width('100%')
                  }
                  .width('100%')
                }

                Divider().color(this.palette().dividerColor).strokeWidth(0.5)

                // Active-vs-Draft Split Scope Display (100% consistent plain language with SplitTunnelTabView)
                Column({ space: 8 }) {
                  Row({ space: 12 }) {
                    Row() {
                      Image($r('app.media.ic_tab_split'))
                        .width(19)
                        .height(19)
                        .objectFit(ImageFit.Contain)
                        .fillColor(this.scopeNeedsConfirmation ? this.palette().warnAmber : this.palette().txAccent)
                    }
                    .width(ThemeMetrics.ICON_WELL)
                    .height(ThemeMetrics.ICON_WELL)
                    .borderRadius(ThemeMetrics.ICON_WELL_RADIUS)
                    .justifyContent(FlexAlign.Center)
                    .alignItems(VerticalAlign.Center)
                    .backgroundColor(this.scopeNeedsConfirmation
                      ? this.palette().iconWellAmberBg
                      : this.palette().iconWellPurpleBg)

                    Column({ space: 4 }) {
                      Row({ space: 6 }) {
                        Text(this.pendingChangePreview.hasPendingChanges
                          ? '已修改，重连后生效'
                          : (this.isVerifyingConnection || this.isReattachTimedOut || this.isConnectedOrActive()
                            ? this.activePlainSummary.lifecycleBadge
                            : this.draftPlainSummary.lifecycleBadge))
                          .fontSize(11)
                          .fontWeight(600)
                          .fontColor(this.pendingChangePreview.hasPendingChanges ||
                            this.scopeNeedsConfirmation ||
                            this.isReattachTimedOut ||
                            (this.isConnectedOrActive() && !this.scopeSyncStatus.hasReceipt)
                            ? this.palette().warnAmber
                            : (this.isConnectedOrActive() && this.scopeSyncStatus.hasReceipt
                              ? this.palette().successGreen
                              : this.palette().glowBlue))
                          .padding({ left: 8, right: 8, top: 2, bottom: 2 })
                          .backgroundColor(this.pendingChangePreview.hasPendingChanges ||
                            this.scopeNeedsConfirmation ||
                            this.isReattachTimedOut ||
                            (this.isConnectedOrActive() && !this.scopeSyncStatus.hasReceipt)
                            ? this.palette().warnBg
                            : (this.isConnectedOrActive() && this.scopeSyncStatus.hasReceipt
                              ? this.palette().successBg
                              : this.palette().activeBlueBg))
                          .borderRadius(999)
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                        Text(this.isVerifyingConnection || this.isReattachTimedOut || this.isConnectedOrActive()
                          ? this.activePlainSummary.headline
                          : this.draftPlainSummary.headline)
                          .fontSize(11)
                          .fontColor(this.palette().textMuted)
                          .layoutWeight(1)
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                      }
                      .width('100%')
                      .alignItems(VerticalAlign.Center)

                      Text(this.isVerifyingConnection || this.isReattachTimedOut || this.isConnectedOrActive()
                        ? this.activePlainSummary.explanation
                        : this.draftPlainSummary.explanation)
                        .fontSize(12)
                        .lineHeight(18)
                        .fontColor(this.palette().textSecondary)
                        .width('100%')
                        .maxLines(3)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })

                      if (this.ipv6CoverageNote.length > 0) {
                        Text(this.ipv6CoverageNote)
                          .fontSize(10)
                          .lineHeight(15)
                          .fontColor(this.palette().textHint)
                          .width('100%')
                          .maxLines(2)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                      }
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)

                    Image($r('app.media.ic_chevron_right'))
                      .width(18)
                      .height(18)
                      .objectFit(ImageFit.Contain)
                      .fillColor(this.palette().textHint)
                  }
                  .width('100%')
                  .constraintSize({ minHeight: 48 })
                  .alignItems(VerticalAlign.Center)
                  .accessibilityText(this.isVerifyingConnection || this.isReattachTimedOut || this.isConnectedOrActive()
                    ? `当前分流，${this.activePlainSummary.accessibilitySummary}`
                    : `分流设置，${this.draftPlainSummary.accessibilitySummary}`)
                  .accessibilityDescription('点击进入分流页面查看或调整应用分流')
                  .onClick(() => {
                    this.onOpenSplitTab();
                  })

                  if (this.pendingChangePreview.hasPendingChanges) {
                    Column({ space: 8 }) {
                      Text(`原状态：${this.pendingChangePreview.previousStateLine}`)
                        .fontSize(11)
                        .lineHeight(17)
                        .fontColor(this.palette().textSecondary)
                        .width('100%')
                      Text(`改后影响：${this.pendingChangePreview.nextImpactLine}`)
                        .fontSize(11)
                        .lineHeight(17)
                        .fontWeight(600)
                        .fontColor(this.palette().warnAmber)
                        .width('100%')
                      Row({ space: 8 }) {
                        Button(this.isReconnectingApply ? '正在重新连接…' : '重新连接并生效')
                          .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                          .fontSize(12)
                          .fontWeight(600)
                          .fontColor(this.palette().textOnAccent)
                          .backgroundColor(this.palette().buttonBlue)
                          .borderRadius(ThemeMetrics.PILL_RADIUS)
                          .layoutWeight(1)
                          .enabled(this.pendingChangePreview.canReconnectApply && !this.isReconnectingApply)
                          .onClick(() => {
                            this.onReconnectApplyChanges();
                          })
                        if (this.pendingChangePreview.canRevertDraft) {
                          Button('撤销修改')
                            .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
                            .fontSize(12)
                            .fontColor(this.palette().textSecondary)
                            .backgroundColor(this.palette().bgCard)
                            .border({ width: 1, color: this.palette().borderSubtle })
                            .borderRadius(ThemeMetrics.PILL_RADIUS)
                            .onClick(() => {
                              this.onRevertPendingDraft();
                            })
                        }
                      }
                      .width('100%')
                    }
                    .width('100%')
                    .padding(12)
                    .backgroundColor(this.palette().warnBg)
                    .border({ width: 1, color: this.palette().warnBorder })
                    .borderRadius(ThemeMetrics.INNER_RADIUS)
                  }
                }
                .width('100%')
              }
              .width('100%')
              .padding(ThemeMetrics.CARD_PAD)
              .backgroundColor(this.palette().bgCard)
              .border({ width: 1, color: this.palette().borderHairline })
              .borderRadius(ThemeMetrics.CARD_RADIUS)
              .shadow({ radius: 12, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })
            }

            // 4. Real Rx / Tx Traffic Card — SOLE Traffic Stats Entry on Home!
            Column({ space: 12 }) {
              Row() {
                Text(this.t().homeTrafficCardTitle)
                  .fontSize(13)
                  .fontWeight(600)
                  .fontColor(this.palette().textSecondary)
                  .layoutWeight(1)
                Row({ space: 3 }) {
                  Text(this.t().statsTitle)
                    .fontSize(12)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.palette().glowBlue)
                  Image($r('app.media.ic_chevron_right'))
                    .width(14)
                    .height(14)
                    .objectFit(ImageFit.Contain)
                    .fillColor(this.palette().glowBlue)
                }
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)

              Row({ space: 10 }) {
                // RX Sub-tile
                Row({ space: 10 }) {
                  Row() {
                    Image($r('app.media.ic_arrow_down'))
                      .width(16)
                      .height(16)
                      .objectFit(ImageFit.Contain)
                      .fillColor(this.palette().primaryBlue)
                  }
                  .width(34)
                  .height(34)
                  .borderRadius(17)
                  .justifyContent(FlexAlign.Center)
                  .alignItems(VerticalAlign.Center)
                  .backgroundColor(this.palette().iconWellBlueBg)

                  Column({ space: 2 }) {
                    Text(this.t().statsTotalRx)
                      .fontSize(11)
                      .fontColor(this.palette().textMuted)
                    Text(this.hasTrafficData ? ClientFormatters.formatBytes(this.rxBytes) : this.t().homeNoDataLabel)
                      .fontSize(17)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(this.hasTrafficData ? this.palette().textPrimary : this.palette().textHint)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(this.hasTrafficData ? ClientFormatters.formatRate(this.rxRateBps) : '--')
                      .fontSize(10)
                      .fontColor(this.palette().textHint)
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                }
                .padding(12)
                .backgroundColor(this.palette().bgCardSubtle)
                .borderRadius(ThemeMetrics.INNER_RADIUS)
                .alignItems(VerticalAlign.Center)
                .layoutWeight(1)

                // TX Sub-tile
                Row({ space: 10 }) {
                  Row() {
                    Image($r('app.media.ic_arrow_up'))
                      .width(16)
                      .height(16)
                      .objectFit(ImageFit.Contain)
                      .fillColor(this.palette().txAccent)
                  }
                  .width(34)
                  .height(34)
                  .borderRadius(17)
                  .justifyContent(FlexAlign.Center)
                  .alignItems(VerticalAlign.Center)
                  .backgroundColor(this.palette().iconWellPurpleBg)

                  Column({ space: 2 }) {
                    Text(this.t().statsTotalTx)
                      .fontSize(11)
                      .fontColor(this.palette().textMuted)
                    Text(this.hasTrafficData ? ClientFormatters.formatBytes(this.txBytes) : this.t().homeNoDataLabel)
                      .fontSize(17)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(this.hasTrafficData ? this.palette().textPrimary : this.palette().textHint)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(this.hasTrafficData ? ClientFormatters.formatRate(this.txRateBps) : '--')
                      .fontSize(10)
                      .fontColor(this.palette().textHint)
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                }
                .padding(12)
                .backgroundColor(this.palette().bgCardSubtle)
                .borderRadius(ThemeMetrics.INNER_RADIUS)
                .alignItems(VerticalAlign.Center)
                .layoutWeight(1)
              }
              .width('100%')
            }
            .width('100%')
            .padding(ThemeMetrics.CARD_PAD)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderHairline })
            .borderRadius(ThemeMetrics.CARD_RADIUS)
            .shadow({ radius: 12, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })
            .accessibilityText(this.t().homeTrafficCardTitle)
            .onClick(() => {
              this.onOpenTrafficStats();
            })

            // 5. Quick Low-Power Mode Switch Card (with green eco-leaf icon well matching design)
            Row({ space: 12 }) {
              Row() {
                Image($r('app.media.ic_eco_leaf'))
                  .width(20)
                  .height(20)
                  .objectFit(ImageFit.Contain)
                  .fillColor(this.palette().successGreen)
              }
              .width(ThemeMetrics.ICON_WELL)
              .height(ThemeMetrics.ICON_WELL)
              .borderRadius(ThemeMetrics.ICON_WELL_RADIUS)
              .justifyContent(FlexAlign.Center)
              .alignItems(VerticalAlign.Center)
              .backgroundColor(this.palette().iconWellGreenBg)

              Column({ space: 2 }) {
                Text(this.t().homeLowPowerLabel)
                  .fontSize(15)
                  .fontWeight(600)
                  .fontColor(this.palette().textPrimary)
                Text('降低后台活跃度，延长续航')
                  .fontSize(12)
                  .fontColor(this.palette().textMuted)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Toggle({ type: ToggleType.Switch, isOn: this.lowPowerModeEnabled })
                .selectedColor(this.palette().primaryBlue)
                .accessibilityText(this.t().homeLowPowerLabel)
                .onChange((isOn: boolean) => {
                  if (isOn !== this.lowPowerModeEnabled) {
                    this.onToggleLowPower(isOn);
                  }
                })
            }
            .width('100%')
            .constraintSize({ minHeight: 64 })
            .padding(ThemeMetrics.CARD_PAD)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderHairline })
            .borderRadius(ThemeMetrics.CARD_RADIUS)
            .shadow({ radius: 12, color: this.palette().cardShadow, offsetX: 0, offsetY: 2 })

            // 6. Optional on-demand connection check when connected (never auto-polls in idle)
            if (this.isConnectedOrActive()) {
              Button(this.t().homeVerifyAction)
                .width('100%')
                .constraintSize({ minHeight: 46 })
                .fontSize(13)
                .fontWeight(600)
                .fontColor(this.palette().glowBlue)
                .backgroundColor(this.palette().activeBlueBg)
                .border({ width: 1, color: this.palette().primaryBlue })
                .borderRadius(ThemeMetrics.INNER_RADIUS)
                .accessibilityText(this.t().homeVerifyAction)
                .onClick(() => {
                  this.onVerifyReachability();
                })
            }
          }
          .width('100%')
          .padding({ left: this.layoutMetrics.horizontalPaddingVp, right: this.layoutMetrics.horizontalPaddingVp, bottom: ThemeMetrics.SCROLL_BOTTOM })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .height('100%')

      // Floating Quick Menu Overlay (positioned in Stack so it NEVER shifts the circular connect orb!)
      if (this.showQuickMenu) {
        Column({ space: 6 }) {
          Row({ space: 10 }) {
            Image($r('app.media.ic_activity_pulse'))
              .width(17)
              .height(17)
              .objectFit(ImageFit.Contain)
              .fillColor(this.palette().textSecondary)
            Text(this.t().diagTitle)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.palette().textPrimary)
          }
          .width(148)
          .constraintSize({ minHeight: this.layoutMetrics.minTouchTargetVp })
          .padding({ left: 12, right: 12 })
          .backgroundColor(this.palette().bgCardSubtle)
          .borderRadius(ThemeMetrics.PILL_RADIUS)
          .alignItems(VerticalAlign.Center)
          .accessibilityText(this.t().diagTitle)
          .onClick(() => {
            this.showQuickMenu = false;
            this.onOpenDiagnostics();
          })

          Row({ space: 10 }) {
            Image($r('app.media.ic_layers_node'))
              .width(17)
              .height(17)
              .objectFit(ImageFit.Contain)
              .fillColor(this.palette().glowBlue)
            Text(this.t().profilesAddButton)
              .fontSize(13)
              .fontWeight(600)
              .fontColor(this.palette().glowBlue)
          }
          .width(148)
          .constraintSize({ minHeight: this.layoutMetrics.minTouchTargetVp })
          .padding({ left: 12, right: 12 })
          .backgroundColor(this.palette().activeBlueBg)
          .borderRadius(ThemeMetrics.PILL_RADIUS)
          .alignItems(VerticalAlign.Center)
          .accessibilityText(this.t().profilesAddButton)
          .onClick(() => {
            this.showQuickMenu = false;
            this.onOpenAddProfile();
          })
        }
        .padding(8)
        .margin({ top: 56, right: 14 })
        .backgroundColor(this.palette().bgCard)
        .border({ width: 1, color: this.palette().borderHairline })
        .borderRadius(16)
        .shadow({ radius: 20, color: this.palette().shadowIdle, offsetX: 0, offsetY: 6 })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.palette().bgCanvas)
  }
}
