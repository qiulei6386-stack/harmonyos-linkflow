import {
  ConnectionState,
  ExtensionLifecycleState,
  Stage1ProbePhase
} from '../common/ProbeModels';
import type { ExtensionRuntimeSnapshot, VpnProbeSnapshot } from '../common/ProbeModels';
import type { JsonStorageBackend } from './FileStorageBackend';
import { LocaleManager } from './LocaleManager';
import type { LocalizedStringsBundle, ResolvedAppLocale } from './LocaleManager';

export type QuickSurfaceActionKind = 'connect' | 'disconnect' | 'reconnect' | 'open_app';

export type LiveViewUnavailableReason =
  | 'NO_SYSCAP'
  | 'DISABLED_BY_SYSTEM'
  | 'NO_VPN_SCENE_APPROVAL'
  | 'PROBE_FAILED'
  | 'APPROVED';

export const STALE_WIDGET_SNAPSHOT_MS: number = 90000;
export const ACTIVE_WIDGET_FORMS_STORAGE_KEY: string = 'linkflow_active_forms_v1.json';
const MAX_PERSISTED_WIDGET_FORMS: number = 32;

export interface DesktopWidgetCardData {
  state: ConnectionState;
  isVerifying: boolean;
  title: string;
  statusText: string;
  scopeSummary: string;
  durationText: string;
  primaryAction: QuickSurfaceActionKind;
  primaryActionLabel: string;
  updatedAtMs: number;
  deviceVerificationStatus: 'pending_deveco26_device_test';
}

export interface FormBindingPayload {
  title: string;
  statusText: string;
  scopeSummary: string;
  durationText: string;
  primaryAction: QuickSurfaceActionKind;
  primaryActionLabel: string;
  isConnected: boolean;
  isVerifying: boolean;
  isDark: boolean;
  updatedAtMs: number;
}

export interface QuickSurfaceCapabilityState {
  formKitAvailable: boolean;
  activeFormCount: number;
  liveViewSysCapAvailable: boolean;
  liveViewEnabledBySystem: boolean;
  liveViewVpnSceneApproved: boolean;
  liveViewUnavailableReason: LiveViewUnavailableReason;
  probedAtMs: number;
}

export interface LiveViewStatusPayload {
  supportedOnDevice: boolean;
  permissionGranted: boolean;
  vpnSceneApproved: boolean;
  shouldDisplayLiveView: boolean;
  fallbackToStandardNotification: boolean;
  title: string;
  subtitle: string;
  actionKind: QuickSurfaceActionKind;
  actionLabel: string;
  disclosureNoteZh: string;
}

export interface QuickSurfaceInput {
  state: ConnectionState;
  isVerifying: boolean;
  hasVerifiedReceipt: boolean;
  scopeCompactTag: string;
  connectedDurationMs: number;
  locale: ResolvedAppLocale;
  liveViewApiAvailable: boolean;
  liveViewPermissionGranted: boolean;
  liveViewVpnSceneApproved?: boolean;
  liveViewUnavailableReason?: LiveViewUnavailableReason;
  /** False when no node is currently selected (e.g. fresh install or after deleting the selected node). */
  hasSelectedProfile?: boolean;
  /** When this was seen, for a card that stays as it is from then on: a duration would be wrong a second later. */
  seenAtMs?: number;
}

interface PersistedProfileIdRef {
  profileId?: string;
}

interface PersistedProfileSelectionDoc {
  selectedProfileId?: string;
  profiles?: Array<PersistedProfileIdRef>;
}

interface ActiveFormsStoreDoc {
  schemaVersion: number;
  formIds: Array<string>;
  updatedAtMs: number;
}

/**
 * Persists registered HarmonyOS FormKit card IDs so UI & FormExtensionAbility stay synchronized
 * on add/cast/update/remove without background polling.
 */
export class ActiveWidgetFormRegistry {
  private readonly storage: JsonStorageBackend;

  constructor(storage: JsonStorageBackend) {
    this.storage = storage;
  }

  public loadFormIds(): Array<string> {
    const raw: string | null = this.storage.readText(ACTIVE_WIDGET_FORMS_STORAGE_KEY);
    if (raw === null || raw.trim().length === 0) {
      return [];
    }
    try {
      const parsed: ActiveFormsStoreDoc = JSON.parse(raw) as ActiveFormsStoreDoc;
      if (!Array.isArray(parsed.formIds)) {
        return [];
      }
      const seen: Set<string> = new Set<string>();
      const out: Array<string> = [];
      for (let i = 0; i < parsed.formIds.length; i++) {
        const id: string = typeof parsed.formIds[i] === 'string' ? parsed.formIds[i].trim() : '';
        if (id.length > 0 && !seen.has(id) && out.length < MAX_PERSISTED_WIDGET_FORMS) {
          seen.add(id);
          out.push(id);
        }
      }
      return out;
    } catch (_err) {
      return [];
    }
  }

  public addFormId(formId: string, nowMs: number = Date.now()): Array<string> {
    const clean: string = formId.trim();
    const list: Array<string> = this.loadFormIds();
    if (clean.length === 0) {
      return list;
    }
    if (list.indexOf(clean) < 0) {
      list.push(clean);
      while (list.length > MAX_PERSISTED_WIDGET_FORMS) {
        list.shift();
      }
      this.saveFormIds(list, nowMs);
    }
    return list;
  }

  public removeFormId(formId: string, nowMs: number = Date.now()): Array<string> {
    const clean: string = formId.trim();
    const list: Array<string> = this.loadFormIds();
    const next: Array<string> = [];
    let removed: boolean = false;
    for (let i = 0; i < list.length; i++) {
      if (list[i] === clean) {
        removed = true;
      } else {
        next.push(list[i]);
      }
    }
    if (removed) {
      this.saveFormIds(next, nowMs);
    }
    return next;
  }

  public pruneFormIds(invalidIds: Array<string>, nowMs: number = Date.now()): Array<string> {
    if (invalidIds.length === 0) {
      return this.loadFormIds();
    }
    const dropSet: Set<string> = new Set<string>();
    for (let i = 0; i < invalidIds.length; i++) {
      dropSet.add(invalidIds[i].trim());
    }
    const list: Array<string> = this.loadFormIds();
    const next: Array<string> = [];
    let changed: boolean = false;
    for (let i = 0; i < list.length; i++) {
      if (dropSet.has(list[i])) {
        changed = true;
      } else {
        next.push(list[i]);
      }
    }
    if (changed) {
      this.saveFormIds(next, nowMs);
    }
    return next;
  }

  private saveFormIds(ids: Array<string>, nowMs: number): void {
    const doc: ActiveFormsStoreDoc = {
      schemaVersion: 1,
      formIds: ids,
      updatedAtMs: nowMs
    };
    this.storage.writeTextAtomic(ACTIVE_WIDGET_FORMS_STORAGE_KEY, JSON.stringify(doc));
  }
}

/**
 * Pure, testable adapter producing HarmonyOS @kit.FormKit Desktop Widget card payloads &
 * @kit.LiveViewKit capability/degradation decisions directly from verified session state.
 *
 * Safety invariants:
 * - Stale persisted snapshots (> 90s) or mismatched session generations NEVER display "connected";
 *   they degrade honestly to "正在核对连接".
 * - Disconnected / failed / revoked states clear duration and active scope indicators cleanly.
 * - Live View requires ALL THREE: device SysCap, system Live View enabled, AND approved VPN scene.
 *   Because HarmonyOS SDK 26.0.0.105 has NO VPN-specific Live View scene, LinkFlow NEVER spoofs
 *   unrelated scenes (delivery/taxi/flight/timer) and falls back cleanly to standard notification
 *   + FormKit desktop card.
 */
export class WidgetAndLiveViewAdapter {
  public static createDefaultCapabilities(): QuickSurfaceCapabilityState {
    return {
      formKitAvailable: false,
      activeFormCount: 0,
      liveViewSysCapAvailable: false,
      liveViewEnabledBySystem: false,
      liveViewVpnSceneApproved: false,
      liveViewUnavailableReason: 'NO_SYSCAP',
      probedAtMs: 0
    };
  }

  public static formatDurationShort(ms: number): string {
    const sec: number = ms > 0 ? Math.floor(ms / 1000) : 0;
    const h: number = Math.floor(sec / 3600);
    const m: number = Math.floor((sec % 3600) / 60);
    const s: number = sec % 60;
    const pad = (n: number): string => (n < 10 ? `0${n}` : `${n}`);
    return `${pad(h)}:${pad(m)}:${pad(s)}`;
  }

  public static formatClock(ms: number): string {
    const d: Date = new Date(ms);
    return `${d.getHours().toString().padStart(2, '0')}:${d.getMinutes().toString().padStart(2, '0')}`;
  }

  public static hasPersistedSelectedProfile(storage: JsonStorageBackend): boolean {
    const raw: string | null = storage.readText('linkflow_profiles_v1.json');
    if (raw === null || raw.trim().length === 0) {
      return false;
    }
    try {
      const parsed: PersistedProfileSelectionDoc = JSON.parse(raw) as PersistedProfileSelectionDoc;
      const selId: string = typeof parsed.selectedProfileId === 'string' ? parsed.selectedProfileId.trim() : '';
      if (selId.length === 0 || !Array.isArray(parsed.profiles)) {
        return false;
      }
      for (let i = 0; i < parsed.profiles.length; i++) {
        if (parsed.profiles[i].profileId === selId) {
          return true;
        }
      }
      return false;
    } catch (_err) {
      return false;
    }
  }

  /** Deliberately independent of any persisted settings or connection history. */
  public static privacyPlaceholder(): FormBindingPayload {
    return {
      title: 'LinkFlow',
      statusText: '隐私设置',
      scopeSummary: '打开应用查看隐私政策',
      durationText: '',
      primaryAction: 'open_app',
      primaryActionLabel: '打开',
      isConnected: false,
      isVerifying: false,
      isDark: false,
      updatedAtMs: Date.now()
    };
  }

  public static buildDesktopWidgetData(input: QuickSurfaceInput, nowMs: number = Date.now()): DesktopWidgetCardData {
    const l: LocalizedStringsBundle = LocaleManager.getBundle(input.locale);
    const isLiveConnected: boolean = !input.isVerifying && input.state === ConnectionState.CONNECTED;
    const hasSelected: boolean = input.hasSelectedProfile !== false;

    let statusText: string = l.statusDisconnected;
    let primaryAction: QuickSurfaceActionKind = hasSelected ? 'connect' : 'open_app';
    let primaryActionLabel: string = hasSelected ? l.connectAction : l.failoverWidgetChooseNode;

    if (input.isVerifying) {
      statusText = l.statusVerifying;
      primaryAction = 'disconnect';
      primaryActionLabel = l.disconnectAction;
    } else if (isLiveConnected) {
      statusText = input.hasVerifiedReceipt ? l.statusConnected : l.splitUnverifiedRecheck;
      primaryAction = 'disconnect';
      primaryActionLabel = l.disconnectAction;
    } else if (input.state === ConnectionState.CONNECTING) {
      statusText = l.statusConnecting;
      primaryAction = 'disconnect';
      primaryActionLabel = l.disconnectAction;
    } else if (input.state === ConnectionState.DISCONNECTING) {
      statusText = l.statusDisconnecting;
      primaryAction = 'open_app';
      primaryActionLabel = l.statusDisconnecting;
    } else if (input.state === ConnectionState.RETRYING) {
      statusText = l.statusRetrying;
      primaryAction = 'disconnect';
      primaryActionLabel = l.disconnectAction;
    } else if (input.state === ConnectionState.ACTION_REQUIRED) {
      statusText = l.statusActionRequired;
      primaryAction = 'open_app';
      primaryActionLabel = l.recheckAction;
    } else if (input.state === ConnectionState.FAILED) {
      statusText = l.statusFailed;
      primaryAction = hasSelected ? 'reconnect' : 'open_app';
      primaryActionLabel = hasSelected ? l.notifReconnectBtn : l.failoverWidgetChooseNode;
    }

    const cleanScope: string = !hasSelected && !input.isVerifying && !isLiveConnected &&
      (input.state === ConnectionState.DISCONNECTED || input.state === ConnectionState.FAILED)
      ? l.profilesChooseBeforeConnecting
      : (input.scopeCompactTag.trim().length > 0 ? input.scopeCompactTag.trim() : l.splitAutoModeDesc);

    return {
      state: input.isVerifying ? ConnectionState.CONNECTING : input.state,
      isVerifying: input.isVerifying,
      title: 'LinkFlow',
      statusText: statusText,
      scopeSummary: isLiveConnected && !input.hasVerifiedReceipt ? l.splitUnverifiedRecheck : cleanScope,
      durationText: isLiveConnected && input.hasVerifiedReceipt
        ? (input.seenAtMs !== undefined && input.seenAtMs > 0
          ? l.cardUpdatedAt.replace('{time}', WidgetAndLiveViewAdapter.formatClock(input.seenAtMs))
          : WidgetAndLiveViewAdapter.formatDurationShort(input.connectedDurationMs))
        : '--:--:--',
      primaryAction: primaryAction,
      primaryActionLabel: primaryActionLabel,
      updatedAtMs: nowMs,
      deviceVerificationStatus: 'pending_deveco26_device_test'
    };
  }

  public static toFormBindingPayload(card: DesktopWidgetCardData, isDark: boolean): FormBindingPayload {
    const connected: boolean = !card.isVerifying && card.state === ConnectionState.CONNECTED && card.durationText !== '--:--:--';
    return {
      title: card.title,
      statusText: card.statusText,
      scopeSummary: card.scopeSummary,
      durationText: card.durationText,
      primaryAction: card.primaryAction,
      primaryActionLabel: card.primaryActionLabel,
      isConnected: connected,
      isVerifying: card.isVerifying,
      isDark: isDark,
      updatedAtMs: card.updatedAtMs
    };
  }

  /**
   * Stable visual signature for event-driven formProvider.updateForm deduplication.
   * Excludes BOTH volatile `updatedAtMs` AND per-second `durationText` so active connections
   * NEVER trigger per-second desktop widget refreshes; widgets sync strictly on real state,
   * verification, scope, action, or theme transitions!
   */
  public static buildCardSignature(payload: FormBindingPayload): string {
    return [
      payload.title,
      payload.statusText,
      payload.scopeSummary,
      payload.primaryAction,
      payload.primaryActionLabel,
      payload.isConnected ? '1' : '0',
      payload.isVerifying ? '1' : '0',
      payload.isDark ? 'D' : 'L'
    ].join('|');
  }

  /**
   * Reconstructs trustworthy Desktop Widget state directly from persisted bridge snapshots
   * (used by LinkFlowFormAbility.onAddForm / onUpdateForm / onFormEvent when UI may be closed).
   *
   * Freshness trust guarantee:
   * - Active CONNECTED freshness is measured STRICTLY from `extSnap.updatedAtMs` (NEVER
   *   `Math.max(reconciled.updatedAtMs, extSnap.updatedAtMs)`), so a fresh UI timestamp can
   *   NEVER disguise a stale/dead Extension snapshot as live connected!
   */
  public static buildWidgetCardFromPersistedSnapshots(
    reconciled: VpnProbeSnapshot,
    extSnap: ExtensionRuntimeSnapshot,
    locale: ResolvedAppLocale,
    isDark: boolean,
    nowMs: number = Date.now(),
    hasSelectedProfile: boolean = true,
    showsUpdateTime: boolean = false
  ): FormBindingPayload {
    const l: LocalizedStringsBundle = LocaleManager.getBundle(locale);
    const connState: ConnectionState = reconciled.connectionStateMirror;
    const isStoppedOrIdle: boolean =
      connState === ConnectionState.DISCONNECTED ||
      reconciled.phase === Stage1ProbePhase.IDLE ||
      extSnap.lifecycleState === ExtensionLifecycleState.DESTROYED ||
      extSnap.lifecycleState === ExtensionLifecycleState.IDLE;

    if (isStoppedOrIdle) {
      const card: DesktopWidgetCardData = WidgetAndLiveViewAdapter.buildDesktopWidgetData({
        state: ConnectionState.DISCONNECTED,
        isVerifying: false,
        hasVerifiedReceipt: false,
        scopeCompactTag: l.splitSelectedPendingConnect,
        connectedDurationMs: 0,
        locale: locale,
        liveViewApiAvailable: false,
        liveViewPermissionGranted: false,
        liveViewVpnSceneApproved: false,
        hasSelectedProfile: hasSelectedProfile
      }, nowMs);
      return WidgetAndLiveViewAdapter.toFormBindingPayload(card, isDark);
    }

    if (connState === ConnectionState.FAILED || connState === ConnectionState.ACTION_REQUIRED) {
      const card: DesktopWidgetCardData = WidgetAndLiveViewAdapter.buildDesktopWidgetData({
        state: connState,
        isVerifying: false,
        hasVerifiedReceipt: false,
        scopeCompactTag: connState === ConnectionState.ACTION_REQUIRED ? l.statusActionRequired : l.statusFailed,
        connectedDurationMs: 0,
        locale: locale,
        liveViewApiAvailable: false,
        liveViewPermissionGranted: false,
        liveViewVpnSceneApproved: false,
        hasSelectedProfile: hasSelectedProfile
      }, nowMs);
      return WidgetAndLiveViewAdapter.toFormBindingPayload(card, isDark);
    }

    const extTs: number = extSnap.updatedAtMs > 0 ? extSnap.updatedAtMs : 0;
    const extAgeMs: number = extTs > 0 && nowMs >= extTs ? nowMs - extTs : STALE_WIDGET_SNAPSHOT_MS + 1;
    const generationMatches: boolean = reconciled.generation > 0 && extSnap.generation === reconciled.generation;
    const isFreshFromExtension: boolean = extAgeMs <= STALE_WIDGET_SNAPSHOT_MS;
    const extHealthyActive: boolean =
      generationMatches &&
      extSnap.extensionAlive === true &&
      extSnap.tunFd >= 0 &&
      extSnap.dataPlaneAttached === true &&
      extSnap.coreRunning === true;

    if (!isFreshFromExtension || (connState === ConnectionState.CONNECTED && !extHealthyActive)) {
      const verifyingCard: DesktopWidgetCardData = WidgetAndLiveViewAdapter.buildDesktopWidgetData({
        state: ConnectionState.CONNECTING,
        isVerifying: true,
        hasVerifiedReceipt: false,
        scopeCompactTag: l.statusVerifying,
        connectedDurationMs: 0,
        locale: locale,
        liveViewApiAvailable: false,
        liveViewPermissionGranted: false,
        liveViewVpnSceneApproved: false
      }, nowMs);
      return WidgetAndLiveViewAdapter.toFormBindingPayload(verifyingCard, isDark);
    }

    const scopeSummary: string = typeof extSnap.appliedScopeSummary === 'string' && extSnap.appliedScopeSummary.trim().length > 0
      ? extSnap.appliedScopeSummary.trim()
      : l.splitAutoModeDesc;
    const uptimeMs: number = extSnap.coreMetrics !== undefined && extSnap.coreMetrics.uptimeMs > 0
      ? extSnap.coreMetrics.uptimeMs
      : 0;

    const liveCard: DesktopWidgetCardData = WidgetAndLiveViewAdapter.buildDesktopWidgetData({
      state: connState,
      isVerifying: false,
      hasVerifiedReceipt: connState === ConnectionState.CONNECTED && extHealthyActive,
      scopeCompactTag: scopeSummary,
      connectedDurationMs: uptimeMs,
      seenAtMs: showsUpdateTime ? extTs : 0,
      locale: locale,
      liveViewApiAvailable: false,
      liveViewPermissionGranted: false,
      liveViewVpnSceneApproved: false
    }, nowMs);
    return WidgetAndLiveViewAdapter.toFormBindingPayload(liveCard, isDark);
  }

  public static buildLiveViewPayload(input: QuickSurfaceInput): LiveViewStatusPayload {
    const widget: DesktopWidgetCardData = WidgetAndLiveViewAdapter.buildDesktopWidgetData(input);
    const activeSession: boolean = input.isVerifying ||
      input.state === ConnectionState.CONNECTED ||
      input.state === ConnectionState.CONNECTING ||
      input.state === ConnectionState.RETRYING ||
      input.state === ConnectionState.DISCONNECTING;
    const sceneApproved: boolean = input.liveViewVpnSceneApproved === true;
    const canShowLiveView: boolean =
      activeSession &&
      input.liveViewApiAvailable &&
      input.liveViewPermissionGranted &&
      sceneApproved;

    let disclosure: string = '实况窗暂不支持 VPN，可使用标准通知。';
    if (!input.liveViewApiAvailable) {
      disclosure = '当前设备不支持实况窗，可使用标准通知。';
    } else if (!input.liveViewPermissionGranted) {
      disclosure = '实况窗未开启，可使用标准通知。';
    } else if (sceneApproved) {
      disclosure = '连接时可在实况窗查看状态。';
    }

    return {
      supportedOnDevice: input.liveViewApiAvailable,
      permissionGranted: input.liveViewPermissionGranted,
      vpnSceneApproved: sceneApproved,
      shouldDisplayLiveView: canShowLiveView,
      fallbackToStandardNotification: activeSession && !canShowLiveView,
      title: `${widget.title} · ${widget.statusText}`,
      subtitle: widget.scopeSummary,
      actionKind: widget.primaryAction,
      actionLabel: widget.primaryActionLabel,
      disclosureNoteZh: disclosure
    };
  }

  public static formatQuickSurfaceSummary(
    widget: DesktopWidgetCardData,
    liveView: LiveViewStatusPayload,
    cap: QuickSurfaceCapabilityState
  ): string {
    const formPart: string = cap.formKitAvailable
      ? (cap.activeFormCount > 0 ? `桌面卡片已添加 ${cap.activeFormCount} 张` : '长按桌面可添加卡片')
      : '当前无法使用桌面卡片';
    return `${widget.statusText} · ${formPart} · ${liveView.disclosureNoteZh}`;
  }
}

export interface WidgetFormUpdateOutcome {
  ok: boolean;
  errorCode: number;
}

export interface WidgetSyncResult {
  updatedCount: number;
  failedCount: number;
  prunedCount: number;
  diskReads: number;
  skippedByDedup: boolean;
  signatureCommitted: boolean;
}

const MAX_TRANSIENT_FORM_RETRIES: number = 2;
const FORM_NOT_FOUND_ERROR_CODE: number = 16501001;

/**
 * Pure event-driven desktop widget sync coordinator shared by HarmonyQuickSurfaceService and offline tests:
 * 1. Caches registered form IDs in memory (eliminating disk reads on every UI refresh).
 * 2. Deduplicates updates by stable non-volatile signature (never pushing every second).
 * 3. NEVER advances `lastSyncedSignature` when ANY form update fails with a transient error.
 * 4. Retries ONLY failed form IDs with a strict bounded retry cap (max 2 attempts per signature).
 * 5. Prunes removed cards (error 16501001) immediately from both disk registry and memory cache.
 */
export class WidgetSyncCoordinator {
  private readonly registry: ActiveWidgetFormRegistry;
  private cachedFormIds: Array<string> | null = null;
  private diskReadCount: number = 0;
  private lastCommittedSignature: string = '';
  private pendingSignature: string = '';
  private failedFormIdsForPendingSig: Array<string> = [];
  private retryCountByFormId: Map<string, number> = new Map<string, number>();
  private desiredVersion: number = 0;
  private desiredPayload: FormBindingPayload | null = null;
  private desiredForce: boolean = false;
  private desiredUpdateFn: ((formId: string, payload: FormBindingPayload) => Promise<WidgetFormUpdateOutcome>) | null = null;
  private activeDrainPromise: Promise<WidgetSyncResult> | null = null;

  constructor(registry: ActiveWidgetFormRegistry) {
    this.registry = registry;
  }

  public getDiskReadCount(): number {
    return this.diskReadCount;
  }

  public getCachedFormIds(): Array<string> {
    if (this.cachedFormIds === null) {
      this.diskReadCount += 1;
      this.cachedFormIds = this.registry.loadFormIds();
    }
    return this.cachedFormIds.slice();
  }

  public invalidateFormCache(): void {
    this.cachedFormIds = null;
  }

  public resetSyncDeduplication(): void {
    this.lastCommittedSignature = '';
    this.pendingSignature = '';
    this.failedFormIdsForPendingSig = [];
    this.retryCountByFormId.clear();
  }

  /**
   * Version-serialized, latest-wins coalescing multi-card sync:
   * - Concurrent calls increment monotonic `desiredVersion` and coalesce to the latest payload.
   * - If a newer version arrives mid-loop (e.g. DISCONNECTED while CONNECTED is still updating
   *   card 1 of 2), the stale version immediately aborts remaining cards without committing its
   *   signature, and the serializer flushes the newest version across ALL cards cleanly.
   */
  public syncAsync(
    payload: FormBindingPayload,
    updateFormFn: (formId: string, payload: FormBindingPayload) => Promise<WidgetFormUpdateOutcome>,
    force: boolean = false
  ): Promise<WidgetSyncResult> {
    this.desiredVersion += 1;
    this.desiredPayload = payload;
    this.desiredForce = this.desiredForce || force;
    this.desiredUpdateFn = updateFormFn;
    if (this.activeDrainPromise !== null) {
      return this.activeDrainPromise;
    }
    this.activeDrainPromise = this.drainSerializedLoop().finally(() => {
      this.activeDrainPromise = null;
    });
    return this.activeDrainPromise;
  }

  private async drainSerializedLoop(): Promise<WidgetSyncResult> {
    let lastResult: WidgetSyncResult = {
      updatedCount: 0,
      failedCount: 0,
      prunedCount: 0,
      diskReads: 0,
      skippedByDedup: true,
      signatureCommitted: false
    };
    while (this.desiredPayload !== null && this.desiredUpdateFn !== null) {
      const runVersion: number = this.desiredVersion;
      const runPayload: FormBindingPayload = this.desiredPayload;
      const runForce: boolean = this.desiredForce;
      const runUpdateFn: (formId: string, payload: FormBindingPayload) => Promise<WidgetFormUpdateOutcome> = this.desiredUpdateFn;
      this.desiredForce = false;

      lastResult = await this.executeVersionedSyncPass(runVersion, runPayload, runUpdateFn, runForce);
      if (runVersion === this.desiredVersion) {
        this.desiredPayload = null;
        this.desiredUpdateFn = null;
        break;
      }
    }
    return lastResult;
  }

  private async executeVersionedSyncPass(
    runVersion: number,
    payload: FormBindingPayload,
    updateFormFn: (formId: string, payload: FormBindingPayload) => Promise<WidgetFormUpdateOutcome>,
    force: boolean
  ): Promise<WidgetSyncResult> {
    const beforeReads: number = this.diskReadCount;
    const allFormIds: Array<string> = this.getCachedFormIds();
    const sig: string = WidgetAndLiveViewAdapter.buildCardSignature(payload);

    if (allFormIds.length === 0) {
      this.lastCommittedSignature = '';
      this.pendingSignature = '';
      this.failedFormIdsForPendingSig = [];
      this.retryCountByFormId.clear();
      return {
        updatedCount: 0,
        failedCount: 0,
        prunedCount: 0,
        diskReads: this.diskReadCount - beforeReads,
        skippedByDedup: true,
        signatureCommitted: false
      };
    }

    let targets: Array<string> = [];
    if (force || sig !== this.lastCommittedSignature) {
      if (sig !== this.pendingSignature || force) {
        this.pendingSignature = sig;
        this.failedFormIdsForPendingSig = [];
        this.retryCountByFormId.clear();
        targets = allFormIds.slice();
      } else {
        // Same un-committed signature: retry ONLY previously failed forms still within bounded retry cap
        for (let i = 0; i < this.failedFormIdsForPendingSig.length; i++) {
          const fid: string = this.failedFormIdsForPendingSig[i];
          if (allFormIds.indexOf(fid) < 0) {
            continue;
          }
          const attempts: number = this.retryCountByFormId.get(fid) ?? 0;
          if (attempts < MAX_TRANSIENT_FORM_RETRIES) {
            targets.push(fid);
          }
        }
        if (targets.length === 0) {
          return {
            updatedCount: 0,
            failedCount: this.failedFormIdsForPendingSig.length,
            prunedCount: 0,
            diskReads: this.diskReadCount - beforeReads,
            skippedByDedup: true,
            signatureCommitted: false
          };
        }
      }
    } else {
      return {
        updatedCount: 0,
        failedCount: 0,
        prunedCount: 0,
        diskReads: this.diskReadCount - beforeReads,
        skippedByDedup: true,
        signatureCommitted: true
      };
    }

    const invalidIds: Array<string> = [];
    const stillFailed: Array<string> = [];
    let updatedCount: number = 0;
    let superseded: boolean = false;
    for (let i = 0; i < targets.length; i++) {
      if (runVersion !== this.desiredVersion) {
        superseded = true;
        break;
      }
      const formId: string = targets[i];
      const out: WidgetFormUpdateOutcome = await updateFormFn(formId, payload);
      if (out.ok) {
        updatedCount += 1;
        this.retryCountByFormId.delete(formId);
      } else if (out.errorCode === FORM_NOT_FOUND_ERROR_CODE) {
        invalidIds.push(formId);
        this.retryCountByFormId.delete(formId);
      } else {
        const prevAttempts: number = this.retryCountByFormId.get(formId) ?? 0;
        this.retryCountByFormId.set(formId, prevAttempts + 1);
        stillFailed.push(formId);
      }
      if (runVersion !== this.desiredVersion) {
        superseded = true;
        break;
      }
    }

    if (invalidIds.length > 0) {
      const remaining: Array<string> = this.registry.pruneFormIds(invalidIds);
      this.cachedFormIds = remaining.slice();
    }

    // If a newer state version arrived while this pass was awaiting async form updates,
    // NEVER commit this stale version's signature; force the next pass to flush all active cards!
    if (superseded || runVersion !== this.desiredVersion) {
      this.pendingSignature = '';
      this.failedFormIdsForPendingSig = [];
      this.retryCountByFormId.clear();
      this.desiredForce = true;
      return {
        updatedCount: updatedCount,
        failedCount: stillFailed.length,
        prunedCount: invalidIds.length,
        diskReads: this.diskReadCount - beforeReads,
        skippedByDedup: false,
        signatureCommitted: false
      };
    }

    // Preserve any previously failed IDs that already exhausted retries unless pruned
    const mergedFailed: Array<string> = stillFailed.slice();
    for (let i = 0; i < this.failedFormIdsForPendingSig.length; i++) {
      const oldFid: string = this.failedFormIdsForPendingSig[i];
      if (
        targets.indexOf(oldFid) < 0 &&
        invalidIds.indexOf(oldFid) < 0 &&
        mergedFailed.indexOf(oldFid) < 0
      ) {
        mergedFailed.push(oldFid);
      }
    }
    this.failedFormIdsForPendingSig = mergedFailed;

    const allSucceeded: boolean = mergedFailed.length === 0;
    if (allSucceeded) {
      this.lastCommittedSignature = sig;
      this.pendingSignature = '';
      this.retryCountByFormId.clear();
    }

    return {
      updatedCount: updatedCount,
      failedCount: mergedFailed.length,
      prunedCount: invalidIds.length,
      diskReads: this.diskReadCount - beforeReads,
      skippedByDedup: false,
      signatureCommitted: allSucceeded
    };
  }
}

