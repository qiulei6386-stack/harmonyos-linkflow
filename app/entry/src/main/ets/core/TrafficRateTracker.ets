export interface TrafficRateSample {
  rxBytes: number;
  txBytes: number;
  rxDeltaBytes: number;
  txDeltaBytes: number;
  rxRateBps: number;
  txRateBps: number;
  sampledAtMs: number;
}

export class TrafficRateTracker {
  private prevRxBytes: number = 0;
  private prevTxBytes: number = 0;
  private prevSampleMs: number = 0;
  private latest: TrafficRateSample = {
    rxBytes: 0,
    txBytes: 0,
    rxDeltaBytes: 0,
    txDeltaBytes: 0,
    rxRateBps: 0,
    txRateBps: 0,
    sampledAtMs: 0
  };

  public update(rxBytes: number, txBytes: number, nowMs: number): TrafficRateSample {
    const safeRx: number = rxBytes >= 0 ? rxBytes : 0;
    const safeTx: number = txBytes >= 0 ? txBytes : 0;

    if (this.prevSampleMs <= 0) {
      this.prevRxBytes = safeRx;
      this.prevTxBytes = safeTx;
      this.prevSampleMs = nowMs;
      this.latest = {
        rxBytes: safeRx,
        txBytes: safeTx,
        rxDeltaBytes: safeRx,
        txDeltaBytes: safeTx,
        rxRateBps: 0,
        txRateBps: 0,
        sampledAtMs: nowMs
      };
      return this.latest;
    }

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
    this.latest = {
      rxBytes: safeRx,
      txBytes: safeTx,
      rxDeltaBytes: rxDelta,
      txDeltaBytes: txDelta,
      rxRateBps: rxRate,
      txRateBps: txRate,
      sampledAtMs: nowMs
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
    this.latest = {
      rxBytes: 0,
      txBytes: 0,
      rxDeltaBytes: 0,
      txDeltaBytes: 0,
      rxRateBps: 0,
      txRateBps: 0,
      sampledAtMs: 0
    };
  }
}
