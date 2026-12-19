import { ProfileStore } from './ProfileStore';
import type { StoredSubscriptionMeta, SubscriptionRefreshDiff } from './ProfileStore';

export interface AutoRefreshDueCandidate {
  sourceId: string;
  sourceName: string;
  reason: 'interval_elapsed' | 'expiring_soon';
  overdueMs: number;
}

export interface AutoRefreshImpactAssessment {
  requiresUserConfirmation: boolean;
  affectsSelectedProfile: boolean;
  selectedProfileWillBeRemoved: boolean;
  affectedAppBindingNames: Array<string>;
  impactReasons: Array<string>;
}

const BASE_BACKOFF_MS: number = 15 * 60 * 1000;
const MAX_BACKOFF_MS: number = 180 * 60 * 1000;

/**
 * Foreground-only, opt-in per-subscription auto-refresh planner & deduplicator.
 *
 * Guarantees:
 * - Strictly opt-in per subscription (`autoRefreshEnabled === true`, default false) and requires saved vault URL.
 * - Runs ONLY when UI is visible in foreground & physical network is available (ZERO background polling!).
 * - Deduplicates concurrent refreshes, applies bounded exponential backoff on failures, and is cancellable.
 * - Whenever a refresh removes/modifies the active selected node or any per-app dedicated node binding,
 *   ALWAYS requires diff preview & explicit user confirmation (never silently changes active egress!).
 */
export class SubscriptionAutoRefreshCoordinator {
  private readonly nowFn: () => number;
  private readonly inFlightSourceIds: Set<string> = new Set<string>();
  private readonly nextAllowedAttemptAtMs: Map<string, number> = new Map<string, number>();
  private readonly failureCounts: Map<string, number> = new Map<string, number>();
  private generation: number = 0;

  public constructor(nowFn?: () => number) {
    this.nowFn = nowFn !== undefined ? nowFn : (): number => Date.now();
  }

  // Scheduling uses exactly the intervals storage allows (6 / 12 / 24 / 72 hours, 7 days).
  public static sanitizeIntervalHours(hours?: number): number {
    return ProfileStore.normalizeSubscriptionCheckIntervalHours(hours);
  }

  /** End of the failure back-off for one subscription; 0 when none is recorded. */
  public getBackoffUntilMs(sourceId: string): number {
    const until: number | undefined = this.nextAllowedAttemptAtMs.get(sourceId);
    return until !== undefined ? until : 0;
  }

  public cancelAll(): void {
    this.generation += 1;
    this.inFlightSourceIds.clear();
  }

  public getGeneration(): number {
    return this.generation;
  }

  public isInFlight(sourceId: string): boolean {
    return this.inFlightSourceIds.has(sourceId);
  }

  public findDueSubscriptions(
    subscriptions: Array<StoredSubscriptionMeta>,
    isUiVisible: boolean,
    isScreenActive: boolean,
    isNetworkAvailable: boolean
  ): Array<AutoRefreshDueCandidate> {
    if (!isUiVisible || !isScreenActive || !isNetworkAvailable) {
      return [];
    }
    const nowMs: number = this.nowFn();
    const out: Array<AutoRefreshDueCandidate> = [];
    const lastCheckedBySource: Map<string, number> = new Map<string, number>();

    for (let i = 0; i < subscriptions.length; i++) {
      const sub: StoredSubscriptionMeta = subscriptions[i];
      if (sub.autoRefreshEnabled !== true || !sub.hasSavedUrlInVault) {
        continue;
      }
      if (this.inFlightSourceIds.has(sub.sourceId)) {
        continue;
      }
      const backoffUntil: number = this.nextAllowedAttemptAtMs.get(sub.sourceId) ?? 0;
      if (backoffUntil > nowMs) {
        continue;
      }
      const intervalMs: number = SubscriptionAutoRefreshCoordinator.sanitizeIntervalHours(sub.autoRefreshIntervalHours) * 3600 * 1000;
      const lastUpdated: number = sub.lastUpdatedAtMs > 0 ? sub.lastUpdatedAtMs : 0;
      const lastChecked: number = sub.lastAutoRefreshCheckedAtMs !== undefined && sub.lastAutoRefreshCheckedAtMs > 0
        ? sub.lastAutoRefreshCheckedAtMs
        : 0;
      const effectiveAnchorMs: number = lastChecked > lastUpdated ? lastChecked : lastUpdated;
      const elapsedMs: number = effectiveAnchorMs > 0 && nowMs >= effectiveAnchorMs
        ? nowMs - effectiveAnchorMs
        : intervalMs;
      if (elapsedMs >= intervalMs) {
        lastCheckedBySource.set(sub.sourceId, effectiveAnchorMs);
        out.push({
          sourceId: sub.sourceId,
          sourceName: sub.name,
          reason: 'interval_elapsed',
          overdueMs: elapsedMs - intervalMs
        });
      }
    }
    // Fair ordering across multiple due subscriptions: oldest checked first, then most overdue, then sourceId ASC.
    out.sort((a: AutoRefreshDueCandidate, b: AutoRefreshDueCandidate): number => {
      const aAnchor: number = lastCheckedBySource.get(a.sourceId) ?? 0;
      const bAnchor: number = lastCheckedBySource.get(b.sourceId) ?? 0;
      if (aAnchor !== bAnchor) {
        return aAnchor - bAnchor;
      }
      if (a.overdueMs !== b.overdueMs) {
        return b.overdueMs - a.overdueMs;
      }
      return a.sourceId < b.sourceId ? -1 : (a.sourceId > b.sourceId ? 1 : 0);
    });
    return out;
  }

  public tryBeginManualRefresh(sourceId: string): boolean {
    if (this.inFlightSourceIds.has(sourceId)) {
      return false;
    }
    this.inFlightSourceIds.add(sourceId);
    return true;
  }

  public finishManualRefresh(sourceId: string, succeeded: boolean): void {
    this.inFlightSourceIds.delete(sourceId);
    if (succeeded) {
      this.failureCounts.set(sourceId, 0);
      this.nextAllowedAttemptAtMs.delete(sourceId);
    }
  }

  public tryBeginRefresh(sourceId: string): number {
    const nowMs: number = this.nowFn();
    if (this.inFlightSourceIds.has(sourceId)) {
      return -1;
    }
    const backoffUntil: number = this.nextAllowedAttemptAtMs.get(sourceId) ?? 0;
    if (backoffUntil > nowMs) {
      return -1;
    }
    this.inFlightSourceIds.add(sourceId);
    return this.generation;
  }

  public markSuccess(sourceId: string, expectedGen: number): boolean {
    this.inFlightSourceIds.delete(sourceId);
    if (expectedGen !== this.generation) {
      return false;
    }
    this.failureCounts.set(sourceId, 0);
    this.nextAllowedAttemptAtMs.delete(sourceId);
    return true;
  }

  public markFailure(sourceId: string, expectedGen: number): number {
    this.inFlightSourceIds.delete(sourceId);
    if (expectedGen !== this.generation) {
      return 0;
    }
    const nextFail: number = (this.failureCounts.get(sourceId) ?? 0) + 1;
    this.failureCounts.set(sourceId, nextFail);
    const delayMs: number = Math.min(MAX_BACKOFF_MS, BASE_BACKOFF_MS * Math.pow(2, Math.min(4, nextFail - 1)));
    this.nextAllowedAttemptAtMs.set(sourceId, this.nowFn() + delayMs);
    return delayMs;
  }

  public static assessDiffImpact(
    diff: SubscriptionRefreshDiff,
    affectedAppBindingNames: Array<string>
  ): AutoRefreshImpactAssessment {
    const reasons: Array<string> = [];
    if (diff.selectedProfileWillBeRemoved) {
      reasons.push('当前正在使用的主节点将从订阅中移除');
    } else if (diff.affectsSelectedProfile) {
      reasons.push('当前主节点的连接参数将会更新');
    }
    if (affectedAppBindingNames.length > 0) {
      reasons.push(`影响已指定节点的应用分流：${affectedAppBindingNames.join('、')}`);
    }
    if (diff.removedCount > 0 && reasons.length === 0) {
      reasons.push(`将移除 ${diff.removedCount} 个旧节点`);
    }
    // ALWAYS require explicit user diff confirmation whenever any node is removed, active node is affected,
    // or dedicated app bindings are affected — never silently change egress!
    const requiresConfirm: boolean =
      diff.selectedProfileWillBeRemoved ||
      diff.affectsSelectedProfile ||
      affectedAppBindingNames.length > 0 ||
      diff.removedCount > 0 ||
      diff.updatedCount > 0 ||
      diff.addedCount > 0;

    return {
      requiresUserConfirmation: requiresConfirm,
      affectsSelectedProfile: diff.affectsSelectedProfile,
      selectedProfileWillBeRemoved: diff.selectedProfileWillBeRemoved,
      affectedAppBindingNames: affectedAppBindingNames.slice(),
      impactReasons: reasons
    };
  }
}
