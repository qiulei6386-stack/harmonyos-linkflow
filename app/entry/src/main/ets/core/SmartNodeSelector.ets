import type { BatchLatencyItemStatus, BatchLatencyProbeOutput, BatchLatencyTarget, LatencyCancelToken } from './BatchLatencyTestCoordinator';
import { BatchLatencyTestCoordinator } from './BatchLatencyTestCoordinator';
import { ProfileStore } from './ProfileStore';
import type { ProfileLatencyDisplayState, StoredProfileMeta } from './ProfileStore';

export const SMART_FRESH_VERIFIED_TTL_MS: number = 30 * 60 * 1000;
export const SMART_FRESH_TCP_TTL_MS: number = 10 * 60 * 1000;
export const SMART_SELECTION_DEBOUNCE_MS: number = 3000;
export const SMART_HYSTERESIS_MS: number = 15;
export const SMART_MAX_CONCURRENCY: number = 3;

export type SmartNodeEvidenceTier =
  | 'fresh_verified'
  | 'fresh_tcp_only'
  | 'stale_verified'
  | 'stale_tcp_only'
  | 'timeout'
  | 'failed'
  | 'untested';

export type SmartNodeBlockedReason =
  | ''
  | 'PINNED_CURRENT_NODE'
  | 'NO_CANDIDATES'
  | 'ALL_FAILED_OR_TIMEOUT'
  | 'DEBOUNCED'
  | 'CANCELLED'
  | 'OFFLINE';

export interface SmartNodeCandidateEval {
  profileId: string;
  name: string;
  tier: SmartNodeEvidenceTier;
  latencyMs: number;
  checkedAtMs: number;
  ageMs: number;
  /** Strictly true ONLY for real end-to-end tunnel-verified latency; NEVER true for TCP-only port checks. */
  endToEndVerified: boolean;
  selectable: boolean;
  reasonCode: string;
}

export interface SmartNodeSummaryCounts {
  freshVerifiedCount: number;
  freshTcpOnlyCount: number;
  staleCount: number;
  timeoutCount: number;
  failedCount: number;
  untestedCount: number;
}

export interface SmartNodeSelectionDecision {
  ok: boolean;
  blockedByPin: boolean;
  blockedReasonCode: SmartNodeBlockedReason;
  recommendedProfileId: string;
  recommendedProfileName: string;
  recommendedTier: SmartNodeEvidenceTier;
  recommendedLatencyMs: number;
  /** Strictly false for TCP port checks so TCP reachability is NEVER presented as end-to-end usability. */
  endToEndVerified: boolean;
  alreadyOptimal: boolean;
  needsTcpProbeIds: Array<string>;
  preservedDedicatedBindingCount: number;
  summaryCounts: SmartNodeSummaryCounts;
  evaluations: Array<SmartNodeCandidateEval>;
}

export interface SmartNodeProbeRequest {
  candidates: Array<StoredProfileMeta>;
  currentSelectedId: string;
  pinnedCurrentNode: boolean;
  dedicatedBindingProfileIds: Array<string>;
  isPhysicalOnline: boolean;
  probeIfNoFreshRecord: boolean;
}

export type SmartNodeTcpProbeFn = (
  profileId: string,
  runId: number,
  cancelToken?: LatencyCancelToken
) => Promise<BatchLatencyProbeOutput>;

export interface SmartNodeSelectionProgress {
  running: boolean;
  completed: number;
  total: number;
  reachableCount: number;
}

/**
 * Pure smart fastest-node ranking & safety policy (Daily Feature 8).
 *
 * Strict honesty & safety guarantees:
 * 1. User-initiated or explicitly opted-in ONLY — never runs silently in background.
 * 2. Strictly prefers fresh, trustworthy end-to-end verified success records (`fresh_verified`)
 *    over TCP-only port reachability (`fresh_tcp_only`).
 * 3. TCP port reachability is ALWAYS marked `endToEndVerified: false` and NEVER labeled as
 *    end-to-end usable.
 * 4. Separates `timeout`, `stale_*` (expired), and `failed` cleanly into distinct tiers and counts.
 * 5. NEVER overwrites a pinned current node (`pinnedCurrentNode === true`) and NEVER touches
 *    per-app / per-service dedicated node bindings.
 */
export class SmartNodeSelector {
  public static tierRank(tier: SmartNodeEvidenceTier): number {
    if (tier === 'fresh_verified') {
      return 1;
    }
    if (tier === 'fresh_tcp_only') {
      return 2;
    }
    if (tier === 'stale_verified') {
      return 3;
    }
    if (tier === 'stale_tcp_only') {
      return 4;
    }
    if (tier === 'untested') {
      return 5;
    }
    if (tier === 'timeout') {
      return 6;
    }
    return 7;
  }

  public static evaluateCandidate(
    meta: StoredProfileMeta,
    nowMs: number,
    freshVerifiedTtlMs: number = SMART_FRESH_VERIFIED_TTL_MS,
    freshTcpTtlMs: number = SMART_FRESH_TCP_TTL_MS,
    overrideProbeStatus?: BatchLatencyItemStatus
  ): SmartNodeCandidateEval {
    const disp: ProfileLatencyDisplayState = ProfileStore.evaluateLatencyDisplayState(meta);

    if (overrideProbeStatus === 'timeout') {
      return {
        profileId: meta.profileId,
        name: meta.name,
        tier: 'timeout',
        latencyMs: -1,
        checkedAtMs: nowMs,
        ageMs: 0,
        endToEndVerified: false,
        selectable: false,
        reasonCode: 'probe_timeout'
      };
    }
    if (overrideProbeStatus === 'failed') {
      return {
        profileId: meta.profileId,
        name: meta.name,
        tier: 'failed',
        latencyMs: -1,
        checkedAtMs: nowMs,
        ageMs: 0,
        endToEndVerified: false,
        selectable: false,
        reasonCode: 'probe_failed'
      };
    }

    if (disp.effectiveStatus === 'tcp_failed') {
      const isTimeout: boolean = meta.lastTcpTimedOut === true;
      const checkedTs: number = disp.tcpCheckedAtMs > 0 ? disp.tcpCheckedAtMs : disp.latestCheckedAtMs;
      return {
        profileId: meta.profileId,
        name: meta.name,
        tier: isTimeout ? 'timeout' : 'failed',
        latencyMs: -1,
        checkedAtMs: checkedTs,
        ageMs: checkedTs > 0 && nowMs >= checkedTs ? nowMs - checkedTs : 0,
        endToEndVerified: false,
        selectable: false,
        reasonCode: isTimeout ? 'tcp_timeout' : 'tcp_failed'
      };
    }

    if (disp.effectiveStatus === 'verified_failed') {
      const checkedTs: number = disp.verifiedCheckedAtMs > 0 ? disp.verifiedCheckedAtMs : disp.latestCheckedAtMs;
      return {
        profileId: meta.profileId,
        name: meta.name,
        tier: 'failed',
        latencyMs: -1,
        checkedAtMs: checkedTs,
        ageMs: checkedTs > 0 && nowMs >= checkedTs ? nowMs - checkedTs : 0,
        endToEndVerified: false,
        selectable: false,
        reasonCode: 'verified_failed'
      };
    }

    if (disp.effectiveStatus === 'verified_ok' && disp.verifiedMs > 0) {
      const checkedTs: number = disp.verifiedCheckedAtMs > 0 ? disp.verifiedCheckedAtMs : disp.latestCheckedAtMs;
      const ageMs: number = checkedTs > 0 && nowMs >= checkedTs ? nowMs - checkedTs : freshVerifiedTtlMs + 1;
      const isFresh: boolean = checkedTs > 0 && ageMs <= freshVerifiedTtlMs;
      return {
        profileId: meta.profileId,
        name: meta.name,
        tier: isFresh ? 'fresh_verified' : 'stale_verified',
        latencyMs: disp.verifiedMs,
        checkedAtMs: checkedTs,
        ageMs: ageMs,
        endToEndVerified: true,
        selectable: true,
        reasonCode: isFresh ? 'fresh_tunnel_verified' : 'stale_tunnel_verified'
      };
    }

    if (disp.effectiveStatus === 'tcp_ok' && disp.tcpMs > 0) {
      const checkedTs: number = disp.tcpCheckedAtMs > 0 ? disp.tcpCheckedAtMs : disp.latestCheckedAtMs;
      const ageMs: number = checkedTs > 0 && nowMs >= checkedTs ? nowMs - checkedTs : freshTcpTtlMs + 1;
      const isFresh: boolean = checkedTs > 0 && ageMs <= freshTcpTtlMs;
      return {
        profileId: meta.profileId,
        name: meta.name,
        tier: isFresh ? 'fresh_tcp_only' : 'stale_tcp_only',
        latencyMs: disp.tcpMs,
        checkedAtMs: checkedTs,
        ageMs: ageMs,
        endToEndVerified: false,
        selectable: true,
        reasonCode: isFresh ? 'fresh_tcp_port_only' : 'stale_tcp_port_only'
      };
    }

    return {
      profileId: meta.profileId,
      name: meta.name,
      tier: 'untested',
      latencyMs: -1,
      checkedAtMs: 0,
      ageMs: 0,
      endToEndVerified: false,
      selectable: false,
      reasonCode: 'untested'
    };
  }

  public static selectBestNode(
    candidates: Array<StoredProfileMeta>,
    currentSelectedId: string,
    pinnedCurrentNode: boolean,
    dedicatedBindingProfileIds: Array<string>,
    nowMs: number,
    probeStatuses?: Map<string, BatchLatencyItemStatus>,
    freshVerifiedTtlMs: number = SMART_FRESH_VERIFIED_TTL_MS,
    freshTcpTtlMs: number = SMART_FRESH_TCP_TTL_MS
  ): SmartNodeSelectionDecision {
    const dedicatedSet: Set<string> = new Set<string>();
    for (let i = 0; i < dedicatedBindingProfileIds.length; i++) {
      const id: string = dedicatedBindingProfileIds[i].trim();
      if (id.length > 0) {
        dedicatedSet.add(id);
      }
    }
    const counts: SmartNodeSummaryCounts = {
      freshVerifiedCount: 0,
      freshTcpOnlyCount: 0,
      staleCount: 0,
      timeoutCount: 0,
      failedCount: 0,
      untestedCount: 0
    };
    const evals: Array<SmartNodeCandidateEval> = [];
    const needsProbeIds: Array<string> = [];

    for (let i = 0; i < candidates.length; i++) {
      const meta: StoredProfileMeta = candidates[i];
      const probeSt: BatchLatencyItemStatus | undefined = probeStatuses !== undefined
        ? probeStatuses.get(meta.profileId)
        : undefined;
      const ev: SmartNodeCandidateEval = SmartNodeSelector.evaluateCandidate(
        meta,
        nowMs,
        freshVerifiedTtlMs,
        freshTcpTtlMs,
        probeSt
      );
      evals.push(ev);
      // A TCP port check says nothing about UDP (QUIC) nodes, so they are never listed for one.
      const portCheckable: boolean = ProfileStore.isTcpPortCheckMeaningful(meta.protocol);
      if (ev.tier === 'fresh_verified') {
        counts.freshVerifiedCount += 1;
      } else if (ev.tier === 'fresh_tcp_only') {
        counts.freshTcpOnlyCount += 1;
      } else if (ev.tier === 'stale_verified' || ev.tier === 'stale_tcp_only') {
        counts.staleCount += 1;
        if (portCheckable) {
          needsProbeIds.push(ev.profileId);
        }
      } else if (ev.tier === 'timeout') {
        counts.timeoutCount += 1;
        if (portCheckable) {
          needsProbeIds.push(ev.profileId);
        }
      } else if (ev.tier === 'failed') {
        counts.failedCount += 1;
        if (portCheckable) {
          needsProbeIds.push(ev.profileId);
        }
      } else {
        counts.untestedCount += 1;
        if (portCheckable) {
          needsProbeIds.push(ev.profileId);
        }
      }
    }

    const cleanCurrent: string = currentSelectedId.trim();
    if (pinnedCurrentNode && cleanCurrent.length > 0) {
      return {
        ok: false,
        blockedByPin: true,
        blockedReasonCode: 'PINNED_CURRENT_NODE',
        recommendedProfileId: cleanCurrent,
        recommendedProfileName: '',
        recommendedTier: 'untested',
        recommendedLatencyMs: -1,
        endToEndVerified: false,
        alreadyOptimal: true,
        needsTcpProbeIds: [],
        preservedDedicatedBindingCount: dedicatedSet.size,
        summaryCounts: counts,
        evaluations: evals
      };
    }

    if (evals.length === 0) {
      return {
        ok: false,
        blockedByPin: false,
        blockedReasonCode: 'NO_CANDIDATES',
        recommendedProfileId: '',
        recommendedProfileName: '',
        recommendedTier: 'untested',
        recommendedLatencyMs: -1,
        endToEndVerified: false,
        alreadyOptimal: false,
        needsTcpProbeIds: [],
        preservedDedicatedBindingCount: dedicatedSet.size,
        summaryCounts: counts,
        evaluations: evals
      };
    }

    const selectable: Array<SmartNodeCandidateEval> = [];
    for (let i = 0; i < evals.length; i++) {
      if (evals[i].selectable && evals[i].latencyMs > 0) {
        selectable.push(evals[i]);
      }
    }

    if (selectable.length === 0) {
      return {
        ok: false,
        blockedByPin: false,
        blockedReasonCode: 'ALL_FAILED_OR_TIMEOUT',
        recommendedProfileId: '',
        recommendedProfileName: '',
        recommendedTier: 'untested',
        recommendedLatencyMs: -1,
        endToEndVerified: false,
        alreadyOptimal: false,
        needsTcpProbeIds: needsProbeIds,
        preservedDedicatedBindingCount: dedicatedSet.size,
        summaryCounts: counts,
        evaluations: evals
      };
    }

    selectable.sort((a: SmartNodeCandidateEval, b: SmartNodeCandidateEval): number => {
      const rankDiff: number = SmartNodeSelector.tierRank(a.tier) - SmartNodeSelector.tierRank(b.tier);
      if (rankDiff !== 0) {
        return rankDiff;
      }
      if (a.latencyMs !== b.latencyMs) {
        return a.latencyMs - b.latencyMs;
      }
      if (a.checkedAtMs !== b.checkedAtMs) {
        return b.checkedAtMs - a.checkedAtMs;
      }
      return a.profileId < b.profileId ? -1 : (a.profileId > b.profileId ? 1 : 0);
    });

    let winner: SmartNodeCandidateEval = selectable[0];
    // Apply 15ms hysteresis within the SAME evidence tier so we don't thrash away from the current node
    // over tiny noise, while STILL switching immediately from stale/tcp-only to fresh_verified!
    if (cleanCurrent.length > 0 && winner.profileId !== cleanCurrent) {
      for (let i = 0; i < selectable.length; i++) {
        const cur: SmartNodeCandidateEval = selectable[i];
        if (
          cur.profileId === cleanCurrent &&
          cur.tier === winner.tier &&
          cur.latencyMs > 0 &&
          (cur.latencyMs - winner.latencyMs) <= SMART_HYSTERESIS_MS
        ) {
          winner = cur;
          break;
        }
      }
    }

    return {
      ok: true,
      blockedByPin: false,
      blockedReasonCode: '',
      recommendedProfileId: winner.profileId,
      recommendedProfileName: winner.name,
      recommendedTier: winner.tier,
      recommendedLatencyMs: winner.latencyMs,
      endToEndVerified: winner.endToEndVerified,
      alreadyOptimal: cleanCurrent.length > 0 && winner.profileId === cleanCurrent,
      needsTcpProbeIds: needsProbeIds,
      preservedDedicatedBindingCount: dedicatedSet.size,
      summaryCounts: counts,
      evaluations: evals
    };
  }
}

/**
 * Cancellable, debounced, bounded-concurrency coordinator for user-initiated / explicitly opted-in
 * fastest-node selection. Shares or caps socket concurrency (<= 3) and discards any late probe
 * result after cancellation or a newer run.
 */
export class SmartNodeSelectionCoordinator {
  private readonly batchCoordinator: BatchLatencyTestCoordinator;
  private readonly nowFn: () => number;
  private readonly debounceMs: number;
  private runSeq: number = 0;
  private running: boolean = false;
  private lastStartAtMs: number = 0;
  private lastCancelled: boolean = false;

  public constructor(
    sharedBatchCoordinator?: BatchLatencyTestCoordinator,
    nowFn?: () => number,
    debounceMs: number = SMART_SELECTION_DEBOUNCE_MS
  ) {
    this.nowFn = nowFn !== undefined ? nowFn : (): number => Date.now();
    this.batchCoordinator = sharedBatchCoordinator !== undefined
      ? sharedBatchCoordinator
      : new BatchLatencyTestCoordinator(SMART_MAX_CONCURRENCY, this.nowFn);
    this.debounceMs = debounceMs >= 0 ? debounceMs : SMART_SELECTION_DEBOUNCE_MS;
  }

  public isRunning(): boolean {
    return this.running;
  }

  public getRunSeq(): number {
    return this.runSeq;
  }

  public cancel(reason: string = 'user_cancelled'): void {
    this.runSeq += 1;
    this.running = false;
    this.lastCancelled = true;
    this.batchCoordinator.cancel(`smart_select:${reason}`);
  }

  public async runSmartSelection(
    req: SmartNodeProbeRequest,
    probeFn: SmartNodeTcpProbeFn,
    onTcpItemMeasured?: (profileId: string, latencyMs: number, timedOut: boolean, checkedAtMs: number) => void,
    onProgress?: (progress: SmartNodeSelectionProgress) => void
  ): Promise<SmartNodeSelectionDecision> {
    const now: number = this.nowFn();
    if (req.pinnedCurrentNode && req.currentSelectedId.trim().length > 0) {
      return SmartNodeSelector.selectBestNode(
        req.candidates,
        req.currentSelectedId,
        true,
        req.dedicatedBindingProfileIds,
        now
      );
    }
    if (req.candidates.length === 0) {
      return SmartNodeSelector.selectBestNode([], req.currentSelectedId, false, req.dedicatedBindingProfileIds, now);
    }

    // Debounce rapid repeated invocations unless the prior run was explicitly cancelled.
    if (
      this.running ||
      (!this.lastCancelled && this.lastStartAtMs > 0 && now >= this.lastStartAtMs && (now - this.lastStartAtMs) < this.debounceMs)
    ) {
      const base: SmartNodeSelectionDecision = SmartNodeSelector.selectBestNode(
        req.candidates,
        req.currentSelectedId,
        false,
        req.dedicatedBindingProfileIds,
        now
      );
      return {
        ok: false,
        blockedByPin: false,
        blockedReasonCode: 'DEBOUNCED',
        recommendedProfileId: '',
        recommendedProfileName: '',
        recommendedTier: 'untested',
        recommendedLatencyMs: -1,
        endToEndVerified: false,
        alreadyOptimal: false,
        needsTcpProbeIds: [],
        preservedDedicatedBindingCount: base.preservedDedicatedBindingCount,
        summaryCounts: base.summaryCounts,
        evaluations: base.evaluations
      };
    }

    const initialDecision: SmartNodeSelectionDecision = SmartNodeSelector.selectBestNode(
      req.candidates,
      req.currentSelectedId,
      false,
      req.dedicatedBindingProfileIds,
      now
    );

    // If we already have fresh trustworthy verified records AND caller does not demand re-probing,
    // return immediately without wasting sockets or battery!
    if (initialDecision.ok && initialDecision.recommendedTier === 'fresh_verified' && !req.probeIfNoFreshRecord) {
      this.lastStartAtMs = now;
      this.lastCancelled = false;
      return initialDecision;
    }

    if (!req.isPhysicalOnline) {
      // Offline: NEVER perform futile TCP dials; still return fresh verified cache if available, else OFFLINE.
      if (initialDecision.ok && initialDecision.recommendedTier === 'fresh_verified') {
        return initialDecision;
      }
      return {
        ok: false,
        blockedByPin: false,
        blockedReasonCode: 'OFFLINE',
        recommendedProfileId: '',
        recommendedProfileName: '',
        recommendedTier: 'untested',
        recommendedLatencyMs: -1,
        endToEndVerified: false,
        alreadyOptimal: false,
        needsTcpProbeIds: [],
        preservedDedicatedBindingCount: initialDecision.preservedDedicatedBindingCount,
        summaryCounts: initialDecision.summaryCounts,
        evaluations: initialDecision.evaluations
      };
    }

    // Only probe candidates that do NOT already have a fresh tunnel-verified record (and cap to candidates needing check).
    const toProbeTargets: Array<BatchLatencyTarget> = [];
    for (let i = 0; i < initialDecision.evaluations.length; i++) {
      const ev: SmartNodeCandidateEval = initialDecision.evaluations[i];
      if (ev.tier === 'fresh_verified') {
        continue;
      }
      const meta: StoredProfileMeta | undefined = req.candidates[i];
      // UDP (QUIC) nodes: a TCP handshake can neither fail nor pass them; only a real check can.
      if (meta !== undefined && ProfileStore.isTcpPortCheckMeaningful(meta.protocol)) {
        toProbeTargets.push({
          profileId: meta.profileId,
          label: meta.name,
          sourceId: meta.sourceId
        });
      }
    }

    if (toProbeTargets.length === 0) {
      this.lastStartAtMs = now;
      this.lastCancelled = false;
      return initialDecision;
    }

    this.runSeq += 1;
    const myRunSeq: number = this.runSeq;
    this.running = true;
    this.lastStartAtMs = now;
    this.lastCancelled = false;

    const probeStatusMap: Map<string, BatchLatencyItemStatus> = new Map<string, BatchLatencyItemStatus>();
    const updatedMetas: Array<StoredProfileMeta> = [];
    for (let i = 0; i < req.candidates.length; i++) {
      const m: StoredProfileMeta = req.candidates[i];
      updatedMetas.push({
        profileId: m.profileId,
        name: m.name,
        regionTag: m.regionTag,
        protocol: m.protocol,
        maskedServer: m.maskedServer,
        serverPort: m.serverPort,
        tlsEnabled: m.tlsEnabled,
        hasReality: m.hasReality,
        utlsFingerprint: m.utlsFingerprint,
        flow: m.flow,
        cipherMethod: m.cipherMethod,
        alterId: m.alterId,
        dedupHash: m.dedupHash,
        sourceId: m.sourceId,
        sourceKind: m.sourceKind,
        createdAtMs: m.createdAtMs,
        updatedAtMs: m.updatedAtMs,
        lastUsedAtMs: m.lastUsedAtMs,
        lastVerifiedLatencyMs: m.lastVerifiedLatencyMs,
        isFavorite: m.isFavorite,
        lastLatencyCheckedAtMs: m.lastLatencyCheckedAtMs,
        lastVerifiedCheckedAtMs: m.lastVerifiedCheckedAtMs,
        lastLatencyReachable: m.lastLatencyReachable,
        lastLatencySource: m.lastLatencySource,
        lastTcpLatencyMs: m.lastTcpLatencyMs,
        lastTcpCheckedAtMs: m.lastTcpCheckedAtMs,
        lastTcpReachable: m.lastTcpReachable,
        lastTcpTimedOut: m.lastTcpTimedOut
      });
    }

    if (onProgress !== undefined) {
      onProgress({ running: true, completed: 0, total: toProbeTargets.length, reachableCount: 0 });
    }

    const batchRes = await this.batchCoordinator.runBatch(
      toProbeTargets,
      'smart_fastest_pick',
      probeFn,
      (p) => {
        if (myRunSeq !== this.runSeq) {
          return;
        }
        if (onProgress !== undefined) {
          onProgress({
            running: p.running,
            completed: p.completedCount,
            total: p.totalCount,
            reachableCount: p.reachableCount
          });
        }
      },
      (item) => {
        if (myRunSeq !== this.runSeq) {
          return;
        }
        probeStatusMap.set(item.profileId, item.status);
        const timedOut: boolean = item.status === 'timeout';
        for (let i = 0; i < updatedMetas.length; i++) {
          if (updatedMetas[i].profileId === item.profileId) {
            updatedMetas[i].lastTcpCheckedAtMs = item.checkedAtMs;
            if (item.status === 'tcp_reachable' && item.tcpLatencyMs > 0) {
              updatedMetas[i].lastTcpLatencyMs = item.tcpLatencyMs;
              updatedMetas[i].lastTcpReachable = true;
              updatedMetas[i].lastTcpTimedOut = false;
            } else if (item.status === 'timeout' || item.status === 'failed') {
              updatedMetas[i].lastTcpLatencyMs = -1;
              updatedMetas[i].lastTcpReachable = false;
              updatedMetas[i].lastTcpTimedOut = timedOut;
            }
            break;
          }
        }
        if (onTcpItemMeasured !== undefined) {
          onTcpItemMeasured(item.profileId, item.tcpLatencyMs, timedOut, item.checkedAtMs);
        }
      }
    );

    if (myRunSeq !== this.runSeq || batchRes.cancelled) {
      if (myRunSeq === this.runSeq) {
        this.running = false;
      }
      return {
        ok: false,
        blockedByPin: false,
        blockedReasonCode: 'CANCELLED',
        recommendedProfileId: '',
        recommendedProfileName: '',
        recommendedTier: 'untested',
        recommendedLatencyMs: -1,
        endToEndVerified: false,
        alreadyOptimal: false,
        needsTcpProbeIds: [],
        preservedDedicatedBindingCount: initialDecision.preservedDedicatedBindingCount,
        summaryCounts: initialDecision.summaryCounts,
        evaluations: initialDecision.evaluations
      };
    }

    this.running = false;
    return SmartNodeSelector.selectBestNode(
      updatedMetas,
      req.currentSelectedId,
      false,
      req.dedicatedBindingProfileIds,
      this.nowFn(),
      probeStatusMap
    );
  }
}
