import { Sanitizer } from '../common/Sanitizer';
import type { JsonStorageBackend } from './FileStorageBackend';
import { ProfileConfigManager } from './ProfileConfigManager';
import type {
  AuthorizedOutboundProfile,
  AuthorizedProxyProtocol,
  ExtraOutboundProfileEntry,
  Hysteria2Options,
  ProxyTransportType,
  RealityProfile,
  ShadowsocksPluginOptions,
  TransportProfile,
  TuicOptions
} from './ProfileConfigManager';
import { ProfileImportParser } from './ProfileImportParser';
import type { ImportSourceKind, ParsedProfileCandidate, ProfileImportPreview } from './ProfileImportParser';
import { SecureCredentialVault } from './SecureCredentialVault';
import type { ProfileSecretLoadResult, VaultOpResult } from './SecureCredentialVault';
import { SmartRoutingRules } from './SmartRoutingRules';

export const PROFILES_STORAGE_KEY: string = 'linkflow_profiles_v1.json';

/**
 * The ONLY check intervals a subscription can have: 6 / 12 / 24 / 72 hours and 7 days.
 * Kept here (not in a separate file) so every module that loads ProfileStore already has it;
 * `SubscriptionCheckSchedule` and the refresh coordinator read this same list.
 */
export const SUB_CHECK_INTERVAL_OPTIONS_HOURS: Array<number> = [6, 12, 24, 72, 168];
export const SUB_CHECK_DEFAULT_INTERVAL_HOURS: number = 24;

export type ProfileSortMode = 'recent' | 'name' | 'latency';

/**
 * Strictly non-sensitive metadata stored in linkflow_profiles_v1.json.
 * Raw server host/IP, UUID/password, SNI, REALITY publicKey/shortId, transport host/path,
 * Hysteria2 obfs password, TUIC password, SS plugin opts, and raw subscription URLs
 * are NEVER stored here; they live exclusively in SecureCredentialVault (@kit.AssetStoreKit).
 */
export interface StoredProfileMeta {
  profileId: string;
  name: string;
  regionTag: string;
  protocol: AuthorizedProxyProtocol;
  maskedServer: string;
  serverPort: number;
  tlsEnabled: boolean;
  hasReality: boolean;
  utlsFingerprint: string;
  flow: string;
  cipherMethod: string;
  alterId: number;
  dedupHash: string;
  sourceId: string;
  sourceKind: ImportSourceKind;
  createdAtMs: number;
  updatedAtMs: number;
  lastUsedAtMs: number;
  /** Latest real verified tunnel latency in ms, or -1 if never verified via real tunnel. */
  lastVerifiedLatencyMs: number;
  isFavorite?: boolean;
  lastLatencyCheckedAtMs?: number;
  /** Dedicated timestamp strictly for real end-to-end tunnel verification (never overwritten by TCP probes). */
  lastVerifiedCheckedAtMs?: number;
  lastLatencyReachable?: boolean | null;
  /** Authoritative source of the persisted verified latency field; absent/legacy_unknown marks pre-separation history. */
  lastLatencySource?: 'tunnel_verified' | 'tcp_probe' | 'legacy_unknown';
  /** Latest TCP port handshake latency in ms, or -1 if untested/unreachable. NEVER implies proxy/tunnel usability. */
  lastTcpLatencyMs?: number;
  lastTcpCheckedAtMs?: number;
  lastTcpReachable?: boolean | null;
  /** Distinguishes TCP handshake timeout from hard failure so smart node selection keeps them separate. */
  lastTcpTimedOut?: boolean;
  transportType?: ProxyTransportType;
  wsMaxEarlyData?: number;
  wsEarlyDataHeaderName?: string;
  alpn?: Array<string>;
  tlsInsecure?: boolean;
  hy2ObfsType?: string;
  hy2UpMbps?: number;
  hy2DownMbps?: number;
  tuicCongestionControl?: string;
  tuicUdpRelayMode?: string;
  tuicZeroRtt?: boolean;
  ssPluginName?: string;
}

export interface SubscriptionQuotaInfo {
  uploadBytes: number;
  downloadBytes: number;
  totalBytes: number;
  expireAtSec: number;
}

export interface StoredSubscriptionMeta {
  sourceId: string;
  name: string;
  maskedHost: string;
  hasSavedUrlInVault: boolean;
  lastUpdatedAtMs: number;
  nodeCount: number;
  /** Monotonic revision incremented on every subscription commit or auto-refresh setting change. */
  revision?: number;
  uploadBytes?: number;
  downloadBytes?: number;
  totalBytes?: number;
  expireAtSec?: number;
  autoRefreshEnabled?: boolean;
  autoRefreshIntervalHours?: number;
  lastAutoRefreshAttemptAtMs?: number;
  /** Timestamp of the most recent successful foreground or manual refresh check (even when 0 nodes changed). */
  lastAutoRefreshCheckedAtMs?: number;
}

export type SubscriptionAutoRefreshErrorCode =
  | ''
  | 'ERR_SUB_NOT_FOUND'
  | 'ERR_SUB_URL_NOT_SAVED'
  | 'ERR_SUB_AUTO_REFRESH_PERSIST';

/** `enabled`, `intervalHours` and `revision` are always the values that are really stored. */
export interface SubscriptionAutoRefreshSaveResult {
  ok: boolean;
  errorCode: SubscriptionAutoRefreshErrorCode;
  enabled: boolean;
  intervalHours: number;
  revision: number;
}

export interface SubscriptionRefreshValidation {
  valid: boolean;
  reasonCode: string;
  reasonZh: string;
  currentRevision: number;
}

export interface ProfileTransactionRollbackResult {
  ok: boolean;
  vaultOk: boolean;
  metadataOk: boolean;
  failedSteps: Array<string>;
}

export type EffectiveLatencyDisplayStatus =
  | 'verified_ok'
  | 'tcp_ok'
  | 'tcp_failed'
  | 'verified_failed'
  | 'legacy_unverified'
  | 'unknown';

export interface ProfileLatencyDisplayState {
  effectiveStatus: EffectiveLatencyDisplayStatus;
  effectiveMs: number;
  latestCheckedAtMs: number;
  verifiedCheckedAtMs: number;
  tcpCheckedAtMs: number;
  isLegacyUnknownSource: boolean;
  isCurrentlyAvailable: boolean;
  hasNewerTcpFailureOverVerified: boolean;
  hasNewerVerifiedFailureOverTcp: boolean;
  olderVerifiedMs: number;
  tcpMs: number;
  verifiedMs: number;
  /** True for UDP (QUIC) protocols: TCP port checks say nothing about them and are ignored. */
  tcpNotApplicable?: boolean;
}

/**
 * Protocols that run over UDP (QUIC). A TCP handshake to their port neither proves nor disproves that
 * the node works, so port checks are skipped and their old TCP records are ignored.
 */
export const TCP_PORT_CHECK_NOT_APPLICABLE_PROTOCOLS: Array<string> = ['hysteria2', 'hysteria', 'tuic', 'wireguard'];

export interface ProfileTransactionCheckpoint {
  selectedProfileId: string;
  profiles: Array<StoredProfileMeta>;
  subscriptions: Array<StoredSubscriptionMeta>;
  profileSecrets: Map<string, AuthorizedOutboundProfile>;
  subscriptionUrls: Map<string, string>;
}

export interface SubscriptionRefreshDiff {
  sourceId: string;
  sourceName: string;
  addedCount: number;
  updatedCount: number;
  removedCount: number;
  unchangedCount: number;
  duplicateOtherSourceCount: number;
  addedNames: Array<string>;
  updatedNames: Array<string>;
  removedNames: Array<string>;
  /** Exact profileIds whose metadata or connection credentials actually changed. */
  updatedProfileIds: Array<string>;
  /** Exact profileIds that will be removed by this refresh. */
  removedProfileIds: Array<string>;
  /** Union of updatedProfileIds and removedProfileIds (used to compute real affected app bindings). */
  affectedProfileIds: Array<string>;
  affectsSelectedProfile: boolean;
  selectedProfileWillBeRemoved: boolean;
  /** Summary when Clash proxy-groups changed or were cleared (even when node list is unchanged). */
  clashGroupDeltaSummary?: string;
  clashGroupsCleared?: boolean;
  activeClashGroupRemoved?: boolean;
}

interface StoredProfilesDocument {
  schemaVersion: number;
  selectedProfileId: string;
  profiles: Array<StoredProfileMeta>;
  subscriptions: Array<StoredSubscriptionMeta>;
  updatedAtMs: number;
}

export interface ProfileMutationResult {
  ok: boolean;
  importedCount: number;
  updatedCount: number;
  skippedDuplicateCount: number;
  selectedProfileId: string;
  /** Canonical sourceId generated or reused by commitSubscriptionImport / commitCandidates. */
  sourceId?: string;
  /** Profile IDs belonging to the committed source/batch after persistence succeeded. */
  committedProfileIds?: Array<string>;
  errorCode: string;
  errorMessage: string;
  partialRollbackFailure?: boolean;
  vaultCleanupWarning?: string;
}

export interface ProfileDeleteResult {
  ok: boolean;
  metadataDeleted: boolean;
  vaultCleanupOk: boolean;
  failedVaultSteps: Array<string>;
  errorMessage: string;
}

export interface ResolvedProfileResult {
  ok: boolean;
  meta: StoredProfileMeta | null;
  profile: AuthorizedOutboundProfile | null;
  errorCode: string;
  errorMessage: string;
}

export interface ExtraProfilesResolutionResult {
  ok: boolean;
  entries: Array<ExtraOutboundProfileEntry>;
  missingProfileIds: Array<string>;
  errorCode: string;
  errorMessage: string;
}

export class ProfileStore {
  private readonly storage: JsonStorageBackend;
  private readonly vault: SecureCredentialVault;
  private selectedProfileId: string = '';
  private profiles: Array<StoredProfileMeta> = [];
  private subscriptions: Array<StoredSubscriptionMeta> = [];
  private idCounter: number = 0;

  public constructor(storage: JsonStorageBackend, vault: SecureCredentialVault) {
    this.storage = storage;
    this.vault = vault;
    this.reload();
  }

  public reload(): void {
    const raw: string | null = this.storage.readText(PROFILES_STORAGE_KEY);
    if (raw === null || raw.trim().length === 0) {
      this.selectedProfileId = '';
      this.profiles = [];
      this.subscriptions = [];
      return;
    }
    try {
      const parsed: StoredProfilesDocument = JSON.parse(raw) as StoredProfilesDocument;
      this.profiles = Array.isArray(parsed.profiles) ? parsed.profiles : [];
      this.subscriptions = Array.isArray(parsed.subscriptions) ? parsed.subscriptions : [];
      const rawSel: string = typeof parsed.selectedProfileId === 'string' ? parsed.selectedProfileId : '';
      // The selection is the user's own choice of exit node. An empty or dangling one stays empty:
      // falling back to profiles[0] here moved the exit to an unrelated node on the next launch
      // after the selected node had been removed.
      this.selectedProfileId = rawSel.length > 0 && this.findProfileIndex(rawSel) >= 0 ? rawSel : '';
    } catch (_err) {
      this.selectedProfileId = '';
      this.profiles = [];
      this.subscriptions = [];
    }
  }

  public isEmpty(): boolean {
    return this.profiles.length === 0;
  }

  public getProfileCount(): number {
    return this.profiles.length;
  }

  public getSelectedProfileId(): string {
    return this.selectedProfileId;
  }

  public getSelectedProfileMeta(): StoredProfileMeta | null {
    return this.getProfileMeta(this.selectedProfileId);
  }

  public getProfileMeta(profileId: string): StoredProfileMeta | null {
    const idx: number = this.findProfileIndex(profileId);
    return idx >= 0 ? this.cloneMeta(this.profiles[idx]) : null;
  }

  public countProfilesForSubscription(sourceId: string): number {
    if (sourceId.length === 0) {
      return 0;
    }
    let count: number = 0;
    for (let i = 0; i < this.profiles.length; i++) {
      if (this.profiles[i].sourceId === sourceId) {
        count += 1;
      }
    }
    return count;
  }

  public subscriptionContainsProfile(sourceId: string, profileId: string): boolean {
    if (sourceId.length === 0 || profileId.length === 0) {
      return false;
    }
    for (let i = 0; i < this.profiles.length; i++) {
      if (this.profiles[i].sourceId === sourceId && this.profiles[i].profileId === profileId) {
        return true;
      }
    }
    return false;
  }

  public listQuickSwitchProfiles(limit: number = 4): Array<StoredProfileMeta> {
    const cap: number = limit > 0 ? limit : 4;
    const all: Array<StoredProfileMeta> = [];
    for (let i = 0; i < this.profiles.length; i++) {
      all.push(this.cloneMeta(this.profiles[i]));
    }
    all.sort((a: StoredProfileMeta, b: StoredProfileMeta) => {
      const aSel: number = a.profileId === this.selectedProfileId ? 1 : 0;
      const bSel: number = b.profileId === this.selectedProfileId ? 1 : 0;
      if (aSel !== bSel) {
        return bSel - aSel;
      }
      const aFav: number = a.isFavorite === true ? 1 : 0;
      const bFav: number = b.isFavorite === true ? 1 : 0;
      if (aFav !== bFav) {
        return bFav - aFav;
      }
      if (a.lastUsedAtMs !== b.lastUsedAtMs) {
        return b.lastUsedAtMs - a.lastUsedAtMs;
      }
      return b.updatedAtMs - a.updatedAtMs;
    });
    return all.slice(0, cap);
  }

  /**
   * Evaluates authoritative node latency & reachability state strictly by timestamps,
   * ensuring:
   * - TCP port probes stay strictly separated from real tunnel-verified latency.
   * - A NEWER TCP failure (`lastTcpCheckedAtMs > lastLatencyCheckedAtMs && lastTcpReachable === false`)
   *   or NEWER tunnel failure (`lastLatencyCheckedAtMs >= lastTcpCheckedAtMs && lastLatencyReachable === false`)
   *   is NEVER masked by an older successful latency record!
   */
  public static isTcpPortCheckMeaningful(protocol: string): boolean {
    return TCP_PORT_CHECK_NOT_APPLICABLE_PROTOCOLS.indexOf(`${protocol}`.trim().toLowerCase()) < 0;
  }

  public static evaluateLatencyDisplayState(meta: StoredProfileMeta): ProfileLatencyDisplayState {
    const tcpApplies: boolean = ProfileStore.isTcpPortCheckMeaningful(meta.protocol);
    const res: ProfileLatencyDisplayState = ProfileStore.evaluateLatencyDisplayStateCore(meta, tcpApplies);
    res.tcpNotApplicable = !tcpApplies;
    return res;
  }

  private static evaluateLatencyDisplayStateCore(meta: StoredProfileMeta, tcpApplies: boolean): ProfileLatencyDisplayState {
    const verMsRaw: number = meta.lastVerifiedLatencyMs > 0 ? meta.lastVerifiedLatencyMs : -1;
    const explicitVerTs: number = meta.lastVerifiedCheckedAtMs !== undefined ? meta.lastVerifiedCheckedAtMs : 0;
    const legacySharedTs: number = meta.lastLatencyCheckedAtMs !== undefined ? meta.lastLatencyCheckedAtMs : 0;
    const isVerifiedSourceKnown: boolean = meta.lastLatencySource === 'tunnel_verified' || explicitVerTs > 0;
    const isLegacyUnknown: boolean = verMsRaw > 0 && !isVerifiedSourceKnown;
    const verMs: number = isLegacyUnknown ? -1 : verMsRaw;
    const verTs: number = explicitVerTs > 0 ? explicitVerTs : (isVerifiedSourceKnown ? legacySharedTs : 0);
    // UDP (QUIC) nodes: TCP records are not evidence either way.
    const tcpMs: number = tcpApplies && meta.lastTcpLatencyMs !== undefined && meta.lastTcpLatencyMs > 0
      ? meta.lastTcpLatencyMs
      : -1;
    const tcpTs: number = tcpApplies && meta.lastTcpCheckedAtMs !== undefined ? meta.lastTcpCheckedAtMs : 0;
    const latestTs: number = Math.max(tcpTs, verTs, legacySharedTs);

    const newerTcpFailed: boolean = tcpApplies && meta.lastTcpReachable === false && (verMs <= 0 || tcpTs > verTs);
    if (newerTcpFailed) {
      return {
        effectiveStatus: 'tcp_failed',
        effectiveMs: -1,
        latestCheckedAtMs: tcpTs > 0 ? tcpTs : latestTs,
        verifiedCheckedAtMs: verTs,
        tcpCheckedAtMs: tcpTs,
        isLegacyUnknownSource: false,
        isCurrentlyAvailable: false,
        hasNewerTcpFailureOverVerified: verMs > 0,
        hasNewerVerifiedFailureOverTcp: false,
        olderVerifiedMs: verMs,
        tcpMs: -1,
        verifiedMs: verMs
      };
    }

    const newerVerifiedFailed: boolean = meta.lastLatencyReachable === false &&
      (meta.lastLatencySource === 'tunnel_verified' || explicitVerTs > 0 || legacySharedTs > 0) &&
      (tcpMs <= 0 || verTs >= tcpTs);
    if (newerVerifiedFailed) {
      return {
        effectiveStatus: 'verified_failed',
        effectiveMs: -1,
        latestCheckedAtMs: verTs > 0 ? verTs : latestTs,
        verifiedCheckedAtMs: verTs,
        tcpCheckedAtMs: tcpTs,
        isLegacyUnknownSource: false,
        isCurrentlyAvailable: false,
        hasNewerTcpFailureOverVerified: false,
        hasNewerVerifiedFailureOverTcp: tcpMs > 0,
        olderVerifiedMs: -1,
        tcpMs: tcpMs,
        verifiedMs: -1
      };
    }

    if (verMs > 0) {
      return {
        effectiveStatus: 'verified_ok',
        effectiveMs: verMs,
        latestCheckedAtMs: verTs > 0 ? verTs : latestTs,
        verifiedCheckedAtMs: verTs,
        tcpCheckedAtMs: tcpTs,
        isLegacyUnknownSource: false,
        isCurrentlyAvailable: true,
        hasNewerTcpFailureOverVerified: false,
        hasNewerVerifiedFailureOverTcp: false,
        olderVerifiedMs: verMs,
        tcpMs: tcpMs,
        verifiedMs: verMs
      };
    }

    if (tcpMs > 0) {
      return {
        effectiveStatus: 'tcp_ok',
        effectiveMs: tcpMs,
        latestCheckedAtMs: tcpTs > 0 ? tcpTs : latestTs,
        verifiedCheckedAtMs: verTs,
        tcpCheckedAtMs: tcpTs,
        isLegacyUnknownSource: false,
        isCurrentlyAvailable: true,
        hasNewerTcpFailureOverVerified: false,
        hasNewerVerifiedFailureOverTcp: false,
        olderVerifiedMs: -1,
        tcpMs: tcpMs,
        verifiedMs: -1
      };
    }

    if (isLegacyUnknown) {
      return {
        effectiveStatus: 'legacy_unverified',
        effectiveMs: verMsRaw,
        latestCheckedAtMs: legacySharedTs,
        verifiedCheckedAtMs: 0,
        tcpCheckedAtMs: tcpTs,
        isLegacyUnknownSource: true,
        isCurrentlyAvailable: false,
        hasNewerTcpFailureOverVerified: false,
        hasNewerVerifiedFailureOverTcp: false,
        olderVerifiedMs: -1,
        tcpMs: -1,
        verifiedMs: -1
      };
    }

    return {
      effectiveStatus: 'unknown',
      effectiveMs: -1,
      latestCheckedAtMs: latestTs,
      verifiedCheckedAtMs: verTs,
      tcpCheckedAtMs: tcpTs,
      isLegacyUnknownSource: false,
      isCurrentlyAvailable: false,
      hasNewerTcpFailureOverVerified: false,
      hasNewerVerifiedFailureOverTcp: false,
      olderVerifiedMs: -1,
      tcpMs: -1,
      verifiedMs: -1
    };
  }

  public listProfiles(
    query: string = '',
    sortMode: ProfileSortMode = 'recent',
    availableOnly: boolean = false
  ): Array<StoredProfileMeta> {
    const normQuery: string = query.trim().toLowerCase();
    const out: Array<StoredProfileMeta> = [];
    for (let i = 0; i < this.profiles.length; i++) {
      const p: StoredProfileMeta = this.profiles[i];
      if (availableOnly && !ProfileStore.evaluateLatencyDisplayState(p).isCurrentlyAvailable) {
        continue;
      }
      if (normQuery.length > 0) {
        const hitName: boolean = p.name.toLowerCase().indexOf(normQuery) >= 0;
        const hitRegion: boolean = p.regionTag.toLowerCase().indexOf(normQuery) >= 0;
        const hitProto: boolean = p.protocol.toLowerCase().indexOf(normQuery) >= 0;
        const hitHost: boolean = p.maskedServer.toLowerCase().indexOf(normQuery) >= 0;
        if (!hitName && !hitRegion && !hitProto && !hitHost) {
          continue;
        }
      }
      out.push(this.cloneMeta(p));
    }

    if (sortMode === 'name') {
      out.sort((a: StoredProfileMeta, b: StoredProfileMeta) => {
        const aFav: number = a.isFavorite === true ? 1 : 0;
        const bFav: number = b.isFavorite === true ? 1 : 0;
        if (aFav !== bFav) {
          return bFav - aFav;
        }
        return a.name.localeCompare(b.name);
      });
    } else if (sortMode === 'latency') {
      out.sort((a: StoredProfileMeta, b: StoredProfileMeta) => {
        const aFav: number = a.isFavorite === true ? 1 : 0;
        const bFav: number = b.isFavorite === true ? 1 : 0;
        if (aFav !== bFav) {
          return bFav - aFav;
        }
        const sa: ProfileLatencyDisplayState = ProfileStore.evaluateLatencyDisplayState(a);
        const sb: ProfileLatencyDisplayState = ProfileStore.evaluateLatencyDisplayState(b);
        const la: number = sa.isCurrentlyAvailable && sa.effectiveMs > 0 ? sa.effectiveMs : 9999999;
        const lb: number = sb.isCurrentlyAvailable && sb.effectiveMs > 0 ? sb.effectiveMs : 9999999;
        return la - lb;
      });
    } else {
      out.sort((a: StoredProfileMeta, b: StoredProfileMeta) => {
        const aFav: number = a.isFavorite === true ? 1 : 0;
        const bFav: number = b.isFavorite === true ? 1 : 0;
        if (aFav !== bFav) {
          return bFav - aFav;
        }
        if (a.profileId === this.selectedProfileId && b.profileId !== this.selectedProfileId) {
          return -1;
        }
        if (b.profileId === this.selectedProfileId && a.profileId !== this.selectedProfileId) {
          return 1;
        }
        return b.updatedAtMs - a.updatedAtMs;
      });
    }
    return out;
  }

  public computeSubscriptionRefreshDiff(
    sourceId: string,
    candidates: Array<ParsedProfileCandidate>
  ): SubscriptionRefreshDiff {
    let sourceName: string = '已保存订阅';
    for (let i = 0; i < this.subscriptions.length; i++) {
      if (this.subscriptions[i].sourceId === sourceId) {
        sourceName = this.subscriptions[i].name;
        break;
      }
    }

    const oldByHash: Map<string, StoredProfileMeta> = new Map<string, StoredProfileMeta>();
    const otherHashes: Set<string> = new Set<string>();
    for (let i = 0; i < this.profiles.length; i++) {
      const p: StoredProfileMeta = this.profiles[i];
      if (p.sourceId === sourceId) {
        oldByHash.set(p.dedupHash, p);
      } else {
        otherHashes.add(p.dedupHash);
      }
    }

    const seenBatch: Set<string> = new Set<string>();
    const retainedIds: Set<string> = new Set<string>();
    const addedNames: Array<string> = [];
    const updatedNames: Array<string> = [];
    const removedNames: Array<string> = [];
    const updatedProfileIds: Array<string> = [];
    const removedProfileIds: Array<string> = [];
    const affectedProfileIds: Array<string> = [];
    let unchangedCount: number = 0;
    let duplicateOtherSourceCount: number = 0;

    for (let i = 0; i < candidates.length; i++) {
      const cand: ParsedProfileCandidate = candidates[i];
      if (seenBatch.has(cand.dedupHash)) {
        continue;
      }
      seenBatch.add(cand.dedupHash);
      if (otherHashes.has(cand.dedupHash)) {
        duplicateOtherSourceCount += 1;
        continue;
      }
      const prior: StoredProfileMeta | undefined = oldByHash.get(cand.dedupHash);
      if (prior !== undefined) {
        retainedIds.add(prior.profileId);
        const changed: boolean = this.hasCandidateChangedComparedToPrior(prior, cand);
        if (changed) {
          updatedNames.push(cand.displayName);
          updatedProfileIds.push(prior.profileId);
          affectedProfileIds.push(prior.profileId);
        } else {
          unchangedCount += 1;
        }
      } else {
        addedNames.push(cand.displayName);
      }
    }

    let selectedProfileWillBeRemoved: boolean = false;
    oldByHash.forEach((oldMeta: StoredProfileMeta) => {
      if (!retainedIds.has(oldMeta.profileId)) {
        removedNames.push(oldMeta.name);
        removedProfileIds.push(oldMeta.profileId);
        affectedProfileIds.push(oldMeta.profileId);
        if (oldMeta.profileId === this.selectedProfileId) {
          selectedProfileWillBeRemoved = true;
        }
      }
    });

    const affectsSelectedProfile: boolean = this.selectedProfileId.length > 0 &&
      (selectedProfileWillBeRemoved || updatedProfileIds.indexOf(this.selectedProfileId) >= 0);

    return {
      sourceId: sourceId,
      sourceName: sourceName,
      addedCount: addedNames.length,
      updatedCount: updatedNames.length,
      removedCount: removedNames.length,
      unchangedCount: unchangedCount,
      duplicateOtherSourceCount: duplicateOtherSourceCount,
      addedNames: addedNames,
      updatedNames: updatedNames,
      removedNames: removedNames,
      updatedProfileIds: updatedProfileIds,
      removedProfileIds: removedProfileIds,
      affectedProfileIds: affectedProfileIds,
      affectsSelectedProfile: affectsSelectedProfile,
      selectedProfileWillBeRemoved: selectedProfileWillBeRemoved
    };
  }

  private hasCandidateChangedComparedToPrior(prior: StoredProfileMeta, cand: ParsedProfileCandidate): boolean {
    const p: AuthorizedOutboundProfile = cand.profile;
    const candTransport: ProxyTransportType = p.transport !== undefined ? p.transport.type : 'tcp';
    const priorTransport: ProxyTransportType = prior.transportType !== undefined ? prior.transportType : 'tcp';
    const candUtls: string = p.reality !== undefined ? p.reality.fingerprint : (p.utlsFingerprint ?? '');
    const candFlow: string = p.reality !== undefined ? p.reality.flow : (p.flow ?? '');
    const candAlpn: string = p.alpn !== undefined ? p.alpn.join(',') : '';
    const priorAlpn: string = prior.alpn !== undefined ? prior.alpn.join(',') : '';
    const candHy2Obfs: string = p.hysteria2 !== undefined ? p.hysteria2.obfsType : '';
    const candTuicCc: string = p.tuic !== undefined ? p.tuic.congestionControl : '';
    const candSsPlugin: string = p.ssPlugin !== undefined ? p.ssPlugin.plugin : '';
    if (
      prior.name !== cand.displayName ||
      prior.protocol !== p.protocol ||
      prior.serverPort !== p.serverPort ||
      prior.tlsEnabled !== p.tlsEnabled ||
      prior.hasReality !== (p.reality !== undefined) ||
      prior.utlsFingerprint !== candUtls ||
      prior.flow !== candFlow ||
      prior.cipherMethod !== p.cipherMethod ||
      prior.alterId !== p.alterId ||
      priorTransport !== candTransport ||
      priorAlpn !== candAlpn ||
      (prior.tlsInsecure === true) !== (p.tlsInsecure === true) ||
      (prior.hy2ObfsType ?? '') !== candHy2Obfs ||
      (prior.tuicCongestionControl ?? '') !== candTuicCc ||
      (prior.ssPluginName ?? '') !== candSsPlugin
    ) {
      return true;
    }
    if (!this.vault.isAvailable()) {
      return false;
    }
    const existingSecret = this.vault.loadProfileSecret(prior.profileId);
    if (!existingSecret.ok || !existingSecret.found || existingSecret.payload === null) {
      return true;
    }
    const oldSec = existingSecret.payload;
    if (
      oldSec.s !== p.server.trim() ||
      oldSec.c !== p.credential.trim() ||
      oldSec.n !== p.serverName.trim()
    ) {
      return true;
    }
    const newPubKey: string = p.reality !== undefined ? p.reality.publicKey : '';
    const newShortId: string = p.reality !== undefined ? p.reality.shortId : '';
    if ((oldSec.k ?? '') !== newPubKey || (oldSec.i ?? '') !== newShortId) {
      return true;
    }
    const newPath: string = p.transport !== undefined
      ? (p.transport.type === 'grpc' ? p.transport.serviceName : p.transport.path)
      : '';
    const newHost: string = p.transport !== undefined ? p.transport.host : '';
    if ((oldSec.p ?? '') !== newPath || (oldSec.th ?? '') !== newHost) {
      return true;
    }
    const newHy2Pass: string = p.hysteria2 !== undefined ? p.hysteria2.obfsPassword : '';
    const newTuicPass: string = p.tuic !== undefined ? p.tuic.password : '';
    const newSsOpts: string = p.ssPlugin !== undefined ? p.ssPlugin.pluginOpts : '';
    if (
      (oldSec.op ?? '') !== newHy2Pass ||
      (oldSec.tp ?? '') !== newTuicPass ||
      (oldSec.po ?? '') !== newSsOpts
    ) {
      return true;
    }
    return false;
  }

  public listSubscriptions(): Array<StoredSubscriptionMeta> {
    const out: Array<StoredSubscriptionMeta> = [];
    for (let i = 0; i < this.subscriptions.length; i++) {
      const s: StoredSubscriptionMeta = this.subscriptions[i];
      out.push({
        sourceId: s.sourceId,
        name: s.name,
        maskedHost: s.maskedHost,
        hasSavedUrlInVault: s.hasSavedUrlInVault,
        lastUpdatedAtMs: s.lastUpdatedAtMs,
        nodeCount: s.nodeCount,
        revision: s.revision !== undefined && s.revision > 0 ? s.revision : 1,
        uploadBytes: s.uploadBytes,
        downloadBytes: s.downloadBytes,
        totalBytes: s.totalBytes,
        expireAtSec: s.expireAtSec,
        autoRefreshEnabled: s.autoRefreshEnabled === true,
        autoRefreshIntervalHours: s.autoRefreshIntervalHours !== undefined && s.autoRefreshIntervalHours > 0
          ? s.autoRefreshIntervalHours
          : 24,
        lastAutoRefreshAttemptAtMs: s.lastAutoRefreshAttemptAtMs !== undefined ? s.lastAutoRefreshAttemptAtMs : 0,
        lastAutoRefreshCheckedAtMs: s.lastAutoRefreshCheckedAtMs !== undefined ? s.lastAutoRefreshCheckedAtMs : 0
      });
    }
    return out;
  }

  public getSubscriptionMeta(sourceId: string): StoredSubscriptionMeta | null {
    const all: Array<StoredSubscriptionMeta> = this.listSubscriptions();
    for (let i = 0; i < all.length; i++) {
      if (all[i].sourceId === sourceId) {
        return all[i];
      }
    }
    return null;
  }

  /**
   * Re-verifies that a subscription source still exists, matches the expected revision & saved URL,
   * and (for auto-refresh checks) still has auto-refresh enabled.
   * Called right after async HTTPS fetch completes AND right before confirming a refresh commit
   * so deleted/edited/disabled subscriptions never overwrite state or resurrect removed entries.
   */
  public verifySubscriptionForRefresh(
    sourceId: string,
    expectedRevision: number,
    expectedUrl: string,
    requireAutoRefreshEnabled: boolean
  ): SubscriptionRefreshValidation {
    const sub: StoredSubscriptionMeta | null = this.getSubscriptionMeta(sourceId);
    if (sub === null) {
      return {
        valid: false,
        reasonCode: 'ERR_SUBSCRIPTION_DELETED',
        reasonZh: '该订阅已被删除，本次更新预览已作废，不会重建已删除配置。',
        currentRevision: 0
      };
    }
    const curRev: number = sub.revision !== undefined && sub.revision > 0 ? sub.revision : 1;
    if (expectedRevision > 0 && curRev !== expectedRevision) {
      return {
        valid: false,
        reasonCode: 'ERR_SUBSCRIPTION_REVISION_CHANGED',
        reasonZh: '该订阅在拉取或确认期间已被修改，本次旧预览已失效，请重新检查更新。',
        currentRevision: curRev
      };
    }
    if (requireAutoRefreshEnabled && sub.autoRefreshEnabled !== true) {
      return {
        valid: false,
        reasonCode: 'ERR_SUBSCRIPTION_AUTO_REFRESH_DISABLED',
        reasonZh: '已关闭该订阅的前台自动检查更新，本次自动更新预览已取消。',
        currentRevision: curRev
      };
    }
    if (expectedUrl.length > 0) {
      const currentUrl: string | null = this.loadSubscriptionUrlFromVault(sourceId);
      if (currentUrl === null || currentUrl !== expectedUrl) {
        return {
          valid: false,
          reasonCode: 'ERR_SUBSCRIPTION_URL_CHANGED',
          reasonZh: '该订阅的更新地址已被更改或清除，本次旧预览已作废。',
          currentRevision: curRev
        };
      }
    }
    return {
      valid: true,
      reasonCode: '',
      reasonZh: '',
      currentRevision: curRev
    };
  }

  /**
   * Captures a complete recoverable snapshot of profiles, subscriptions, selectedProfileId,
   * and vault secrets/URLs so a multi-store import (e.g. nodes + Clash domain rules) can roll back
   * 100% atomically if the secondary store write fails.
   */
  public captureTransactionCheckpoint(): ProfileTransactionCheckpoint {
    const profilesSnap: Array<StoredProfileMeta> = [];
    const secretsSnap: Map<string, AuthorizedOutboundProfile> = new Map<string, AuthorizedOutboundProfile>();
    for (let i = 0; i < this.profiles.length; i++) {
      const meta: StoredProfileMeta = this.profiles[i];
      profilesSnap.push(this.cloneMeta(meta));
      const resolved: ResolvedProfileResult = this.resolveProfileForConnect(meta.profileId);
      if (resolved.ok && resolved.profile !== null) {
        secretsSnap.set(meta.profileId, resolved.profile);
      }
    }
    const subsSnap: Array<StoredSubscriptionMeta> = this.listSubscriptions();
    const urlsSnap: Map<string, string> = new Map<string, string>();
    for (let i = 0; i < subsSnap.length; i++) {
      const sid: string = subsSnap[i].sourceId;
      const savedUrl: string | null = this.loadSubscriptionUrlFromVault(sid);
      if (savedUrl !== null && savedUrl.length > 0) {
        urlsSnap.set(sid, savedUrl);
      }
    }
    return {
      selectedProfileId: this.selectedProfileId,
      profiles: profilesSnap,
      subscriptions: subsSnap,
      profileSecrets: secretsSnap,
      subscriptionUrls: urlsSnap
    };
  }

  /**
   * Restores metadata AND SecureCredentialVault secrets/URLs to a previously captured checkpoint,
   * verifying EVERY vault delete/save call and metadata persistence return value.
   * Never reports full rollback when any credential or metadata write fails.
   */
  public rollbackTransactionCheckpointDetailed(cp: ProfileTransactionCheckpoint): ProfileTransactionRollbackResult {
    const failedSteps: Array<string> = [];
    let vaultFailedCount: number = 0;
    const prevProfileIds: Set<string> = new Set<string>();
    for (let i = 0; i < cp.profiles.length; i++) {
      prevProfileIds.add(cp.profiles[i].profileId);
    }
    for (let i = 0; i < this.profiles.length; i++) {
      const curId: string = this.profiles[i].profileId;
      if (!prevProfileIds.has(curId)) {
        const delRes: VaultOpResult = this.vault.deleteProfileSecret(curId);
        if (!delRes.ok) {
          vaultFailedCount += 1;
          failedSteps.push(`delete_profile_secret:${delRes.errorCode || 'ERR_VAULT'}`);
        }
      }
    }
    cp.profileSecrets.forEach((profile: AuthorizedOutboundProfile, pid: string) => {
      const saveRes: VaultOpResult = this.vault.saveProfileSecret(pid, profile);
      if (!saveRes.ok) {
        vaultFailedCount += 1;
        failedSteps.push(`restore_profile_secret:${saveRes.errorCode || 'ERR_VAULT'}`);
      }
    });

    const prevSubIds: Set<string> = new Set<string>();
    for (let i = 0; i < cp.subscriptions.length; i++) {
      prevSubIds.add(cp.subscriptions[i].sourceId);
    }
    for (let i = 0; i < this.subscriptions.length; i++) {
      const curSid: string = this.subscriptions[i].sourceId;
      if (!prevSubIds.has(curSid)) {
        const delUrlRes: VaultOpResult = this.vault.deleteSubscriptionUrl(curSid);
        if (!delUrlRes.ok) {
          vaultFailedCount += 1;
          failedSteps.push(`delete_sub_url:${delUrlRes.errorCode || 'ERR_VAULT'}`);
        }
      }
    }
    cp.subscriptionUrls.forEach((url: string, sid: string) => {
      const saveUrlRes: VaultOpResult = this.vault.saveSubscriptionUrl(sid, url);
      if (!saveUrlRes.ok) {
        vaultFailedCount += 1;
        failedSteps.push(`restore_sub_url:${saveUrlRes.errorCode || 'ERR_VAULT'}`);
      }
    });

    this.profiles = cp.profiles.map((m: StoredProfileMeta) => this.cloneMeta(m));
    this.subscriptions = cp.subscriptions.slice();
    this.selectedProfileId = cp.selectedProfileId;
    const metadataOk: boolean = this.persist();
    if (!metadataOk) {
      failedSteps.push('persist_metadata');
    }
    const vaultOk: boolean = vaultFailedCount === 0;
    return {
      ok: vaultOk && metadataOk,
      vaultOk: vaultOk,
      metadataOk: metadataOk,
      failedSteps: failedSteps
    };
  }

  public rollbackTransactionCheckpoint(cp: ProfileTransactionCheckpoint): boolean {
    return this.rollbackTransactionCheckpointDetailed(cp).ok;
  }

  public getExistingDedupHashes(): Set<string> {
    const set: Set<string> = new Set<string>();
    for (let i = 0; i < this.profiles.length; i++) {
      set.add(this.profiles[i].dedupHash);
    }
    return set;
  }

  public previewImport(rawInput: string, sourceKind: ImportSourceKind): ProfileImportPreview {
    return ProfileImportParser.parseImportContent(rawInput, sourceKind, this.getExistingDedupHashes());
  }

  /**
   * Imports validated candidates, storing credentials STRICTLY in SecureCredentialVault.
   * Fail-closed: if platform secure storage fails on any entry, rolls back newly written vault
   * aliases from this batch and writes ZERO plaintext fallback to disk.
   */
  public commitCandidates(
    candidates: Array<ParsedProfileCandidate>,
    sourceKind: ImportSourceKind,
    sourceId: string = '',
    autoSelectFirst: boolean = true
  ): ProfileMutationResult {
    if (candidates.length === 0) {
      return {
        ok: false,
        importedCount: 0,
        updatedCount: 0,
        skippedDuplicateCount: 0,
        selectedProfileId: this.selectedProfileId,
        errorCode: 'ERR_IMPORT_EMPTY',
        errorMessage: '没有可导入的有效配置条目。'
      };
    }

    if (!this.vault.isAvailable()) {
      return {
        ok: false,
        importedCount: 0,
        updatedCount: 0,
        skippedDuplicateCount: 0,
        selectedProfileId: this.selectedProfileId,
        errorCode: 'ERR_VAULT_UNAVAILABLE',
        errorMessage: '系统安全存储不可用，已拒绝保存配置（严禁退回明文存储）。'
      };
    }

    const now: number = Date.now();
    const writtenNewIds: Array<string> = [];
    const stagedNewMetas: Array<StoredProfileMeta> = [];
    let skippedDuplicateCount: number = 0;
    const existingHashes: Set<string> = this.getExistingDedupHashes();

    for (let i = 0; i < candidates.length; i++) {
      const cand: ParsedProfileCandidate = candidates[i];
      if (existingHashes.has(cand.dedupHash)) {
        skippedDuplicateCount += 1;
        continue;
      }
      const newId: string = this.nextProfileId(now);
      const vaultRes: VaultOpResult = this.vault.saveProfileSecret(newId, cand.profile);
      if (!vaultRes.ok) {
        // Roll back any vault entries written earlier in this batch and verify each VaultOpResult.ok!
        let rbFailCount: number = 0;
        for (let r = 0; r < writtenNewIds.length; r++) {
          const rbRes: VaultOpResult = this.vault.deleteProfileSecret(writtenNewIds[r]);
          if (!rbRes.ok) {
            rbFailCount += 1;
          }
        }
        return {
          ok: false,
          importedCount: 0,
          updatedCount: 0,
          skippedDuplicateCount: skippedDuplicateCount,
          selectedProfileId: this.selectedProfileId,
          errorCode: rbFailCount > 0 ? 'ERR_VAULT_ROLLBACK_PARTIAL' : vaultRes.errorCode,
          errorMessage: rbFailCount > 0
            ? `${vaultRes.errorMessage}（且回滚清理 ${rbFailCount} 条临时密钥库条目失败，请检查设备存储与密钥库状态）`
            : vaultRes.errorMessage,
          partialRollbackFailure: rbFailCount > 0
        };
      }
      writtenNewIds.push(newId);
      existingHashes.add(cand.dedupHash);
      stagedNewMetas.push(this.buildMetaFromCandidate(newId, cand, sourceKind, sourceId, now));
    }

    if (stagedNewMetas.length === 0) {
      return {
        ok: false,
        importedCount: 0,
        updatedCount: 0,
        skippedDuplicateCount: skippedDuplicateCount,
        selectedProfileId: this.selectedProfileId,
        errorCode: 'ERR_ALL_DUPLICATES',
        errorMessage: '所有节点均已存在，未新增重复配置。'
      };
    }

    const prevProfiles: Array<StoredProfileMeta> = this.profiles.slice();
    const prevSelected: string = this.selectedProfileId;
    const hadValidSelection: boolean =
      prevSelected.length > 0 && this.findProfileIndex(prevSelected) >= 0;
    for (let i = 0; i < stagedNewMetas.length; i++) {
      this.profiles.push(stagedNewMetas[i]);
    }
    if (autoSelectFirst && !hadValidSelection) {
      this.selectedProfileId = stagedNewMetas[0].profileId;
    }

    if (!this.persist()) {
      // Roll back both memory & vault entries on metadata write failure, checking every VaultOpResult.ok!
      this.profiles = prevProfiles;
      this.selectedProfileId = prevSelected;
      let rbFailCount: number = 0;
      for (let r = 0; r < writtenNewIds.length; r++) {
        const rbRes: VaultOpResult = this.vault.deleteProfileSecret(writtenNewIds[r]);
        if (!rbRes.ok) {
          rbFailCount += 1;
        }
      }
      return {
        ok: false,
        importedCount: 0,
        updatedCount: 0,
        skippedDuplicateCount: skippedDuplicateCount,
        selectedProfileId: this.selectedProfileId,
        errorCode: rbFailCount > 0 ? 'ERR_METADATA_PERSIST_ROLLBACK_PARTIAL' : 'ERR_METADATA_PERSIST',
        errorMessage: rbFailCount > 0
          ? `写入配置元数据失败，且有 ${rbFailCount} 条临时密钥库条目未能自动清理，请检查存储空间并核对配置列表。`
          : '写入配置元数据失败，已完整回滚本次导入的节点与密钥库条目。',
        partialRollbackFailure: rbFailCount > 0
      };
    }

    return {
      ok: true,
      importedCount: stagedNewMetas.length,
      updatedCount: 0,
      skippedDuplicateCount: skippedDuplicateCount,
      selectedProfileId: this.selectedProfileId,
      sourceId: sourceId,
      committedProfileIds: writtenNewIds.slice(),
      errorCode: '',
      errorMessage: ''
    };
  }

  /**
   * Registers or refreshes an HTTPS subscription source.
   * Optionally saves the HTTPS subscription URL in SecureCredentialVault (never plaintext)
   * when `saveUrlForRefresh` is true.
   */
  public commitSubscriptionImport(
    sourceName: string,
    httpsUrl: string,
    saveUrlForRefresh: boolean,
    candidates: Array<ParsedProfileCandidate>,
    existingSourceId: string = '',
    quotaInfo?: SubscriptionQuotaInfo,
    expectedRevision: number = 0,
    requireExistingSource: boolean = false
  ): ProfileMutationResult {
    const urlCheck = ProfileImportParser.validateSubscriptionUrl(httpsUrl);
    if (!urlCheck.valid) {
      return {
        ok: false,
        importedCount: 0,
        updatedCount: 0,
        skippedDuplicateCount: 0,
        selectedProfileId: this.selectedProfileId,
        errorCode: 'ERR_SUB_URL_INVALID',
        errorMessage: urlCheck.errors.join(' ')
      };
    }
    if (candidates.length === 0) {
      return {
        ok: false,
        importedCount: 0,
        updatedCount: 0,
        skippedDuplicateCount: 0,
        selectedProfileId: this.selectedProfileId,
        errorCode: 'ERR_IMPORT_EMPTY',
        errorMessage: '订阅正文中未解析出有效节点。'
      };
    }
    if (!this.vault.isAvailable()) {
      return {
        ok: false,
        importedCount: 0,
        updatedCount: 0,
        skippedDuplicateCount: 0,
        selectedProfileId: this.selectedProfileId,
        errorCode: 'ERR_VAULT_UNAVAILABLE',
        errorMessage: '系统安全存储不可用，已拒绝保存订阅与节点凭据（禁止明文落盘）。'
      };
    }

    const now: number = Date.now();
    const sourceId: string = existingSourceId.length > 0 ? existingSourceId : this.nextSourceId(now);
    const isExistingSource: boolean = existingSourceId.length > 0;

    let priorSubRecord: StoredSubscriptionMeta | null = null;
    for (let i = 0; i < this.subscriptions.length; i++) {
      if (this.subscriptions[i].sourceId === sourceId) {
        priorSubRecord = this.subscriptions[i];
        break;
      }
    }
    if (requireExistingSource) {
      if (!isExistingSource || priorSubRecord === null) {
        return {
          ok: false,
          importedCount: 0,
          updatedCount: 0,
          skippedDuplicateCount: 0,
          selectedProfileId: this.selectedProfileId,
          errorCode: 'ERR_SUBSCRIPTION_DELETED',
          errorMessage: '该订阅已被删除，已中止提交并避免重建已删除的订阅。'
        };
      }
      const priorRev: number = priorSubRecord.revision !== undefined && priorSubRecord.revision > 0
        ? priorSubRecord.revision
        : 1;
      if (expectedRevision > 0 && priorRev !== expectedRevision) {
        return {
          ok: false,
          importedCount: 0,
          updatedCount: 0,
          skippedDuplicateCount: 0,
          selectedProfileId: this.selectedProfileId,
          errorCode: 'ERR_SUBSCRIPTION_REVISION_CHANGED',
          errorMessage: '该订阅在预览期间已发生变化，请重新检查更新后再确认。'
        };
      }
    }

    // 1. Back up prior subscription URL and ALL prior node secrets for this source BEFORE mutating vault
    const priorSubUrl: string | null = isExistingSource ? this.loadSubscriptionUrlFromVault(sourceId) : null;
    const oldSourceByHash: Map<string, StoredProfileMeta> = new Map<string, StoredProfileMeta>();
    const otherSourceHashes: Set<string> = new Set<string>();
    const nextProfiles: Array<StoredProfileMeta> = [];
    const priorSecretsBackup: Map<string, AuthorizedOutboundProfile> = new Map<string, AuthorizedOutboundProfile>();

    for (let i = 0; i < this.profiles.length; i++) {
      const existing: StoredProfileMeta = this.profiles[i];
      if (existing.sourceId === sourceId) {
        oldSourceByHash.set(existing.dedupHash, existing);
        const resolvedOld: ResolvedProfileResult = this.resolveProfileForConnect(existing.profileId);
        if (resolvedOld.ok && resolvedOld.profile !== null) {
          priorSecretsBackup.set(existing.profileId, resolvedOld.profile);
        }
      } else {
        otherSourceHashes.add(existing.dedupHash);
        nextProfiles.push(existing);
      }
    }

    const writtenNewIds: Array<string> = [];
    const overwrittenPriorIds: Array<string> = [];
    let urlMutatedInVault: boolean = false;

    const rollbackVaultMutations = (): Array<string> => {
      const failed: Array<string> = [];
      for (let r = 0; r < writtenNewIds.length; r++) {
        const resDel: VaultOpResult = this.vault.deleteProfileSecret(writtenNewIds[r]);
        if (!resDel.ok) {
          failed.push(`delete_new_secret:${resDel.errorCode || 'ERR_VAULT'}`);
        }
      }
      for (let r = 0; r < overwrittenPriorIds.length; r++) {
        const pid: string = overwrittenPriorIds[r];
        const orig: AuthorizedOutboundProfile | undefined = priorSecretsBackup.get(pid);
        if (orig !== undefined) {
          const resRestore: VaultOpResult = this.vault.saveProfileSecret(pid, orig);
          if (!resRestore.ok) {
            failed.push(`restore_prior_secret:${resRestore.errorCode || 'ERR_VAULT'}`);
          }
        }
      }
      if (urlMutatedInVault) {
        if (priorSubUrl !== null && priorSubUrl.length > 0) {
          const resUrl: VaultOpResult = this.vault.saveSubscriptionUrl(sourceId, priorSubUrl);
          if (!resUrl.ok) {
            failed.push(`restore_sub_url:${resUrl.errorCode || 'ERR_VAULT'}`);
          }
        } else {
          const resUrlDel: VaultOpResult = this.vault.deleteSubscriptionUrl(sourceId);
          if (!resUrlDel.ok) {
            failed.push(`delete_new_sub_url:${resUrlDel.errorCode || 'ERR_VAULT'}`);
          }
        }
      }
      return failed;
    };

    if (saveUrlForRefresh) {
      const saveUrlRes: VaultOpResult = this.vault.saveSubscriptionUrl(sourceId, urlCheck.normalizedUrl);
      if (!saveUrlRes.ok) {
        return {
          ok: false,
          importedCount: 0,
          updatedCount: 0,
          skippedDuplicateCount: 0,
          selectedProfileId: this.selectedProfileId,
          errorCode: saveUrlRes.errorCode,
          errorMessage: saveUrlRes.errorMessage
        };
      }
      urlMutatedInVault = true;
    }

    let importedCount: number = 0;
    let updatedCount: number = 0;
    let skippedDuplicateCount: number = 0;
    let firstCommittedProfileId: string = '';
    const retainedIds: Set<string> = new Set<string>();
    const seenBatch: Set<string> = new Set<string>();

    for (let i = 0; i < candidates.length; i++) {
      const cand: ParsedProfileCandidate = candidates[i];
      if (seenBatch.has(cand.dedupHash) || otherSourceHashes.has(cand.dedupHash)) {
        skippedDuplicateCount += 1;
        continue;
      }
      seenBatch.add(cand.dedupHash);

      const prior: StoredProfileMeta | undefined = oldSourceByHash.get(cand.dedupHash);
      const targetId: string = prior !== undefined ? prior.profileId : this.nextProfileId(now);
      if (firstCommittedProfileId.length === 0) {
        firstCommittedProfileId = targetId;
      }
      const vRes: VaultOpResult = this.vault.saveProfileSecret(targetId, cand.profile);
      if (!vRes.ok) {
        const rbFails: Array<string> = rollbackVaultMutations();
        return {
          ok: false,
          importedCount: 0,
          updatedCount: 0,
          skippedDuplicateCount: skippedDuplicateCount,
          selectedProfileId: this.selectedProfileId,
          errorCode: rbFails.length > 0 ? 'ERR_SUB_VAULT_ROLLBACK_PARTIAL' : vRes.errorCode,
          errorMessage: rbFails.length > 0
            ? `${vRes.errorMessage}（且回滚原订阅凭据有 ${rbFails.length} 步失败，请检查密钥库并重新核对订阅配置）`
            : vRes.errorMessage,
          partialRollbackFailure: rbFails.length > 0
        };
      }

      if (prior !== undefined) {
        retainedIds.add(prior.profileId);
        overwrittenPriorIds.push(prior.profileId);
        const refreshed: StoredProfileMeta = this.buildMetaFromCandidate(
          prior.profileId,
          cand,
          'https_subscription',
          sourceId,
          now
        );
        refreshed.createdAtMs = prior.createdAtMs;
        refreshed.lastUsedAtMs = prior.lastUsedAtMs;
        refreshed.lastVerifiedLatencyMs = prior.lastVerifiedLatencyMs;
        refreshed.isFavorite = prior.isFavorite === true;
        refreshed.lastLatencyCheckedAtMs = prior.lastLatencyCheckedAtMs ?? 0;
        refreshed.lastVerifiedCheckedAtMs = prior.lastVerifiedCheckedAtMs ?? 0;
        refreshed.lastLatencyReachable = prior.lastLatencyReachable ?? null;
        refreshed.lastLatencySource = prior.lastLatencySource;
        refreshed.lastTcpLatencyMs = prior.lastTcpLatencyMs ?? -1;
        refreshed.lastTcpCheckedAtMs = prior.lastTcpCheckedAtMs ?? 0;
        refreshed.lastTcpReachable = prior.lastTcpReachable ?? null;
        nextProfiles.push(refreshed);
        updatedCount += 1;
      } else {
        writtenNewIds.push(targetId);
        nextProfiles.push(this.buildMetaFromCandidate(targetId, cand, 'https_subscription', sourceId, now));
        importedCount += 1;
      }
    }

    if (importedCount === 0 && updatedCount === 0) {
      const rbFails: Array<string> = rollbackVaultMutations();
      return {
        ok: false,
        importedCount: 0,
        updatedCount: 0,
        skippedDuplicateCount: skippedDuplicateCount,
        selectedProfileId: this.selectedProfileId,
        errorCode: rbFails.length > 0 ? 'ERR_ALL_DUPLICATES_ROLLBACK_PARTIAL' : 'ERR_ALL_DUPLICATES',
        errorMessage: rbFails.length > 0
          ? `订阅中的节点均已存在于其他配置中（回滚临时订阅地址记录有 ${rbFails.length} 步失败，请检查配置列表）。`
          : '订阅中的节点均已存在于其他配置中。',
        partialRollbackFailure: rbFails.length > 0
      };
    }

    let priorAutoRefreshEnabled: boolean = false;
    let priorAutoRefreshIntervalHours: number = 24;
    let priorLastAutoRefreshAttemptAtMs: number = 0;
    let nextRevision: number = 1;
    if (priorSubRecord !== null) {
      priorAutoRefreshEnabled = priorSubRecord.autoRefreshEnabled === true;
      priorAutoRefreshIntervalHours = priorSubRecord.autoRefreshIntervalHours !== undefined &&
        priorSubRecord.autoRefreshIntervalHours > 0
        ? priorSubRecord.autoRefreshIntervalHours
        : 24;
      priorLastAutoRefreshAttemptAtMs = priorSubRecord.lastAutoRefreshAttemptAtMs ?? 0;
      const curRev: number = priorSubRecord.revision !== undefined && priorSubRecord.revision > 0
        ? priorSubRecord.revision
        : 1;
      nextRevision = curRev + 1;
    }

    const safeSubName: string = ProfileImportParser.sanitizeDisplayName(
      sourceName,
      `订阅 · ${urlCheck.maskedHost}`
    );
    const subMeta: StoredSubscriptionMeta = {
      sourceId: sourceId,
      name: safeSubName,
      maskedHost: urlCheck.maskedHost,
      hasSavedUrlInVault: saveUrlForRefresh,
      lastUpdatedAtMs: now,
      nodeCount: importedCount + updatedCount,
      revision: nextRevision,
      autoRefreshEnabled: saveUrlForRefresh ? priorAutoRefreshEnabled : false,
      autoRefreshIntervalHours: priorAutoRefreshIntervalHours,
      lastAutoRefreshAttemptAtMs: priorLastAutoRefreshAttemptAtMs,
      lastAutoRefreshCheckedAtMs: now
    };
    if (quotaInfo !== undefined) {
      subMeta.uploadBytes = quotaInfo.uploadBytes;
      subMeta.downloadBytes = quotaInfo.downloadBytes;
      subMeta.totalBytes = quotaInfo.totalBytes;
      subMeta.expireAtSec = quotaInfo.expireAtSec;
    }

    const nextSubs: Array<StoredSubscriptionMeta> = [];
    let replacedSub: boolean = false;
    for (let i = 0; i < this.subscriptions.length; i++) {
      if (this.subscriptions[i].sourceId === sourceId) {
        nextSubs.push(subMeta);
        replacedSub = true;
      } else {
        nextSubs.push(this.subscriptions[i]);
      }
    }
    if (!replacedSub) {
      nextSubs.push(subMeta);
    }

    const prevProfiles: Array<StoredProfileMeta> = this.profiles;
    const prevSubs: Array<StoredSubscriptionMeta> = this.subscriptions;
    const prevSel: string = this.selectedProfileId;
    const hadValidSelection: boolean = prevSel.length > 0 && this.findProfileIndex(prevSel) >= 0;

    this.profiles = nextProfiles;
    this.subscriptions = nextSubs;
    if (this.selectedProfileId.length === 0 || this.findProfileIndex(this.selectedProfileId) < 0) {
      // Never fall back to profiles[0]: it is usually a node from ANOTHER source, so a refresh that
      // removed the selected node silently moved the user's exit there. Clear the selection and let
      // the user choose. Only the first import of a brand-new source with no prior valid selection
      // still auto-selects, and then it selects that import's own first node.
      this.selectedProfileId = !hadValidSelection && priorSubRecord === null ? firstCommittedProfileId : '';
    }

    // 2. Commit metadata atomically BEFORE deleting stale old vault secrets so failure restores 100% of old working state
    if (!this.persist()) {
      this.profiles = prevProfiles;
      this.subscriptions = prevSubs;
      this.selectedProfileId = prevSel;
      const rbFails: Array<string> = rollbackVaultMutations();
      return {
        ok: false,
        importedCount: 0,
        updatedCount: 0,
        skippedDuplicateCount: skippedDuplicateCount,
        selectedProfileId: this.selectedProfileId,
        errorCode: rbFails.length > 0 ? 'ERR_METADATA_PERSIST_ROLLBACK_PARTIAL' : 'ERR_METADATA_PERSIST',
        errorMessage: rbFails.length > 0
          ? `保存订阅元数据失败，且密钥库回滚有 ${rbFails.length} 步未能恢复原凭据，请检查存储空间并重新核对订阅配置。`
          : '保存订阅元数据失败，已完整回滚原配置与受保护凭据。',
        partialRollbackFailure: rbFails.length > 0
      };
    }

    // 3. Only AFTER persist() succeeded: clean up stale removed nodes' vault secrets and remove URL if opt-out
    let cleanupFailCount: number = 0;
    oldSourceByHash.forEach((oldMeta: StoredProfileMeta) => {
      if (!retainedIds.has(oldMeta.profileId)) {
        const delRes: VaultOpResult = this.vault.deleteProfileSecret(oldMeta.profileId);
        if (!delRes.ok) {
          cleanupFailCount += 1;
        }
      }
    });
    if (!saveUrlForRefresh && priorSubUrl !== null) {
      const delUrlRes: VaultOpResult = this.vault.deleteSubscriptionUrl(sourceId);
      if (!delUrlRes.ok) {
        cleanupFailCount += 1;
      }
    }

    const committedSourceIds: Array<string> = [];
    for (let i = 0; i < this.profiles.length; i++) {
      if (this.profiles[i].sourceId === sourceId) {
        committedSourceIds.push(this.profiles[i].profileId);
      }
    }

    return {
      ok: true,
      importedCount: importedCount,
      updatedCount: updatedCount,
      skippedDuplicateCount: skippedDuplicateCount,
      selectedProfileId: this.selectedProfileId,
      sourceId: sourceId,
      committedProfileIds: committedSourceIds,
      errorCode: '',
      errorMessage: '',
      vaultCleanupWarning: cleanupFailCount > 0
        ? `（有 ${cleanupFailCount} 条旧密钥库残留条目未能自动清除，不影响当前使用，可在设置中重试清理）`
        : ''
    };
  }

  /**
   * Maps any stored or requested value onto an allowed check interval. Missing or invalid values use
   * the default; other values move UP to the next allowed interval so a subscription is never checked
   * more often than its owner chose (values above 7 days stay at 7 days, the longest choice).
   */
  public static normalizeSubscriptionCheckIntervalHours(hours?: number): number {
    if (hours === undefined || !Number.isFinite(hours) || hours <= 0) {
      return SUB_CHECK_DEFAULT_INTERVAL_HOURS;
    }
    for (let i = 0; i < SUB_CHECK_INTERVAL_OPTIONS_HOURS.length; i++) {
      if (hours <= SUB_CHECK_INTERVAL_OPTIONS_HOURS[i]) {
        return SUB_CHECK_INTERVAL_OPTIONS_HOURS[i];
      }
    }
    return SUB_CHECK_INTERVAL_OPTIONS_HOURS[SUB_CHECK_INTERVAL_OPTIONS_HOURS.length - 1];
  }

  /**
   * Turns the foreground update check of one subscription on or off and/or sets its interval.
   *
   * - `intervalHours` omitted keeps the interval already chosen (24 hours when none was).
   * - The interval is normalized by `normalizeSubscriptionCheckIntervalHours`, the same rule
   *   scheduling uses.
   * - When the change cannot be written, the switch, the interval AND the revision are restored,
   *   so nothing in memory differs from disk and an open refresh preview is not invalidated.
   * - `ERR_SUB_URL_NOT_SAVED` (the address was never saved) is reported separately from
   *   `ERR_SUB_AUTO_REFRESH_PERSIST` (the write failed).
   */
  public setSubscriptionAutoRefreshDetailed(
    sourceId: string,
    enabled: boolean,
    intervalHours?: number
  ): SubscriptionAutoRefreshSaveResult {
    for (let i = 0; i < this.subscriptions.length; i++) {
      const subItem: StoredSubscriptionMeta = this.subscriptions[i];
      if (subItem.sourceId !== sourceId) {
        continue;
      }
      const prevEnabled: boolean | undefined = subItem.autoRefreshEnabled;
      const prevInterval: number | undefined = subItem.autoRefreshIntervalHours;
      const prevRevision: number | undefined = subItem.revision;
      const curRev: number = prevRevision !== undefined && prevRevision > 0 ? prevRevision : 1;
      const curInterval: number = ProfileStore.normalizeSubscriptionCheckIntervalHours(prevInterval);
      if (enabled && !subItem.hasSavedUrlInVault) {
        return {
          ok: false,
          errorCode: 'ERR_SUB_URL_NOT_SAVED',
          enabled: prevEnabled === true,
          intervalHours: curInterval,
          revision: curRev
        };
      }
      const nextInterval: number = intervalHours !== undefined
        ? ProfileStore.normalizeSubscriptionCheckIntervalHours(intervalHours)
        : curInterval;
      subItem.autoRefreshEnabled = enabled;
      subItem.autoRefreshIntervalHours = nextInterval;
      subItem.revision = curRev + 1;
      if (!this.persist()) {
        subItem.autoRefreshEnabled = prevEnabled;
        subItem.autoRefreshIntervalHours = prevInterval;
        subItem.revision = prevRevision;
        return {
          ok: false,
          errorCode: 'ERR_SUB_AUTO_REFRESH_PERSIST',
          enabled: prevEnabled === true,
          intervalHours: curInterval,
          revision: curRev
        };
      }
      return {
        ok: true,
        errorCode: '',
        enabled: enabled,
        intervalHours: nextInterval,
        revision: curRev + 1
      };
    }
    return {
      ok: false,
      errorCode: 'ERR_SUB_NOT_FOUND',
      enabled: false,
      intervalHours: SUB_CHECK_DEFAULT_INTERVAL_HOURS,
      revision: 0
    };
  }

  public setSubscriptionAutoRefresh(
    sourceId: string,
    enabled: boolean,
    intervalHours?: number
  ): boolean {
    return this.setSubscriptionAutoRefreshDetailed(sourceId, enabled, intervalHours).ok;
  }

  public markSubscriptionAutoRefreshAttempt(sourceId: string, attemptedAtMs: number = Date.now()): boolean {
    for (let i = 0; i < this.subscriptions.length; i++) {
      if (this.subscriptions[i].sourceId === sourceId) {
        this.subscriptions[i].lastAutoRefreshAttemptAtMs = attemptedAtMs;
        return this.persist();
      }
    }
    return false;
  }

  /**
   * Updates lastAutoRefreshCheckedAtMs and (when valid) traffic quota / expiry metadata for a subscription
   * WITHOUT altering profiles, selectedProfileId, or vault credentials. Prevents unchanged subscriptions
   * from repeatedly firing due checks and starving other due subscriptions.
   */
  public updateSubscriptionMetadataOnly(
    sourceId: string,
    quotaInfo?: SubscriptionQuotaInfo,
    checkedAtMs: number = Date.now()
  ): boolean {
    for (let i = 0; i < this.subscriptions.length; i++) {
      if (this.subscriptions[i].sourceId === sourceId) {
        this.subscriptions[i].lastAutoRefreshCheckedAtMs = checkedAtMs;
        this.subscriptions[i].lastAutoRefreshAttemptAtMs = checkedAtMs;
        if (
          quotaInfo !== undefined &&
          (quotaInfo.totalBytes > 0 ||
            quotaInfo.uploadBytes > 0 ||
            quotaInfo.downloadBytes > 0 ||
            quotaInfo.expireAtSec > 0)
        ) {
          this.subscriptions[i].uploadBytes = quotaInfo.uploadBytes;
          this.subscriptions[i].downloadBytes = quotaInfo.downloadBytes;
          this.subscriptions[i].totalBytes = quotaInfo.totalBytes;
          this.subscriptions[i].expireAtSec = quotaInfo.expireAtSec;
        }
        return this.persist();
      }
    }
    return false;
  }

  public loadSubscriptionUrlFromVault(sourceId: string): string | null {
    const res = this.vault.loadSubscriptionUrl(sourceId);
    if (!res.ok || !res.found || res.url.length === 0) {
      return null;
    }
    return res.url;
  }

  public selectProfile(profileId: string): boolean {
    const idx: number = this.findProfileIndex(profileId);
    if (idx < 0) {
      return false;
    }
    const previousId: string = this.selectedProfileId;
    const previousUse: number = this.profiles[idx].lastUsedAtMs;
    this.selectedProfileId = profileId;
    this.profiles[idx].lastUsedAtMs = Date.now();
    if (!this.persist()) {
      this.selectedProfileId = previousId;
      this.profiles[idx].lastUsedAtMs = previousUse;
      return false;
    }
    return true;
  }

  public renameProfile(profileId: string, newName: string): boolean {
    const idx: number = this.findProfileIndex(profileId);
    if (idx < 0) {
      return false;
    }
    const safeName: string = ProfileImportParser.sanitizeDisplayName(newName, '');
    if (safeName.length === 0) {
      return false;
    }
    const prevName: string = this.profiles[idx].name;
    const prevRegion: string = this.profiles[idx].regionTag;
    const prevUpdatedAtMs: number = this.profiles[idx].updatedAtMs;
    this.profiles[idx].name = safeName;
    this.profiles[idx].regionTag = ProfileImportParser.inferRegionTag(safeName);
    this.profiles[idx].updatedAtMs = Date.now();
    if (!this.persist()) {
      this.profiles[idx].name = prevName;
      this.profiles[idx].regionTag = prevRegion;
      this.profiles[idx].updatedAtMs = prevUpdatedAtMs;
      return false;
    }
    return true;
  }

  public toggleFavorite(profileId: string): boolean {
    const idx: number = this.findProfileIndex(profileId);
    if (idx < 0) {
      return false;
    }
    const prevFav: boolean = this.profiles[idx].isFavorite === true;
    const prevUpdatedAtMs: number = this.profiles[idx].updatedAtMs;
    this.profiles[idx].isFavorite = !prevFav;
    this.profiles[idx].updatedAtMs = Date.now();
    if (!this.persist()) {
      this.profiles[idx].isFavorite = prevFav;
      this.profiles[idx].updatedAtMs = prevUpdatedAtMs;
      return false;
    }
    return true;
  }

  public recordVerifiedLatency(profileId: string, latencyMs: number): void {
    const idx: number = this.findProfileIndex(profileId);
    if (idx < 0 || latencyMs <= 0) {
      return;
    }
    const now: number = Date.now();
    this.profiles[idx].lastVerifiedLatencyMs = Math.round(latencyMs);
    this.profiles[idx].lastVerifiedCheckedAtMs = now;
    this.profiles[idx].lastLatencyCheckedAtMs = now;
    this.profiles[idx].lastLatencyReachable = true;
    this.profiles[idx].lastLatencySource = 'tunnel_verified';
    this.profiles[idx].updatedAtMs = now;
    this.persist();
  }

  /**
   * Records a TCP port handshake probe result ONLY into the separate TCP latency fields
   * (`lastTcpLatencyMs` / `lastTcpCheckedAtMs` / `lastTcpReachable`).
   * NEVER writes `lastVerifiedLatencyMs` or `lastVerifiedCheckedAtMs`, preserving strict honesty
   * between TCP port reachability and real end-to-end tunnel verification.
   */
  public recordTcpLatencyCheckResult(
    profileId: string,
    latencyMs: number,
    checkedAtMs: number = Date.now(),
    timedOut: boolean = false
  ): boolean {
    const idx: number = this.findProfileIndex(profileId);
    if (idx < 0) {
      return false;
    }
    // A TCP handshake result is never stored on a UDP (QUIC) node: it would read as "down" or "up".
    if (!ProfileStore.isTcpPortCheckMeaningful(this.profiles[idx].protocol)) {
      return false;
    }
    if (latencyMs > 0) {
      this.profiles[idx].lastTcpLatencyMs = Math.round(latencyMs);
      this.profiles[idx].lastTcpReachable = true;
      this.profiles[idx].lastTcpTimedOut = false;
    } else {
      this.profiles[idx].lastTcpLatencyMs = -1;
      this.profiles[idx].lastTcpReachable = false;
      this.profiles[idx].lastTcpTimedOut = timedOut === true;
    }
    this.profiles[idx].lastTcpCheckedAtMs = checkedAtMs;
    if (
      this.profiles[idx].lastLatencySource === undefined &&
      this.profiles[idx].lastVerifiedLatencyMs <= 0
    ) {
      this.profiles[idx].lastLatencySource = 'tcp_probe';
    }
    this.profiles[idx].updatedAtMs = checkedAtMs;
    return this.persist();
  }

  /**
   * Records an on-demand latency check result. Defaults to `kind = 'tcp'` so raw TCP handshake
   * probes NEVER overwrite real tunnel-verified `lastVerifiedLatencyMs`.
   */
  public recordLatencyCheckResult(
    profileId: string,
    latencyMs: number,
    checkedAtMs: number = Date.now(),
    kind: 'tcp' | 'tunnel_verified' = 'tcp'
  ): boolean {
    if (kind === 'tcp') {
      return this.recordTcpLatencyCheckResult(profileId, latencyMs, checkedAtMs);
    }
    const idx: number = this.findProfileIndex(profileId);
    if (idx < 0) {
      return false;
    }
    if (latencyMs > 0) {
      this.profiles[idx].lastVerifiedLatencyMs = Math.round(latencyMs);
      this.profiles[idx].lastLatencyReachable = true;
    } else {
      this.profiles[idx].lastVerifiedLatencyMs = -1;
      this.profiles[idx].lastLatencyReachable = false;
    }
    this.profiles[idx].lastVerifiedCheckedAtMs = checkedAtMs;
    this.profiles[idx].lastLatencyCheckedAtMs = checkedAtMs;
    this.profiles[idx].lastLatencySource = 'tunnel_verified';
    this.profiles[idx].updatedAtMs = checkedAtMs;
    return this.persist();
  }

  public clearAllLatencyHistory(): boolean {
    // A failed write must leave the old values visible and retryable.
    const previous: Array<StoredProfileMeta> = this.profiles;
    this.profiles = previous.map((m: StoredProfileMeta): StoredProfileMeta => this.cloneMeta(m));
    let changed: boolean = false;
    for (let i = 0; i < this.profiles.length; i++) {
      const p: StoredProfileMeta = this.profiles[i];
      if (
        p.lastVerifiedLatencyMs !== -1 ||
        (p.lastVerifiedCheckedAtMs ?? 0) > 0 ||
        (p.lastLatencyCheckedAtMs ?? 0) > 0 ||
        p.lastLatencyReachable !== null ||
        p.lastLatencySource !== undefined ||
        (p.lastTcpLatencyMs ?? -1) !== -1 ||
        (p.lastTcpCheckedAtMs ?? 0) > 0 ||
        (p.lastTcpReachable ?? null) !== null ||
        p.lastTcpTimedOut === true
      ) {
        p.lastVerifiedLatencyMs = -1;
        p.lastVerifiedCheckedAtMs = 0;
        p.lastLatencyCheckedAtMs = 0;
        p.lastLatencyReachable = null;
        p.lastLatencySource = undefined;
        p.lastTcpLatencyMs = -1;
        p.lastTcpCheckedAtMs = 0;
        p.lastTcpReachable = null;
        p.lastTcpTimedOut = false;
        changed = true;
      }
    }
    if (!changed || !this.persist()) {
      this.profiles = previous;
      return !changed;
    }
    return true;
  }

  public deleteProfileDetailed(profileId: string): ProfileDeleteResult {
    const idx: number = this.findProfileIndex(profileId);
    if (idx < 0) {
      return {
        ok: false,
        metadataDeleted: false,
        vaultCleanupOk: true,
        failedVaultSteps: [],
        errorMessage: '未找到要删除的节点配置。'
      };
    }
    const prevProfiles: Array<StoredProfileMeta> = this.profiles.map((p: StoredProfileMeta) => this.cloneMeta(p));
    const prevSubs: Array<StoredSubscriptionMeta> = this.listSubscriptions();
    const prevSel: string = this.selectedProfileId;

    const target: StoredProfileMeta = this.profiles[idx];
    this.profiles.splice(idx, 1);

    let deleteEmptySubUrl: boolean = false;
    if (target.sourceId.length > 0) {
      let remaining: number = 0;
      for (let i = 0; i < this.profiles.length; i++) {
        if (this.profiles[i].sourceId === target.sourceId) {
          remaining += 1;
        }
      }
      for (let j = this.subscriptions.length - 1; j >= 0; j--) {
        if (this.subscriptions[j].sourceId === target.sourceId) {
          if (remaining === 0) {
            deleteEmptySubUrl = this.subscriptions[j].hasSavedUrlInVault;
            this.subscriptions.splice(j, 1);
          } else {
            this.subscriptions[j].nodeCount = remaining;
            const revision: number | undefined = this.subscriptions[j].revision;
            const curRev: number = revision !== undefined && revision > 0 ? revision : 1;
            this.subscriptions[j].revision = curRev + 1;
          }
        }
      }
    }

    if (this.selectedProfileId === profileId) {
      this.selectedProfileId = '';
    }

    // Persist metadata FIRST so any storage failure keeps 100% of old profiles AND vault secrets intact!
    if (!this.persist()) {
      this.profiles = prevProfiles;
      this.subscriptions = prevSubs;
      this.selectedProfileId = prevSel;
      return {
        ok: false,
        metadataDeleted: false,
        vaultCleanupOk: true,
        failedVaultSteps: [],
        errorMessage: '删除配置写入失败，已保留原配置与密钥库凭据。'
      };
    }

    const failedVaultSteps: Array<string> = [];
    const secretDelRes: VaultOpResult = this.vault.deleteProfileSecret(target.profileId);
    if (!secretDelRes.ok) {
      failedVaultSteps.push(`delete_profile_secret:${secretDelRes.errorCode || 'ERR_VAULT'}`);
    }
    if (deleteEmptySubUrl && target.sourceId.length > 0) {
      const urlDelRes: VaultOpResult = this.vault.deleteSubscriptionUrl(target.sourceId);
      if (!urlDelRes.ok) {
        failedVaultSteps.push(`delete_sub_url:${urlDelRes.errorCode || 'ERR_VAULT'}`);
      }
    }
    return {
      ok: true,
      metadataDeleted: true,
      vaultCleanupOk: failedVaultSteps.length === 0,
      failedVaultSteps: failedVaultSteps,
      errorMessage: failedVaultSteps.length > 0
        ? `节点元数据已删除，但系统密钥库清理有 ${failedVaultSteps.length} 项失败（${failedVaultSteps[0]}），请稍后重试清理。`
        : ''
    };
  }

  public deleteProfile(profileId: string): boolean {
    return this.deleteProfileDetailed(profileId).ok;
  }

  public deleteSubscriptionSourceDetailed(sourceId: string): ProfileDeleteResult {
    const prevProfiles: Array<StoredProfileMeta> = this.profiles.map((p: StoredProfileMeta) => this.cloneMeta(p));
    const prevSubs: Array<StoredSubscriptionMeta> = this.listSubscriptions();
    const prevSel: string = this.selectedProfileId;
    const removedProfileIds: Array<string> = [];
    let removedAny: boolean = false;
    let hadSavedUrlInVault: boolean = false;

    for (let i = this.profiles.length - 1; i >= 0; i--) {
      if (this.profiles[i].sourceId === sourceId) {
        removedProfileIds.push(this.profiles[i].profileId);
        this.profiles.splice(i, 1);
        removedAny = true;
      }
    }
    for (let j = this.subscriptions.length - 1; j >= 0; j--) {
      if (this.subscriptions[j].sourceId === sourceId) {
        if (this.subscriptions[j].hasSavedUrlInVault) {
          hadSavedUrlInVault = true;
        }
        this.subscriptions.splice(j, 1);
        removedAny = true;
      }
    }
    if (!removedAny) {
      return {
        ok: false,
        metadataDeleted: false,
        vaultCleanupOk: true,
        failedVaultSteps: [],
        errorMessage: '未找到要删除的订阅源。'
      };
    }

    if (this.findProfileIndex(this.selectedProfileId) < 0) {
      this.selectedProfileId = '';
    }

    // Persist metadata FIRST so storage failure never destroys vault secrets!
    if (!this.persist()) {
      this.profiles = prevProfiles;
      this.subscriptions = prevSubs;
      this.selectedProfileId = prevSel;
      return {
        ok: false,
        metadataDeleted: false,
        vaultCleanupOk: true,
        failedVaultSteps: [],
        errorMessage: '删除订阅写入失败，已保留原订阅及节点凭据。'
      };
    }

    const failedVaultSteps: Array<string> = [];
    for (let i = 0; i < removedProfileIds.length; i++) {
      const delRes: VaultOpResult = this.vault.deleteProfileSecret(removedProfileIds[i]);
      if (!delRes.ok) {
        failedVaultSteps.push(`delete_profile_secret:${delRes.errorCode || 'ERR_VAULT'}`);
      }
    }
    if (hadSavedUrlInVault) {
      const urlDelRes: VaultOpResult = this.vault.deleteSubscriptionUrl(sourceId);
      if (!urlDelRes.ok) {
        failedVaultSteps.push(`delete_sub_url:${urlDelRes.errorCode || 'ERR_VAULT'}`);
      }
    } else {
      // Best-effort cleanup of any legacy orphan URL entry; only fail-warn if vault explicitly errors
      const urlDelRes: VaultOpResult = this.vault.deleteSubscriptionUrl(sourceId);
      if (!urlDelRes.ok) {
        failedVaultSteps.push(`delete_sub_url:${urlDelRes.errorCode || 'ERR_VAULT'}`);
      }
    }
    return {
      ok: true,
      metadataDeleted: true,
      vaultCleanupOk: failedVaultSteps.length === 0,
      failedVaultSteps: failedVaultSteps,
      errorMessage: failedVaultSteps.length > 0
        ? `订阅及节点元数据已删除，但系统密钥库清理有 ${failedVaultSteps.length} 项失败（${failedVaultSteps[0]}），请稍后检查。`
        : ''
    };
  }

  public deleteSubscriptionSource(sourceId: string): boolean {
    return this.deleteSubscriptionSourceDetailed(sourceId).ok;
  }

  public resolveSelectedProfileForConnect(): ResolvedProfileResult {
    if (this.selectedProfileId.length === 0) {
      return {
        ok: false,
        meta: null,
        profile: null,
        errorCode: 'ERR_NO_PROFILE_SELECTED',
        errorMessage: this.profiles.length > 0
          ? '当前未选择节点，请先在“配置”页选择一个节点后再连接。'
          : '尚未添加连接配置，请先在“配置”页导入节点。'
      };
    }
    return this.resolveProfileForConnect(this.selectedProfileId);
  }

  public resolveProfileForConnect(profileId: string): ResolvedProfileResult {
    const meta: StoredProfileMeta | null = this.getProfileMeta(profileId);
    if (meta === null) {
      return {
        ok: false,
        meta: null,
        profile: null,
        errorCode: 'ERR_PROFILE_NOT_FOUND',
        errorMessage: '所选配置不存在，请重新选择或导入配置。'
      };
    }

    const secretRes: ProfileSecretLoadResult = this.vault.loadProfileSecret(profileId);
    if (!secretRes.ok) {
      return {
        ok: false,
        meta: meta,
        profile: null,
        errorCode: secretRes.errorCode,
        errorMessage: secretRes.errorMessage
      };
    }
    if (!secretRes.found || secretRes.payload === null) {
      return {
        ok: false,
        meta: meta,
        profile: null,
        errorCode: 'ERR_VAULT_SECRET_MISSING',
        errorMessage: '系统安全存储中缺少该节点的受保护凭据，请删除后重新导入。'
      };
    }

    let reality: RealityProfile | undefined = undefined;
    if (meta.hasReality) {
      reality = {
        publicKey: secretRes.payload.k ?? '',
        shortId: secretRes.payload.i ?? '',
        fingerprint: meta.utlsFingerprint.length > 0 ? meta.utlsFingerprint : 'chrome',
        flow: meta.flow
      };
    }

    let transport: TransportProfile | undefined = undefined;
    if (meta.transportType !== undefined && meta.transportType !== 'tcp') {
      transport = {
        type: meta.transportType,
        path: meta.transportType === 'grpc' ? '' : (secretRes.payload.p ?? '/'),
        host: secretRes.payload.th ?? '',
        serviceName: meta.transportType === 'grpc' ? (secretRes.payload.p ?? '') : '',
        maxEarlyData: meta.wsMaxEarlyData,
        earlyDataHeaderName: meta.wsEarlyDataHeaderName
      };
    }

    let hysteria2: Hysteria2Options | undefined = undefined;
    if (
      meta.protocol === 'hysteria2' &&
      ((meta.hy2ObfsType !== undefined && meta.hy2ObfsType.length > 0) ||
        (meta.hy2UpMbps !== undefined && meta.hy2UpMbps > 0) ||
        (meta.hy2DownMbps !== undefined && meta.hy2DownMbps > 0))
    ) {
      hysteria2 = {
        obfsType: meta.hy2ObfsType ?? '',
        obfsPassword: secretRes.payload.op ?? '',
        upMbps: meta.hy2UpMbps,
        downMbps: meta.hy2DownMbps
      };
    }

    let tuic: TuicOptions | undefined = undefined;
    if (meta.protocol === 'tuic') {
      tuic = {
        password: secretRes.payload.tp ?? '',
        congestionControl: meta.tuicCongestionControl !== undefined && meta.tuicCongestionControl.length > 0
          ? meta.tuicCongestionControl
          : 'bbr',
        udpRelayMode: meta.tuicUdpRelayMode !== undefined && meta.tuicUdpRelayMode.length > 0
          ? meta.tuicUdpRelayMode
          : 'native',
        zeroRttHandshake: meta.tuicZeroRtt === true
      };
    }

    let ssPlugin: ShadowsocksPluginOptions | undefined = undefined;
    if (meta.protocol === 'shadowsocks' && meta.ssPluginName !== undefined && meta.ssPluginName.length > 0) {
      ssPlugin = {
        plugin: meta.ssPluginName,
        pluginOpts: secretRes.payload.po ?? ''
      };
    }

    const resolved: AuthorizedOutboundProfile = {
      profileId: meta.profileId,
      label: meta.name,
      protocol: meta.protocol,
      server: secretRes.payload.s,
      serverPort: meta.serverPort,
      credential: secretRes.payload.c,
      tlsEnabled: meta.tlsEnabled,
      serverName: secretRes.payload.n,
      cipherMethod: meta.cipherMethod,
      alterId: meta.alterId,
      reality: reality,
      transport: transport,
      alpn: meta.alpn !== undefined && meta.alpn.length > 0 ? meta.alpn.slice() : undefined,
      utlsFingerprint: !meta.hasReality && meta.utlsFingerprint.length > 0 ? meta.utlsFingerprint : undefined,
      tlsInsecure: meta.tlsInsecure === true ? true : undefined,
      flow: !meta.hasReality && meta.flow.length > 0 ? meta.flow : undefined,
      hysteria2: hysteria2,
      tuic: tuic,
      ssPlugin: ssPlugin
    };

    const validation = ProfileConfigManager.validateProfile(resolved);
    if (!validation.valid) {
      return {
        ok: false,
        meta: meta,
        profile: null,
        errorCode: 'ERR_PROFILE_INVALID',
        errorMessage: validation.errors.join('；')
      };
    }

    return {
      ok: true,
      meta: meta,
      profile: resolved,
      errorCode: '',
      errorMessage: ''
    };
  }

  /**
   * Securely resolves all additional profiles referenced by per-app/per-service node routing
   * (skipping the primary profileId which already compiles as the main 'proxy' outbound).
   * Fails explicitly if any assigned node is missing or its vault secret is unavailable so traffic
   * is NEVER silently misrouted to the wrong exit region.
   */
  public resolveExtraProfilesForRouting(
    profileIds: Array<string>,
    primaryProfileId: string
  ): ExtraProfilesResolutionResult {
    const entries: Array<ExtraOutboundProfileEntry> = [];
    const missingProfileIds: Array<string> = [];
    const errorNotes: Array<string> = [];
    const seen: Set<string> = new Set<string>();

    for (let i = 0; i < profileIds.length; i++) {
      const pid: string = profileIds[i].trim();
      if (pid.length === 0 || pid === primaryProfileId || seen.has(pid)) {
        continue;
      }
      seen.add(pid);
      const res: ResolvedProfileResult = this.resolveProfileForConnect(pid);
      if (!res.ok || res.profile === null) {
        missingProfileIds.push(pid);
        const label: string = res.meta !== null ? res.meta.name : pid;
        errorNotes.push(res.errorMessage.length > 0 ? `${label}：${res.errorMessage}` : `节点 ${label} 不可用`);
        continue;
      }
      entries.push({
        profileId: pid,
        outboundTag: SmartRoutingRules.buildOutboundTagForProfile(pid),
        dnsServerTag: SmartRoutingRules.buildDnsTagForProfile(pid),
        profile: res.profile
      });
    }

    if (missingProfileIds.length > 0) {
      return {
        ok: false,
        entries: [],
        missingProfileIds: missingProfileIds,
        errorCode: 'ERR_ASSIGNED_NODE_MISSING',
        errorMessage: `部分应用指定的专用节点不可用（${errorNotes.join('；')}），请前往分流页重新选择节点或改为跟随主节点。`
      };
    }

    return {
      ok: true,
      entries: entries,
      missingProfileIds: [],
      errorCode: '',
      errorMessage: ''
    };
  }

  /** The user's backup nodes for a connection. One that cannot be read is left out: it is no reason not to connect. */
  public resolveBackupProfiles(profileIds: Array<string>, primaryProfileId: string): Array<ExtraOutboundProfileEntry> {
    const entries: Array<ExtraOutboundProfileEntry> = [];
    for (let i = 0; i < profileIds.length; i++) {
      const one: ExtraProfilesResolutionResult = this.resolveExtraProfilesForRouting([profileIds[i]], primaryProfileId);
      if (one.ok && one.entries.length > 0) {
        entries.push(one.entries[0]);
      }
    }
    return entries;
  }

  private buildMetaFromCandidate(
    profileId: string,
    cand: ParsedProfileCandidate,
    sourceKind: ImportSourceKind,
    sourceId: string,
    now: number
  ): StoredProfileMeta {
    const p: AuthorizedOutboundProfile = cand.profile;
    return {
      profileId: profileId,
      name: cand.displayName,
      regionTag: cand.regionTag,
      protocol: p.protocol,
      maskedServer: Sanitizer.maskIdentifier(p.server.trim()),
      serverPort: p.serverPort,
      tlsEnabled: p.tlsEnabled,
      hasReality: p.reality !== undefined,
      utlsFingerprint: p.reality !== undefined ? p.reality.fingerprint : (p.utlsFingerprint ?? ''),
      flow: p.reality !== undefined ? p.reality.flow : (p.flow ?? ''),
      cipherMethod: p.cipherMethod,
      alterId: p.alterId,
      dedupHash: cand.dedupHash,
      sourceId: sourceId,
      sourceKind: sourceKind,
      createdAtMs: now,
      updatedAtMs: now,
      lastUsedAtMs: 0,
      lastVerifiedLatencyMs: -1,
      isFavorite: false,
      lastLatencyCheckedAtMs: 0,
      lastVerifiedCheckedAtMs: 0,
      lastLatencyReachable: null,
      lastLatencySource: undefined,
      lastTcpLatencyMs: -1,
      lastTcpCheckedAtMs: 0,
      lastTcpReachable: null,
      transportType: p.transport !== undefined ? p.transport.type : 'tcp',
      wsMaxEarlyData: p.transport !== undefined ? p.transport.maxEarlyData : undefined,
      wsEarlyDataHeaderName: p.transport !== undefined ? p.transport.earlyDataHeaderName : undefined,
      alpn: p.alpn !== undefined && p.alpn.length > 0 ? p.alpn.slice() : undefined,
      tlsInsecure: p.tlsInsecure === true ? true : undefined,
      hy2ObfsType: p.hysteria2 !== undefined && p.hysteria2.obfsType.length > 0 ? p.hysteria2.obfsType : undefined,
      hy2UpMbps: p.hysteria2 !== undefined ? p.hysteria2.upMbps : undefined,
      hy2DownMbps: p.hysteria2 !== undefined ? p.hysteria2.downMbps : undefined,
      tuicCongestionControl: p.tuic !== undefined ? p.tuic.congestionControl : undefined,
      tuicUdpRelayMode: p.tuic !== undefined ? p.tuic.udpRelayMode : undefined,
      tuicZeroRtt: p.tuic !== undefined && p.tuic.zeroRttHandshake === true ? true : undefined,
      ssPluginName: p.ssPlugin !== undefined && p.ssPlugin.plugin.length > 0 ? p.ssPlugin.plugin : undefined
    };
  }

  private nextProfileId(now: number): string {
    this.idCounter += 1;
    return `p_${now.toString(36)}_${this.idCounter}`;
  }

  private nextSourceId(now: number): string {
    this.idCounter += 1;
    return `sub_${now.toString(36)}_${this.idCounter}`;
  }

  private findProfileIndex(profileId: string): number {
    for (let i = 0; i < this.profiles.length; i++) {
      if (this.profiles[i].profileId === profileId) {
        return i;
      }
    }
    return -1;
  }

  private cloneMeta(m: StoredProfileMeta): StoredProfileMeta {
    return {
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
      isFavorite: m.isFavorite === true,
      lastLatencyCheckedAtMs: m.lastLatencyCheckedAtMs ?? 0,
      lastVerifiedCheckedAtMs: m.lastVerifiedCheckedAtMs ?? 0,
      lastLatencyReachable: m.lastLatencyReachable ?? null,
      lastLatencySource: m.lastLatencySource,
      lastTcpLatencyMs: m.lastTcpLatencyMs ?? -1,
      lastTcpCheckedAtMs: m.lastTcpCheckedAtMs ?? 0,
      lastTcpReachable: m.lastTcpReachable ?? null,
      lastTcpTimedOut: m.lastTcpTimedOut,
      transportType: m.transportType,
      wsMaxEarlyData: m.wsMaxEarlyData,
      wsEarlyDataHeaderName: m.wsEarlyDataHeaderName,
      alpn: m.alpn !== undefined ? m.alpn.slice() : undefined,
      tlsInsecure: m.tlsInsecure,
      hy2ObfsType: m.hy2ObfsType,
      hy2UpMbps: m.hy2UpMbps,
      hy2DownMbps: m.hy2DownMbps,
      tuicCongestionControl: m.tuicCongestionControl,
      tuicUdpRelayMode: m.tuicUdpRelayMode,
      tuicZeroRtt: m.tuicZeroRtt,
      ssPluginName: m.ssPluginName
    };
  }

  private persist(): boolean {
    const doc: StoredProfilesDocument = {
      schemaVersion: 1,
      selectedProfileId: this.selectedProfileId,
      profiles: this.profiles,
      subscriptions: this.subscriptions,
      updatedAtMs: Date.now()
    };
    return this.storage.writeTextAtomic(PROFILES_STORAGE_KEY, JSON.stringify(doc, null, 2));
  }
}
