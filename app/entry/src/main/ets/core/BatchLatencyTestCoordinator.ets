export type BatchLatencyItemStatus =
  | 'pending'
  | 'testing'
  | 'tcp_reachable'
  | 'timeout'
  | 'failed'
  | 'cancelled';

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
}

export type SingleNodeTcpProbeFn = (profileId: string, runId: number) => Promise<BatchLatencyProbeOutput>;

const DEFAULT_MAX_CONCURRENCY: number = 3;

/**
 * Manual, bounded-concurrency batch TCP latency tester for a subscription group or filtered node list.
 *
 * Guarantees:
 * - Strictly user-initiated (zero background polling).
 * - Bounded concurrency (default 3) so bulk checks never saturate sockets or FD limits.
 * - Generation-guarded (`runId`): cancelling on backgrounding, page leave, or profile deletion
 *   immediately stops scheduling remaining items and discards any late in-flight probe results
 *   so stale data NEVER pollutes a newer node list.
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
  private activeInFlightCount: number = 0;
  private peakConcurrencyObserved: number = 0;
  private discardedLateResultsCount: number = 0;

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

  public getDiscardedLateResultsCount(): number {
    return this.discardedLateResultsCount;
  }

  public getProgress(): BatchLatencyProgress {
    let completed: number = 0;
    let reachable: number = 0;
    let timedOut: number = 0;
    let failed: number = 0;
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
      results: copied
    };
  }

  public cancel(reason: string = 'user_cancelled'): void {
    if (!this.running && this.activeRunId === 0) {
      return;
    }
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
  }

  public async runBatch(
    targets: Array<BatchLatencyTarget>,
    scopeLabel: string,
    probeFn: SingleNodeTcpProbeFn,
    onProgress?: (progress: BatchLatencyProgress) => void,
    onItemResult?: (item: BatchLatencyItemResult, runId: number) => void
  ): Promise<BatchLatencyProgress> {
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
      while (myRunId === this.activeRunId && nextIdx < targets.length) {
        const myIdx: number = nextIdx;
        nextIdx += 1;
        const target: BatchLatencyTarget = targets[myIdx];
        if (myRunId !== this.activeRunId) {
          break;
        }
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
          probeOut = await probeFn(target.profileId, myRunId);
        } catch (err) {
          probeOut = {
            reachable: false,
            latencyMs: -1,
            timedOut: false,
            errorMessage: String(err)
          };
        } finally {
          this.activeInFlightCount = Math.max(0, this.activeInFlightCount - 1);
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
        if (probeOut.reachable && probeOut.latencyMs > 0) {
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

        if (onItemResult !== undefined) {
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
      if (onProgress !== undefined) {
        onProgress(this.getProgress());
      }
    }
    return this.getProgress();
  }
}
