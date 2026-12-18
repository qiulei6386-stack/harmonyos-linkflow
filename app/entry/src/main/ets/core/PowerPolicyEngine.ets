import type { PowerProfileMode } from './ProfileConfigManager';

export type PowerScenario =
  | 'FOREGROUND_VISIBLE'
  | 'BACKGROUND_ACTIVE'
  | 'SCREEN_OFF_ACTIVE_TRAFFIC'
  | 'SCREEN_OFF_IDLE'
  | 'NETWORK_OFFLINE'
  | 'POWER_SAVE_OR_THERMAL';

export interface PowerPolicyInput {
  isUiVisible: boolean;
  isScreenActive: boolean;
  systemPowerMode: number;
  thermalLevel: number;
  hasActiveTraffic: boolean;
  isPhysicalNetworkAvailable: boolean;
  userBaseMemLimitMb: number;
  allowFreeOsMemoryOnDrop: boolean;
}

export interface PowerPolicyDecision {
  scenario: PowerScenario;
  corePowerMode: PowerProfileMode;
  coreCommandMode: string;
  userBaseMemLimitMb: number;
  effectiveMemLimitMb: number;
  effectiveGoGc: number;
  uiRefreshIntervalMs: number;
  metricsSyncIntervalMs: number;
  allowOptionalProbes: boolean;
  allowDecorativeNotificationUpdates: boolean;
  pauseRetriesOffline: boolean;
  logFlushIntervalMs: number;
  reason: string;
}

export interface TrafficActivityAssessment {
  hasActiveTraffic: boolean;
  bytesMoved: boolean;
  deltaBytes: number;
  trickleIgnored: boolean;
  nextLastTrafficActiveAtMs: number;
  shouldScheduleIdleCooldown: boolean;
  idleCooldownDelayMs: number;
  nextCooldownStep: number;
}

const MIN_SAFE_MEM_LIMIT_MB: number = 24;
const DEFAULT_BASE_MEM_LIMIT_MB: number = 40;
const POWER_SAVE_CAP_MB: number = 32;
const SCREEN_OFF_CAP_MB: number = 28;
const TRAFFIC_ACTIVE_WINDOW_MS: number = 20000;
const IDLE_COOLDOWN_GUARD_MS: number = 500;
// While screen is off, small protocol keepalives (e.g. 52B TCP ACKs, HTTP/2 PINGs)
// under 2 KiB per sample window must NOT trap the core permanently in SCREEN_OFF_ACTIVE_TRAFFIC.
const SCREEN_OFF_ACTIVE_TRANSFER_MIN_BYTES: number = 2048;
// Bounded exponential backoff delays for screen-off cooldown checks: 20.5s -> 60s -> 180s -> 300s ceiling.
// Avoids 20s polling during sustained screen-off transfers while still catching eventual traffic stop
// (and cancelling all timers immediately once deltaBytes < threshold enters SCREEN_OFF_IDLE).
const MAX_SCREEN_OFF_COOLDOWN_STEPS: number = 3;
const SCREEN_OFF_BACKOFF_DELAYS_MS: Array<number> = [20500, 60000, 180000];
const SCREEN_OFF_QUIESCENCE_CEILING_MS: number = 300000;

// HarmonyOS power.DevicePowerMode constants
const OHOS_MODE_POWER_SAVE: number = 601;
const OHOS_MODE_EXTREME_POWER_SAVE: number = 603;

// HarmonyOS thermal.ThermalLevel: HOT=3, OVERHEATED=4, WARNING=5, EMERGENCY=6, ESCAPE=7
const THERMAL_THROTTLE_THRESHOLD: number = 3;

export class PowerPolicyEngine {
  public static sanitizeBaseMemLimit(requestedMb: number): number {
    if (!Number.isFinite(requestedMb) || requestedMb <= 0) {
      return DEFAULT_BASE_MEM_LIMIT_MB;
    }
    return requestedMb < MIN_SAFE_MEM_LIMIT_MB ? MIN_SAFE_MEM_LIMIT_MB : Math.round(requestedMb);
  }

  /**
   * Distinguishes real active byte transfer from idle long-lived TCP/UDP sockets and
   * tiny protocol keepalive trickles (e.g. 52B TCP ACKs / HTTP/2 PINGs observed in Round 3).
   *
   * - When screen is OFF, only genuine transfer >= screenOffMinBytes (default 2048 B)
   *   extends the 20s active-traffic window.
   * - Screen-off cooldown uses exponential backoff (20.5s -> 60s -> 180s -> 300s ceiling)
   *   so sustained background transfers avoid high-frequency wakeups while still detecting
   *   when traffic actually stops (together with Go core's event-driven quiescence downshift).
   *   Once traffic ceases, it drops to SCREEN_OFF_IDLE with zero armed timers.
   */
  public static evaluateTrafficActivity(
    curRxBytes: number,
    curTxBytes: number,
    prevRxBytes: number,
    prevTxBytes: number,
    lastTrafficActiveAtMs: number,
    nowMs: number,
    isScreenActive: boolean,
    coreRunning: boolean,
    cooldownStep: number = 0,
    screenOffMinBytes: number = SCREEN_OFF_ACTIVE_TRANSFER_MIN_BYTES
  ): TrafficActivityAssessment {
    const rxDelta: number = curRxBytes > prevRxBytes ? curRxBytes - prevRxBytes : 0;
    const txDelta: number = curTxBytes > prevTxBytes ? curTxBytes - prevTxBytes : 0;
    const deltaBytes: number = rxDelta + txDelta;
    const rawMoved: boolean = deltaBytes > 0;
    const threshold: number = isScreenActive ? 1 : (screenOffMinBytes > 0 ? screenOffMinBytes : SCREEN_OFF_ACTIVE_TRANSFER_MIN_BYTES);
    const significantTransfer: boolean = deltaBytes >= threshold;
    const trickleIgnored: boolean = !isScreenActive && rawMoved && !significantTransfer;

    const nextActiveMs: number = significantTransfer ? nowMs : lastTrafficActiveAtMs;
    const elapsedMs: number = nextActiveMs > 0 && nowMs >= nextActiveMs
      ? nowMs - nextActiveMs
      : TRAFFIC_ACTIVE_WINDOW_MS;
    const hasActiveTraffic: boolean = nextActiveMs > 0 && elapsedMs < TRAFFIC_ACTIVE_WINDOW_MS;

    if (isScreenActive || !coreRunning) {
      return {
        hasActiveTraffic: hasActiveTraffic,
        bytesMoved: significantTransfer,
        deltaBytes: deltaBytes,
        trickleIgnored: false,
        nextLastTrafficActiveAtMs: nextActiveMs,
        shouldScheduleIdleCooldown: false,
        idleCooldownDelayMs: 0,
        nextCooldownStep: 0
      };
    }

    if (!hasActiveTraffic) {
      return {
        hasActiveTraffic: false,
        bytesMoved: significantTransfer,
        deltaBytes: deltaBytes,
        trickleIgnored: trickleIgnored,
        nextLastTrafficActiveAtMs: nextActiveMs,
        shouldScheduleIdleCooldown: false,
        idleCooldownDelayMs: 0,
        nextCooldownStep: 0
      };
    }

    const safeStep: number = cooldownStep < 0 ? 0 : cooldownStep;
    if (safeStep >= MAX_SCREEN_OFF_COOLDOWN_STEPS) {
      // Sustained genuine screen-off transfer: stay at a sparse 5-min quiescence ceiling
      // (zero high-frequency wakeups) so stopping the transfer still drops to SCREEN_OFF_IDLE.
      return {
        hasActiveTraffic: true,
        bytesMoved: significantTransfer,
        deltaBytes: deltaBytes,
        trickleIgnored: trickleIgnored,
        nextLastTrafficActiveAtMs: nextActiveMs,
        shouldScheduleIdleCooldown: true,
        idleCooldownDelayMs: SCREEN_OFF_QUIESCENCE_CEILING_MS,
        nextCooldownStep: MAX_SCREEN_OFF_COOLDOWN_STEPS
      };
    }

    let delayMs: number = 0;
    if (safeStep === 0) {
      const rawDelay: number = (TRAFFIC_ACTIVE_WINDOW_MS - elapsedMs) + IDLE_COOLDOWN_GUARD_MS;
      delayMs = rawDelay < 1000
        ? 1000
        : (rawDelay > TRAFFIC_ACTIVE_WINDOW_MS + IDLE_COOLDOWN_GUARD_MS
          ? TRAFFIC_ACTIVE_WINDOW_MS + IDLE_COOLDOWN_GUARD_MS
          : rawDelay);
    } else {
      delayMs = SCREEN_OFF_BACKOFF_DELAYS_MS[safeStep];
    }

    return {
      hasActiveTraffic: true,
      bytesMoved: significantTransfer,
      deltaBytes: deltaBytes,
      trickleIgnored: trickleIgnored,
      nextLastTrafficActiveAtMs: nextActiveMs,
      shouldScheduleIdleCooldown: true,
      idleCooldownDelayMs: delayMs,
      nextCooldownStep: safeStep + 1
    };
  }

  public static evaluate(input: PowerPolicyInput): PowerPolicyDecision {
    const baseMb: number = PowerPolicyEngine.sanitizeBaseMemLimit(input.userBaseMemLimitMb);
    const inSystemPowerSave: boolean = input.systemPowerMode === OHOS_MODE_POWER_SAVE ||
      input.systemPowerMode === OHOS_MODE_EXTREME_POWER_SAVE;
    const isThermalElevated: boolean = input.thermalLevel >= THERMAL_THROTTLE_THRESHOLD;

    // Scenario 5: Physical network offline -> pause invalid dials/retries and wait for netAvailable
    if (!input.isPhysicalNetworkAvailable) {
      const mode: PowerProfileMode = input.isScreenActive ? 'power_save' : 'screen_off';
      const capMb: number = mode === 'screen_off' ? SCREEN_OFF_CAP_MB : POWER_SAVE_CAP_MB;
      const effMb: number = Math.max(MIN_SAFE_MEM_LIMIT_MB, Math.min(baseMb, capMb));
      const goGc: number = mode === 'screen_off' ? 25 : 30;
      return {
        scenario: 'NETWORK_OFFLINE',
        corePowerMode: mode,
        coreCommandMode: PowerPolicyEngine.formatCommandMode(mode, input.allowFreeOsMemoryOnDrop),
        userBaseMemLimitMb: baseMb,
        effectiveMemLimitMb: effMb,
        effectiveGoGc: goGc,
        uiRefreshIntervalMs: input.isUiVisible && input.isScreenActive ? 5000 : 0,
        metricsSyncIntervalMs: 0,
        allowOptionalProbes: false,
        allowDecorativeNotificationUpdates: false,
        pauseRetriesOffline: true,
        logFlushIntervalMs: 60000,
        reason: '物理网络已断开：停止无效拨号与轮询，等待系统 netAvailable 事件唤醒'
      };
    }

    // Scenario 6: System power-save mode or elevated device temperature -> reduce non-essential work first
    if (inSystemPowerSave || isThermalElevated) {
      const isOffIdle: boolean = !input.isScreenActive && !input.hasActiveTraffic;
      const mode: PowerProfileMode = isOffIdle ? 'screen_off' : 'power_save';
      const capMb: number = isOffIdle ? SCREEN_OFF_CAP_MB : POWER_SAVE_CAP_MB;
      const effMb: number = Math.max(MIN_SAFE_MEM_LIMIT_MB, Math.min(baseMb, capMb));
      const goGc: number = isOffIdle ? 25 : 30;
      return {
        scenario: 'POWER_SAVE_OR_THERMAL',
        corePowerMode: mode,
        coreCommandMode: PowerPolicyEngine.formatCommandMode(mode, input.allowFreeOsMemoryOnDrop),
        userBaseMemLimitMb: baseMb,
        effectiveMemLimitMb: effMb,
        effectiveGoGc: goGc,
        uiRefreshIntervalMs: input.isUiVisible && input.isScreenActive ? 5000 : 0,
        metricsSyncIntervalMs: input.isUiVisible && input.isScreenActive ? 6000 : 0,
        allowOptionalProbes: false,
        allowDecorativeNotificationUpdates: false,
        pauseRetriesOffline: false,
        logFlushIntervalMs: isOffIdle ? 60000 : 30000,
        reason: isThermalElevated
          ? `设备热等级升高 (thermal=${input.thermalLevel})：降低可选探测与日志刷新，优先保障既有隧道稳定`
          : `系统处于省电模式 (mode=${input.systemPowerMode})：限制可选探测与高频统计，维持稳定连接`
      };
    }

    // Scenario 4: Screen off + completely idle -> deepest compliant low-power profile
    if (!input.isScreenActive && !input.hasActiveTraffic) {
      const effMb: number = Math.max(MIN_SAFE_MEM_LIMIT_MB, Math.min(baseMb, SCREEN_OFF_CAP_MB));
      return {
        scenario: 'SCREEN_OFF_IDLE',
        corePowerMode: 'screen_off',
        coreCommandMode: PowerPolicyEngine.formatCommandMode('screen_off', input.allowFreeOsMemoryOnDrop),
        userBaseMemLimitMb: baseMb,
        effectiveMemLimitMb: effMb,
        effectiveGoGc: 25,
        uiRefreshIntervalMs: 0,
        metricsSyncIntervalMs: 0,
        allowOptionalProbes: false,
        allowDecorativeNotificationUpdates: false,
        pauseRetriesOffline: false,
        logFlushIntervalMs: 60000,
        reason: '熄屏且完全空闲：暂停可选探测与装饰通知刷新、减少写盘与跨进程唤醒，仅保留协议必需状态'
      };
    }

    // Scenario 3: Screen off + active real traffic (e.g., audio stream / download) -> protect transfer throughput
    // Uses coreCommandMode 'screen_off_active' so Go core also arms event-driven quiescence downshift when transfer stops.
    if (!input.isScreenActive && input.hasActiveTraffic) {
      const effMb: number = Math.max(MIN_SAFE_MEM_LIMIT_MB, Math.min(baseMb, POWER_SAVE_CAP_MB));
      return {
        scenario: 'SCREEN_OFF_ACTIVE_TRAFFIC',
        corePowerMode: 'power_save',
        coreCommandMode: PowerPolicyEngine.formatCommandModeString('screen_off_active', input.allowFreeOsMemoryOnDrop),
        userBaseMemLimitMb: baseMb,
        effectiveMemLimitMb: effMb,
        effectiveGoGc: 30,
        uiRefreshIntervalMs: 0,
        metricsSyncIntervalMs: 0,
        allowOptionalProbes: false,
        allowDecorativeNotificationUpdates: false,
        pauseRetriesOffline: false,
        logFlushIntervalMs: 20000,
        reason: '熄屏但存在真实业务流量：保障传输吞吐不激进压低内存，停止 UI 与非必要任务开销，流量停止后事件驱动降档'
      };
    }

    // Scenario 2: LinkFlow UI hidden in background while screen stays on (other apps using network!)
    if (!input.isUiVisible && input.isScreenActive) {
      return {
        scenario: 'BACKGROUND_ACTIVE',
        corePowerMode: 'normal',
        coreCommandMode: PowerPolicyEngine.formatCommandMode('normal', input.allowFreeOsMemoryOnDrop),
        userBaseMemLimitMb: baseMb,
        effectiveMemLimitMb: baseMb,
        effectiveGoGc: 50,
        uiRefreshIntervalMs: 0,
        metricsSyncIntervalMs: 0,
        allowOptionalProbes: true,
        allowDecorativeNotificationUpdates: false,
        pauseRetriesOffline: false,
        logFlushIntervalMs: 10000,
        reason: 'LinkFlow 界面已隐藏但屏幕亮屏：停止 UI 刷新，保持正常内存基准与全速网络转发'
      };
    }

    // Scenario 1: LinkFlow foreground visible & screen active
    return {
      scenario: 'FOREGROUND_VISIBLE',
      corePowerMode: 'normal',
      coreCommandMode: PowerPolicyEngine.formatCommandMode('normal', input.allowFreeOsMemoryOnDrop),
      userBaseMemLimitMb: baseMb,
      effectiveMemLimitMb: baseMb,
      effectiveGoGc: 50,
      uiRefreshIntervalMs: 3000,
      metricsSyncIntervalMs: 3000,
      allowOptionalProbes: true,
      allowDecorativeNotificationUpdates: true,
      pauseRetriesOffline: false,
      logFlushIntervalMs: 5000,
      reason: 'LinkFlow 前台可见：恢复完整内存基准，按节流周期展示状态与真实流量'
    };
  }

  private static formatCommandMode(mode: PowerProfileMode, allowFreeOsMemory: boolean): string {
    return PowerPolicyEngine.formatCommandModeString(mode, allowFreeOsMemory);
  }

  private static formatCommandModeString(mode: string, allowFreeOsMemory: boolean): string {
    if (mode === 'normal' || allowFreeOsMemory) {
      return mode;
    }
    return `${mode}:nofree`;
  }
}
