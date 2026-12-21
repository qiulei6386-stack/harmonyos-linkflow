import type { BatchLatencyItemStatus, BatchLatencyProbeOutput, BatchLatencyTarget, LatencyCancelToken } from './BatchLatencyTestCoordinator';
import { BatchLatencyTestCoordinator } from './BatchLatencyTestCoordinator';
import { ProfileConfigManager } from './ProfileConfigManager';
import type { MiniBoxCandidateScope } from './ProfileConfigManager';
import { ProfileStore } from './ProfileStore';
import type { ProfileLatencyDisplayState, StoredProfileMeta } from './ProfileStore';

export const SMART_FRESH_VERIFIED_TTL_MS: number = 30 * 60 * 1000;
export const SMART_FRESH_TCP_TTL_MS: number = 10 * 60 * 1000;
export const SMART_SELECTION_DEBOUNCE_MS: number = 3000;
export const SMART_HYSTERESIS_MS: number = 15;
export const SMART_MAX_CONCURRENCY: number = 3;
/**
 * Candidates one selection checks on demand (each check reads that node's saved parameters once). After
 * this many refusals the current choice stays: never a sweep through every saved credential.
 */
export const SMART_MAX_RUNNABLE_CHECKS: number = 8;

/** Filled in by a runnable check. */
export interface SmartRunnableVerdict {
  /**
   * The refusal concerns the connection plan (routing settings, DNS, MTU, rule pack, other exits), not the
   * node: no other node passes either, so the selection stops.
   */
  planRefused: boolean;
  /**
   * Set with a refusal of this candidate alone when the check knows exactly which candidates may still pass
   * (mini-box: one other exit over its limit, which only an assigned node as the primary avoids). Every other
   * candidate would be refused the same way: the selection checks none of them, port-tests none of them and
   * spends no more of its budget on them. The candidates themselves, the pin and the bindings are unchanged.
   */
  onlyAmong?: Array<string>;
}

/** Checks one candidate when its turn comes; returns '' when it can run, else the reason to show. */
export type SmartRunnableCheck = (profileId: string, verdict: SmartRunnableVerdict) => string;

/** What a core can run: metadata first (no parameter read), then the full check one candidate at a time. */
export interface SmartRunnableGate {
  metaFits: (meta: StoredProfileMeta) => boolean;
  check: SmartRunnableCheck;
  /**
   * Optional, known before any candidate is read or port-tested (mini-box: the exit limit under the session's
   * own service assignments, ProfileConfigManager.miniBoxCandidateScope). A candidate it does not admit is
   * neither ranked, port-tested, planned into a group's tested share nor checked.
   */
  admits?: (profileId: string) => boolean;
  /** Optional: non-empty when no candidate can run whatever node is chosen; the pick stops with this reason. */
  planRefusal?: string;
}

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
  | 'OFFLINE'
  /** The connection plan itself was refused: no node can run with it (see refusalReason). */
  | 'PLAN_REFUSED'
  /** Every candidate was ruled out by metadata or refused when checked (or the check cap was reached). */
  | 'NONE_RUNNABLE';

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
  /** With a runnable gate: the candidates checked on demand, in the order they were tried. */
  checkedProfileIds?: Array<string>;
  /** With a runnable gate: candidates the metadata ruled out before any check or port test. */
  ruledOutByMetaCount?: number;
  /** PLAN_REFUSED / NONE_RUNNABLE: the last refusal, for the page (names no credential). */
  refusalReason?: string;
  /** With a runnable gate: the only candidates a check of this pick left able to pass (SmartRunnableVerdict). */
  onlyAmong?: Array<string>;
  /** With a runnable gate: candidates its scope (admits) left out before any check or port test. */
  outsideLimitCount?: number;
}

export interface SmartNodeProbeRequest {
  candidates: Array<StoredProfileMeta>;
  currentSelectedId: string;
  pinnedCurrentNode: boolean;
  dedicatedBindingProfileIds: Array<string>;
  isPhysicalOnline: boolean;
  probeIfNoFreshRecord: boolean;
  /** Ordinary smart pick can reuse verified results. An explicit measurement still runs its probes. */
  preferVerifiedOnPick?: boolean;
  /** The core's runnable gate (mini-box): misfits are neither port-tested nor chosen. */
  gate?: SmartRunnableGate;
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

    // A timestamp belongs to the measurement that produced it. In particular a new TCP
    // handshake cannot refresh a tunnel result. ProfileStore has already handled legacy dates.
    const verifiedTs: number = disp.verifiedCheckedAtMs;
    const tcpTs: number = disp.tcpCheckedAtMs;
    const verifiedAge: number = verifiedTs > 0 && nowMs >= verifiedTs
      ? nowMs - verifiedTs : freshVerifiedTtlMs + 1;
    const tcpAge: number = tcpTs > 0 && nowMs >= tcpTs ? nowMs - tcpTs : freshTcpTtlMs + 1;
    const tcpCurrent: boolean = disp.tcpMs > 0 && meta.lastTcpReachable !== false && tcpAge <= freshTcpTtlMs;
    if (disp.effectiveStatus === 'verified_ok' && disp.verifiedMs > 0 &&
      (verifiedAge <= freshVerifiedTtlMs || !tcpCurrent)) {
      const isFresh: boolean = verifiedAge <= freshVerifiedTtlMs;
      return {
        profileId: meta.profileId,
        name: meta.name,
        tier: isFresh ? 'fresh_verified' : 'stale_verified',
        latencyMs: disp.verifiedMs,
        checkedAtMs: verifiedTs,
        ageMs: verifiedAge,
        endToEndVerified: isFresh,
        selectable: isFresh,
        reasonCode: isFresh ? 'fresh_tunnel_verified' : 'stale_tunnel_verified'
      };
    }

    if (tcpCurrent || (disp.effectiveStatus === 'tcp_ok' && disp.tcpMs > 0)) {
      return {
        profileId: meta.profileId,
        name: meta.name,
        tier: tcpCurrent ? 'fresh_tcp_only' : 'stale_tcp_only',
        latencyMs: disp.tcpMs,
        checkedAtMs: tcpTs,
        ageMs: tcpAge,
        endToEndVerified: false,
        selectable: tcpCurrent,
        reasonCode: tcpCurrent ? 'fresh_tcp_port_only' : 'stale_tcp_port_only'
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

  /**
   * mini-box: protocol and transport metadata first, then `check` (the real planner) one node at a time. With a
   * scope (ProfileConfigManager.miniBoxCandidateScope over the same selection and rule pack `check` plans with),
   * a candidate that must exceed the exit limit is left out before anything is read or port-tested, and a scope
   * no candidate can meet stops the pick at once with its reason. Without one, as before.
   */
  public static miniBoxGate(check: SmartRunnableCheck, scope?: MiniBoxCandidateScope,
    locale: 'zh-Hans' | 'zh-Hant' | 'en' = 'en'): SmartRunnableGate {
    const gate: SmartRunnableGate = {
      metaFits: (meta: StoredProfileMeta): boolean => ProfileConfigManager.miniBoxMetaCompatible(meta),
      check: check
    };
    if (scope !== undefined && scope.known) {
      const known: MiniBoxCandidateScope = scope;
      gate.admits = (profileId: string): boolean => ProfileConfigManager.miniBoxScopeAdmits(known, profileId);
      gate.planRefusal = ProfileConfigManager.describeMiniBoxScope(known, locale);
    }
    return gate;
  }

  /**
   * The candidates a gate lets through before anything is read, in order (all of them without a gate): its
   * metadata check and its scope (admits).
   */
  public static metaFitting(candidates: Array<StoredProfileMeta>, gate: SmartRunnableGate | null): Array<StoredProfileMeta> {
    const out: Array<StoredProfileMeta> = [];
    for (let i = 0; i < candidates.length; i++) {
      if (gate === null || (gate.metaFits(candidates[i]) && SmartNodeSelector.gateAdmits(gate, candidates[i].profileId))) {
        out.push(candidates[i]);
      }
    }
    return out;
  }

  /**
   * Whether a gate's scope admits a candidate, by ID alone (true without a gate or a scope). The global pick,
   * the group pick's plan (before its tested share is cut) and the selection all ask this one predicate.
   */
  public static gateAdmits(gate: SmartRunnableGate | null, profileId: string): boolean {
    if (gate === null) {
      return true;
    }
    const admits: ((id: string) => boolean) | undefined = gate.admits;
    return admits === undefined || admits(profileId);
  }

  /**
   * selectBestNode for a core that cannot run every node (mini-box). Without a gate it is selectBestNode.
   * With one:
   * - metadata rules out clear misfits first: no parameter is read and no port is tested for them;
   * - the rest keep the usual order (evidence tier, then latency; the 15 ms hysteresis for the current node,
   *   the pin and dedicated bindings as before) and only the node that would be chosen is checked. A node
   *   refused on its own is dropped and the ranking runs again, so the fastest runnable node wins;
   * - a refusal of the plan itself stops at once (PLAN_REFUSED), and so does running out of candidates or
   *   reaching SMART_MAX_RUNNABLE_CHECKS (NONE_RUNNABLE): the caller keeps the current choice;
   * - `freshVerifiedOnly`: a winner the caller would not take (no fresh tunnel-verified record) is returned
   *   unchecked, so nothing is read for it;
   * - a refusal that names the only candidates still able to pass (SmartRunnableVerdict.onlyAmong) drops every
   *   other one before the next ranking, so a node further down (9th, 15th) is reached within the budget;
   *   `onlyAmong` carries what an earlier phase of the same pick established (decision.onlyAmong).
   */
  public static selectBestRunnableNode(
    candidates: Array<StoredProfileMeta>,
    currentSelectedId: string,
    pinnedCurrentNode: boolean,
    dedicatedBindingProfileIds: Array<string>,
    nowMs: number,
    gate: SmartRunnableGate | null,
    freshVerifiedOnly: boolean = false,
    probeStatuses?: Map<string, BatchLatencyItemStatus>,
    alreadyRejected: Array<string> = [],
    onlyAmong?: Array<string>
  ): SmartNodeSelectionDecision {
    if (gate === null) {
      return SmartNodeSelector.selectBestNode(candidates, currentSelectedId, pinnedCurrentNode,
        dedicatedBindingProfileIds, nowMs, probeStatuses);
    }
    const g: SmartRunnableGate = gate;
    // Known before anything is read: no candidate can run. Nothing is ranked, checked or tested; a pin still
    // answers first, as it always does.
    const planRefusal: string = g.planRefusal ?? '';
    if (planRefusal.length > 0) {
      const none: SmartNodeSelectionDecision = SmartNodeSelector.selectBestNode([], currentSelectedId, pinnedCurrentNode,
        dedicatedBindingProfileIds, nowMs, probeStatuses);
      if (none.blockedByPin) {
        return none;
      }
      none.checkedProfileIds = alreadyRejected.slice();
      none.ruledOutByMetaCount = 0;
      return SmartNodeSelector.refused(none, 'PLAN_REFUSED', planRefusal);
    }
    const fitting: Array<StoredProfileMeta> = candidates.filter((m: StoredProfileMeta): boolean => g.metaFits(m));
    let pool: Array<StoredProfileMeta> = fitting.filter(
      (m: StoredProfileMeta): boolean => SmartNodeSelector.gateAdmits(g, m.profileId));
    const ruledOut: number = candidates.length - fitting.length;
    // Left out by the scope (they must exceed the exit limit), not by their protocol: told apart on the page.
    const outsideLimit: number = fitting.length - pool.length;
    // A cached candidate rejected before the TCP batch still counts towards this pick's limit.
    // Never reuse a successful decision across a probe or a change to the session.
    const checked: Array<string> = alreadyRejected.slice();
    if (checked.length > 0) {
      pool = pool.filter((m: StoredProfileMeta): boolean => checked.indexOf(m.profileId) < 0);
    }
    let allowed: Array<string> | undefined = undefined;
    if (onlyAmong !== undefined) {
      const carried: Array<string> = onlyAmong.slice();
      allowed = carried;
      pool = pool.filter((m: StoredProfileMeta): boolean => carried.indexOf(m.profileId) >= 0);
    }
    let lastRefusal: string = '';
    while (true) {
      const d: SmartNodeSelectionDecision = SmartNodeSelector.selectBestNode(pool, currentSelectedId,
        pinnedCurrentNode, dedicatedBindingProfileIds, nowMs, probeStatuses);
      d.checkedProfileIds = checked.slice();
      d.ruledOutByMetaCount = ruledOut;
      if (outsideLimit > 0) {
        d.outsideLimitCount = outsideLimit;
      }
      if (allowed !== undefined) {
        d.onlyAmong = allowed.slice();
      }
      if (!d.ok) {
        if (!d.blockedByPin && (checked.length > 0 || (pool.length === 0 && candidates.length > 0))) {
          return SmartNodeSelector.refused(d, 'NONE_RUNNABLE', lastRefusal);
        }
        return d;
      }
      if (checked.length >= SMART_MAX_RUNNABLE_CHECKS) {
        return SmartNodeSelector.refused(d, 'NONE_RUNNABLE', lastRefusal);
      }
      if (freshVerifiedOnly && d.recommendedTier !== 'fresh_verified') {
        return d;
      }
      const id: string = d.recommendedProfileId;
      const verdict: SmartRunnableVerdict = { planRefused: false };
      checked.push(id);
      const reason: string = gate.check(id, verdict);
      d.checkedProfileIds = checked.slice();
      if (reason.length === 0) {
        return d;
      }
      if (verdict.planRefused) {
        return SmartNodeSelector.refused(d, 'PLAN_REFUSED', reason);
      }
      lastRefusal = reason;
      pool = pool.filter((m: StoredProfileMeta): boolean => m.profileId !== id);
      const only: Array<string> | undefined = verdict.onlyAmong;
      if (only !== undefined) {
        // The others would be refused the same way: none of them is ranked, checked or kept any more.
        const named: Array<string> = only.slice();
        const kept: Array<string> = allowed === undefined ? named
          : allowed.filter((x: string): boolean => named.indexOf(x) >= 0);
        allowed = kept;
        pool = pool.filter((m: StoredProfileMeta): boolean => kept.indexOf(m.profileId) >= 0);
      }
    }
  }

  private static refused(
    base: SmartNodeSelectionDecision,
    code: SmartNodeBlockedReason,
    reason: string
  ): SmartNodeSelectionDecision {
    const out: SmartNodeSelectionDecision = {
      ok: false,
      blockedByPin: false,
      blockedReasonCode: code,
      recommendedProfileId: '',
      recommendedProfileName: '',
      recommendedTier: 'untested',
      recommendedLatencyMs: -1,
      endToEndVerified: false,
      alreadyOptimal: false,
      needsTcpProbeIds: [],
      preservedDedicatedBindingCount: base.preservedDedicatedBindingCount,
      summaryCounts: base.summaryCounts,
      evaluations: base.evaluations,
      checkedProfileIds: base.checkedProfileIds,
      ruledOutByMetaCount: base.ruledOutByMetaCount,
      refusalReason: reason
    };
    if (base.onlyAmong !== undefined) {
      out.onlyAmong = base.onlyAmong;
    }
    if (base.outsideLimitCount !== undefined) {
      out.outsideLimitCount = base.outsideLimitCount;
    }
    return out;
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
    const gate: SmartRunnableGate | null = req.gate !== undefined ? req.gate : null;
    // A node the core cannot run is neither port-tested nor read: it could never be chosen. That covers its
    // protocol or transport and, with a scope, a node that must exceed the exit limit; a scope no node meets
    // leaves the pool empty and the selection below stops with the plan's reason, before any port test.
    const pool: Array<StoredProfileMeta> = SmartNodeSelector.metaFitting(req.candidates, gate);
    if (pool.length === 0) {
      return SmartNodeSelector.selectBestRunnableNode(req.candidates, req.currentSelectedId, false,
        req.dedicatedBindingProfileIds, now, gate);
    }

    // Debounce rapid repeated invocations unless the prior run was explicitly cancelled.
    if (
      this.running ||
      (!this.lastCancelled && this.lastStartAtMs > 0 && now >= this.lastStartAtMs && (now - this.lastStartAtMs) < this.debounceMs)
    ) {
      const base: SmartNodeSelectionDecision = SmartNodeSelector.selectBestNode(
        pool,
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
      pool,
      req.currentSelectedId,
      false,
      req.dedicatedBindingProfileIds,
      now
    );

    // A TCP measurement cannot displace an end-to-end verified winner. Validate the cached
    // candidates first. A node-only refusal can still leave untested candidates worth probing.
    let rejected: Array<string> = [];
    // What those checks established about the rest (SmartRunnableVerdict.onlyAmong): kept for this pick only.
    let onlyAmong: Array<string> | undefined = undefined;
    if (initialDecision.ok && initialDecision.recommendedTier === 'fresh_verified' &&
      ((req.preferVerifiedOnPick === true && req.isPhysicalOnline) || !req.probeIfNoFreshRecord)) {
      const cached: SmartNodeSelectionDecision = SmartNodeSelector.selectBestRunnableNode(
        pool, req.currentSelectedId, false, req.dedicatedBindingProfileIds, now, gate, req.probeIfNoFreshRecord);
      rejected = cached.checkedProfileIds ?? [];
      onlyAmong = cached.onlyAmong;
      if (!req.probeIfNoFreshRecord || (cached.ok && cached.recommendedTier === 'fresh_verified') ||
        cached.blockedReasonCode === 'PLAN_REFUSED' || rejected.length >= SMART_MAX_RUNNABLE_CHECKS) {
        this.lastStartAtMs = now;
        this.lastCancelled = false;
        return cached;
      }
    }

    if (!req.isPhysicalOnline) {
      // Offline: NEVER perform futile TCP dials; still return fresh verified cache if available, else OFFLINE.
      if (initialDecision.ok && initialDecision.recommendedTier === 'fresh_verified') {
        const offlinePick: SmartNodeSelectionDecision = SmartNodeSelector.selectBestRunnableNode(pool,
          req.currentSelectedId, false, req.dedicatedBindingProfileIds, now, gate);
        if (offlinePick.blockedReasonCode === 'PLAN_REFUSED' || offlinePick.blockedReasonCode === 'NONE_RUNNABLE' ||
          (offlinePick.ok && offlinePick.recommendedTier === 'fresh_verified')) {
          return offlinePick;
        }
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
      // A candidate a check already showed cannot pass is not port-tested: no socket for a node never chosen.
      if (onlyAmong !== undefined && onlyAmong.indexOf(ev.profileId) < 0) {
        continue;
      }
      const meta: StoredProfileMeta | undefined = pool[i];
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
      return SmartNodeSelector.selectBestRunnableNode(pool, req.currentSelectedId, false,
        req.dedicatedBindingProfileIds, now, gate, false, undefined, rejected, onlyAmong);
    }

    this.runSeq += 1;
    const myRunSeq: number = this.runSeq;
    this.running = true;
    this.lastStartAtMs = now;
    this.lastCancelled = false;

    const probeStatusMap: Map<string, BatchLatencyItemStatus> = new Map<string, BatchLatencyItemStatus>();
    const updatedMetas: Array<StoredProfileMeta> = [];
    for (let i = 0; i < pool.length; i++) {
      const m: StoredProfileMeta = pool[i];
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
    // The runnable checks (if any) run here, after the last await: nothing can change between a check
    // and the caller acting on its result.
    return SmartNodeSelector.selectBestRunnableNode(
      updatedMetas,
      req.currentSelectedId,
      false,
      req.dedicatedBindingProfileIds,
      this.nowFn(),
      gate,
      false,
      probeStatusMap,
      rejected,
      onlyAmong
    );
  }
}
