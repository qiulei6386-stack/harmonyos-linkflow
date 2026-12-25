import type { JsonStorageBackend } from './FileStorageBackend';
import { LocaleManager } from './LocaleManager';
import type { LocalizedStringsBundle } from './LocaleManager';

export const NODE_FAILOVER_STORAGE_KEY: string = 'linkflow_node_failover_v1.json';
/** Distinct failed checks on the same node, while online, before a switch. */
export const FAILOVER_FAILURE_THRESHOLD: number = 3;
/** Cooldown after a switch; doubles for each further switch inside the window. */
export const FAILOVER_BASE_COOLDOWN_MS: number = 3 * 60 * 1000;
export const FAILOVER_MAX_COOLDOWN_MS: number = 30 * 60 * 1000;
export const FAILOVER_WINDOW_MS: number = 30 * 60 * 1000;
export const FAILOVER_MAX_SWITCHES_PER_WINDOW: number = 3;
/** A node that was just left, or that failed as a backup, is not chosen again for this long. */
export const FAILOVER_CANDIDATE_RETRY_AFTER_MS: number = 15 * 60 * 1000;
export const FAILOVER_MAX_CANDIDATES: number = 8;

// End-to-end results that say the node path is broken (only counted while the phone is online).
const NODE_FAILURE_E2E: Array<string> = ['TUNNEL_FAILURE', 'VERIFY_SAMPLE_TIMEOUT', 'DNS_ERROR'];
// Results that show traffic really passes through the node.
const NODE_HEALTHY_E2E: Array<string> = ['VERIFIED_EXPECTED_CHANNEL', 'TRAFFIC_OBSERVED_EGRESS_UNCONFIRMED'];
// The bounded same-node recovery (outbound reset, core restart, tunnel rebuild) gave up on this node.
const SAME_NODE_RECOVERY_EXHAUSTED_CODES: Array<string> = ['ERR_RECOVERY_TERMINAL_L4'];
// Only the user can resolve these; nothing may restart on its own afterwards.
const NEEDS_USER_CODES: Array<string> = ['AUTH_DENIED', 'USER_CANCELLED'];
// An end-to-end "offline" result older than this no longer outweighs a live "online" network state.
const OFFLINE_EVIDENCE_MAX_AGE_MS: number = 2 * 60 * 1000;

export interface NodeFailoverSettings {
  enabled: boolean;
  /** Backup nodes in the order the user wants them tried. Nothing outside this list is ever used. */
  candidateProfileIds: Array<string>;
  /** Keep the current node: automatic switching is paused. */
  pinned: boolean;
}

export type NodeFailoverSettingsErrorCode =
  | ''
  | 'ERR_FAILOVER_NEEDS_CANDIDATE'
  | 'ERR_FAILOVER_CANNOT_ADD_CURRENT'
  | 'ERR_FAILOVER_PERSIST'
  | 'ERR_FAILOVER_TOO_MANY'
  | 'ERR_FAILOVER_UNKNOWN_NODE';

export type NodeFailoverDisabledReasonCode = '' | 'NO_BACKUP_CANDIDATE' | 'ONLY_CURRENT_PRIMARY';

export interface NodeFailoverSwitchEligibility {
  canEnable: boolean;
  usableCandidateIds: Array<string>;
  usableCandidateCount: number;
  hasOtherNodesToAdd: boolean;
  reasonCode: NodeFailoverDisabledReasonCode;
}

export interface NodeFailoverSaveResult {
  ok: boolean;
  errorCode: NodeFailoverSettingsErrorCode;
  /** True when reconciling/removing candidates automatically turned failover off to match storage. */
  autoDisabled?: boolean;
  /** What is really stored after the call. */
  settings: NodeFailoverSettings;
}

export type NodeFailoverReasonCode =
  | 'DISABLED'
  | 'PINNED'
  | 'STOPPED'
  | 'NOT_CONNECTED'
  | 'NEEDS_USER'
  | 'OFFLINE'
  | 'HEALTHY'
  | 'WATCHING'
  | 'SAME_NODE_RECOVERY'
  | 'NOT_NODE_FAILURE'
  | 'SWITCH_IN_FLIGHT'
  | 'COOLDOWN'
  | 'NO_CANDIDATE'
  | 'EXHAUSTED'
  | 'PAUSED_NEED_REVIEW'
  | 'CORE_DECIDES'
  | 'SWITCH_REPEATED_FAILURES'
  | 'SWITCH_RECOVERY_EXHAUSTED'
  | 'SWITCH_NO_CONNECTION'
  | 'SWITCH_NO_ANSWER';

export type NodeFailoverAction = 'none' | 'switch';

/** One observation of the primary node, built from the existing state sync (no extra probe). */
export interface NodeFailoverSample {
  activeProfileId: string;
  /** A `ConnectionState` value. */
  connectionState: string;
  errorCode: string;
  physicalOnline: boolean;
  /** An `EndToEndStatus` value. */
  endToEndStatus: string;
  endToEndCheckedAtMs: number;
  /** The node the end-to-end result was taken on, when known; a result about another node is ignored. */
  endToEndBoundProfileId?: string;
  /** The connection carries backups, and its core changes to them by itself: nothing else may while it is up. */
  coreHasBackups?: boolean;
}

export interface NodeFailoverDecision {
  action: NodeFailoverAction;
  /** Set only for `switch`; always one of the user's backup nodes. */
  targetProfileId: string;
  reasonCode: NodeFailoverReasonCode;
  consecutiveFailures: number;
  nextEligibleAtMs: number;
}

export interface NodeFailoverSwitchRecord {
  atMs: number;
  fromProfileId: string;
  toProfileId: string;
  actualSelectedProfileId?: string;
  reasonCode: NodeFailoverReasonCode;
  ok: boolean;
  errorCode: string;
}

export interface NodeFailoverStatus {
  enabled: boolean;
  pinned: boolean;
  candidateCount: number;
  stateCode: NodeFailoverReasonCode;
  consecutiveFailures: number;
  threshold: number;
  nextEligibleAtMs: number;
  autoStopped: boolean;
  lastSwitch: NodeFailoverSwitchRecord | null;
}

interface PendingSwitch {
  token: number;
  fromProfileId: string;
  toProfileId: string;
  reasonCode: NodeFailoverReasonCode;
}

interface FailedNodeMark {
  profileId: string;
  atMs: number;
}

/**
 * Persisted on/off switch, backup list (ordered) and pin. Every change is written at once; a failed
 * write restores the previous values so memory never differs from disk.
 */
export class NodeFailoverSettingsStore {
  private readonly storage: JsonStorageBackend;
  private settings: NodeFailoverSettings = NodeFailoverPolicy.defaultSettings();

  public constructor(storage: JsonStorageBackend) {
    this.storage = storage;
  }

  public load(): NodeFailoverSettings {
    let parsed: NodeFailoverSettings | null = null;
    const raw: string | null = this.storage.readText(NODE_FAILOVER_STORAGE_KEY);
    if (raw !== null && raw.trim().length > 0) {
      try {
        parsed = JSON.parse(raw) as NodeFailoverSettings;
      } catch (_parseErr) {
        parsed = null;
      }
    }
    this.settings = NodeFailoverPolicy.sanitizeSettings(parsed);
    return this.getSettings();
  }

  public getSettings(): NodeFailoverSettings {
    return NodeFailoverPolicy.copySettings(this.settings);
  }

  public setEnabled(
    enabled: boolean,
    currentPrimaryProfileId?: string,
    availableProfileIds?: Array<string>
  ): NodeFailoverSaveResult {
    if (enabled) {
      if (currentPrimaryProfileId !== undefined || availableProfileIds !== undefined) {
        const primary: string = currentPrimaryProfileId !== undefined ? currentPrimaryProfileId.trim() : '';
        const avail: Array<string> = availableProfileIds !== undefined
          ? availableProfileIds
          : this.settings.candidateProfileIds;
        const elig: NodeFailoverSwitchEligibility = NodeFailoverPolicy.evaluateSwitchEligibility(
          this.settings,
          primary,
          avail
        );
        if (!elig.canEnable) {
          return this.result(false, 'ERR_FAILOVER_NEEDS_CANDIDATE');
        }
      } else if (this.settings.candidateProfileIds.length === 0) {
        return this.result(false, 'ERR_FAILOVER_NEEDS_CANDIDATE');
      }
    }
    const next: NodeFailoverSettings = NodeFailoverPolicy.copySettings(this.settings);
    next.enabled = enabled;
    return this.commit(next);
  }

  public addCandidate(profileId: string, currentPrimaryProfileId?: string): NodeFailoverSaveResult {
    const id: string = profileId.trim();
    if (id.length === 0) {
      return this.result(false, 'ERR_FAILOVER_UNKNOWN_NODE');
    }
    const primary: string = currentPrimaryProfileId !== undefined ? currentPrimaryProfileId.trim() : '';
    if (primary.length > 0 && id === primary) {
      return this.result(false, 'ERR_FAILOVER_CANNOT_ADD_CURRENT');
    }
    if (this.settings.candidateProfileIds.indexOf(id) >= 0) {
      return this.result(true, '');
    }
    if (this.settings.candidateProfileIds.length >= FAILOVER_MAX_CANDIDATES) {
      return this.result(false, 'ERR_FAILOVER_TOO_MANY');
    }
    const next: NodeFailoverSettings = NodeFailoverPolicy.copySettings(this.settings);
    next.candidateProfileIds.push(id);
    return this.commit(next);
  }

  /** Removing the last usable backup also turns the feature off: it can never be on with nothing to use. */
  public removeCandidate(profileId: string, currentPrimaryProfileId?: string): NodeFailoverSaveResult {
    const wasEnabled: boolean = this.settings.enabled;
    const next: NodeFailoverSettings = NodeFailoverPolicy.copySettings(this.settings);
    next.candidateProfileIds = next.candidateProfileIds.filter((id: string): boolean => id !== profileId);
    let shouldDisable: boolean = next.candidateProfileIds.length === 0;
    if (!shouldDisable && currentPrimaryProfileId !== undefined && currentPrimaryProfileId.trim().length > 0) {
      const primary: string = currentPrimaryProfileId.trim();
      const distinctLeft: number = next.candidateProfileIds.filter((id: string): boolean => id !== primary).length;
      if (distinctLeft === 0) {
        shouldDisable = true;
      }
    }
    if (shouldDisable) {
      next.enabled = false;
    }
    const res: NodeFailoverSaveResult = this.commit(next);
    if (res.ok && wasEnabled && !res.settings.enabled) {
      res.autoDisabled = true;
    }
    return res;
  }

  public moveCandidate(profileId: string, delta: number): NodeFailoverSaveResult {
    const list: Array<string> = this.settings.candidateProfileIds.slice();
    const from: number = list.indexOf(profileId);
    if (from < 0) {
      return this.result(false, 'ERR_FAILOVER_UNKNOWN_NODE');
    }
    const to: number = Math.max(0, Math.min(list.length - 1, from + (delta < 0 ? -1 : 1)));
    if (to === from) {
      return this.result(true, '');
    }
    list.splice(from, 1);
    list.splice(to, 0, profileId);
    const next: NodeFailoverSettings = NodeFailoverPolicy.copySettings(this.settings);
    next.candidateProfileIds = list;
    return this.commit(next);
  }

  public setPinned(pinned: boolean): NodeFailoverSaveResult {
    const next: NodeFailoverSettings = NodeFailoverPolicy.copySettings(this.settings);
    next.pinned = pinned;
    return this.commit(next);
  }

  /**
   * Replaces the backup list in the given order (e.g. a Clash fallback group), each node once, capped.
   * The on/off switch is never turned on here; an empty list turns it off, as removing the last one does.
   */
  public replaceCandidates(profileIds: Array<string>): NodeFailoverSaveResult {
    const clean: Array<string> = [];
    for (let i = 0; i < profileIds.length && clean.length < FAILOVER_MAX_CANDIDATES; i++) {
      const id: string = profileIds[i].trim();
      if (id.length > 0 && clean.indexOf(id) < 0) {
        clean.push(id);
      }
    }
    const next: NodeFailoverSettings = NodeFailoverPolicy.copySettings(this.settings);
    next.candidateProfileIds = clean;
    if (clean.length === 0) {
      next.enabled = false;
    }
    return this.commit(next);
  }

  /** The node in use has changed to a backup. The one that was left takes its place in the list, so there still is one. */
  public exchangeCandidate(leftProfileId: string, inUseProfileId: string): NodeFailoverSaveResult {
    const ids: Array<string> = NodeFailoverPolicy.exchanged(this.settings.candidateProfileIds, leftProfileId, inUseProfileId);
    if (ids.indexOf(inUseProfileId) === this.settings.candidateProfileIds.indexOf(inUseProfileId)) {
      return this.result(true, '');
    }
    const next: NodeFailoverSettings = NodeFailoverPolicy.copySettings(this.settings);
    next.candidateProfileIds = ids;
    return this.commit(next);
  }

  /** Drops backups whose node was deleted. Nothing is written when nothing changes. */
  public pruneMissing(existingProfileIds: Array<string>): NodeFailoverSaveResult {
    const kept: Array<string> = this.settings.candidateProfileIds.filter(
      (id: string): boolean => existingProfileIds.indexOf(id) >= 0
    );
    if (kept.length === this.settings.candidateProfileIds.length) {
      return this.result(true, '');
    }
    const wasEnabled: boolean = this.settings.enabled;
    const next: NodeFailoverSettings = NodeFailoverPolicy.copySettings(this.settings);
    next.candidateProfileIds = kept;
    if (kept.length === 0) {
      next.enabled = false;
    }
    const res: NodeFailoverSaveResult = this.commit(next);
    if (res.ok && wasEnabled && !res.settings.enabled) {
      res.autoDisabled = true;
    }
    return res;
  }

  /**
   * Drops deleted nodes AND disables persisted failover when no usable candidate distinct from the
   * current primary remains, so UI switch state, status text, and disk storage always agree.
   */
  public reconcileWithAvailableProfiles(
    existingProfileIds: Array<string>,
    currentPrimaryProfileId: string
  ): NodeFailoverSaveResult {
    const kept: Array<string> = this.settings.candidateProfileIds.filter(
      (id: string): boolean => existingProfileIds.indexOf(id) >= 0
    );
    const elig: NodeFailoverSwitchEligibility = NodeFailoverPolicy.evaluateSwitchEligibility(
      {
        enabled: this.settings.enabled,
        candidateProfileIds: kept,
        pinned: this.settings.pinned
      },
      currentPrimaryProfileId,
      existingProfileIds
    );
    const shouldDisable: boolean = this.settings.enabled && !elig.canEnable;
    const listChanged: boolean = kept.length !== this.settings.candidateProfileIds.length;
    if (!listChanged && !shouldDisable) {
      return this.result(true, '');
    }
    const next: NodeFailoverSettings = NodeFailoverPolicy.copySettings(this.settings);
    next.candidateProfileIds = kept;
    if (!elig.canEnable) {
      next.enabled = false;
    }
    const res: NodeFailoverSaveResult = this.commit(next);
    if (res.ok && shouldDisable) {
      res.autoDisabled = true;
    }
    return res;
  }

  private commit(next: NodeFailoverSettings): NodeFailoverSaveResult {
    const clean: NodeFailoverSettings = NodeFailoverPolicy.sanitizeSettings(next);
    if (!this.storage.writeTextAtomic(NODE_FAILOVER_STORAGE_KEY, JSON.stringify(clean))) {
      return this.result(false, 'ERR_FAILOVER_PERSIST');
    }
    this.settings = clean;
    return this.result(true, '');
  }

  private result(ok: boolean, errorCode: NodeFailoverSettingsErrorCode): NodeFailoverSaveResult {
    return { ok: ok, errorCode: errorCode, settings: this.getSettings() };
  }
}

/**
 * Decides when the primary node is switched to one of the user's backup nodes.
 *
 * Pure and event driven: it starts no timer and sends no request. It is fed from the state sync the
 * app already runs, and it only ever answers "do nothing" or "switch to this backup".
 * - Offline only waits; a network that comes back starts the count again.
 * - The same node is repaired first by the existing bounded recovery. A switch needs that recovery to
 *   have given up, or several DISTINCT failed checks on a connected node while online.
 * - One switch at a time; a stopped switch cannot report back; cooldown with back-off; at most a few
 *   switches per window; a node just left or just failed is skipped for a while.
 * - Never chooses a node outside the user's list, and has no notion of going direct.
 */
export class NodeFailoverPolicy {
  private settings: NodeFailoverSettings = NodeFailoverPolicy.defaultSettings();
  private isProfileAvailable: (profileId: string) => boolean;
  private consecutiveFailures: number = 0;
  private lastCountedCheckAtMs: number = 0;
  private lastOnline: boolean = true;
  // The live physical network state seen last, and when it was last seen coming back.
  private lastPhysicalOnline: boolean = true;
  private onlineSinceMs: number = 0;
  private stopped: boolean = false;
  // True only once a session has really run in this app run (or the user connected). A failure left
  // over from before the app started is shown, never acted on.
  private armed: boolean = false;
  private autoStopped: boolean = false;
  private pausedReason: NodeFailoverReasonCode = 'EXHAUSTED';
  private nextSwitchAllowedAtMs: number = 0;
  private switchTimesMs: Array<number> = [];
  private failedNodes: Array<FailedNodeMark> = [];
  private tokenSeq: number = 0;
  private pending: PendingSwitch | null = null;
  private lastSwitch: NodeFailoverSwitchRecord | null = null;
  private lastReason: NodeFailoverReasonCode = 'DISABLED';

  /** Until a check is supplied, no backup counts as available. */
  public constructor(isProfileAvailable?: (profileId: string) => boolean) {
    this.isProfileAvailable = isProfileAvailable !== undefined
      ? isProfileAvailable
      : (_profileId: string): boolean => false;
  }

  public static defaultSettings(): NodeFailoverSettings {
    return { enabled: false, candidateProfileIds: [], pinned: false };
  }

  public static copySettings(s: NodeFailoverSettings): NodeFailoverSettings {
    return { enabled: s.enabled, candidateProfileIds: s.candidateProfileIds.slice(), pinned: s.pinned };
  }

  public static sanitizeSettings(raw: NodeFailoverSettings | null): NodeFailoverSettings {
    if (raw === null || raw === undefined || typeof raw !== 'object') {
      return NodeFailoverPolicy.defaultSettings();
    }
    const ids: Array<string> = [];
    const rawIds: Array<string> = Array.isArray(raw.candidateProfileIds) ? raw.candidateProfileIds : [];
    for (let i = 0; i < rawIds.length && ids.length < FAILOVER_MAX_CANDIDATES; i++) {
      const v: string = rawIds[i];
      if (typeof v === 'string' && v.trim().length > 0 && ids.indexOf(v.trim()) < 0) {
        ids.push(v.trim());
      }
    }
    return {
      enabled: raw.enabled === true && ids.length > 0,
      candidateProfileIds: ids,
      pinned: raw.pinned === true
    };
  }

  /** The backups once inUse has taken the place of left. A list that names both already stays as it is. */
  public static exchanged(candidateProfileIds: Array<string>, leftProfileId: string, inUseProfileId: string): Array<string> {
    const ids: Array<string> = candidateProfileIds.slice();
    const place: number = ids.indexOf(inUseProfileId);
    if (place >= 0 && leftProfileId.length > 0 && ids.indexOf(leftProfileId) < 0) {
      ids[place] = leftProfileId;
    }
    return ids;
  }

  public static evaluateSwitchEligibility(
    settings: NodeFailoverSettings,
    currentPrimaryProfileId: string,
    availableProfileIds: Array<string>
  ): NodeFailoverSwitchEligibility {
    const primary: string = currentPrimaryProfileId.trim();
    const availSet: Set<string> = new Set<string>();
    for (let i = 0; i < availableProfileIds.length; i++) {
      const aid: string = availableProfileIds[i].trim();
      if (aid.length > 0) {
        availSet.add(aid);
      }
    }
    const usable: Array<string> = [];
    let hasSelfInCandidates: boolean = false;
    for (let i = 0; i < settings.candidateProfileIds.length; i++) {
      const cid: string = settings.candidateProfileIds[i].trim();
      if (cid.length === 0 || !availSet.has(cid)) {
        continue;
      }
      if (primary.length > 0 && cid === primary) {
        hasSelfInCandidates = true;
        continue;
      }
      if (usable.indexOf(cid) < 0) {
        usable.push(cid);
      }
    }
    // If no primary is selected yet and only 1 node exists in total, there cannot be a distinct backup.
    const canEnable: boolean = primary.length > 0
      ? usable.length > 0
      : (usable.length > 0 && availSet.size >= 2);
    let hasOtherNodesToAdd: boolean = false;
    availSet.forEach((aid: string) => {
      if (aid !== primary && settings.candidateProfileIds.indexOf(aid) < 0) {
        hasOtherNodesToAdd = true;
      }
    });
    const reasonCode: NodeFailoverDisabledReasonCode = canEnable
      ? ''
      : (hasSelfInCandidates ? 'ONLY_CURRENT_PRIMARY' : 'NO_BACKUP_CANDIDATE');
    return {
      canEnable: canEnable,
      usableCandidateIds: usable,
      usableCandidateCount: canEnable ? usable.length : 0,
      hasOtherNodesToAdd: hasOtherNodesToAdd,
      reasonCode: reasonCode
    };
  }

  public setAvailabilityCheck(isProfileAvailable: (profileId: string) => boolean): void {
    this.isProfileAvailable = isProfileAvailable;
  }

  public updateSettings(settings: NodeFailoverSettings): void {
    const wasEnabled: boolean = this.settings.enabled;
    this.settings = NodeFailoverPolicy.sanitizeSettings(settings);
    if (!this.settings.enabled || !wasEnabled) {
      // Turning it off, or on again, is a user decision: start from a clean count.
      this.consecutiveFailures = 0;
      this.autoStopped = false;
      this.pausedReason = 'EXHAUSTED';
      this.pending = null;
      this.lastReason = this.settings.enabled ? 'NOT_CONNECTED' : 'DISABLED';
    } else if (this.settings.pinned) {
      this.pending = null;
      this.lastReason = 'PINNED';
    } else if (this.pending !== null && this.settings.candidateProfileIds.indexOf(this.pending.toProfileId) < 0) {
      // Removing the backup currently being tried invalidates the in-flight switch even when other backups remain.
      this.pending = null;
      this.lastReason = 'WATCHING';
    }
  }

  public cancelPendingSwitch(reason?: NodeFailoverReasonCode): void {
    this.pending = null;
    if (reason !== undefined) {
      this.lastReason = reason;
    }
  }

  public pauseForManualIntervention(reason: NodeFailoverReasonCode = 'PAUSED_NEED_REVIEW'): void {
    this.pending = null;
    this.autoStopped = true;
    this.pausedReason = reason;
    this.consecutiveFailures = 0;
    this.lastReason = reason;
  }

  public evaluate(sample: NodeFailoverSample, nowMs: number): NodeFailoverDecision {
    if (sample.physicalOnline && !this.lastPhysicalOnline) {
      this.onlineSinceMs = nowMs;
    }
    this.lastPhysicalOnline = sample.physicalOnline;
    // A result taken on another node (the one just left) says nothing about this one.
    const boundTo: string = sample.endToEndBoundProfileId !== undefined ? sample.endToEndBoundProfileId : '';
    const e2eStatus: string = boundTo.length > 0 && boundTo !== sample.activeProfileId ? 'UNTESTED' : sample.endToEndStatus;
    // "Offline" from an end-to-end check counts only while it is not older than the network's return and
    // not stale: after recovery gave up no new check runs, and an old one must never keep a network that
    // is back from being used.
    const e2eOffline: boolean = e2eStatus === 'OFFLINE_PHYSICAL' &&
      sample.endToEndCheckedAtMs >= this.onlineSinceMs &&
      nowMs - sample.endToEndCheckedAtMs <= OFFLINE_EVIDENCE_MAX_AGE_MS;
    const online: boolean = sample.physicalOnline && !e2eOffline;
    if (online && !this.lastOnline) {
      // Back online: judge the node afresh, and never count a result seen before the outage again.
      this.consecutiveFailures = 0;
      if (sample.endToEndCheckedAtMs > this.lastCountedCheckAtMs) {
        this.lastCountedCheckAtMs = sample.endToEndCheckedAtMs;
      }
    }
    this.lastOnline = online;

    if (!this.settings.enabled) {
      return this.none('DISABLED');
    }
    if (this.pending !== null) {
      return this.none('SWITCH_IN_FLIGHT');
    }
    if (this.settings.pinned) {
      return this.none('PINNED');
    }
    if (this.autoStopped) {
      return this.none(this.pausedReason);
    }
    const state: string = sample.connectionState;
    if (state === 'DISCONNECTED') {
      // The session ended (disconnect, revoke, a backup that did not come up): nothing more on its own.
      this.consecutiveFailures = 0;
      this.armed = false;
      return this.none('NOT_CONNECTED');
    }
    if (this.stopped) {
      return this.none('STOPPED');
    }
    if (state === 'CONNECTED' || state === 'CONNECTING' || state === 'RETRYING') {
      this.armed = true;
    }
    if (state === 'ACTION_REQUIRED' || NEEDS_USER_CODES.indexOf(sample.errorCode) >= 0) {
      this.stopped = true;
      this.consecutiveFailures = 0;
      return this.none('NEEDS_USER');
    }
    if (!this.armed) {
      return this.none('NOT_CONNECTED');
    }
    if (!online) {
      return this.none('OFFLINE');
    }
    if (state === 'CONNECTING' || state === 'RETRYING' || state === 'DISCONNECTING') {
      return this.none('SAME_NODE_RECOVERY');
    }

    let recoveryExhausted: boolean = false;
    if (state === 'FAILED') {
      if (SAME_NODE_RECOVERY_EXHAUSTED_CODES.indexOf(sample.errorCode) < 0) {
        // Config, MTU, local tunnel or scope problems: another node would fail the same way.
        this.consecutiveFailures = 0;
        return this.none('NOT_NODE_FAILURE');
      }
      recoveryExhausted = true;
    } else if (state === 'CONNECTED') {
      if (NODE_HEALTHY_E2E.indexOf(e2eStatus) >= 0) {
        this.consecutiveFailures = 0;
        if (sample.endToEndCheckedAtMs > this.lastCountedCheckAtMs) {
          this.lastCountedCheckAtMs = sample.endToEndCheckedAtMs;
        }
        return this.none('HEALTHY');
      }
      if (
        NODE_FAILURE_E2E.indexOf(e2eStatus) >= 0 &&
        sample.endToEndCheckedAtMs > this.lastCountedCheckAtMs
      ) {
        this.consecutiveFailures += 1;
        this.lastCountedCheckAtMs = sample.endToEndCheckedAtMs;
      }
      if (this.consecutiveFailures < FAILOVER_FAILURE_THRESHOLD) {
        return this.none('WATCHING');
      }
      if (sample.coreHasBackups === true) {
        // It sees every request fail or not, and tries the node before it leaves it. Two that decide would switch twice.
        this.consecutiveFailures = FAILOVER_FAILURE_THRESHOLD;
        return this.none('CORE_DECIDES');
      }
    } else {
      return this.none('WATCHING');
    }

    if (nowMs < this.nextSwitchAllowedAtMs) {
      return this.none('COOLDOWN');
    }
    this.pruneHistory(nowMs);
    if (this.switchTimesMs.length >= FAILOVER_MAX_SWITCHES_PER_WINDOW) {
      this.pausedReason = 'EXHAUSTED';
      this.autoStopped = true;
      return this.none('EXHAUSTED');
    }
    const target: string = this.pickCandidate(sample.activeProfileId, nowMs);
    if (target.length === 0) {
      return this.none('NO_CANDIDATE');
    }
    const reason: NodeFailoverReasonCode = recoveryExhausted ? 'SWITCH_RECOVERY_EXHAUSTED' : 'SWITCH_REPEATED_FAILURES';
    this.lastReason = reason;
    return {
      action: 'switch',
      targetProfileId: target,
      reasonCode: reason,
      consecutiveFailures: this.consecutiveFailures,
      nextEligibleAtMs: this.nextSwitchAllowedAtMs
    };
  }

  /** Starts a switch; returns -1 when one is already running (the trigger is merged into it). */
  public beginSwitch(
    fromProfileId: string,
    toProfileId: string,
    reasonCode: NodeFailoverReasonCode,
    nowMs: number
  ): number {
    if (this.pending !== null || toProfileId.length === 0) {
      return -1;
    }
    this.tokenSeq += 1;
    this.pending = {
      token: this.tokenSeq,
      fromProfileId: fromProfileId,
      toProfileId: toProfileId,
      reasonCode: reasonCode
    };
    if (fromProfileId.length > 0) {
      // The node being left failed: do not come straight back to it.
      this.markFailed(fromProfileId, nowMs);
    }
    this.lastReason = 'SWITCH_IN_FLIGHT';
    return this.tokenSeq;
  }

  /** Records the outcome. An answer for a switch that was stopped or replaced is ignored. */
  public completeSwitch(
    token: number,
    ok: boolean,
    activeProfileId: string,
    errorCode: string,
    nowMs: number
  ): boolean {
    if (this.pending === null || this.pending.token !== token) {
      return false;
    }
    const done: PendingSwitch = this.pending;
    this.pending = null;
    this.pruneHistory(nowMs);
    this.noteSwitchAt(nowMs);
    if (!ok) {
      this.markFailed(done.toProfileId, nowMs);
    }
    this.consecutiveFailures = 0;
    // Checks taken before the switch finished were about the node that was left.
    this.ignoreChecksBefore(nowMs);
    this.lastSwitch = {
      atMs: nowMs,
      fromProfileId: done.fromProfileId,
      toProfileId: ok ? activeProfileId : done.toProfileId,
      actualSelectedProfileId: activeProfileId,
      reasonCode: done.reasonCode,
      ok: ok,
      errorCode: ok ? '' : errorCode
    };
    this.lastReason = ok ? 'WATCHING' : 'COOLDOWN';
    return true;
  }

  /**
   * The core of the connection has gone on with a backup by itself. That counts like a switch made here: the node that was
   * left is not chosen again for a while, and the next switch waits.
   */
  public recordCoreSwitch(
    fromProfileId: string,
    toProfileId: string,
    reasonCode: NodeFailoverReasonCode,
    atMs: number,
    nowMs: number
  ): void {
    const at: number = Math.min(atMs, nowMs);
    if (this.lastSwitch !== null && this.lastSwitch.atMs >= at) {
      return;
    }
    this.markFailed(fromProfileId, at);
    this.pruneHistory(nowMs);
    this.noteSwitchAt(at);
    this.consecutiveFailures = 0;
    this.ignoreChecksBefore(at);
    this.lastSwitch = {
      atMs: at,
      fromProfileId: fromProfileId,
      toProfileId: toProfileId,
      actualSelectedProfileId: toProfileId,
      reasonCode: reasonCode,
      ok: true,
      errorCode: ''
    };
  }

  private noteSwitchAt(atMs: number): void {
    this.switchTimesMs.push(atMs);
    const n: number = this.switchTimesMs.length;
    const cooldown: number = Math.min(FAILOVER_MAX_COOLDOWN_MS, FAILOVER_BASE_COOLDOWN_MS * Math.pow(2, n - 1));
    this.nextSwitchAllowedAtMs = atMs + cooldown;
  }

  /** The user picked a node: their choice is not switched away at once, and an automatic stop ends. */
  public onManualSelect(_profileId: string, nowMs: number): void {
    this.pending = null;
    this.consecutiveFailures = 0;
    this.autoStopped = false;
    this.pausedReason = 'EXHAUSTED';
    this.nextSwitchAllowedAtMs = 0;
    this.switchTimesMs = [];
    this.ignoreChecksBefore(nowMs);
  }

  public onUserStarted(nowMs: number): void {
    this.pending = null;
    this.stopped = false;
    this.armed = true;
    this.autoStopped = false;
    this.pausedReason = 'EXHAUSTED';
    this.consecutiveFailures = 0;
    // A result from before this session (still the newest one shown) never counts in it.
    this.ignoreChecksBefore(nowMs);
  }

  private ignoreChecksBefore(nowMs: number): void {
    if (nowMs > this.lastCountedCheckAtMs) {
      this.lastCountedCheckAtMs = nowMs;
    }
  }

  /** Manual disconnect: stop everything, and make a switch still running unable to report back. */
  public onUserStopped(_nowMs: number): void {
    this.stopped = true;
    this.armed = false;
    this.pending = null;
    this.consecutiveFailures = 0;
    this.lastReason = 'STOPPED';
  }

  public getStatus(nowMs: number): NodeFailoverStatus {
    return {
      enabled: this.settings.enabled,
      pinned: this.settings.pinned,
      candidateCount: this.settings.candidateProfileIds.length,
      stateCode: this.lastReason,
      consecutiveFailures: this.consecutiveFailures,
      threshold: FAILOVER_FAILURE_THRESHOLD,
      nextEligibleAtMs: this.nextSwitchAllowedAtMs > nowMs ? this.nextSwitchAllowedAtMs : 0,
      autoStopped: this.autoStopped,
      lastSwitch: this.lastSwitch !== null
        ? {
          atMs: this.lastSwitch.atMs,
          fromProfileId: this.lastSwitch.fromProfileId,
          toProfileId: this.lastSwitch.toProfileId,
          actualSelectedProfileId: this.lastSwitch.actualSelectedProfileId,
          reasonCode: this.lastSwitch.reasonCode,
          ok: this.lastSwitch.ok,
          errorCode: this.lastSwitch.errorCode
        }
        : null
    };
  }

  public static describeStatus(status: NodeFailoverStatus, bundle: LocalizedStringsBundle, nowMs: number): string {
    if (!status.enabled) {
      return bundle.failoverStateOff;
    }
    if (status.pinned) {
      return bundle.failoverStatePinned;
    }
    if (status.autoStopped) {
      if (status.stateCode === 'PAUSED_NEED_REVIEW') {
        return bundle.failoverStatePausedNeedReview;
      }
      return LocaleManager.fillCount(bundle.failoverStateStoppedTooMany, FAILOVER_MAX_SWITCHES_PER_WINDOW);
    }
    const code: NodeFailoverReasonCode = status.stateCode;
    if (code === 'OFFLINE') {
      return bundle.failoverStateOffline;
    }
    if (code === 'COOLDOWN' && status.nextEligibleAtMs > 0) {
      return LocaleManager.fillTemplate(
        bundle.failoverStateCooldown,
        ['time'],
        [NodeFailoverPolicy.formatClock(status.nextEligibleAtMs, nowMs)]
      );
    }
    if (code === 'NO_CANDIDATE') {
      return bundle.failoverStateNoCandidate;
    }
    if (code === 'STOPPED') {
      return bundle.failoverStateStopped;
    }
    if (code === 'NOT_CONNECTED') {
      return bundle.failoverStateNotConnected;
    }
    if (code === 'NEEDS_USER') {
      return bundle.failoverStateNeedsUser;
    }
    if (code === 'NOT_NODE_FAILURE') {
      return bundle.failoverStateNotNode;
    }
    if (code === 'SAME_NODE_RECOVERY') {
      return bundle.failoverStateRepairing;
    }
    if (code === 'CORE_DECIDES') {
      return bundle.failoverStateCoreDecides;
    }
    if (code === 'SWITCH_IN_FLIGHT' || code === 'SWITCH_REPEATED_FAILURES' || code === 'SWITCH_RECOVERY_EXHAUSTED') {
      return bundle.failoverStateSwitching;
    }
    if (code === 'WATCHING') {
      if (status.consecutiveFailures > 0) {
        return LocaleManager.fillTemplate(
          bundle.failoverStateWatching,
          ['n', 'total'],
          [String(status.consecutiveFailures), String(status.threshold)]
        );
      }
      return bundle.failoverStateWatchingUnverified;
    }
    return bundle.failoverStateHealthy;
  }

  public static describeLastSwitch(
    record: NodeFailoverSwitchRecord | null,
    nameOf: (profileId: string) => string,
    bundle: LocalizedStringsBundle,
    nowMs: number
  ): string {
    if (record === null) {
      return bundle.failoverLastSwitchNone;
    }
    const fromName: string = NodeFailoverPolicy.displayName(nameOf(record.fromProfileId));
    const toName: string = NodeFailoverPolicy.displayName(nameOf(record.toProfileId));
    const time: string = NodeFailoverPolicy.formatClock(record.atMs, nowMs);
    if (record.ok) {
      let reason: string = LocaleManager.fillCount(bundle.failoverReasonRepeated, FAILOVER_FAILURE_THRESHOLD);
      if (record.reasonCode === 'SWITCH_RECOVERY_EXHAUSTED') {
        reason = bundle.failoverReasonExhausted;
      } else if (record.reasonCode === 'SWITCH_NO_CONNECTION') {
        reason = bundle.failoverReasonNoConnection;
      } else if (record.reasonCode === 'SWITCH_NO_ANSWER') {
        reason = bundle.failoverReasonNoAnswer;
      }
      return LocaleManager.fillTemplate(
        bundle.failoverLastSwitchOk,
        ['time', 'from', 'to', 'reason'],
        [time, fromName, toName, reason]
      );
    }
    if (record.errorCode === 'ERR_ROLLBACK_SELECT_PERSIST_FAILED') {
      const actualId: string = record.actualSelectedProfileId !== undefined && record.actualSelectedProfileId.length > 0
        ? record.actualSelectedProfileId
        : record.toProfileId;
      const actualName: string = NodeFailoverPolicy.displayName(nameOf(actualId));
      return `${time} ${LocaleManager.fillTemplate(
        bundle.failoverRollbackPersistPaused,
        ['to', 'current'],
        [toName, actualName]
      )}`;
    }
    let why: string = bundle.failoverAttemptFailedGeneric;
    if (record.errorCode === 'ERR_FAILOVER_SCOPE_UNCONFIRMED') {
      why = bundle.failoverStateScope;
    } else if (record.errorCode === 'ERR_FAILOVER_DEDICATED_CONFLICT') {
      why = bundle.failoverStateDedicated;
    } else if (record.errorCode === 'ERR_FAILOVER_CONTEXT_UNVERIFIED') {
      why = bundle.failoverContextUnverifiedPaused;
    }
    return LocaleManager.fillTemplate(
      bundle.failoverLastSwitchFailed,
      ['time', 'from', 'to', 'reason'],
      [time, fromName, toName, why]
    );
  }

  /** `HH:mm` on the same day as `nowMs`, otherwise `MM-DD HH:mm` (device local time). */
  public static formatClock(tsMs: number, nowMs: number): string {
    const d: Date = new Date(tsMs);
    const n: Date = new Date(nowMs);
    const two = (v: number): string => (v < 10 ? `0${v}` : `${v}`);
    const clock: string = `${two(d.getHours())}:${two(d.getMinutes())}`;
    const sameDay: boolean = d.getFullYear() === n.getFullYear() && d.getMonth() === n.getMonth() && d.getDate() === n.getDate();
    return sameDay ? clock : `${two(d.getMonth() + 1)}-${two(d.getDate())} ${clock}`;
  }

  private static displayName(name: string): string {
    return name.trim().length > 0 ? name.trim() : '—';
  }

  private none(reason: NodeFailoverReasonCode): NodeFailoverDecision {
    this.lastReason = reason;
    return {
      action: 'none',
      targetProfileId: '',
      reasonCode: reason,
      consecutiveFailures: this.consecutiveFailures,
      nextEligibleAtMs: this.nextSwitchAllowedAtMs
    };
  }

  /** The user's order, top first: skips the current node, deleted nodes and recently failed ones. */
  private pickCandidate(currentProfileId: string, nowMs: number): string {
    const list: Array<string> = this.settings.candidateProfileIds;
    for (let i = 0; i < list.length; i++) {
      const id: string = list[i];
      if (id === currentProfileId || !this.isProfileAvailable(id) || this.isRecentlyFailed(id, nowMs)) {
        continue;
      }
      return id;
    }
    return '';
  }

  private isRecentlyFailed(profileId: string, nowMs: number): boolean {
    for (let i = 0; i < this.failedNodes.length; i++) {
      const mark: FailedNodeMark = this.failedNodes[i];
      if (mark.profileId === profileId && nowMs - mark.atMs < FAILOVER_CANDIDATE_RETRY_AFTER_MS) {
        return true;
      }
    }
    return false;
  }

  private markFailed(profileId: string, nowMs: number): void {
    const kept: Array<FailedNodeMark> = this.failedNodes.filter(
      (m: FailedNodeMark): boolean => m.profileId !== profileId && nowMs - m.atMs < FAILOVER_CANDIDATE_RETRY_AFTER_MS
    );
    kept.push({ profileId: profileId, atMs: nowMs });
    this.failedNodes = kept;
  }

  private pruneHistory(nowMs: number): void {
    this.switchTimesMs = this.switchTimesMs.filter((t: number): boolean => nowMs - t < FAILOVER_WINDOW_MS);
  }
}
