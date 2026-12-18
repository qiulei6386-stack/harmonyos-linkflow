import { Sanitizer } from '../common/Sanitizer';
import type { JsonStorageBackend } from './FileStorageBackend';
import { ProfileConfigManager } from './ProfileConfigManager';
import type { AuthorizedOutboundProfile, AuthorizedProxyProtocol, RealityProfile } from './ProfileConfigManager';
import { ProfileImportParser } from './ProfileImportParser';
import type { ImportSourceKind, ParsedProfileCandidate, ProfileImportPreview } from './ProfileImportParser';
import { SecureCredentialVault } from './SecureCredentialVault';
import type { ProfileSecretLoadResult, VaultOpResult } from './SecureCredentialVault';

export const PROFILES_STORAGE_KEY: string = 'linkflow_profiles_v1.json';

export type ProfileSortMode = 'recent' | 'name' | 'latency';

/**
 * Strictly non-sensitive metadata stored in linkflow_profiles_v1.json.
 * Raw server host/IP, UUID/password, SNI, REALITY publicKey/shortId, and raw subscription URLs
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
  /** Latest real verified latency in ms, or -1 if never verified. */
  lastVerifiedLatencyMs: number;
}

export interface StoredSubscriptionMeta {
  sourceId: string;
  name: string;
  maskedHost: string;
  hasSavedUrlInVault: boolean;
  lastUpdatedAtMs: number;
  nodeCount: number;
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
  errorCode: string;
  errorMessage: string;
}

export interface ResolvedProfileResult {
  ok: boolean;
  meta: StoredProfileMeta | null;
  profile: AuthorizedOutboundProfile | null;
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
      if (rawSel.length > 0 && this.findProfileIndex(rawSel) >= 0) {
        this.selectedProfileId = rawSel;
      } else {
        this.selectedProfileId = this.profiles.length > 0 ? this.profiles[0].profileId : '';
      }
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

  public listProfiles(query: string = '', sortMode: ProfileSortMode = 'recent'): Array<StoredProfileMeta> {
    const normQuery: string = query.trim().toLowerCase();
    const out: Array<StoredProfileMeta> = [];
    for (let i = 0; i < this.profiles.length; i++) {
      const p: StoredProfileMeta = this.profiles[i];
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
      out.sort((a: StoredProfileMeta, b: StoredProfileMeta) => a.name.localeCompare(b.name));
    } else if (sortMode === 'latency') {
      out.sort((a: StoredProfileMeta, b: StoredProfileMeta) => {
        const la: number = a.lastVerifiedLatencyMs > 0 ? a.lastVerifiedLatencyMs : 9999999;
        const lb: number = b.lastVerifiedLatencyMs > 0 ? b.lastVerifiedLatencyMs : 9999999;
        return la - lb;
      });
    } else {
      out.sort((a: StoredProfileMeta, b: StoredProfileMeta) => {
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
        nodeCount: s.nodeCount
      });
    }
    return out;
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
        // Roll back any vault entries written earlier in this batch so partial state never lingers
        for (let r = 0; r < writtenNewIds.length; r++) {
          this.vault.deleteProfileSecret(writtenNewIds[r]);
        }
        return {
          ok: false,
          importedCount: 0,
          updatedCount: 0,
          skippedDuplicateCount: skippedDuplicateCount,
          selectedProfileId: this.selectedProfileId,
          errorCode: vaultRes.errorCode,
          errorMessage: vaultRes.errorMessage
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
    for (let i = 0; i < stagedNewMetas.length; i++) {
      this.profiles.push(stagedNewMetas[i]);
    }
    if (autoSelectFirst && (this.selectedProfileId.length === 0 || stagedNewMetas.length === 1)) {
      this.selectedProfileId = stagedNewMetas[0].profileId;
    }

    if (!this.persist()) {
      // Roll back both memory & vault entries on metadata write failure
      this.profiles = prevProfiles;
      this.selectedProfileId = prevSelected;
      for (let r = 0; r < writtenNewIds.length; r++) {
        this.vault.deleteProfileSecret(writtenNewIds[r]);
      }
      return {
        ok: false,
        importedCount: 0,
        updatedCount: 0,
        skippedDuplicateCount: skippedDuplicateCount,
        selectedProfileId: this.selectedProfileId,
        errorCode: 'ERR_METADATA_PERSIST',
        errorMessage: '写入配置元数据失败，已回滚本次导入。'
      };
    }

    return {
      ok: true,
      importedCount: stagedNewMetas.length,
      updatedCount: 0,
      skippedDuplicateCount: skippedDuplicateCount,
      selectedProfileId: this.selectedProfileId,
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
    existingSourceId: string = ''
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
    }

    const writtenNewIds: Array<string> = [];
    const nextProfiles: Array<StoredProfileMeta> = [];
    const oldSourceByHash: Map<string, StoredProfileMeta> = new Map<string, StoredProfileMeta>();
    const otherSourceHashes: Set<string> = new Set<string>();

    for (let i = 0; i < this.profiles.length; i++) {
      const existing: StoredProfileMeta = this.profiles[i];
      if (existing.sourceId === sourceId) {
        oldSourceByHash.set(existing.dedupHash, existing);
      } else {
        otherSourceHashes.add(existing.dedupHash);
        nextProfiles.push(existing);
      }
    }

    let importedCount: number = 0;
    let updatedCount: number = 0;
    let skippedDuplicateCount: number = 0;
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
      const vRes: VaultOpResult = this.vault.saveProfileSecret(targetId, cand.profile);
      if (!vRes.ok) {
        for (let r = 0; r < writtenNewIds.length; r++) {
          this.vault.deleteProfileSecret(writtenNewIds[r]);
        }
        if (existingSourceId.length === 0 && saveUrlForRefresh) {
          this.vault.deleteSubscriptionUrl(sourceId);
        }
        return {
          ok: false,
          importedCount: 0,
          updatedCount: 0,
          skippedDuplicateCount: skippedDuplicateCount,
          selectedProfileId: this.selectedProfileId,
          errorCode: vRes.errorCode,
          errorMessage: vRes.errorMessage
        };
      }

      if (prior !== undefined) {
        retainedIds.add(prior.profileId);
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
        nextProfiles.push(refreshed);
        updatedCount += 1;
      } else {
        writtenNewIds.push(targetId);
        nextProfiles.push(this.buildMetaFromCandidate(targetId, cand, 'https_subscription', sourceId, now));
        importedCount += 1;
      }
    }

    if (importedCount === 0 && updatedCount === 0) {
      if (existingSourceId.length === 0 && saveUrlForRefresh) {
        this.vault.deleteSubscriptionUrl(sourceId);
      }
      return {
        ok: false,
        importedCount: 0,
        updatedCount: 0,
        skippedDuplicateCount: skippedDuplicateCount,
        selectedProfileId: this.selectedProfileId,
        errorCode: 'ERR_ALL_DUPLICATES',
        errorMessage: '订阅中的节点均已存在于其他配置中。'
      };
    }

    // Delete vault secrets of stale nodes removed from this subscription source
    oldSourceByHash.forEach((oldMeta: StoredProfileMeta) => {
      if (!retainedIds.has(oldMeta.profileId)) {
        this.vault.deleteProfileSecret(oldMeta.profileId);
      }
    });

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
      nodeCount: importedCount + updatedCount
    };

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

    this.profiles = nextProfiles;
    this.subscriptions = nextSubs;
    if (this.selectedProfileId.length === 0 || this.findProfileIndex(this.selectedProfileId) < 0) {
      this.selectedProfileId = this.profiles.length > 0 ? this.profiles[0].profileId : '';
    }

    if (!this.persist()) {
      this.profiles = prevProfiles;
      this.subscriptions = prevSubs;
      this.selectedProfileId = prevSel;
      for (let r = 0; r < writtenNewIds.length; r++) {
        this.vault.deleteProfileSecret(writtenNewIds[r]);
      }
      return {
        ok: false,
        importedCount: 0,
        updatedCount: 0,
        skippedDuplicateCount: skippedDuplicateCount,
        selectedProfileId: this.selectedProfileId,
        errorCode: 'ERR_METADATA_PERSIST',
        errorMessage: '保存订阅元数据失败，已回滚。'
      };
    }

    return {
      ok: true,
      importedCount: importedCount,
      updatedCount: updatedCount,
      skippedDuplicateCount: skippedDuplicateCount,
      selectedProfileId: this.selectedProfileId,
      errorCode: '',
      errorMessage: ''
    };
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
    this.selectedProfileId = profileId;
    this.profiles[idx].lastUsedAtMs = Date.now();
    return this.persist();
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
    this.profiles[idx].name = safeName;
    this.profiles[idx].regionTag = ProfileImportParser.inferRegionTag(safeName);
    this.profiles[idx].updatedAtMs = Date.now();
    return this.persist();
  }

  public recordVerifiedLatency(profileId: string, latencyMs: number): void {
    const idx: number = this.findProfileIndex(profileId);
    if (idx < 0 || latencyMs <= 0) {
      return;
    }
    this.profiles[idx].lastVerifiedLatencyMs = Math.round(latencyMs);
    this.profiles[idx].updatedAtMs = Date.now();
    this.persist();
  }

  public deleteProfile(profileId: string): boolean {
    const idx: number = this.findProfileIndex(profileId);
    if (idx < 0) {
      return false;
    }
    const target: StoredProfileMeta = this.profiles[idx];
    this.vault.deleteProfileSecret(target.profileId);
    this.profiles.splice(idx, 1);

    // Update owning subscription node count (and remove empty subscription entry + vault URL)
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
            this.vault.deleteSubscriptionUrl(target.sourceId);
            this.subscriptions.splice(j, 1);
          } else {
            this.subscriptions[j].nodeCount = remaining;
          }
        }
      }
    }

    if (this.selectedProfileId === profileId) {
      this.selectedProfileId = this.profiles.length > 0 ? this.profiles[0].profileId : '';
    }
    return this.persist();
  }

  public deleteSubscriptionSource(sourceId: string): boolean {
    let removedAny: boolean = false;
    for (let i = this.profiles.length - 1; i >= 0; i--) {
      if (this.profiles[i].sourceId === sourceId) {
        this.vault.deleteProfileSecret(this.profiles[i].profileId);
        this.profiles.splice(i, 1);
        removedAny = true;
      }
    }
    for (let j = this.subscriptions.length - 1; j >= 0; j--) {
      if (this.subscriptions[j].sourceId === sourceId) {
        this.subscriptions.splice(j, 1);
        removedAny = true;
      }
    }
    this.vault.deleteSubscriptionUrl(sourceId);
    if (this.findProfileIndex(this.selectedProfileId) < 0) {
      this.selectedProfileId = this.profiles.length > 0 ? this.profiles[0].profileId : '';
    }
    return removedAny ? this.persist() : false;
  }

  public resolveSelectedProfileForConnect(): ResolvedProfileResult {
    if (this.selectedProfileId.length === 0) {
      return {
        ok: false,
        meta: null,
        profile: null,
        errorCode: 'ERR_NO_PROFILE_SELECTED',
        errorMessage: '尚未添加连接配置，请先在“配置”页导入节点。'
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
      reality: reality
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
      utlsFingerprint: p.reality !== undefined ? p.reality.fingerprint : '',
      flow: p.reality !== undefined ? p.reality.flow : '',
      cipherMethod: p.cipherMethod,
      alterId: p.alterId,
      dedupHash: cand.dedupHash,
      sourceId: sourceId,
      sourceKind: sourceKind,
      createdAtMs: now,
      updatedAtMs: now,
      lastUsedAtMs: 0,
      lastVerifiedLatencyMs: -1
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
      lastVerifiedLatencyMs: m.lastVerifiedLatencyMs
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
