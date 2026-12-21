import type { JsonStorageBackend } from './FileStorageBackend';
import { LocaleManager } from './LocaleManager';
import type { LocalizedStringsBundle } from './LocaleManager';
import type { SmartRunnableCheck, SmartRunnableVerdict } from './SmartNodeSelector';

export const NODE_QUALITY_STORAGE_KEY: string = 'linkflow_node_quality_v1.json';
/** Real-channel results kept per node (newest first). */
export const NODE_QUALITY_MAX_SAMPLES: number = 8;
/** Nodes with a history; the least recently updated one is dropped first. */
export const NODE_QUALITY_MAX_NODES: number = 300;
/** Real-channel results older than this are not used as evidence. */
export const PICK_REAL_SAMPLE_FRESH_MS: number = 24 * 60 * 60 * 1000;
/** Nodes tested by one pick; the rest of a large group is skipped and the user is told. */
export const PICK_MAX_TESTED: number = 40;
export const PICK_MAX_TESTED_LOW_POWER: number = 12;
/** A challenger must be at least this much better (relative and absolute) to replace the current node. */
export const PICK_KEEP_RELATIVE: number = 0.2;
export const PICK_KEEP_ABSOLUTE_MS: number = 40;
/** Below this share of successful real-channel results a node counts as failing recently. */
export const PICK_MIN_SUCCESS_RATE: number = 0.5;

const NODE_QUALITY_FILE_VERSION: number = 1;
// A result stamped later than this past "now" comes from a wrong clock and is ignored.
const PICK_CLOCK_SKEW_MS: number = 60 * 1000;
// Added to the median latency for each failed share of the recent real-channel results.
const PICK_FAILURE_PENALTY_MS: number = 400;
// Real-channel results that show the node path is broken (only while the phone is online).
const QUALITY_FAILURE_E2E: Array<string> = ['TUNNEL_FAILURE', 'DNS_ERROR'];

/** One real end-to-end result through a node (never a TCP port check). */
export interface NodeQualitySample {
  atMs: number;
  ok: boolean;
  /** Real-channel round trip in ms when `ok`; -1 otherwise. */
  latencyMs: number;
}

/** The fields of an end-to-end check that matter for the history. */
export interface NodeQualityEvidenceInput {
  boundProfileId: string;
  /** An `EndToEndStatus` value. */
  status: string;
  latencyMs: number;
  checkedAtMs: number;
  independentEgressConfirmed: boolean;
  physicalOnline: boolean;
}

/** The last real-channel record saved with the node (`StoredProfileMeta` fields). */
export interface VerifiedRecordLike {
  lastVerifiedLatencyMs: number;
  lastVerifiedCheckedAtMs?: number;
  lastLatencyCheckedAtMs?: number;
  lastLatencySource?: string;
  lastLatencyReachable?: boolean | null;
}

interface NodeQualityEntry {
  profileId: string;
  samples: Array<NodeQualitySample>;
}

interface NodeQualityFile {
  clearedThroughMs?: number;
  version: number;
  entries: Array<NodeQualityEntry>;
}

/**
 * Bounded, persisted history of real-channel results per node. Only end-to-end checks that confirmed
 * the expected exit, or that failed while the phone was online, are kept. The history is advisory: when
 * a write fails the result stays in memory and is written with the next successful save.
 */
export class NodeQualityHistoryStore {
  private readonly storage: JsonStorageBackend;
  private clearedThroughMs: number = 0;
  // Least recently updated first.
  private entries: Array<NodeQualityEntry> = [];

  public constructor(storage: JsonStorageBackend) {
    this.storage = storage;
  }

  public load(): number {
    this.entries = [];
    const raw: string | null = this.storage.readText(NODE_QUALITY_STORAGE_KEY);
    if (raw === null || raw.trim().length === 0) {
      return 0;
    }
    let parsed: NodeQualityFile | null = null;
    try {
      parsed = JSON.parse(raw) as NodeQualityFile;
    } catch (_parseErr) {
      parsed = null;
    }
    if (parsed === null || typeof parsed !== 'object' || !Array.isArray(parsed.entries)) {
      return 0;
    }
    this.clearedThroughMs = parsed.clearedThroughMs !== undefined && Number.isFinite(parsed.clearedThroughMs)
      ? parsed.clearedThroughMs : 0;
    const seen: Set<string> = new Set<string>();
    for (let i = 0; i < parsed.entries.length; i++) {
      const entry: NodeQualityEntry = parsed.entries[i];
      if (entry === null || typeof entry !== 'object' || typeof entry.profileId !== 'string') {
        continue;
      }
      const id: string = entry.profileId.trim();
      if (id.length === 0 || seen.has(id) || !Array.isArray(entry.samples)) {
        continue;
      }
      const samples: Array<NodeQualitySample> = [];
      for (let j = 0; j < entry.samples.length; j++) {
        const s: NodeQualitySample | null = NodeQualityHistoryStore.cleanSample(entry.samples[j]);
        if (s !== null && s.atMs > this.clearedThroughMs && !NodeQualityHistoryStore.hasSampleAt(samples, s.atMs)) {
          samples.push(s);
        }
      }
      if (samples.length === 0) {
        continue;
      }
      NodeQualityHistoryStore.sortNewestFirst(samples);
      seen.add(id);
      this.entries.push({ profileId: id, samples: samples.slice(0, NODE_QUALITY_MAX_SAMPLES) });
    }
    if (this.entries.length > NODE_QUALITY_MAX_NODES) {
      this.entries = this.entries.slice(this.entries.length - NODE_QUALITY_MAX_NODES);
    }
    return this.entries.length;
  }

  // The UI can see the last verification on every state refresh, including after clearing.
  public clearHistory(nowMs: number = Date.now()): boolean {
    const file: NodeQualityFile = { version: NODE_QUALITY_FILE_VERSION, entries: [], clearedThroughMs: nowMs };
    if (!this.storage.writeTextAtomic(NODE_QUALITY_STORAGE_KEY, JSON.stringify(file))) {
      return false;
    }
    this.entries = [];
    this.clearedThroughMs = nowMs;
    return true;
  }

  public getTrackedCount(): number {
    return this.entries.length;
  }

  /** Copies, newest first. */
  public getSamples(profileId: string): Array<NodeQualitySample> {
    const entry: NodeQualityEntry | null = this.findEntry(profileId);
    if (entry === null) {
      return [];
    }
    return entry.samples.map((s: NodeQualitySample): NodeQualitySample => NodeQualityHistoryStore.copySample(s));
  }

  /** Adds one result; the same check (same time) is kept once. */
  public recordSample(profileId: string, sample: NodeQualitySample): boolean {
    const id: string = profileId.trim();
    const clean: NodeQualitySample | null = NodeQualityHistoryStore.cleanSample(sample);
    if (id.length === 0 || clean === null || clean.atMs <= this.clearedThroughMs) {
      return false;
    }
    let entry: NodeQualityEntry | null = this.findEntry(id);
    if (entry !== null && NodeQualityHistoryStore.hasSampleAt(entry.samples, clean.atMs)) {
      return false;
    }
    if (entry === null) {
      entry = { profileId: id, samples: [] };
    } else {
      this.entries.splice(this.entries.indexOf(entry), 1);
    }
    entry.samples.push(clean);
    NodeQualityHistoryStore.sortNewestFirst(entry.samples);
    if (entry.samples.length > NODE_QUALITY_MAX_SAMPLES) {
      entry.samples = entry.samples.slice(0, NODE_QUALITY_MAX_SAMPLES);
    }
    this.entries.push(entry);
    while (this.entries.length > NODE_QUALITY_MAX_NODES) {
      this.entries.shift();
    }
    this.persist();
    return true;
  }

  /**
   * Keeps a check that confirmed the expected exit (with a real round trip), or a tunnel/DNS failure
   * seen while the phone was online. Unconfirmed traffic, sample timeouts and unbound results are not
   * evidence about the node.
   */
  public recordFromEndToEnd(input: NodeQualityEvidenceInput): boolean {
    const id: string = input.boundProfileId.trim();
    if (id.length === 0 || !(input.checkedAtMs > 0)) {
      return false;
    }
    if (input.status === 'VERIFIED_EXPECTED_CHANNEL') {
      if (input.independentEgressConfirmed !== true || !(input.latencyMs > 0)) {
        return false;
      }
      return this.recordSample(id, { atMs: input.checkedAtMs, ok: true, latencyMs: input.latencyMs });
    }
    if (QUALITY_FAILURE_E2E.indexOf(input.status) >= 0 && input.physicalOnline) {
      return this.recordSample(id, { atMs: input.checkedAtMs, ok: false, latencyMs: -1 });
    }
    return false;
  }

  /** Drops nodes that no longer exist; writes only when something was removed. */
  public pruneMissing(existingIds: Array<string>): boolean {
    const keep: Set<string> = new Set<string>(existingIds);
    const before: number = this.entries.length;
    this.entries = this.entries.filter((e: NodeQualityEntry): boolean => keep.has(e.profileId));
    if (this.entries.length === before) {
      return false;
    }
    this.persist();
    return true;
  }

  private findEntry(profileId: string): NodeQualityEntry | null {
    for (let i = 0; i < this.entries.length; i++) {
      if (this.entries[i].profileId === profileId) {
        return this.entries[i];
      }
    }
    return null;
  }

  private persist(): boolean {
    const file: NodeQualityFile = { version: NODE_QUALITY_FILE_VERSION, entries: this.entries, clearedThroughMs: this.clearedThroughMs };
    return this.storage.writeTextAtomic(NODE_QUALITY_STORAGE_KEY, JSON.stringify(file));
  }

  private static cleanSample(raw: NodeQualitySample): NodeQualitySample | null {
    if (raw === null || typeof raw !== 'object') {
      return null;
    }
    if (typeof raw.atMs !== 'number' || !Number.isFinite(raw.atMs) || raw.atMs <= 0 || typeof raw.ok !== 'boolean') {
      return null;
    }
    if (raw.ok) {
      if (typeof raw.latencyMs !== 'number' || !Number.isFinite(raw.latencyMs) || raw.latencyMs <= 0) {
        return null;
      }
      return { atMs: Math.floor(raw.atMs), ok: true, latencyMs: Math.round(raw.latencyMs) };
    }
    return { atMs: Math.floor(raw.atMs), ok: false, latencyMs: -1 };
  }

  private static copySample(s: NodeQualitySample): NodeQualitySample {
    return { atMs: s.atMs, ok: s.ok, latencyMs: s.latencyMs };
  }

  private static hasSampleAt(samples: Array<NodeQualitySample>, atMs: number): boolean {
    for (let i = 0; i < samples.length; i++) {
      if (samples[i].atMs === atMs) {
        return true;
      }
    }
    return false;
  }

  private static sortNewestFirst(samples: Array<NodeQualitySample>): void {
    samples.sort((a: NodeQualitySample, b: NodeQualitySample): number => b.atMs - a.atMs);
  }
}

/**
 * - verified: the newest fresh real-channel result succeeded and at least half of them did;
 * - port_only: no fresh real-channel result; only this run's TCP port check is known;
 * - unverified: a UDP (QUIC) node, which a TCP port check cannot judge, with no fresh real-channel
 *   result: nothing is known either way, so it is never scored and never chosen on a guess;
 * - recent_failure: the port answers (or, for UDP nodes, no port is checked), but the real channel
 *   failed recently;
 * - unreachable: the port did not answer in this run (failed, timed out or not tested).
 */
export type FastestPickTier = 'verified' | 'port_only' | 'unverified' | 'recent_failure' | 'unreachable';

export interface FastestPickCandidateInput {
  profileId: string;
  /** This run's `BatchLatencyItemStatus`. */
  tcpStatus: string;
  tcpLatencyMs: number;
  realSamples: Array<NodeQualitySample>;
}

export interface FastestPickScore {
  profileId: string;
  tier: FastestPickTier;
  /** Lower is better; -1 when unreachable. Real-channel ms for `verified`, port ms otherwise. */
  scoreMs: number;
  tcpLatencyMs: number;
  verifiedMedianMs: number;
  jitterMs: number;
  successCount: number;
  sampleCount: number;
  newestRealSampleAtMs: number;
}

export type FastestPickReasonCode =
  | 'PICK_NO_CANDIDATES'
  | 'PICK_NO_REACHABLE'
  | 'PICK_NO_EVIDENCE'
  | 'PICK_ALREADY_BEST'
  | 'PICK_KEEP_CLOSE'
  | 'PICK_KEEP_NO_BETTER'
  | 'PICK_SWITCH_FASTER'
  | 'PICK_SWITCH_VERIFIED'
  | 'PICK_SWITCH_CURRENT_DOWN'
  | 'PICK_SWITCH_OUTSIDE_GROUP'
  | 'PICK_SWITCH_PORT_ONLY';

export type FastestPickAction = 'none' | 'keep' | 'switch';

export interface FastestPickDecision {
  action: FastestPickAction;
  /** Set only for `switch`; always a node of the tested group. */
  targetProfileId: string;
  currentProfileId: string;
  reasonCode: FastestPickReasonCode;
  /** The chosen node has fresh real-channel evidence (an open port alone never counts). */
  targetVerified: boolean;
  targetScoreMs: number;
  currentScoreMs: number;
  bestScoreMs: number;
  testedCount: number;
  reachableCount: number;
  ranked: Array<FastestPickScore>;
}

/** decide() for a core that cannot run every node (mini-box). */
export interface FastestRunnableDecision {
  /** Action 'none' when the plan was refused or nothing runnable was left. */
  decision: FastestPickDecision;
  /** Nodes checked on demand, in the order they came up. */
  checkedProfileIds: Array<string>;
  /** The connection plan itself was refused: no node of the group can run with it. */
  planRefused: boolean;
  /** Every node the decision could end on was refused, or the check cap was reached. */
  noneRunnable: boolean;
  /** The plan refusal, or the last node refusal. */
  refusalReason: string;
  /** Set when a check named the only nodes still able to pass (SmartRunnableVerdict.onlyAmong). */
  onlyAmong?: Array<string>;
}

export interface FastestPickTestPlan {
  /** Nodes to test, likely winners first. */
  ids: Array<string>;
  totalInGroup: number;
  skippedCount: number;
  cap: number;
}

/** What a finished run is checked against before its result may change anything. */
export interface FastestPickRunSnapshot {
  runToken: number;
  selectedProfileId: string;
  /** Bumps on network events, session starts/stops and node switches. */
  connectionEpoch: number;
  physicalOnline: boolean;
}

export type FastestPickAbortCode =
  | ''
  | 'PICK_ABORT_SUPERSEDED'
  | 'PICK_ABORT_CANCELLED'
  | 'PICK_ABORT_OFFLINE'
  | 'PICK_ABORT_MANUAL_SWITCH'
  | 'PICK_ABORT_NETWORK_CHANGED';

function tierRank(tier: FastestPickTier): number {
  if (tier === 'verified') {
    return 0;
  }
  if (tier === 'port_only') {
    return 1;
  }
  if (tier === 'unverified') {
    return 2;
  }
  if (tier === 'recent_failure') {
    return 3;
  }
  return 4;
}

/** Within one tier, a node without a score (-1) sorts after every scored one. */
function comparableScore(scoreMs: number): number {
  return scoreMs >= 0 ? scoreMs : Number.MAX_SAFE_INTEGER;
}

/**
 * Picks the best node of a group the user chose, only when the user asks. Evidence order: fresh
 * real-channel results first, then this run's port check (labelled unverified). The current node is
 * kept unless the challenger is clearly better.
 */
export class FastestNodePicker {
  /** History plus the last real-channel record saved with the node, without counting it twice. */
  public static mergeRealSamples(
    history: Array<NodeQualitySample>,
    meta: VerifiedRecordLike | null
  ): Array<NodeQualitySample> {
    const out: Array<NodeQualitySample> = history.map((s: NodeQualitySample): NodeQualitySample => {
      return { atMs: s.atMs, ok: s.ok, latencyMs: s.latencyMs };
    });
    if (meta === null || meta.lastLatencySource !== 'tunnel_verified') {
      return out;
    }
    const verTs: number = meta.lastVerifiedCheckedAtMs !== undefined && meta.lastVerifiedCheckedAtMs > 0
      ? meta.lastVerifiedCheckedAtMs
      : (meta.lastLatencyCheckedAtMs !== undefined ? meta.lastLatencyCheckedAtMs : 0);
    if (!(verTs > 0)) {
      return out;
    }
    for (let i = 0; i < out.length; i++) {
      if (out[i].atMs === verTs) {
        return out;
      }
    }
    if (meta.lastVerifiedLatencyMs > 0 && meta.lastLatencyReachable !== false) {
      out.push({ atMs: verTs, ok: true, latencyMs: Math.round(meta.lastVerifiedLatencyMs) });
    } else if (meta.lastLatencyReachable === false) {
      out.push({ atMs: verTs, ok: false, latencyMs: -1 });
    }
    return out;
  }

  public static hasFreshRealEvidence(samples: Array<NodeQualitySample>, nowMs: number): boolean {
    const fresh: Array<NodeQualitySample> = FastestNodePicker.freshSamples(samples, nowMs);
    for (let i = 0; i < fresh.length; i++) {
      if (fresh[i].ok) {
        return true;
      }
    }
    return false;
  }

  public static scoreCandidate(input: FastestPickCandidateInput, nowMs: number): FastestPickScore {
    const tcpOk: boolean = input.tcpStatus === 'tcp_reachable' && input.tcpLatencyMs > 0;
    // UDP (QUIC) nodes are not port-checked: only real-channel results can say anything about them.
    const portNotApplicable: boolean = input.tcpStatus === 'not_applicable';
    const tcpMs: number = tcpOk ? Math.round(input.tcpLatencyMs) : -1;
    const fresh: Array<NodeQualitySample> = FastestNodePicker.freshSamples(input.realSamples, nowMs);
    const okLatencies: Array<number> = [];
    let successCount: number = 0;
    for (let i = 0; i < fresh.length; i++) {
      if (fresh[i].ok) {
        successCount += 1;
        if (fresh[i].latencyMs > 0) {
          okLatencies.push(fresh[i].latencyMs);
        }
      }
    }
    okLatencies.sort((a: number, b: number): number => a - b);
    const median: number = FastestNodePicker.median(okLatencies);
    const jitter: number = okLatencies.length >= 2 ? okLatencies[okLatencies.length - 1] - okLatencies[0] : 0;
    const base: FastestPickScore = {
      profileId: input.profileId,
      tier: 'unreachable',
      scoreMs: -1,
      tcpLatencyMs: tcpMs,
      verifiedMedianMs: median,
      jitterMs: jitter,
      successCount: successCount,
      sampleCount: fresh.length,
      newestRealSampleAtMs: fresh.length > 0 ? fresh[0].atMs : 0
    };
    if (!tcpOk && !portNotApplicable) {
      return base;
    }
    if (fresh.length === 0) {
      if (portNotApplicable) {
        // Nothing is known either way: no tier above "unknown", no score.
        base.tier = 'unverified';
        return base;
      }
      base.tier = 'port_only';
      base.scoreMs = tcpMs;
      return base;
    }
    const rate: number = successCount / fresh.length;
    if (!fresh[0].ok || rate < PICK_MIN_SUCCESS_RATE || okLatencies.length === 0) {
      base.tier = 'recent_failure';
      base.scoreMs = tcpMs;
      return base;
    }
    base.tier = 'verified';
    base.scoreMs = Math.round(median + jitter * 0.5 + (1 - rate) * PICK_FAILURE_PENALTY_MS);
    return base;
  }

  /** Best first; the first entry of a repeated node is used. */
  public static rank(inputs: Array<FastestPickCandidateInput>, nowMs: number): Array<FastestPickScore> {
    const seen: Set<string> = new Set<string>();
    const scored: Array<FastestPickScore> = [];
    const order: Map<string, number> = new Map<string, number>();
    for (let i = 0; i < inputs.length; i++) {
      const id: string = inputs[i].profileId;
      if (id.length === 0 || seen.has(id)) {
        continue;
      }
      seen.add(id);
      order.set(id, scored.length);
      scored.push(FastestNodePicker.scoreCandidate(inputs[i], nowMs));
    }
    scored.sort((a: FastestPickScore, b: FastestPickScore): number => {
      const t: number = tierRank(a.tier) - tierRank(b.tier);
      if (t !== 0) {
        return t;
      }
      const sa: number = comparableScore(a.scoreMs);
      const sb: number = comparableScore(b.scoreMs);
      if (sa !== sb) {
        return sa - sb;
      }
      const ta: number = a.tcpLatencyMs > 0 ? a.tcpLatencyMs : Number.MAX_SAFE_INTEGER;
      const tb: number = b.tcpLatencyMs > 0 ? b.tcpLatencyMs : Number.MAX_SAFE_INTEGER;
      if (ta !== tb) {
        return ta - tb;
      }
      return (order.get(a.profileId) ?? 0) - (order.get(b.profileId) ?? 0);
    });
    return scored;
  }

  public static decide(
    inputs: Array<FastestPickCandidateInput>,
    currentProfileId: string,
    nowMs: number
  ): FastestPickDecision {
    const ranked: Array<FastestPickScore> = FastestNodePicker.rank(inputs, nowMs);
    let reachable: number = 0;
    for (let i = 0; i < ranked.length; i++) {
      // A UDP node counts only on real-channel success; it had no port to answer.
      if (ranked[i].tier === 'verified' || ranked[i].tcpLatencyMs > 0) {
        reachable += 1;
      }
    }
    const out: FastestPickDecision = {
      action: 'none',
      targetProfileId: '',
      currentProfileId: currentProfileId,
      reasonCode: 'PICK_NO_CANDIDATES',
      targetVerified: false,
      targetScoreMs: -1,
      currentScoreMs: -1,
      bestScoreMs: -1,
      testedCount: ranked.length,
      reachableCount: reachable,
      ranked: ranked
    };
    if (ranked.length === 0) {
      return out;
    }
    const best: FastestPickScore = ranked[0];
    if (best.tier === 'unreachable') {
      out.reasonCode = 'PICK_NO_REACHABLE';
      return out;
    }
    if (best.tier === 'unverified') {
      // Only nodes nothing is known about (UDP without a real-channel result) or nodes that failed:
      // choosing among them would be a guess.
      out.reasonCode = 'PICK_NO_EVIDENCE';
      return out;
    }
    out.bestScoreMs = best.scoreMs;
    let cur: FastestPickScore | null = null;
    for (let i = 0; i < ranked.length; i++) {
      if (ranked[i].profileId === currentProfileId) {
        cur = ranked[i];
        break;
      }
    }
    if (currentProfileId.length === 0 || cur === null) {
      return FastestNodePicker.toSwitch(out, best, 'PICK_SWITCH_OUTSIDE_GROUP');
    }
    out.currentScoreMs = cur.scoreMs;
    if (best.profileId === cur.profileId) {
      out.action = 'keep';
      out.reasonCode = 'PICK_ALREADY_BEST';
      return out;
    }
    if (cur.tier === 'unverified') {
      // Nothing speaks against the current UDP node; an open port elsewhere is no reason to leave it,
      // only real-channel evidence is.
      if (best.tier === 'verified') {
        return FastestNodePicker.toSwitch(out, best, 'PICK_SWITCH_VERIFIED');
      }
      out.action = 'keep';
      out.reasonCode = 'PICK_KEEP_NO_BETTER';
      return out;
    }
    if (cur.tier === 'unreachable' || cur.tier === 'recent_failure') {
      if (tierRank(best.tier) < tierRank(cur.tier)) {
        return FastestNodePicker.toSwitch(out, best, 'PICK_SWITCH_CURRENT_DOWN');
      }
      // Every node that answers also failed recently: none is more reliable than the current one.
      out.action = 'keep';
      out.reasonCode = 'PICK_KEEP_NO_BETTER';
      return out;
    }
    if (tierRank(best.tier) < tierRank(cur.tier)) {
      return FastestNodePicker.toSwitch(out, best, 'PICK_SWITCH_VERIFIED');
    }
    const gain: number = cur.scoreMs - best.scoreMs;
    if (gain >= PICK_KEEP_ABSOLUTE_MS && gain >= cur.scoreMs * PICK_KEEP_RELATIVE) {
      return FastestNodePicker.toSwitch(out, best, best.tier === 'verified' ? 'PICK_SWITCH_FASTER' : 'PICK_SWITCH_PORT_ONLY');
    }
    out.action = 'keep';
    out.reasonCode = 'PICK_KEEP_CLOSE';
    return out;
  }

  /**
   * decide() for a core that cannot run every node. The node a decision ends on (the switch target, or the
   * current node it keeps) is checked when it comes up, never the whole group: one refused on its own is
   * dropped and the group decided again, with the same tiers and keep margins, so the best runnable node
   * wins; a refusal of the plan itself stops at once. At most `maxChecks` checks. A refusal that names the
   * only nodes still able to pass (SmartRunnableVerdict.onlyAmong) drops the rest of the group at once; the
   * current node among them counts as refused.
   */
  public static decideRunnable(
    inputs: Array<FastestPickCandidateInput>,
    currentProfileId: string,
    nowMs: number,
    check: SmartRunnableCheck,
    maxChecks: number
  ): FastestRunnableDecision {
    let pool: Array<FastestPickCandidateInput> = inputs.slice();
    const checked: Array<string> = [];
    let lastRefusal: string = '';
    let currentRefused: boolean = false;
    let narrowed: Array<string> | undefined = undefined;
    const finish = (r: FastestRunnableDecision): FastestRunnableDecision => {
      if (narrowed !== undefined) {
        r.onlyAmong = narrowed.slice();
      }
      return r;
    };
    while (true) {
      const d: FastestPickDecision = FastestNodePicker.decide(pool, currentProfileId, nowMs);
      const endId: string = d.action === 'switch' ? d.targetProfileId : (d.action === 'keep' ? d.currentProfileId : '');
      if (endId.length === 0) {
        return finish({
          decision: d, checkedProfileIds: checked, planRefused: false, noneRunnable: checked.length > 0,
          refusalReason: lastRefusal
        });
      }
      if (checked.length >= maxChecks) {
        return finish({
          decision: FastestNodePicker.noneOf(d), checkedProfileIds: checked, planRefused: false, noneRunnable: true,
          refusalReason: lastRefusal
        });
      }
      const verdict: SmartRunnableVerdict = { planRefused: false };
      checked.push(endId);
      const reason: string = check(endId, verdict);
      if (reason.length === 0) {
        if (currentRefused && d.action === 'switch' && d.reasonCode === 'PICK_SWITCH_OUTSIDE_GROUP') {
          // The current node is in the group but cannot run: say so, not "outside the group".
          d.reasonCode = 'PICK_SWITCH_CURRENT_DOWN';
        }
        return finish({ decision: d, checkedProfileIds: checked, planRefused: false, noneRunnable: false, refusalReason: '' });
      }
      if (verdict.planRefused) {
        return finish({
          decision: FastestNodePicker.noneOf(d), checkedProfileIds: checked, planRefused: true, noneRunnable: false,
          refusalReason: reason
        });
      }
      lastRefusal = reason;
      if (endId === currentProfileId) {
        currentRefused = true;
      }
      pool = pool.filter((c: FastestPickCandidateInput): boolean => c.profileId !== endId);
      const only: Array<string> | undefined = verdict.onlyAmong;
      if (only !== undefined) {
        // The others would be refused the same way: they are not decided on or checked any more.
        const kept: Array<string> = only.slice();
        narrowed = kept;
        if (kept.indexOf(currentProfileId) < 0 &&
          pool.some((c: FastestPickCandidateInput): boolean => c.profileId === currentProfileId)) {
          currentRefused = true;
        }
        pool = pool.filter((c: FastestPickCandidateInput): boolean => kept.indexOf(c.profileId) >= 0);
      }
    }
  }

  private static noneOf(d: FastestPickDecision): FastestPickDecision {
    return {
      action: 'none',
      targetProfileId: '',
      currentProfileId: d.currentProfileId,
      reasonCode: 'PICK_NO_CANDIDATES',
      targetVerified: false,
      targetScoreMs: -1,
      currentScoreMs: d.currentScoreMs,
      bestScoreMs: d.bestScoreMs,
      testedCount: d.testedCount,
      reachableCount: d.reachableCount,
      ranked: d.ranked
    };
  }

  /**
   * Which nodes of the group one pick tests: only saved nodes of the group, each once; the current
   * node, nodes with fresh real-channel evidence and favourites first; bounded, tighter in power saving.
   */
  public static planCandidates(
    groupIds: Array<string>,
    currentProfileId: string,
    exists: (profileId: string) => boolean,
    hasFreshEvidence: (profileId: string) => boolean,
    isFavorite: (profileId: string) => boolean,
    lowPower: boolean
  ): FastestPickTestPlan {
    const unique: Array<string> = [];
    const seen: Set<string> = new Set<string>();
    for (let i = 0; i < groupIds.length; i++) {
      const id: string = groupIds[i].trim();
      if (id.length === 0 || seen.has(id) || !exists(id)) {
        continue;
      }
      seen.add(id);
      unique.push(id);
    }
    const first: Array<string> = [];
    const evidence: Array<string> = [];
    const favorites: Array<string> = [];
    const rest: Array<string> = [];
    for (let i = 0; i < unique.length; i++) {
      const id: string = unique[i];
      if (id === currentProfileId) {
        first.push(id);
      } else if (hasFreshEvidence(id)) {
        evidence.push(id);
      } else if (isFavorite(id)) {
        favorites.push(id);
      } else {
        rest.push(id);
      }
    }
    const cap: number = lowPower ? PICK_MAX_TESTED_LOW_POWER : PICK_MAX_TESTED;
    const ordered: Array<string> = first.concat(evidence, favorites, rest);
    const ids: Array<string> = ordered.slice(0, cap);
    return { ids: ids, totalInGroup: unique.length, skippedCount: unique.length - ids.length, cap: cap };
  }

  public static checkRunStillValid(
    start: FastestPickRunSnapshot,
    now: FastestPickRunSnapshot,
    cancelled: boolean
  ): FastestPickAbortCode {
    if (now.runToken !== start.runToken) {
      return 'PICK_ABORT_SUPERSEDED';
    }
    if (cancelled) {
      return 'PICK_ABORT_CANCELLED';
    }
    if (!now.physicalOnline) {
      return 'PICK_ABORT_OFFLINE';
    }
    if (now.selectedProfileId !== start.selectedProfileId) {
      return 'PICK_ABORT_MANUAL_SWITCH';
    }
    if (now.connectionEpoch !== start.connectionEpoch) {
      return 'PICK_ABORT_NETWORK_CHANGED';
    }
    return '';
  }

  /** Empty for a superseded run: a newer pick owns the message. */
  public static describeAbort(code: FastestPickAbortCode, bundle: LocalizedStringsBundle): string {
    if (code === 'PICK_ABORT_CANCELLED') {
      return bundle.smartPickCancelled;
    }
    if (code === 'PICK_ABORT_OFFLINE') {
      return bundle.smartPickAbortOffline;
    }
    if (code === 'PICK_ABORT_MANUAL_SWITCH') {
      return bundle.smartPickAbortManual;
    }
    if (code === 'PICK_ABORT_NETWORK_CHANGED') {
      return bundle.smartPickAbortNetwork;
    }
    return '';
  }

  public static describePlanCap(plan: FastestPickTestPlan, bundle: LocalizedStringsBundle): string {
    if (plan.skippedCount <= 0) {
      return '';
    }
    return LocaleManager.fillTemplate(
      bundle.smartPickCapped,
      ['total', 'n'],
      [String(plan.totalInGroup), String(plan.ids.length)]
    );
  }

  /** `sessionActive` false: nothing was connected, only the selection changed. */
  public static describeDecision(
    decision: FastestPickDecision,
    nameOf: (profileId: string) => string,
    bundle: LocalizedStringsBundle,
    sessionActive: boolean
  ): string {
    const fill = (template: string, names: Array<string>, values: Array<string>): string =>
      LocaleManager.fillTemplate(template, names, values);
    const label = (id: string): string => {
      const n: string = nameOf(id);
      return n.length > 0 ? n : '—';
    };
    if (decision.action === 'none') {
      if (decision.reasonCode === 'PICK_NO_EVIDENCE') {
        return bundle.smartPickNoEvidence;
      }
      return decision.reasonCode === 'PICK_NO_REACHABLE' ? bundle.smartPickNoReachable : bundle.smartPickNoCandidates;
    }
    if (decision.action === 'keep') {
      const cur: string = label(decision.currentProfileId);
      if (decision.reasonCode === 'PICK_KEEP_CLOSE') {
        return fill(
          bundle.smartPickKeepClose,
          ['name', 'cur', 'best'],
          [cur, String(decision.currentScoreMs), String(decision.bestScoreMs)]
        );
      }
      if (decision.reasonCode === 'PICK_KEEP_NO_BETTER') {
        return fill(bundle.smartPickKeepNoBetter, ['name'], [cur]);
      }
      return fill(bundle.smartPickAlreadyBest, ['name'], [cur]);
    }
    const target: string = label(decision.targetProfileId);
    let targetMs: string = String(decision.targetScoreMs);
    for (let i = 0; i < decision.ranked.length; i++) {
      if (decision.ranked[i].profileId === decision.targetProfileId) {
        const s: FastestPickScore = decision.ranked[i];
        targetMs = String(s.tier === 'verified' ? s.verifiedMedianMs : s.tcpLatencyMs);
        break;
      }
    }
    let text: string;
    if (decision.reasonCode === 'PICK_SWITCH_FASTER') {
      text = fill(bundle.smartPickSwitchFaster, ['name', 'ms'], [target, targetMs]);
    } else if (decision.reasonCode === 'PICK_SWITCH_VERIFIED') {
      text = fill(bundle.smartPickSwitchVerified, ['name'], [target]);
    } else if (decision.reasonCode === 'PICK_SWITCH_CURRENT_DOWN') {
      text = fill(bundle.smartPickSwitchCurrentDown, ['name'], [target]);
    } else if (decision.reasonCode === 'PICK_SWITCH_PORT_ONLY') {
      text = fill(bundle.smartPickSwitchPortOnly, ['name', 'ms'], [target, targetMs]);
    } else {
      text = fill(bundle.smartPickSwitchOutsideGroup, ['name'], [target]);
    }
    if (!decision.targetVerified && decision.reasonCode !== 'PICK_SWITCH_PORT_ONLY') {
      text = `${text} ${bundle.smartPickUnverifiedNote}`;
    }
    if (!sessionActive) {
      text = `${text} ${bundle.smartPickSelectedOnly}`;
    }
    return text;
  }

  private static toSwitch(
    out: FastestPickDecision,
    best: FastestPickScore,
    reason: FastestPickReasonCode
  ): FastestPickDecision {
    out.action = 'switch';
    out.targetProfileId = best.profileId;
    out.reasonCode = reason;
    out.targetVerified = best.tier === 'verified';
    out.targetScoreMs = best.scoreMs;
    return out;
  }

  private static freshSamples(samples: Array<NodeQualitySample>, nowMs: number): Array<NodeQualitySample> {
    const out: Array<NodeQualitySample> = [];
    for (let i = 0; i < samples.length; i++) {
      const s: NodeQualitySample = samples[i];
      if (!(s.atMs > 0) || s.atMs > nowMs + PICK_CLOCK_SKEW_MS || nowMs - s.atMs > PICK_REAL_SAMPLE_FRESH_MS) {
        continue;
      }
      out.push(s);
    }
    out.sort((a: NodeQualitySample, b: NodeQualitySample): number => b.atMs - a.atMs);
    return out;
  }

  private static median(sortedAsc: Array<number>): number {
    if (sortedAsc.length === 0) {
      return -1;
    }
    const mid: number = Math.floor(sortedAsc.length / 2);
    if (sortedAsc.length % 2 === 1) {
      return sortedAsc[mid];
    }
    return Math.round((sortedAsc[mid - 1] + sortedAsc[mid]) / 2);
  }
}
