import { AppSearchEngine } from './AppSearchEngine';
import type { AppCatalogCandidate } from './AppSearchCatalogData';
import { SmartRoutingRules } from './SmartRoutingRules';
import type {
  AppExceptionRecord,
  AppServiceNodeBinding,
  LegacyCompatibleServiceNodeOverrideInput,
  ServiceNodeOverrideRecord,
  SplitEditableSnapshot
} from './SplitTunnelStore';

/**
 * Per-service dedicated exit rules of the split settings, as pure data work: normalizing stored
 * (canonical or legacy) service-node overrides, deriving complete bindings from the app exceptions that
 * own them, keeping the display-only summary on app exceptions in step, and scrubbing deleted nodes from
 * a snapshot. No storage, no UI and no connection state here. `SplitTunnelStore` keeps its public
 * statics and delegates to these, so callers and the stored format stay as they were.
 */
export class SplitServiceNodeRules {
  private static sharedSearchEngineCache: AppSearchEngine | null = null;

  /** The one catalog instance shared by every caller that does not bring its own. */
  public static getSharedSearchEngine(): AppSearchEngine {
    if (SplitServiceNodeRules.sharedSearchEngineCache === null) {
      SplitServiceNodeRules.sharedSearchEngineCache = new AppSearchEngine();
    }
    return SplitServiceNodeRules.sharedSearchEngineCache;
  }

  /**
   * Normalizes a canonical or legacy `ServiceNodeOverrideRecord` strictly without `any` or unsafe casts.
   * Reads canonical `profileId` / `profileNameHint` first, falling back to legacy `targetProfileId` /
   * `targetProfileNameHint` only for historical backup compatibility.
   */
  public static normalizeServiceNodeOverride(
    raw: LegacyCompatibleServiceNodeOverrideInput | null | undefined,
    fallbackNowMs: number = Date.now()
  ): ServiceNodeOverrideRecord | null {
    if (raw === null || raw === undefined) {
      return null;
    }
    const sid: string = typeof raw.serviceId === 'string' ? raw.serviceId.trim() : '';
    const canonicalPid: string = typeof raw.profileId === 'string' ? raw.profileId.trim() : '';
    const legacyPid: string = typeof raw.targetProfileId === 'string' ? raw.targetProfileId.trim() : '';
    const pid: string = (canonicalPid.length > 0 ? canonicalPid : legacyPid).substring(0, 80);
    if (sid.length === 0 || pid.length === 0) {
      return null;
    }
    const canonicalName: string = typeof raw.profileNameHint === 'string' ? raw.profileNameHint.trim() : '';
    const legacyName: string = typeof raw.targetProfileNameHint === 'string' ? raw.targetProfileNameHint.trim() : '';
    const rawName: string = canonicalName.length > 0 ? canonicalName : legacyName;
    const pName: string = rawName.length > 0
      ? rawName.replace(/[\r\n\t]+/g, ' ').substring(0, 48)
      : pid;
    const ts: number = typeof raw.updatedAtMs === 'number' && Number.isFinite(raw.updatedAtMs)
      ? raw.updatedAtMs
      : fallbackNowMs;
    return {
      serviceId: sid,
      profileId: pid,
      profileNameHint: pName,
      updatedAtMs: ts
    };
  }

  public static normalizeServiceNodeOverrides(
    raw: Array<LegacyCompatibleServiceNodeOverrideInput> | null | undefined,
    fallbackNowMs: number = Date.now()
  ): Array<ServiceNodeOverrideRecord> {
    const out: Array<ServiceNodeOverrideRecord> = [];
    if (!Array.isArray(raw)) {
      return out;
    }
    const seen: Set<string> = new Set<string>();
    for (let i = 0; i < raw.length; i++) {
      const normalized: ServiceNodeOverrideRecord | null = SplitServiceNodeRules.normalizeServiceNodeOverride(raw[i], fallbackNowMs);
      if (normalized === null || seen.has(normalized.serviceId)) {
        continue;
      }
      seen.add(normalized.serviceId);
      out.push(normalized);
    }
    return out;
  }

  /**
   * Single production converter from `(appExceptions, serviceNodeOverrides)` to complete `AppServiceNodeBinding`
   * records. Preserves exact `stableId` and `appName` from owning active `force_vpn` catalog apps without
   * ever fabricating fake default ownership for orphaned service overrides.
   */
  public static buildServiceNodeBindingsFromRecords(
    appExceptions: Array<AppExceptionRecord> | null | undefined,
    serviceNodeOverrides: Array<LegacyCompatibleServiceNodeOverrideInput> | null | undefined,
    searchEngine?: AppSearchEngine
  ): Array<AppServiceNodeBinding> {
    const engine: AppSearchEngine = searchEngine !== undefined ? searchEngine : SplitServiceNodeRules.getSharedSearchEngine();
    const activeServiceOwners: Map<string, AppCatalogCandidate> = new Map<string, AppCatalogCandidate>();
    if (Array.isArray(appExceptions)) {
      for (let i = 0; i < appExceptions.length; i++) {
        const ex: AppExceptionRecord = appExceptions[i];
        if (ex.policy !== 'force_vpn') {
          continue;
        }
        const cand: AppCatalogCandidate | null = engine.getCandidateById(ex.stableId);
        if (cand === null || cand.linkedServiceIds.length === 0) {
          continue;
        }
        for (let j = 0; j < cand.linkedServiceIds.length; j++) {
          const sid: string = cand.linkedServiceIds[j];
          if (!activeServiceOwners.has(sid)) {
            activeServiceOwners.set(sid, cand);
          }
        }
      }
    }

    const normalizedOverrides: Array<ServiceNodeOverrideRecord> = SplitServiceNodeRules.normalizeServiceNodeOverrides(serviceNodeOverrides);
    const out: Array<AppServiceNodeBinding> = [];
    const seenServices: Set<string> = new Set<string>();
    for (let i = 0; i < normalizedOverrides.length; i++) {
      const ov: ServiceNodeOverrideRecord = normalizedOverrides[i];
      const sid: string = ov.serviceId;
      const pid: string = ov.profileId;
      if (sid.length === 0 || pid.length === 0 || seenServices.has(sid)) {
        continue;
      }
      const owner: AppCatalogCandidate | undefined = activeServiceOwners.get(sid);
      if (owner === undefined) {
        continue;
      }
      seenServices.add(sid);
      const pName: string = ov.profileNameHint.length > 0 ? ov.profileNameHint : pid;
      out.push({
        stableId: owner.stableId,
        appName: owner.name,
        serviceId: sid,
        profileId: pid,
        profileName: pName,
        outboundTag: SmartRoutingRules.buildOutboundTagForProfile(pid),
        dnsServerTag: SmartRoutingRules.buildDnsTagForProfile(pid)
      });
    }
    out.sort((a: AppServiceNodeBinding, b: AppServiceNodeBinding) => (a.serviceId < b.serviceId ? -1 : (a.serviceId > b.serviceId ? 1 : 0)));
    return out;
  }

  public static buildServiceNodeBindingsFromSnapshot(
    snap: SplitEditableSnapshot,
    searchEngine?: AppSearchEngine
  ): Array<AppServiceNodeBinding> {
    return SplitServiceNodeRules.buildServiceNodeBindingsFromRecords(
      snap.appExceptions,
      snap.serviceNodeOverrides,
      searchEngine
    );
  }

  /**
   * Synchronizes display-only `targetProfileId` / `targetProfileNameHint` on `appExceptions` from the
   * authoritative per-service `serviceNodeOverrides` table. Multi-service apps split across distinct nodes
   * clear their single-app summary hint so per-service authority always stays unambiguous.
   */
  public static syncExceptionSummariesInRecords(
    appExceptions: Array<AppExceptionRecord>,
    serviceNodeOverrides: Array<ServiceNodeOverrideRecord>,
    searchEngine?: AppSearchEngine
  ): void {
    const engine: AppSearchEngine = searchEngine !== undefined ? searchEngine : SplitServiceNodeRules.getSharedSearchEngine();
    const overrideMap: Map<string, ServiceNodeOverrideRecord> = new Map<string, ServiceNodeOverrideRecord>();
    for (let i = 0; i < serviceNodeOverrides.length; i++) {
      const ov: ServiceNodeOverrideRecord = serviceNodeOverrides[i];
      if (ov.serviceId.trim().length > 0 && ov.profileId.trim().length > 0) {
        overrideMap.set(ov.serviceId.trim(), ov);
      }
    }
    for (let i = 0; i < appExceptions.length; i++) {
      const ex: AppExceptionRecord = appExceptions[i];
      if (ex.policy !== 'force_vpn') {
        ex.targetProfileId = '';
        ex.targetProfileNameHint = '';
        continue;
      }
      const cand: AppCatalogCandidate | null = engine.getCandidateById(ex.stableId);
      if (cand === null || cand.linkedServiceIds.length === 0) {
        continue;
      }
      const uniquePids: Array<string> = [];
      let singleName: string = '';
      for (let j = 0; j < cand.linkedServiceIds.length; j++) {
        const ov: ServiceNodeOverrideRecord | undefined = overrideMap.get(cand.linkedServiceIds[j]);
        const pid: string = ov !== undefined ? ov.profileId : '';
        if (uniquePids.indexOf(pid) < 0) {
          uniquePids.push(pid);
        }
        if (ov !== undefined && singleName.length === 0) {
          singleName = ov.profileNameHint;
        }
      }
      if (uniquePids.length === 1 && uniquePids[0].length > 0) {
        ex.targetProfileId = uniquePids[0];
        ex.targetProfileNameHint = singleName.length > 0 ? singleName : uniquePids[0];
      } else {
        ex.targetProfileId = '';
        ex.targetProfileNameHint = '';
      }
    }
  }

  /**
   * Scrubs references to deleted profileIds from both active and confirmed records inside a
   * `SplitEditableSnapshot` (in-place) so restart, revert-to-applied, or undo NEVER resurrects
   * deleted node bindings while preserving unrelated service overrides and keeping apps on VPN.
   */
  public static scrubDeletedProfilesInSnapshot(
    snap: SplitEditableSnapshot | null | undefined,
    deletedProfileIds: Array<string>,
    searchEngine?: AppSearchEngine
  ): boolean {
    if (snap === null || snap === undefined || deletedProfileIds.length === 0) {
      return false;
    }
    const targetSet: Set<string> = new Set<string>();
    for (let i = 0; i < deletedProfileIds.length; i++) {
      const pid: string = deletedProfileIds[i].trim();
      if (pid.length > 0) {
        targetSet.add(pid);
      }
    }
    if (targetSet.size === 0) {
      return false;
    }
    let changed: boolean = false;
    const scrubOverrides = (list: Array<ServiceNodeOverrideRecord> | undefined): Array<ServiceNodeOverrideRecord> => {
      if (!Array.isArray(list)) {
        return [];
      }
      const next: Array<ServiceNodeOverrideRecord> = [];
      for (let i = 0; i < list.length; i++) {
        const norm: ServiceNodeOverrideRecord | null = SplitServiceNodeRules.normalizeServiceNodeOverride(list[i]);
        if (norm === null) {
          continue;
        }
        if (targetSet.has(norm.profileId)) {
          changed = true;
          continue;
        }
        next.push(norm);
      }
      return next;
    };
    const scrubExceptions = (list: Array<AppExceptionRecord> | undefined): void => {
      if (!Array.isArray(list)) {
        return;
      }
      for (let i = 0; i < list.length; i++) {
        const ex: AppExceptionRecord = list[i];
        const pid: string = typeof ex.targetProfileId === 'string' ? ex.targetProfileId.trim() : '';
        if (pid.length > 0 && targetSet.has(pid)) {
          ex.targetProfileId = '';
          ex.targetProfileNameHint = '';
          changed = true;
        }
      }
    };
    snap.serviceNodeOverrides = scrubOverrides(snap.serviceNodeOverrides);
    scrubExceptions(snap.appExceptions);
    SplitServiceNodeRules.syncExceptionSummariesInRecords(snap.appExceptions, snap.serviceNodeOverrides, searchEngine);
    snap.confirmedServiceNodeOverridesSnapshot = scrubOverrides(snap.confirmedServiceNodeOverridesSnapshot);
    scrubExceptions(snap.confirmedAppExceptionsSnapshot);
    SplitServiceNodeRules.syncExceptionSummariesInRecords(
      snap.confirmedAppExceptionsSnapshot,
      snap.confirmedServiceNodeOverridesSnapshot,
      searchEngine
    );
    return changed;
  }
}
