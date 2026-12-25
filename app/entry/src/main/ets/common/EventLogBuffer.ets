import type {
  ExtensionCoreMetrics,
  ExtensionRuntimeSnapshot,
  ProbeEvent,
  UiVpnControlState
} from './ProbeModels';
import { Sanitizer } from './Sanitizer';

export interface BridgeIoStats {
  snapshotWritesExecuted: number;
  snapshotWritesSkipped: number;
  logBatchFlushes: number;
  logEventsBuffered: number;
  logEventsFlushed: number;
  incrementalReads: number;
  fullReads: number;
}

export interface LogEnqueueResult {
  sanitizedEvent: ProbeEvent;
  shouldFlushNow: boolean;
  bufferedInStream: number;
}

export class EventLogBuffer {
  private readonly maxBufferedPerStream: number;
  private flushIntervalMs: number;
  private readonly uiQueue: Array<ProbeEvent> = [];
  private readonly extQueue: Array<ProbeEvent> = [];
  private readonly sysQueue: Array<ProbeEvent> = [];
  private readonly lastFlushMs: Map<string, number> = new Map<string, number>();

  private snapshotWritesExecuted: number = 0;
  private snapshotWritesSkipped: number = 0;
  private logBatchFlushes: number = 0;
  private logEventsBuffered: number = 0;
  private logEventsFlushed: number = 0;
  private incrementalReads: number = 0;
  private fullReads: number = 0;

  private readonly lastSnapshotSignatures: Map<string, string> = new Map<string, string>();

  public constructor(maxBufferedPerStream: number = 8, flushIntervalMs: number = 5000) {
    this.maxBufferedPerStream = maxBufferedPerStream > 0 ? maxBufferedPerStream : 8;
    this.flushIntervalMs = flushIntervalMs >= 1000 ? flushIntervalMs : 5000;
  }

  public setFlushIntervalMs(intervalMs: number): void {
    if (intervalMs >= 1000) {
      this.flushIntervalMs = intervalMs;
    }
  }

  public getFlushIntervalMs(): number {
    return this.flushIntervalMs;
  }

  public enqueue(event: ProbeEvent, nowMs: number = Date.now()): LogEnqueueResult {
    const clean: ProbeEvent = Sanitizer.sanitizeEvent(event);
    const queue: Array<ProbeEvent> = this.getQueue(clean.source);
    queue.push(clean);
    if (queue.length > this.maxBufferedPerStream * 4) {
      // Bounded memory ring cap if disk flush is temporarily unavailable
      queue.shift();
    }
    this.logEventsBuffered += 1;

    const prevFlush: number = this.lastFlushMs.get(clean.source) ?? 0;
    const isUrgent: boolean = clean.level === 'error' || clean.level === 'warn';
    const reachedBatchSize: boolean = queue.length >= this.maxBufferedPerStream;
    const reachedInterval: boolean = prevFlush === 0 || (nowMs - prevFlush) >= this.flushIntervalMs;

    return {
      sanitizedEvent: clean,
      shouldFlushNow: isUrgent || reachedBatchSize || reachedInterval,
      bufferedInStream: queue.length
    };
  }

  public drainStream(source: 'ui' | 'extension' | 'system', nowMs: number = Date.now()): Array<ProbeEvent> {
    const queue: Array<ProbeEvent> = this.getQueue(source);
    if (queue.length === 0) {
      return [];
    }
    const drained: Array<ProbeEvent> = [];
    for (let i = 0; i < queue.length; i++) {
      drained.push(queue[i]);
    }
    queue.length = 0;
    this.lastFlushMs.set(source, nowMs);
    this.logBatchFlushes += 1;
    this.logEventsFlushed += drained.length;
    return drained;
  }

  public pendingCount(source?: 'ui' | 'extension' | 'system'): number {
    if (source !== undefined) {
      return this.getQueue(source).length;
    }
    return this.uiQueue.length + this.extQueue.length + this.sysQueue.length;
  }

  public clearBuffers(): void {
    this.uiQueue.length = 0;
    this.extQueue.length = 0;
    this.sysQueue.length = 0;
    this.lastFlushMs.clear();
  }

  public shouldWriteSnapshot(key: string, signature: string): boolean {
    const prev: string | undefined = this.lastSnapshotSignatures.get(key);
    if (prev !== undefined && prev === signature) {
      this.snapshotWritesSkipped += 1;
      return false;
    }
    this.lastSnapshotSignatures.set(key, signature);
    this.snapshotWritesExecuted += 1;
    return true;
  }

  public invalidateSnapshotKey(key: string): void {
    this.lastSnapshotSignatures.delete(key);
  }

  public recordIncrementalRead(): void {
    this.incrementalReads += 1;
  }

  public recordFullRead(): void {
    this.fullReads += 1;
  }

  public getIoStats(): BridgeIoStats {
    return {
      snapshotWritesExecuted: this.snapshotWritesExecuted,
      snapshotWritesSkipped: this.snapshotWritesSkipped,
      logBatchFlushes: this.logBatchFlushes,
      logEventsBuffered: this.logEventsBuffered,
      logEventsFlushed: this.logEventsFlushed,
      incrementalReads: this.incrementalReads,
      fullReads: this.fullReads
    };
  }

  public static buildExtensionSnapshotSignature(snap: ExtensionRuntimeSnapshot): string {
    const em: ExtensionCoreMetrics | undefined = snap.coreMetrics;
    const metricsSig: string = em === undefined
      ? 'none'
      : [
          em.sessionId,
          em.running ? 1 : 0,
          em.tunRxBytes,
          em.tunTxBytes,
          em.tunRxDrops,
          em.tunTxDrops,
          em.activeConnections,
          em.routingDecisions !== undefined && em.routingDecisions !== null && typeof em.routingDecisions === 'object'
            ? `${em.routingDecisions.named}:${em.routingDecisions.dnsKept}:${em.routingDecisions.undetermined}:${em.routingDecisions.refusedQuic}`
            : '',
          em.rawNetworkEvents ?? 0,
          em.networkSwitches ?? 0,
          em.coreResetCount ?? 0,
          em.routerResetCount ?? 0,
          em.interfaceResetCount ?? 0,
          em.offlineDialAborts ?? 0,
          em.numGc,
          em.numForcedGc ?? 0,
          em.forcedFreeOsCount ?? 0,
          em.memoryRelief !== undefined ? `${em.memoryRelief.requests}:${em.memoryRelief.lastResult}` : '',
          em.baseMemLimitMb ?? em.memLimitMb,
          em.memLimitMb,
          em.effectiveGoGc ?? 50,
          em.effectivePowerMode ?? '',
          em.powerScenario ?? '',
          em.thermalLevel ?? -1,
          em.openFdCount,
          em.tunChannelAlive === false ? 0 : 1,
          em.lastErrorCode ?? '',
          em.fdBreakdown !== undefined
            ? `${em.fdBreakdown.socketTotal}:${em.fdBreakdown.tcpSockets}:${em.fdBreakdown.udpSockets}:${em.fdBreakdown.anonInodeEventpoll}:${em.fdBreakdown.anonInodeOther}:${em.fdBreakdown.regularFile}:${em.fdBreakdown.regularAppSandbox ?? 0}:${em.fdBreakdown.regularSystem ?? 0}:${em.fdBreakdown.regularProcSys ?? 0}:${em.fdBreakdown.regularTmpMem ?? 0}`
            : '',
          em.connectionLifecycle !== undefined
            ? `${em.connectionLifecycle.stream.active}:${em.connectionLifecycle.packet.active}:${em.connectionLifecycle.flow.active}:${em.connectionLifecycle.halfClosedActive}:${em.connectionLifecycle.staleReclaimed}`
            : ''
        ].join(',');
    const rs = snap.recoverySummary;
    const recoverySig: string = rs === undefined
      ? 'none'
      : [
          rs.episodeId,
          rs.actionId ?? 0,
          rs.lastRecoveryCompletedAtMs ?? 0,
          rs.lastRecoveryNetworkEpoch ?? 0,
          rs.pendingRebuildOpId ?? 0,
          rs.episodeStage,
          rs.hasActiveFault ? 1 : 0,
          rs.l1Calls,
          rs.l2Calls,
          rs.l3Calls,
          rs.l4Calls,
          rs.episodesRecovered
        ].join(',');
    return [
      snap.generation,
      snap.requestId,
      snap.lifecycleState,
      snap.phase,
      snap.connectionStateMirror,
      snap.dataPlaneAttached ? 1 : 0,
      snap.coreRunning === true ? 1 : 0,
      snap.tunFd,
      snap.previousTunFd,
      snap.extensionAlive ? 1 : 0,
      snap.destroyResult,
      snap.lastErrorCode,
      snap.coreErrorCode ?? '',
      snap.networkEpoch ?? 0,
      snap.lastErrorMessage,
      snap.note,
      snap.appliedScopeFingerprint ?? '',
      snap.appliedScopeSummary ?? '',
      snap.appliedPrefsRevision ?? 0,
      snap.appliedUserLowPowerMode === true ? 1 : 0,
      snap.appliedAutoReconnectEnabled === false ? 0 : 1,
      snap.lastHandledCmdSeq ?? 0,
      metricsSig,
      recoverySig
    ].join('|');
  }

  public static buildUiControlSignature(state: UiVpnControlState): string {
    return [
      state.generation,
      state.requestId,
      state.desiredAction,
      state.phase,
      state.connectionStateMirror,
      state.authorizationGranted === null ? 'null' : (state.authorizationGranted ? '1' : '0'),
      state.activeSplitMode,
      state.stopConfirmedBySystem ? 1 : 0,
      state.lastErrorCode,
      state.lastErrorMessage,
      state.note
    ].join('|');
  }

  private getQueue(source: 'ui' | 'extension' | 'system'): Array<ProbeEvent> {
    if (source === 'extension') {
      return this.extQueue;
    }
    if (source === 'system') {
      return this.sysQueue;
    }
    return this.uiQueue;
  }
}
