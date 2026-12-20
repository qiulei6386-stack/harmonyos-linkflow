import { HarmonyNativeAppProbeCatalog } from './HarmonyNativeAppProbeCatalog';
import type { HarmonyAppProbeResult, HarmonyAppProbeSpec } from './HarmonyNativeAppProbeCatalog';

export interface VisibilityRefreshOptions {
  batchSize?: number;
  forceManual?: boolean;
  yieldBetweenBatches?: () => Promise<void>;
  onProgress?: (partial: HarmonyAppProbeResult, generation: number) => void;
}

export interface VisibilityRefreshOutcome {
  completed: boolean;
  cancelled: boolean;
  deduplicated: boolean;
  generation: number;
  result: HarmonyAppProbeResult;
  batchesExecuted: number;
}

/**
 * Pure async batched coordinator for lawful local app-visibility discovery.
 *
 * Guarantees:
 * - Returns cached snapshot immediately (zero UI blocking).
 * - Batches `canOpenLink` queries with cooperative yielding between batches.
 * - Deduplicates concurrent overlapping requests (unless `forceManual = true`, which supersedes stale run).
 * - Cancels stale generation results cleanly on `onPageHide` / `aboutToDisappear` or newer refreshes.
 * - ZERO background polling, ZERO launching of other apps, ZERO invented installation states.
 */
export class AppVisibilityRefreshCoordinator {
  private cachedResult: HarmonyAppProbeResult | null = null;
  private activeGeneration: number = 0;
  private inFlightPromise: Promise<VisibilityRefreshOutcome> | null = null;
  private inFlightGeneration: number = 0;
  private lastCompletedAtMs: number = 0;
  private readonly batchSizeDefault: number;
  private readonly minAutoRefreshIntervalMs: number;
  private readonly nowFn: () => number;

  public constructor(
    defaultBatchSize: number = 8,
    minAutoRefreshIntervalMs: number = 15000,
    nowFn: () => number = (): number => Date.now()
  ) {
    this.batchSizeDefault = defaultBatchSize > 0 ? defaultBatchSize : 8;
    this.minAutoRefreshIntervalMs = minAutoRefreshIntervalMs >= 0 ? minAutoRefreshIntervalMs : 15000;
    this.nowFn = nowFn;
  }

  public getCachedResult(): HarmonyAppProbeResult | null {
    return this.cachedResult;
  }

  public setCachedResult(result: HarmonyAppProbeResult): void {
    this.cachedResult = result;
    this.lastCompletedAtMs = this.nowFn();
  }

  /**
   * Resets the automatic refresh cooldown (for example when returning from genuine backgrounding)
   * without discarding the already rendered cached snapshot.
   */
  public invalidateAutoRefreshCooldown(): void {
    this.lastCompletedAtMs = 0;
  }

  public canReuseFreshAutoResult(forceManual: boolean = false): boolean {
    if (forceManual || this.cachedResult === null || this.lastCompletedAtMs <= 0 || this.minAutoRefreshIntervalMs <= 0) {
      return false;
    }
    const elapsedMs: number = this.nowFn() - this.lastCompletedAtMs;
    return elapsedMs >= 0 && elapsedMs < this.minAutoRefreshIntervalMs;
  }

  public cancelPending(): void {
    this.activeGeneration += 1;
    this.inFlightPromise = null;
    this.inFlightGeneration = 0;
  }

  public refreshAsync(
    canOpenFn: (link: string) => boolean,
    options?: VisibilityRefreshOptions
  ): Promise<VisibilityRefreshOutcome> {
    const forceManual: boolean = options !== undefined && options.forceManual === true;
    if (!forceManual && this.inFlightPromise !== null && this.inFlightGeneration === this.activeGeneration) {
      const existing: Promise<VisibilityRefreshOutcome> = this.inFlightPromise;
      return existing.then((outcome: VisibilityRefreshOutcome): VisibilityRefreshOutcome => {
        return {
          completed: outcome.completed,
          cancelled: outcome.cancelled,
          deduplicated: true,
          generation: outcome.generation,
          result: outcome.result,
          batchesExecuted: outcome.batchesExecuted
        };
      });
    }

    if (this.canReuseFreshAutoResult(forceManual) && this.cachedResult !== null) {
      return Promise.resolve<VisibilityRefreshOutcome>({
        completed: true,
        cancelled: false,
        deduplicated: true,
        generation: this.activeGeneration,
        result: this.cachedResult,
        batchesExecuted: 0
      });
    }

    this.activeGeneration += 1;
    const myGen: number = this.activeGeneration;
    const batchSize: number = options !== undefined && options.batchSize !== undefined && options.batchSize > 0
      ? options.batchSize
      : this.batchSizeDefault;
    const yieldFn: () => Promise<void> = options !== undefined && options.yieldBetweenBatches !== undefined
      ? options.yieldBetweenBatches
      : (): Promise<void> => Promise.resolve();
    const onProgress = options !== undefined ? options.onProgress : undefined;

    const runPromise: Promise<VisibilityRefreshOutcome> = this.executeBatched(
      myGen,
      batchSize,
      canOpenFn,
      yieldFn,
      onProgress
    );
    this.inFlightPromise = runPromise;
    this.inFlightGeneration = myGen;
    return runPromise;
  }

  private async executeBatched(
    myGen: number,
    batchSize: number,
    canOpenFn: (link: string) => boolean,
    yieldFn: () => Promise<void>,
    onProgress?: (partial: HarmonyAppProbeResult, generation: number) => void
  ): Promise<VisibilityRefreshOutcome> {
    const acc: HarmonyAppProbeResult = HarmonyNativeAppProbeCatalog.createBaselineProbeResult();
    const specs: Array<HarmonyAppProbeSpec> = HarmonyNativeAppProbeCatalog.createAllProbeSpecs();
    let batchesExecuted: number = 0;

    for (let start = 0; start < specs.length; start += batchSize) {
      if (myGen !== this.activeGeneration) {
        return {
          completed: false,
          cancelled: true,
          deduplicated: false,
          generation: myGen,
          result: this.cachedResult !== null ? this.cachedResult : acc,
          batchesExecuted: batchesExecuted
        };
      }

      const end: number = Math.min(start + batchSize, specs.length);
      for (let i = start; i < end; i++) {
        const one = HarmonyNativeAppProbeCatalog.probeSpec(specs[i], canOpenFn);
        acc.probedSchemeCount += one.probedSchemeCount;
        acc.probedPresenceItems.push(one.presence);
        if (one.presence.entryStatus === 'entry_reachable') {
          if (acc.detectedStableIds.indexOf(one.presence.stableId) < 0) {
            acc.detectedStableIds.push(one.presence.stableId);
          }
          if (acc.detectedAppNames.indexOf(one.presence.displayName) < 0) {
            acc.detectedAppNames.push(one.presence.displayName);
          }
          if (one.verifiedIdentity !== null) {
            acc.verifiedIdentities.push(one.verifiedIdentity);
          }
          if (one.discoveredApp !== null) {
            acc.discoveredApps.push(one.discoveredApp);
          }
        }
      }
      batchesExecuted += 1;

      if (onProgress !== undefined && myGen === this.activeGeneration) {
        onProgress(acc, myGen);
      }

      if (end < specs.length) {
        await yieldFn();
      }
    }

    if (myGen !== this.activeGeneration) {
      return {
        completed: false,
        cancelled: true,
        deduplicated: false,
        generation: myGen,
        result: this.cachedResult !== null ? this.cachedResult : acc,
        batchesExecuted: batchesExecuted
      };
    }

    this.cachedResult = acc;
    this.lastCompletedAtMs = this.nowFn();
    if (this.inFlightGeneration === myGen) {
      this.inFlightPromise = null;
      this.inFlightGeneration = 0;
    }

    return {
      completed: true,
      cancelled: false,
      deduplicated: false,
      generation: myGen,
      result: acc,
      batchesExecuted: batchesExecuted
    };
  }
}
