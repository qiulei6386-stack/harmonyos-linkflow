import type { StoredProfileMeta } from './ProfileStore';

export type BatchLatencyItemStatus =
  | 'pending'
  | 'testing'
  | 'tcp_reachable'
  | 'timeout'
  | 'failed'
  | 'cancelled'
  /** UDP (QUIC) node: a TCP port check says nothing, so none was made. Neither reachable nor failed. */
  | 'not_applicable';

export interface BatchLatencyTarget {
  profileId: string;
  label: string;
  sourceId: string;
}

export interface BatchLatencyProbeOutput {
  reachable: boolean;
  latencyMs: number;
  timedOut?: boolean;
  errorMessage?: string;
  /** Set when no TCP check was made because it cannot judge this node (UDP protocols). */
  notApplicable?: boolean;
}

export interface BatchLatencyItemResult {
  profileId: string;
  label: string;
  status: BatchLatencyItemStatus;
  /** TCP handshake RTT in ms (>0 only when TCP port was reachable). NEVER implies end-to-end proxy usability. */
  tcpLatencyMs: number;
  /** Explicitly separates TCP reachability from real proxy end-to-end verification. */
  proxyVerified: boolean;
  checkedAtMs: number;
  errorMessage: string;
}

export interface BatchLatencyProgress {
  runId: number;
  running: boolean;
  cancelled: boolean;
  cancelReason: string;
  scopeLabel: string;
  totalCount: number;
  completedCount: number;
  reachableCount: number;
  timeoutCount: number;
  failedCount: number;
  results: Array<BatchLatencyItemResult>;
  /** UDP nodes skipped by the TCP tester (counted as done, never as failed). */
  notApplicableCount?: number;
}

/**
 * Decides WHICH nodes a manual batch test covers. Two scopes exist and must never be confused:
 * - a subscription: every saved node of that source, whatever the list's search box or
 *   "reachable only" filter currently shows (untested and failed nodes are the point of a re-test);
 * - the current filter: exactly the nodes the list shows right now.
 */
export class BatchLatencyScope {
  public static collectSourceProfileIds(
    allSavedNodes: Array<StoredProfileMeta>,
    sourceId: string
  ): Array<string> {
    const wanted: string = sourceId.trim();
    const out: Array<string> = [];
    if (wanted.length === 0) {
      return out;
    }
    const seen: Set<string> = new Set<string>();
    for (let i = 0; i < allSavedNodes.length; i++) {
      const item: StoredProfileMeta = allSavedNodes[i];
      if (item.sourceId !== wanted || item.profileId.length === 0 || seen.has(item.profileId)) {
        continue;
      }
      seen.add(item.profileId);
      out.push(item.profileId);
    }
    return out;
  }

  public static collectFilteredProfileIds(filteredNodes: Array<StoredProfileMeta>): Array<string> {
    const out: Array<string> = [];
    const seen: Set<string> = new Set<string>();
    for (let i = 0; i < filteredNodes.length; i++) {
      const id: string = filteredNodes[i].profileId;
      if (id.length === 0 || seen.has(id)) {
        continue;
      }
      seen.add(id);
      out.push(id);
    }
    return out;
  }
}

export class LatencyCancelToken {
  private cancelled: boolean = false;
  private readonly listeners: Array<() => void> = [];

  public isCancelled(): boolean {
    return this.cancelled;
  }

  public cancel(): void {
    if (this.cancelled) {
      return;
    }
    this.cancelled = true;
    const cbs: Array<() => void> = this.listeners.slice();
    this.listeners.length = 0;
    for (let i = 0; i < cbs.length; i++) {
      try {
        cbs[i]();
      } catch (_err) {
        // ignore listener failure
      }
    }
  }

  public onCancel(cb: () => void): () => void {
    if (this.cancelled) {
      try {
        cb();
      } catch (_err) {
        // ignore
      }
      return (): void => {};
    }
    this.listeners.push(cb);
    return (): void => {
      const idx: number = this.listeners.indexOf(cb);
      if (idx >= 0) {
        this.listeners.splice(idx, 1);
      }
    };
  }
}

export type SingleNodeTcpProbeFn = (
  profileId: string,
  runId: number,
  cancelToken?: LatencyCancelToken
) => Promise<BatchLatencyProbeOutput>;

const DEFAULT_MAX_CONCURRENCY: number = 3;

/**
 * Manual, bounded-concurrency batch TCP latency tester for a subscription group or filtered node list.
 *
 * Guarantees:
 * - Strictly user-initiated (zero background polling).
 * - Bounded concurrency (default 3) enforced GLOBALLY across overlapping cancelled + restarted batches
 *   so rapid cancel-and-restart NEVER exceeds socket/FD concurrency limits.
 * - Generation-guarded (`runId`) with active `LatencyCancelToken` propagation so cancelling immediately
 *   aborts underlying TCP sockets, prevents late returns from clearing a newer batch's progress, and
 *   discards any stale probe output.
 * - Strictly distinguishes TCP handshake reachability (`tcp_reachable`, `proxyVerified: false`)
 *   from real end-to-end proxy usability.
 */
export class BatchLatencyTestCoordinator {
  private readonly maxConcurrency: number;
  private readonly nowFn: () => number;
  private activeRunId: number = 0;
  private running: boolean = false;
  private cancelled: boolean = false;
  private cancelReason: string = '';
  private scopeLabel: string = '';
  private results: Array<BatchLatencyItemResult> = [];
  private activeCancelToken: LatencyCancelToken | null = null;
  private readonly singleCancelTokens: Set<LatencyCancelToken> = new Set<LatencyCancelToken>();
  private activeInFlightCount: number = 0;
  private globalInFlightCount: number = 0;
  private peakConcurrencyObserved: number = 0;
  private peakGlobalConcurrencyObserved: number = 0;
  private discardedLateResultsCount: number = 0;
  private readonly slotWaiters: Array<() => void> = [];

  public constructor(maxConcurrency: number = DEFAULT_MAX_CONCURRENCY, nowFn?: () => number) {
    this.maxConcurrency = maxConcurrency >= 1 && maxConcurrency <= 6 ? Math.floor(maxConcurrency) : DEFAULT_MAX_CONCURRENCY;
    this.nowFn = nowFn !== undefined ? nowFn : (): number => Date.now();
  }

  public isRunning(): boolean {
    return this.running;
  }

  public getActiveRunId(): number {
    return this.activeRunId;
  }

  public getPeakConcurrencyObserved(): number {
    return this.peakConcurrencyObserved;
  }

  public getPeakGlobalConcurrencyObserved(): number {
    return this.peakGlobalConcurrencyObserved;
  }

  public getGlobalInFlightCount(): number {
    return this.globalInFlightCount;
  }

  public getDiscardedLateResultsCount(): number {
    return this.discardedLateResultsCount;
  }

  public getProgress(): BatchLatencyProgress {
    let completed: number = 0;
    let reachable: number = 0;
    let timedOut: number = 0;
    let failed: number = 0;
    let notApplicable: number = 0;
    const copied: Array<BatchLatencyItemResult> = [];
    for (let i = 0; i < this.results.length; i++) {
      const r: BatchLatencyItemResult = this.results[i];
      copied.push({
        profileId: r.profileId,
        label: r.label,
        status: r.status,
        tcpLatencyMs: r.tcpLatencyMs,
        proxyVerified: r.proxyVerified,
        checkedAtMs: r.checkedAtMs,
        errorMessage: r.errorMessage
      });
      if (r.status === 'tcp_reachable') {
        completed += 1;
        reachable += 1;
      } else if (r.status === 'timeout') {
        completed += 1;
        timedOut += 1;
      } else if (r.status === 'failed') {
        completed += 1;
        failed += 1;
      } else if (r.status === 'not_applicable') {
        completed += 1;
        notApplicable += 1;
      }
    }
    return {
      runId: this.activeRunId,
      running: this.running,
      cancelled: this.cancelled,
      cancelReason: this.cancelReason,
      scopeLabel: this.scopeLabel,
      totalCount: this.results.length,
      completedCount: completed,
      reachableCount: reachable,
      timeoutCount: timedOut,
      failedCount: failed,
      results: copied,
      notApplicableCount: notApplicable
    };
  }

  public cancel(reason: string = 'user_cancelled'): void {
    if (!this.running && this.activeRunId === 0 && this.singleCancelTokens.size === 0) {
      return;
    }
    if (this.activeCancelToken !== null) {
      this.activeCancelToken.cancel();
      this.activeCancelToken = null;
    }
    this.singleCancelTokens.forEach((tok: LatencyCancelToken) => {
      tok.cancel();
    });
    this.singleCancelTokens.clear();
    this.activeRunId += 1;
    this.running = false;
    this.cancelled = true;
    this.cancelReason = reason;
    for (let i = 0; i < this.results.length; i++) {
      if (this.results[i].status === 'pending' || this.results[i].status === 'testing') {
        this.results[i].status = 'cancelled';
        this.results[i].errorMessage = '已取消检测';
      }
    }
    this.wakeSlotWaiters();
  }

  /**
   * Executes a single-node TCP probe using the EXACT SAME global concurrency semaphore and
   * shared cancellation mechanism as batch latency tests so single & batch checks never exceed
   * maxConcurrency sockets and cancel cleanly on page leave or profile/subscription deletion.
   */
  public async runSingle(
    target: BatchLatencyTarget,
    probeFn: SingleNodeTcpProbeFn
  ): Promise<BatchLatencyItemResult> {
    const token: LatencyCancelToken = new LatencyCancelToken();
    this.singleCancelTokens.add(token);
    const myRunId: number = this.activeRunId;
    const acquired: boolean = await this.acquireGlobalSlotForToken(token);
    if (!acquired) {
      this.singleCancelTokens.delete(token);
      return {
        profileId: target.profileId,
        label: target.label,
        status: 'cancelled',
        tcpLatencyMs: -1,
        proxyVerified: false,
        checkedAtMs: this.nowFn(),
        errorMessage: '已取消检测'
      };
    }

    let probeOut: BatchLatencyProbeOutput;
    try {
      if (token.isCancelled()) {
        return {
          profileId: target.profileId,
          label: target.label,
          status: 'cancelled',
          tcpLatencyMs: -1,
          proxyVerified: false,
          checkedAtMs: this.nowFn(),
          errorMessage: '已取消检测'
        };
      }
      probeOut = await probeFn(target.profileId, myRunId, token);
    } catch (err) {
      probeOut = {
        reachable: false,
        latencyMs: -1,
        timedOut: false,
        errorMessage: String(err)
      };
    } finally {
      this.singleCancelTokens.delete(token);
      this.releaseGlobalSlot();
    }

    const nowMs: number = this.nowFn();
    if (token.isCancelled()) {
      this.discardedLateResultsCount += 1;
      return {
        profileId: target.profileId,
        label: target.label,
        status: 'cancelled',
        tcpLatencyMs: -1,
        proxyVerified: false,
        checkedAtMs: nowMs,
        errorMessage: '已取消检测'
      };
    }
    if (probeOut.notApplicable === true) {
      return {
        profileId: target.profileId,
        label: target.label,
        status: 'not_applicable',
        tcpLatencyMs: -1,
        proxyVerified: false,
        checkedAtMs: nowMs,
        errorMessage: ''
      };
    }
    if (probeOut.reachable && probeOut.latencyMs > 0) {
      return {
        profileId: target.profileId,
        label: target.label,
        status: 'tcp_reachable',
        tcpLatencyMs: Math.round(probeOut.latencyMs),
        proxyVerified: false,
        checkedAtMs: nowMs,
        errorMessage: ''
      };
    }
    if (probeOut.timedOut === true) {
      return {
        profileId: target.profileId,
        label: target.label,
        status: 'timeout',
        tcpLatencyMs: -1,
        proxyVerified: false,
        checkedAtMs: nowMs,
        errorMessage: probeOut.errorMessage !== undefined && probeOut.errorMessage.length > 0
          ? probeOut.errorMessage
          : 'TCP 握手超时'
      };
    }
    return {
      profileId: target.profileId,
      label: target.label,
      status: 'failed',
      tcpLatencyMs: -1,
      proxyVerified: false,
      checkedAtMs: nowMs,
      errorMessage: probeOut.errorMessage !== undefined && probeOut.errorMessage.length > 0
        ? probeOut.errorMessage
        : 'TCP 不可达'
    };
  }

  private acquireGlobalSlotForToken(token: LatencyCancelToken): Promise<boolean> {
    if (token.isCancelled()) {
      return Promise.resolve(false);
    }
    if (this.globalInFlightCount < this.maxConcurrency) {
      this.globalInFlightCount += 1;
      if (this.globalInFlightCount > this.peakGlobalConcurrencyObserved) {
        this.peakGlobalConcurrencyObserved = this.globalInFlightCount;
      }
      return Promise.resolve(true);
    }
    return new Promise<boolean>((resolve: (acquired: boolean) => void) => {
      let settled: boolean = false;
      const done = (ok: boolean): void => {
        if (settled) {
          return;
        }
        settled = true;
        resolve(ok);
      };
      const unsubscribe: () => void = token.onCancel(() => {
        done(false);
      });
      const tryClaim = (): void => {
        if (settled) {
          return;
        }
        if (token.isCancelled()) {
          unsubscribe();
          done(false);
          return;
        }
        if (this.globalInFlightCount < this.maxConcurrency) {
          this.globalInFlightCount += 1;
          if (this.globalInFlightCount > this.peakGlobalConcurrencyObserved) {
            this.peakGlobalConcurrencyObserved = this.globalInFlightCount;
          }
          unsubscribe();
          done(true);
          return;
        }
        this.slotWaiters.push(tryClaim);
      };
      this.slotWaiters.push(tryClaim);
    });
  }

  private acquireGlobalSlot(myRunId: number): Promise<boolean> {
    if (myRunId !== this.activeRunId) {
      return Promise.resolve(false);
    }
    if (this.globalInFlightCount < this.maxConcurrency) {
      this.globalInFlightCount += 1;
      if (this.globalInFlightCount > this.peakGlobalConcurrencyObserved) {
        this.peakGlobalConcurrencyObserved = this.globalInFlightCount;
      }
      return Promise.resolve(true);
    }
    return new Promise<boolean>((resolve: (acquired: boolean) => void) => {
      const tryClaim = (): void => {
        if (myRunId !== this.activeRunId) {
          resolve(false);
          return;
        }
        if (this.globalInFlightCount < this.maxConcurrency) {
          this.globalInFlightCount += 1;
          if (this.globalInFlightCount > this.peakGlobalConcurrencyObserved) {
            this.peakGlobalConcurrencyObserved = this.globalInFlightCount;
          }
          resolve(true);
          return;
        }
        this.slotWaiters.push(tryClaim);
      };
      this.slotWaiters.push(tryClaim);
    });
  }

  private releaseGlobalSlot(): void {
    this.globalInFlightCount = Math.max(0, this.globalInFlightCount - 1);
    this.wakeSlotWaiters();
  }

  private wakeSlotWaiters(): void {
    const waiters: Array<() => void> = this.slotWaiters.splice(0, this.slotWaiters.length);
    for (let i = 0; i < waiters.length; i++) {
      waiters[i]();
    }
  }

  public async runBatch(
    targets: Array<BatchLatencyTarget>,
    scopeLabel: string,
    probeFn: SingleNodeTcpProbeFn,
    onProgress?: (progress: BatchLatencyProgress) => void,
    onItemResult?: (item: BatchLatencyItemResult, runId: number) => void
  ): Promise<BatchLatencyProgress> {
    // Cancel any previously active batch's underlying sockets before starting a new batch.
    if (this.activeCancelToken !== null) {
      this.activeCancelToken.cancel();
    }
    const myCancelToken: LatencyCancelToken = new LatencyCancelToken();
    this.activeCancelToken = myCancelToken;
    this.activeRunId += 1;
    const myRunId: number = this.activeRunId;
    this.running = targets.length > 0;
    this.cancelled = false;
    this.cancelReason = '';
    this.scopeLabel = scopeLabel;
    this.peakConcurrencyObserved = 0;
    this.results = [];
    for (let i = 0; i < targets.length; i++) {
      this.results.push({
        profileId: targets[i].profileId,
        label: targets[i].label,
        status: 'pending',
        tcpLatencyMs: -1,
        proxyVerified: false,
        checkedAtMs: 0,
        errorMessage: ''
      });
    }
    this.wakeSlotWaiters();

    if (onProgress !== undefined) {
      onProgress(this.getProgress());
    }
    if (targets.length === 0) {
      return this.getProgress();
    }

    let nextIdx: number = 0;
    const workerCount: number = Math.min(this.maxConcurrency, targets.length);
    const workers: Array<Promise<void>> = [];

    const runWorker = async (): Promise<void> => {
      while (myRunId === this.activeRunId && !myCancelToken.isCancelled() && nextIdx < targets.length) {
        const acquired: boolean = await this.acquireGlobalSlot(myRunId);
        if (!acquired) {
          break;
        }
        if (myRunId !== this.activeRunId || myCancelToken.isCancelled() || nextIdx >= targets.length) {
          this.releaseGlobalSlot();
          break;
        }
        const myIdx: number = nextIdx;
        nextIdx += 1;
        const target: BatchLatencyTarget = targets[myIdx];
        this.results[myIdx].status = 'testing';
        this.activeInFlightCount += 1;
        if (this.activeInFlightCount > this.peakConcurrencyObserved) {
          this.peakConcurrencyObserved = this.activeInFlightCount;
        }
        if (onProgress !== undefined && myRunId === this.activeRunId) {
          onProgress(this.getProgress());
        }

        let probeOut: BatchLatencyProbeOutput;
        try {
          probeOut = await probeFn(target.profileId, myRunId, myCancelToken);
        } catch (err) {
          probeOut = {
            reachable: false,
            latencyMs: -1,
            timedOut: false,
            errorMessage: String(err)
          };
        } finally {
          this.activeInFlightCount = Math.max(0, this.activeInFlightCount - 1);
          this.releaseGlobalSlot();
        }

        // Generation guard: discard late results after cancel / page leave / profile deletion / newer run!
        if (myRunId !== this.activeRunId) {
          this.discardedLateResultsCount += 1;
          break;
        }

        const nowMs: number = this.nowFn();
        const item: BatchLatencyItemResult = this.results[myIdx];
        item.checkedAtMs = nowMs;
        item.proxyVerified = false;
        if (probeOut.notApplicable === true) {
          item.status = 'not_applicable';
          item.tcpLatencyMs = -1;
          item.errorMessage = '';
        } else if (probeOut.reachable && probeOut.latencyMs > 0) {
          item.status = 'tcp_reachable';
          item.tcpLatencyMs = Math.round(probeOut.latencyMs);
          item.errorMessage = '';
        } else if (probeOut.timedOut === true) {
          item.status = 'timeout';
          item.tcpLatencyMs = -1;
          item.errorMessage = probeOut.errorMessage !== undefined && probeOut.errorMessage.length > 0
            ? probeOut.errorMessage
            : 'TCP 握手超时';
        } else {
          item.status = 'failed';
          item.tcpLatencyMs = -1;
          item.errorMessage = probeOut.errorMessage !== undefined && probeOut.errorMessage.length > 0
            ? probeOut.errorMessage
            : 'TCP 不可达';
        }

        if (onItemResult !== undefined && myRunId === this.activeRunId) {
          onItemResult({
            profileId: item.profileId,
            label: item.label,
            status: item.status,
            tcpLatencyMs: item.tcpLatencyMs,
            proxyVerified: false,
            checkedAtMs: item.checkedAtMs,
            errorMessage: item.errorMessage
          }, myRunId);
        }
        if (onProgress !== undefined && myRunId === this.activeRunId) {
          onProgress(this.getProgress());
        }
      }
    };

    for (let w = 0; w < workerCount; w++) {
      workers.push(runWorker());
    }
    await Promise.all(workers);

    if (myRunId === this.activeRunId) {
      this.running = false;
      if (this.activeCancelToken === myCancelToken) {
        this.activeCancelToken = null;
      }
      if (onProgress !== undefined) {
        onProgress(this.getProgress());
      }
      return this.getProgress();
    }
    // Superseded/cancelled run MUST NOT overwrite or return the newer active run's progress!
    return {
      runId: myRunId,
      running: false,
      cancelled: true,
      cancelReason: this.cancelReason.length > 0 ? this.cancelReason : 'superseded',
      scopeLabel: scopeLabel,
      totalCount: targets.length,
      completedCount: 0,
      reachableCount: 0,
      timeoutCount: 0,
      failedCount: 0,
      results: []
    };
  }
}
