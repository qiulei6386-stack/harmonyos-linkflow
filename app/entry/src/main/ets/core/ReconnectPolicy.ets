import type { PowerProfileMode } from './ProfileConfigManager';

export type RecoveryAction =
  | 'NONE'
  | 'START_CONNECT'
  | 'SCHEDULE_RETRY'
  | 'NOTIFY_CORE_NET_CHANGE'
  | 'PAUSE_OFFLINE'
  | 'STOP_DISCONNECT'
  | 'REQUIRE_ACTION'
  | 'FAIL_EXHAUSTED';

export interface RecoveryDirective {
  action: RecoveryAction;
  delayMs: number;
  attempt: number;
  reason: string;
}

export interface PowerTuningRecommendation {
  powerMode: PowerProfileMode;
  memLimitMb: number;
  uiPollingEnabled: boolean;
}

export class ReconnectPolicy {
  private userDesiresConnected: boolean = false;
  private autoReconnectEnabled: boolean = true;
  private networkAvailable: boolean = true;
  private currentBearer: string = 'UNKNOWN';
  private currentNetId: number = 0;
  private attemptCount: number = 0;
  private readonly maxAttempts: number;
  private readonly baseDelayMs: number;
  private readonly maxDelayMs: number;
  private waitingForNetwork: boolean = false;

  public constructor(maxAttempts: number = 5, baseDelayMs: number = 1500, maxDelayMs: number = 60000) {
    this.maxAttempts = maxAttempts;
    this.baseDelayMs = baseDelayMs;
    this.maxDelayMs = maxDelayMs;
  }

  public isUserDesiringConnected(): boolean {
    return this.userDesiresConnected;
  }

  public isAutoReconnectEnabled(): boolean {
    return this.autoReconnectEnabled;
  }

  public setAutoReconnectEnabled(enabled: boolean): void {
    this.autoReconnectEnabled = enabled;
    if (!enabled) {
      this.waitingForNetwork = false;
      this.attemptCount = 0;
    }
  }

  public isNetworkAvailable(): boolean {
    return this.networkAvailable;
  }

  public isWaitingForNetwork(): boolean {
    return this.waitingForNetwork;
  }

  public getAttemptCount(): number {
    return this.attemptCount;
  }

  public onUserStartRequested(): RecoveryDirective {
    this.userDesiresConnected = true;
    this.attemptCount = 0;
    if (!this.networkAvailable) {
      this.waitingForNetwork = this.autoReconnectEnabled;
      return {
        action: 'PAUSE_OFFLINE',
        delayMs: -1,
        attempt: 0,
        reason: this.autoReconnectEnabled
          ? 'Offline now; suspending connection until system reports netAvailable (zero polling).'
          : 'Offline now and auto-reconnect is disabled; please reconnect manually once online.'
      };
    }
    this.waitingForNetwork = false;
    return {
      action: 'START_CONNECT',
      delayMs: 0,
      attempt: 0,
      reason: 'User initiated connection.'
    };
  }

  public onConnectedSucceeded(): void {
    this.attemptCount = 0;
    this.waitingForNetwork = false;
  }

  public onUserManualStop(): RecoveryDirective {
    this.userDesiresConnected = false;
    this.attemptCount = 0;
    this.waitingForNetwork = false;
    return {
      action: 'STOP_DISCONNECT',
      delayMs: 0,
      attempt: 0,
      reason: 'User manually stopped connection; auto-reconnect disabled.'
    };
  }

  public onAuthDenied(): RecoveryDirective {
    this.userDesiresConnected = false;
    this.attemptCount = 0;
    this.waitingForNetwork = false;
    return {
      action: 'REQUIRE_ACTION',
      delayMs: -1,
      attempt: 0,
      reason: 'System VPN authorization denied; waiting for manual user consent.'
    };
  }

  public onNetworkLost(lostNetId: number): RecoveryDirective {
    // A global netUnavailable event carries 0, even after a physical network was selected.
    if (lostNetId === 0 || this.currentNetId === 0 || this.currentNetId === lostNetId) {
      this.networkAvailable = false;
    }
    if (!this.userDesiresConnected) {
      return {
        action: 'NONE',
        delayMs: -1,
        attempt: this.attemptCount,
        reason: 'Network lost while disconnected.'
      };
    }
    if (!this.networkAvailable) {
      if (!this.autoReconnectEnabled) {
        this.waitingForNetwork = false;
        return {
          action: 'NONE',
          delayMs: -1,
          attempt: 0,
          reason: 'Physical network lost while auto-reconnect is disabled; keeping existing session without entering RETRYING.'
        };
      }
      this.waitingForNetwork = true;
      return {
        action: 'PAUSE_OFFLINE',
        delayMs: -1,
        attempt: this.attemptCount,
        reason: 'Physical network lost; cancelling retries until netAvailable event (zero offline wakeups).'
      };
    }
    return {
      action: 'NOTIFY_CORE_NET_CHANGE',
      delayMs: 0,
      attempt: this.attemptCount,
      reason: 'Secondary interface lost while primary network remains active.'
    };
  }

  public onNetworkAvailable(bearer: string, netId: number): RecoveryDirective {
    this.networkAvailable = true;
    const switched: boolean = this.currentNetId !== 0 && (this.currentNetId !== netId || this.currentBearer !== bearer);
    this.currentBearer = bearer;
    this.currentNetId = netId;

    if (!this.userDesiresConnected) {
      return {
        action: 'NONE',
        delayMs: -1,
        attempt: 0,
        reason: 'Network available while user desires disconnected.'
      };
    }

    if (this.waitingForNetwork) {
      this.waitingForNetwork = false;
      this.attemptCount = 0;
      if (!this.autoReconnectEnabled) {
        return {
          action: 'NONE',
          delayMs: -1,
          attempt: 0,
          reason: 'Network restored while auto-reconnect is disabled; waiting for manual user reconnect.'
        };
      }
      return {
        action: 'START_CONNECT',
        delayMs: 0,
        attempt: 0,
        reason: `Network restored (${bearer}, netId=${netId}); triggering single recovery connect.`
      };
    }

    if (switched) {
      return {
        action: 'NOTIFY_CORE_NET_CHANGE',
        delayMs: 0,
        attempt: 0,
        reason: `Switched physical network to ${bearer} (netId=${netId}).`
      };
    }

    return {
      action: 'NOTIFY_CORE_NET_CHANGE',
      delayMs: 0,
      attempt: 0,
      reason: `Network confirmed available (${bearer}, netId=${netId}).`
    };
  }

  public onNetworkSwitched(newBearer: string, newNetId: number): RecoveryDirective {
    this.networkAvailable = true;
    this.currentBearer = newBearer;
    this.currentNetId = newNetId;
    if (!this.userDesiresConnected) {
      return {
        action: 'NONE',
        delayMs: -1,
        attempt: 0,
        reason: 'Network switched while idle.'
      };
    }
    return {
      action: 'NOTIFY_CORE_NET_CHANGE',
      delayMs: 0,
      attempt: 0,
      reason: `Physical bearer changed to ${newBearer} (netId=${newNetId}); refreshing core outbound sockets.`
    };
  }

  public onCoreError(errorCode: string, recoverable: boolean): RecoveryDirective {
    if (!this.userDesiresConnected) {
      return {
        action: 'NONE',
        delayMs: -1,
        attempt: 0,
        reason: 'Error occurred while disconnected.'
      };
    }
    if (!this.autoReconnectEnabled) {
      this.waitingForNetwork = false;
      this.attemptCount = 0;
      return {
        action: 'FAIL_EXHAUSTED',
        delayMs: -1,
        attempt: 0,
        reason: '自动重连已关闭，连接已中断，请手动重新连接。'
      };
    }
    if (!recoverable ||
      errorCode === 'ERR_CORE_NOT_LINKED' ||
      errorCode === 'CORE_LIBRARY_UNAVAILABLE' ||
      errorCode === 'ERR_CONFIG_INVALID') {
      this.userDesiresConnected = false;
      this.waitingForNetwork = false;
      return {
        action: 'FAIL_EXHAUSTED',
        delayMs: -1,
        attempt: this.attemptCount,
        reason: `Non-recoverable error (${errorCode}); halting retries cleanly.`
      };
    }
    if (!this.networkAvailable) {
      this.waitingForNetwork = true;
      return {
        action: 'PAUSE_OFFLINE',
        delayMs: -1,
        attempt: this.attemptCount,
        reason: 'Error occurred while offline; waiting for network restoration.'
      };
    }
    if (this.attemptCount >= this.maxAttempts) {
      this.userDesiresConnected = false;
      return {
        action: 'FAIL_EXHAUSTED',
        delayMs: -1,
        attempt: this.attemptCount,
        reason: `Exhausted max ${this.maxAttempts} bounded reconnect attempts.`
      };
    }
    const rawDelay: number = this.baseDelayMs * Math.pow(2, this.attemptCount);
    const boundedDelay: number = Math.min(this.maxDelayMs, rawDelay);
    this.attemptCount += 1;
    return {
      action: 'SCHEDULE_RETRY',
      delayMs: boundedDelay,
      attempt: this.attemptCount,
      reason: `Recoverable error (${errorCode}); scheduling attempt ${this.attemptCount}/${this.maxAttempts} after ${boundedDelay}ms.`
    };
  }

  public onServiceReclaimed(): RecoveryDirective {
    if (!this.userDesiresConnected) {
      return {
        action: 'NONE',
        delayMs: -1,
        attempt: 0,
        reason: 'Extension reclaimed while disconnected.'
      };
    }
    if (!this.autoReconnectEnabled) {
      this.waitingForNetwork = false;
      this.attemptCount = 0;
      return {
        action: 'FAIL_EXHAUSTED',
        delayMs: -1,
        attempt: 0,
        reason: '自动重连已关闭，系统回收后台服务后已断开，请手动重新连接。'
      };
    }
    if (!this.networkAvailable) {
      this.waitingForNetwork = true;
      return {
        action: 'PAUSE_OFFLINE',
        delayMs: -1,
        attempt: this.attemptCount,
        reason: 'Extension reclaimed while offline; waiting for network restore.'
      };
    }
    if (this.attemptCount >= this.maxAttempts) {
      this.userDesiresConnected = false;
      return {
        action: 'FAIL_EXHAUSTED',
        delayMs: -1,
        attempt: this.attemptCount,
        reason: 'Service reclaim limit reached; manual restart required to prevent battery drain.'
      };
    }
    const delay: number = Math.min(this.maxDelayMs, this.baseDelayMs * Math.pow(2, this.attemptCount));
    this.attemptCount += 1;
    return {
      action: 'SCHEDULE_RETRY',
      delayMs: delay,
      attempt: this.attemptCount,
      reason: `VpnExtensionAbility reclaimed by OS; scheduling bounded recovery #${this.attemptCount}.`
    };
  }

  public static recommendedPowerTuning(
    isUiVisible: boolean,
    isScreenActive: boolean,
    systemPowerMode: number
  ): PowerTuningRecommendation {
    // power.DevicePowerMode: MODE_POWER_SAVE = 601, MODE_EXTREME_POWER_SAVE = 603 in HarmonyOS
    if (!isScreenActive) {
      return {
        powerMode: 'screen_off',
        memLimitMb: 28,
        uiPollingEnabled: false
      };
    }
    if (systemPowerMode === 601 || systemPowerMode === 603) {
      return {
        powerMode: 'power_save',
        memLimitMb: 32,
        uiPollingEnabled: isUiVisible
      };
    }
    return {
      powerMode: 'normal',
      memLimitMb: 40,
      uiPollingEnabled: isUiVisible
    };
  }
}
