export interface TrafficRateSample {
  rxBytes: number;
  txBytes: number;
  rxDeltaBytes: number;
  txDeltaBytes: number;
  rxRateBps: number;
  txRateBps: number;
  sampledAtMs: number;
  coreSessionId: number;
  counterEpochChanged: boolean;
}

export class TrafficRateTracker {
  private prevRxBytes: number = 0;
  private prevTxBytes: number = 0;
  private prevSampleMs: number = 0;
  private prevCoreSessionId: number = 0;
  private latest: TrafficRateSample = {
    rxBytes: 0,
    txBytes: 0,
    rxDeltaBytes: 0,
    txDeltaBytes: 0,
    rxRateBps: 0,
    txRateBps: 0,
    sampledAtMs: 0,
    coreSessionId: 0,
    counterEpochChanged: false
  };

  /**
   * Updates traffic counters and instantaneous rates.
   * When coreSessionId changes (e.g. L2 core hot-restart or L3 TUN rebuild under the same outer VPN generation),
   * NEVER subtracts cumulative bytes across the restart boundary: resets the diff baseline cleanly with zero delta.
   */
  public update(rxBytes: number, txBytes: number, nowMs: number, coreSessionId: number = 0): TrafficRateSample {
    const safeRx: number = rxBytes >= 0 ? rxBytes : 0;
    const safeTx: number = txBytes >= 0 ? txBytes : 0;
    const safeSessionId: number = coreSessionId > 0 ? coreSessionId : 0;

    if (this.prevSampleMs <= 0) {
      this.prevRxBytes = safeRx;
      this.prevTxBytes = safeTx;
      this.prevSampleMs = nowMs;
      this.prevCoreSessionId = safeSessionId;
      this.latest = {
        rxBytes: safeRx,
        txBytes: safeTx,
        rxDeltaBytes: safeRx,
        txDeltaBytes: safeTx,
        rxRateBps: 0,
        txRateBps: 0,
        sampledAtMs: nowMs,
        coreSessionId: safeSessionId,
        counterEpochChanged: false
      };
      return this.latest;
    }

    // Explicit core restart / TUN rebuild boundary: never subtract counters from different core instances!
    if (safeSessionId > 0 && this.prevCoreSessionId > 0 && safeSessionId !== this.prevCoreSessionId) {
      this.prevRxBytes = safeRx;
      this.prevTxBytes = safeTx;
      this.prevSampleMs = nowMs;
      this.prevCoreSessionId = safeSessionId;
      this.latest = {
        rxBytes: safeRx,
        txBytes: safeTx,
        rxDeltaBytes: 0,
        txDeltaBytes: 0,
        rxRateBps: 0,
        txRateBps: 0,
        sampledAtMs: nowMs,
        coreSessionId: safeSessionId,
        counterEpochChanged: true
      };
      return this.latest;
    }

    const counterDropped: boolean = safeRx < this.prevRxBytes || safeTx < this.prevTxBytes;
    const rxDelta: number = safeRx >= this.prevRxBytes ? safeRx - this.prevRxBytes : safeRx;
    const txDelta: number = safeTx >= this.prevTxBytes ? safeTx - this.prevTxBytes : safeTx;
    const elapsedMs: number = nowMs - this.prevSampleMs;

    let rxRate: number = 0;
    let txRate: number = 0;
    if (elapsedMs > 0) {
      rxRate = Math.round((rxDelta * 1000) / elapsedMs);
      txRate = Math.round((txDelta * 1000) / elapsedMs);
    }

    this.prevRxBytes = safeRx;
    this.prevTxBytes = safeTx;
    this.prevSampleMs = nowMs;
    if (safeSessionId > 0) {
      this.prevCoreSessionId = safeSessionId;
    }
    this.latest = {
      rxBytes: safeRx,
      txBytes: safeTx,
      rxDeltaBytes: rxDelta,
      txDeltaBytes: txDelta,
      rxRateBps: rxRate,
      txRateBps: txRate,
      sampledAtMs: nowMs,
      coreSessionId: this.prevCoreSessionId,
      counterEpochChanged: counterDropped
    };
    return this.latest;
  }

  public getLatest(): TrafficRateSample {
    return this.latest;
  }

  public reset(): void {
    this.prevRxBytes = 0;
    this.prevTxBytes = 0;
    this.prevSampleMs = 0;
    this.prevCoreSessionId = 0;
    this.latest = {
      rxBytes: 0,
      txBytes: 0,
      rxDeltaBytes: 0,
      txDeltaBytes: 0,
      rxRateBps: 0,
      txRateBps: 0,
      sampledAtMs: 0,
      coreSessionId: 0,
      counterEpochChanged: false
    };
  }
}
