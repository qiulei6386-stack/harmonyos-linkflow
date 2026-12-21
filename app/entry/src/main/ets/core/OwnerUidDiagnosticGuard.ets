/**
 * Default-OFF source-owner UID diagnostic guard around HarmonyOS `connection.getConnectOwnerUid`
 * (`@ohos.net.connection`, provided since API 23; it needs `ohos.permission.GET_NETWORK_INFO`, which
 * LinkFlow already declares, so the guard adds no permission).
 *
 * What the SDK 26 reference and the vendor reply settle (this replaces the earlier "signature pending" note):
 * - The API exists from API 23. This guard never calls it and stays OFF by default, so no on-device call has
 *   exercised it; `sdkSignatureVerificationPending` in the counters therefore stays true.
 * - A UDP lookup can match weakly (no connection state): it always lands in the unknown counter and is never bound.
 * - A UID is not an app identity: apps, or a container host and the apps it runs, can share one UID, so a shared
 *   UID never names the app inside a container. No reverse lookup and no per-package UID query exist.
 * - Mutual exclusion with third-party VPN apps can only use package names already known to the app (an explicit
 *   allow list); a normal app cannot read the installed-app list, and this code never tries.
 *
 * Strict privacy & engineering boundaries:
 * - Default OFF (`enabled = false`); forwarding is NEVER blocked.
 * - Controlled new TCP flows' original 5-tuple only; async rate-limited.
 * - Timeout, `-1` (invalid UID), errors, and UDP weak matches NEVER auto-bind.
 * - UID != bundleName on personal third-party editions (no privileged reverse lookup).
 * - Stores ONLY anonymous session counters (`same`, `different`, `unknown`, etc.).
 *   NEVER stores raw UIDs, IP addresses, ports, domains, or traffic logs.
 * - No new permission, no upload, no packet capture and no added background traffic or polling.
 */
export interface OwnerUidDiagOptions {
  enabled: boolean;
  maxQueriesPerSec: number;
  queryTimeoutMs: number;
  targetHostUidKnown: boolean;
  expectedHostUid: number;
}

export interface OwnerUidDiagCounters {
  enabled: boolean;
  same: number;
  different: number;
  unknown: number;
  skippedDisabled: number;
  skippedUdpWeakMatch: number;
  skippedRateLimited: number;
  timedOut: number;
  invalidUid: number;
  queryErrors: number;
  requiresPermission: string;
  api23MethodName: string;
  sdkSignatureVerificationPending: boolean;
  uidIsNotBundleName: boolean;
  autoBindAllowed: boolean;
}

export interface OwnerUidLookupOutcome {
  protocol: string;
  uid: number | null;
  timedOut: boolean;
  hasError: boolean;
}

export type OwnerUidClassification = 'same' | 'different' | 'unknown' | 'skipped';

export interface OwnerUidRateCheckResult {
  allowed: boolean;
  reason: 'disabled' | 'udp_weak' | 'rate_limited' | 'ok';
}

export class OwnerUidDiagnosticGuard {
  public static readonly REQUIRED_PERMISSION: string = 'ohos.permission.GET_NETWORK_INFO';
  public static readonly API23_METHOD_NAME: string = 'connection.getConnectOwnerUid';

  private options: OwnerUidDiagOptions;
  private sameCount: number = 0;
  private differentCount: number = 0;
  private unknownCount: number = 0;
  private skippedDisabledCount: number = 0;
  private skippedUdpWeakMatchCount: number = 0;
  private skippedRateLimitedCount: number = 0;
  private timedOutCount: number = 0;
  private invalidUidCount: number = 0;
  private queryErrorsCount: number = 0;
  private windowStartMs: number = 0;
  private windowCount: number = 0;

  public constructor(options?: Partial<OwnerUidDiagOptions>) {
    this.options = {
      enabled: options !== undefined && options.enabled === true,
      maxQueriesPerSec: options !== undefined && typeof options.maxQueriesPerSec === 'number' && options.maxQueriesPerSec > 0
        ? options.maxQueriesPerSec
        : 8,
      queryTimeoutMs: options !== undefined && typeof options.queryTimeoutMs === 'number' && options.queryTimeoutMs > 0
        ? options.queryTimeoutMs
        : 120,
      targetHostUidKnown: options !== undefined && options.targetHostUidKnown === true,
      expectedHostUid: options !== undefined && typeof options.expectedHostUid === 'number'
        ? options.expectedHostUid
        : -1
    };
  }

  public isEnabled(): boolean {
    return this.options.enabled;
  }

  public canQueryNow(protocol: string, nowMs: number): OwnerUidRateCheckResult {
    if (!this.options.enabled) {
      this.skippedDisabledCount += 1;
      return { allowed: false, reason: 'disabled' };
    }
    const normProto: string = protocol.trim().toLowerCase();
    if (normProto === 'udp' || normProto.length === 0) {
      this.skippedUdpWeakMatchCount += 1;
      this.unknownCount += 1;
      return { allowed: false, reason: 'udp_weak' };
    }
    if (this.windowStartMs === 0 || nowMs - this.windowStartMs >= 1000) {
      this.windowStartMs = nowMs;
      this.windowCount = 1;
      return { allowed: true, reason: 'ok' };
    }
    if (this.windowCount >= this.options.maxQueriesPerSec) {
      this.skippedRateLimitedCount += 1;
      this.unknownCount += 1;
      return { allowed: false, reason: 'rate_limited' };
    }
    this.windowCount += 1;
    return { allowed: true, reason: 'ok' };
  }

  /**
   * Classifies a transient lookup result into strictly anonymous counters.
   * Never stores raw UID values and never permits automatic app binding.
   */
  public recordOutcome(outcome: OwnerUidLookupOutcome): OwnerUidClassification {
    if (!this.options.enabled) {
      this.skippedDisabledCount += 1;
      return 'skipped';
    }
    const normProto: string = outcome.protocol.trim().toLowerCase();
    if (normProto === 'udp' || normProto.length === 0) {
      this.skippedUdpWeakMatchCount += 1;
      this.unknownCount += 1;
      return 'unknown';
    }
    if (outcome.timedOut) {
      this.timedOutCount += 1;
      this.unknownCount += 1;
      return 'unknown';
    }
    if (outcome.hasError) {
      this.queryErrorsCount += 1;
      this.unknownCount += 1;
      return 'unknown';
    }
    if (outcome.uid === null || !Number.isFinite(outcome.uid) || outcome.uid < 0) {
      this.invalidUidCount += 1;
      this.unknownCount += 1;
      return 'unknown';
    }
    if (!this.options.targetHostUidKnown || this.options.expectedHostUid < 0) {
      this.unknownCount += 1;
      return 'unknown';
    }
    if (outcome.uid === this.options.expectedHostUid) {
      this.sameCount += 1;
      return 'same';
    }
    this.differentCount += 1;
    return 'different';
  }

  public getAnonymousSnapshot(): OwnerUidDiagCounters {
    return {
      enabled: this.options.enabled,
      same: this.sameCount,
      different: this.differentCount,
      unknown: this.unknownCount,
      skippedDisabled: this.skippedDisabledCount,
      skippedUdpWeakMatch: this.skippedUdpWeakMatchCount,
      skippedRateLimited: this.skippedRateLimitedCount,
      timedOut: this.timedOutCount,
      invalidUid: this.invalidUidCount,
      queryErrors: this.queryErrorsCount,
      requiresPermission: OwnerUidDiagnosticGuard.REQUIRED_PERMISSION,
      api23MethodName: OwnerUidDiagnosticGuard.API23_METHOD_NAME,
      sdkSignatureVerificationPending: true,
      uidIsNotBundleName: true,
      autoBindAllowed: false
    };
  }

  public resetCounters(): void {
    this.sameCount = 0;
    this.differentCount = 0;
    this.unknownCount = 0;
    this.skippedDisabledCount = 0;
    this.skippedUdpWeakMatchCount = 0;
    this.skippedRateLimitedCount = 0;
    this.timedOutCount = 0;
    this.invalidUidCount = 0;
    this.queryErrorsCount = 0;
    this.windowStartMs = 0;
    this.windowCount = 0;
  }
}
