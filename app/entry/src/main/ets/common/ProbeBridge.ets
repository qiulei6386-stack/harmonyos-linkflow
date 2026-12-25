import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  DesiredVpnAction,
  ExtensionLifecycleState,
  SystemVpnActiveCheck,
  VpnDestroyResult,
  createDefaultExtensionSnapshot,
  createDefaultRuntimePreferenceSnapshot,
  createDefaultUiControlState
} from './ProbeModels';
import type {
  CommandEnqueueResult,
  CriticalCommandQueueDocument,
  ExtensionRuntimeSnapshot,
  LegacyExtensionSnapshotCompat,
  ProbeEvent,
  RuntimeCommandReceipt,
  RuntimePreferencePatch,
  RuntimePreferenceSnapshot,
  RuntimePreferenceWriteResult,
  UiRuntimeCommand,
  UiVpnControlState,
  VpnProbeRequest,
  VpnProbeSnapshot
} from './ProbeModels';
import { EventLogBuffer } from './EventLogBuffer';
import type { BridgeIoStats, LogEnqueueResult } from './EventLogBuffer';
import { RuntimeCommandQueue } from './RuntimeCommandQueue';
import { RuntimeConfigHandoff } from './RuntimeConfigHandoff';
import type { CriticalQueueEnqueueOutput } from './RuntimeCommandQueue';
import { Sanitizer } from './Sanitizer';
import { VpnStateReconciler } from './VpnStateReconciler';

const LOG_DOMAIN: number = 0xD001;
const LOG_TAG: string = 'LinkFlowProbe';
const MAX_EVENT_LINES_PER_STREAM: number = 300;
const MAX_MERGED_EVENTS: number = 500;
const STREAM_COMPACT_THRESHOLD_BYTES: number = 65536;

interface StreamReadCursor {
  byteOffset: number;
  partialTail: string;
  cachedEvents: Array<ProbeEvent>;
}

interface EndedSessionRecord {
  ext: ExtensionRuntimeSnapshot;
  uiAtMs: number;
}

export class ProbeBridge {
  private readonly baseDir: string;
  private readonly writerTag: string;
  private writeSeq: number = 0;
  private readonly logBuffer: EventLogBuffer = new EventLogBuffer(8, 5000);
  private readonly streamCursors: Map<string, StreamReadCursor> = new Map<string, StreamReadCursor>();
  private readonly utf8Decoder: util.TextDecoder = util.TextDecoder.create('utf-8', { ignoreBOM: true });

  public constructor(filesDir: string, writerTag: string = 'ui') {
    this.baseDir = `${filesDir}/stage1_probe`;
    this.writerTag = writerTag;
  }

  public getBaseDir(): string {
    return this.baseDir;
  }

  public setLogFlushIntervalMs(intervalMs: number): void {
    this.logBuffer.setFlushIntervalMs(intervalMs);
  }

  public getIoStats(): BridgeIoStats {
    return this.logBuffer.getIoStats();
  }

  public getRequestPath(): string {
    return `${this.baseDir}/probe_request.json`;
  }

  public getUiControlPath(): string {
    return `${this.baseDir}/ui_control_state.json`;
  }

  public getExtensionSnapshotPath(): string {
    return `${this.baseDir}/ext_runtime_snapshot.json`;
  }

  public getEndedSessionPath(): string {
    return `${this.baseDir}/ended_session.json`;
  }

  public getUiCommandPath(): string {
    return `${this.baseDir}/ui_runtime_command.json`;
  }

  public getCriticalCommandQueuePath(): string {
    return `${this.baseDir}/ui_runtime_cmd_queue.json`;
  }

  public getUiRuntimePrefsPath(): string {
    return `${this.baseDir}/ui_runtime_prefs.json`;
  }

  public getUiEventsPath(): string {
    return `${this.baseDir}/ui_events.jsonl`;
  }

  public getExtensionEventsPath(): string {
    return `${this.baseDir}/ext_events.jsonl`;
  }

  public getSystemEventsPath(): string {
    return `${this.baseDir}/sys_events.jsonl`;
  }

  public getReportPath(): string {
    return `${this.baseDir}/stage1_report_sanitized.json`;
  }

  public getSingBoxConfigPath(): string {
    return `${this.baseDir}/${RuntimeConfigHandoff.fileName(this.loadSingBoxConfigToken())}`;
  }

  public getStage2TelemetryPath(): string {
    return `${this.baseDir}/stage2_telemetry_sanitized.json`;
  }

  public getLocalProfileDraftPath(): string {
    return `${this.baseDir}/local_profile_draft.json`;
  }

  public saveLocalProfileDraft(profileJson: string): boolean {
    return this.writeAtomicText(this.getLocalProfileDraftPath(), profileJson);
  }

  public loadLocalProfileDraft(): string | null {
    return this.readTextSafe(this.getLocalProfileDraftPath());
  }

  public clearLocalProfileDraft(): void {
    this.removeSensitiveFile(this.getLocalProfileDraftPath());
  }

  public clearRuntimeSingBoxConfig(path?: string): void {
    const target: string = path !== undefined ? path : this.getSingBoxConfigPath();
    if (!RuntimeConfigHandoff.isConfigPath(this.baseDir, target)) {
      return;
    }
    this.removeSensitiveFile(target);
    if (target === this.getSingBoxConfigPath()) {
      this.removeSensitiveFile(this.getSingBoxConfigTokenPath());
    }
  }

  private removeSensitiveFile(target: string): void {
    try {
      if (fileIo.accessSync(target)) {
        fileIo.unlinkSync(target);
      }
    } catch (_err) {
      // ignore missing file
    }
  }

  public loadRuntimePreferences(): RuntimePreferenceSnapshot | null {
    const raw: string | null = this.readTextSafe(this.getUiRuntimePrefsPath());
    if (raw === null || raw.length === 0) {
      return null;
    }
    try {
      const parsed: RuntimePreferenceSnapshot = JSON.parse(raw) as RuntimePreferenceSnapshot;
      if (parsed === null || parsed === undefined || typeof parsed !== 'object') {
        return null;
      }
      const fallback: RuntimePreferenceSnapshot = createDefaultRuntimePreferenceSnapshot();
      return {
        schemaVersion: typeof parsed.schemaVersion === 'number' ? parsed.schemaVersion : 1,
        generation: typeof parsed.generation === 'number' && parsed.generation >= 0 ? parsed.generation : 0,
        prefsRevision: typeof parsed.prefsRevision === 'number' && parsed.prefsRevision >= 0 ? parsed.prefsRevision : 0,
        uiInstanceId: typeof parsed.uiInstanceId === 'string' ? parsed.uiInstanceId : '',
        updatedAtMs: typeof parsed.updatedAtMs === 'number' ? parsed.updatedAtMs : 0,
        userLowPowerMode: typeof parsed.userLowPowerMode === 'boolean' ? parsed.userLowPowerMode : fallback.userLowPowerMode,
        userBaseMemLimitMb: typeof parsed.userBaseMemLimitMb === 'number' && parsed.userBaseMemLimitMb >= 24
          ? Math.round(parsed.userBaseMemLimitMb)
          : fallback.userBaseMemLimitMb,
        autoReconnectEnabled: typeof parsed.autoReconnectEnabled === 'boolean' ? parsed.autoReconnectEnabled : fallback.autoReconnectEnabled,
        allowBackgroundRun: typeof parsed.allowBackgroundRun === 'boolean' ? parsed.allowBackgroundRun : fallback.allowBackgroundRun,
        allowFreeOsMemoryOnDrop: typeof parsed.allowFreeOsMemoryOnDrop === 'boolean'
          ? parsed.allowFreeOsMemoryOnDrop
          : fallback.allowFreeOsMemoryOnDrop,
        uiVisible: typeof parsed.uiVisible === 'boolean' ? parsed.uiVisible : fallback.uiVisible,
        failoverNodes: typeof parsed.failoverNodes === 'string' ? parsed.failoverNodes : undefined,
        keepTraffic: typeof parsed.keepTraffic === 'boolean' ? parsed.keepTraffic : undefined
      };
    } catch (_err) {
      return null;
    }
  }

  public saveRuntimePreferences(snapshot: RuntimePreferenceSnapshot): boolean {
    const current: RuntimePreferenceSnapshot | null = this.loadRuntimePreferences();
    if (
      current !== null &&
      current.generation > 0 &&
      snapshot.generation > 0 &&
      snapshot.generation < current.generation
    ) {
      hilog.warn(
        LOG_DOMAIN,
        LOG_TAG,
        'Ignoring stale runtime prefs write gen=%{public}d < current=%{public}d',
        snapshot.generation,
        current.generation
      );
      return false;
    }
    return this.writeAtomicText(this.getUiRuntimePrefsPath(), JSON.stringify(snapshot));
  }

  /**
   * Atomically merges partial user preference updates into ui_runtime_prefs.json without
   * clobbering sibling preferences or competing with one-shot ui_runtime_command.json writes
   * (such as SYNC_METRICS). Rejects stale generation writes and surfaces I/O errors cleanly.
   */
  public mergeRuntimePreferences(
    patch: RuntimePreferencePatch,
    nowMs: number = Date.now()
  ): RuntimePreferenceWriteResult {
    const existing: RuntimePreferenceSnapshot = this.loadRuntimePreferences() ?? createDefaultRuntimePreferenceSnapshot();
    const incomingGen: number = patch.generation !== undefined && patch.generation > 0
      ? patch.generation
      : existing.generation;
    if (existing.generation > 0 && incomingGen > 0 && incomingGen < existing.generation) {
      return {
        ok: false,
        snapshot: existing,
        errorMessage: `stale_generation_rejected:${incomingGen}<${existing.generation}`
      };
    }
    const nextMemMb: number = patch.userBaseMemLimitMb !== undefined && patch.userBaseMemLimitMb >= 24
      ? Math.round(patch.userBaseMemLimitMb)
      : existing.userBaseMemLimitMb;
    const merged: RuntimePreferenceSnapshot = {
      schemaVersion: 1,
      generation: incomingGen,
      prefsRevision: existing.prefsRevision + 1,
      uiInstanceId: patch.uiInstanceId !== undefined && patch.uiInstanceId.length > 0
        ? patch.uiInstanceId
        : existing.uiInstanceId,
      updatedAtMs: nowMs,
      userLowPowerMode: patch.userLowPowerMode !== undefined ? patch.userLowPowerMode : existing.userLowPowerMode,
      userBaseMemLimitMb: nextMemMb,
      autoReconnectEnabled: patch.autoReconnectEnabled !== undefined ? patch.autoReconnectEnabled : existing.autoReconnectEnabled,
      allowBackgroundRun: patch.allowBackgroundRun !== undefined ? patch.allowBackgroundRun : existing.allowBackgroundRun,
      allowFreeOsMemoryOnDrop: patch.allowFreeOsMemoryOnDrop !== undefined
        ? patch.allowFreeOsMemoryOnDrop
        : existing.allowFreeOsMemoryOnDrop,
      uiVisible: patch.uiVisible !== undefined ? patch.uiVisible : existing.uiVisible,
      // Said of one generation's nodes. The next one may have others.
      failoverNodes: patch.failoverNodes !== undefined || incomingGen !== existing.generation
        ? patch.failoverNodes
        : existing.failoverNodes,
      keepTraffic: patch.keepTraffic !== undefined ? patch.keepTraffic : existing.keepTraffic
    };
    const ok: boolean = this.writeAtomicText(this.getUiRuntimePrefsPath(), JSON.stringify(merged));
    if (!ok) {
      return {
        ok: false,
        snapshot: existing,
        errorMessage: 'runtime_prefs_atomic_write_failed'
      };
    }
    return {
      ok: true,
      snapshot: merged,
      errorMessage: ''
    };
  }

  public loadCriticalCommandQueue(): CriticalCommandQueueDocument {
    const raw: string | null = this.readTextSafe(this.getCriticalCommandQueuePath());
    if (raw === null || raw.length === 0) {
      return RuntimeCommandQueue.createEmptyQueue(0, 0);
    }
    try {
      const parsed: CriticalCommandQueueDocument = JSON.parse(raw) as CriticalCommandQueueDocument;
      if (parsed === null || parsed === undefined || typeof parsed !== 'object') {
        return RuntimeCommandQueue.createEmptyQueue(0, 0);
      }
      return {
        schemaVersion: 1,
        generation: typeof parsed.generation === 'number' && parsed.generation >= 0 ? parsed.generation : 0,
        entries: Array.isArray(parsed.entries) ? parsed.entries : [],
        updatedAtMs: typeof parsed.updatedAtMs === 'number' ? parsed.updatedAtMs : 0
      };
    } catch (_err) {
      return RuntimeCommandQueue.createEmptyQueue(0, 0);
    }
  }

  /**
   * UI-process SOLE writer for ui_runtime_cmd_queue.json.
   * Reclaims already-receipted entries using Extension's persisted `lastCommandReceipts`
   * before checking bounded capacity and appending `cmd`. Because Extension NEVER writes
   * ui_runtime_cmd_queue.json, concurrent UI enqueue and Extension drain cannot lose commands.
   */
  public enqueueCriticalCommand(cmd: UiRuntimeCommand, nowMs: number = Date.now()): CommandEnqueueResult {
    const existing: CriticalCommandQueueDocument = this.loadCriticalCommandQueue();
    const extSnap: ExtensionRuntimeSnapshot = this.loadExtensionSnapshot();
    const allReceipts: Array<RuntimeCommandReceipt> = RuntimeCommandQueue.extractReceiptsFromSnapshot(extSnap);
    const ackedReceipts: Array<RuntimeCommandReceipt> | undefined = (
      extSnap.generation > 0 &&
      (cmd.generation <= 0 || extSnap.generation === cmd.generation) &&
      allReceipts.length > 0
    ) ? allReceipts : undefined;
    const out: CriticalQueueEnqueueOutput = RuntimeCommandQueue.enqueue(existing, cmd, nowMs, ackedReceipts);
    if (!out.result.ok) {
      return out.result;
    }
    if (out.result.duplicate) {
      return out.result;
    }
    const written: boolean = this.writeAtomicText(this.getCriticalCommandQueuePath(), JSON.stringify(out.doc));
    if (!written) {
      return {
        ok: false,
        duplicate: false,
        droppedOldest: false,
        queueLength: existing.entries.length,
        rejectedReason: 'ERR_QUEUE_WRITE_FAILED',
        errorMessage: 'critical_cmd_queue_atomic_write_failed'
      };
    }
    return out.result;
  }

  /**
   * UI-process-ONLY single-writer reclamation of receipt-acknowledged commands from
   * ui_runtime_cmd_queue.json. Extension MUST NEVER call this method (Extension only
   * writes `lastCommandReceipts` to extension_snapshot.json).
   */
  public reclaimAckedCriticalCommandsFromUi(
    generation: number,
    receipts: Array<RuntimeCommandReceipt>,
    nowMs: number = Date.now()
  ): boolean {
    if (!Array.isArray(receipts) || receipts.length === 0) {
      return true;
    }
    const existing: CriticalCommandQueueDocument = this.loadCriticalCommandQueue();
    if (existing.entries.length === 0) {
      return true;
    }
    if (generation > 0 && existing.generation > 0 && existing.generation !== generation) {
      return true;
    }
    const pruned: CriticalCommandQueueDocument = RuntimeCommandQueue.pruneHandledEntries(
      existing,
      [],
      receipts,
      nowMs
    );
    if (pruned.entries.length === existing.entries.length) {
      return true;
    }
    return this.writeAtomicText(this.getCriticalCommandQueuePath(), JSON.stringify(pruned));
  }

  public clearCriticalCommandQueue(generation: number = 0): boolean {
    const emptyDoc: CriticalCommandQueueDocument = RuntimeCommandQueue.createEmptyQueue(generation, Date.now());
    return this.writeAtomicText(this.getCriticalCommandQueuePath(), JSON.stringify(emptyDoc));
  }

  public saveUiRuntimeCommandDetailed(cmd: UiRuntimeCommand): CommandEnqueueResult {
    if (RuntimeCommandQueue.isCriticalAction(cmd.action)) {
      return this.enqueueCriticalCommand(cmd, cmd.updatedAtMs > 0 ? cmd.updatedAtMs : Date.now());
    }
    const ok: boolean = this.writeAtomicText(this.getUiCommandPath(), JSON.stringify(cmd));
    return {
      ok: ok,
      duplicate: false,
      droppedOldest: false,
      queueLength: 0,
      rejectedReason: ok ? '' : 'ERR_CMD_WRITE_FAILED',
      errorMessage: ok ? '' : 'ui_runtime_command_write_failed'
    };
  }

  /**
   * Separates coalescable SYNC_METRICS (ui_runtime_command.json) from critical one-shot commands
   * (bounded atomic FIFO queue in ui_runtime_cmd_queue.json) so rapid metrics refreshes can NEVER
   * overwrite recovery, confirmation, reset, or preference commands.
   */
  public saveUiRuntimeCommand(cmd: UiRuntimeCommand): boolean {
    const res: CommandEnqueueResult = this.saveUiRuntimeCommandDetailed(cmd);
    return res.ok && !res.droppedOldest;
  }

  public loadUiRuntimeCommand(): UiRuntimeCommand | null {
    const raw: string | null = this.readTextSafe(this.getUiCommandPath());
    if (raw === null || raw.length === 0) {
      return null;
    }
    try {
      return JSON.parse(raw) as UiRuntimeCommand;
    } catch (_err) {
      return null;
    }
  }

  public saveSingBoxConfig(configJson: string): string | null {
    const token: string = RuntimeConfigHandoff.buildToken(Date.now(), this.writerTag);
    const target: string = `${this.baseDir}/${RuntimeConfigHandoff.fileName(token)}`;
    const previous: string = this.getSingBoxConfigPath();
    if (!this.writeAtomicText(this.getSingBoxConfigTokenPath(), token)) {
      return null;
    }
    if (!this.writeAtomicText(target, configJson)) {
      this.clearRuntimeSingBoxConfig(target);
      this.removeSensitiveFile(previous);
      return null;
    }
    if (target !== previous) {
      this.removeSensitiveFile(previous);
    }
    return target;
  }

  public getSingBoxConfigTokenPath(): string {
    return `${this.baseDir}/singbox_runtime_config.token`;
  }

  /** Token of the handoff file currently staged on disk ('' when absent or written by an older build). */
  public loadSingBoxConfigToken(): string {
    const raw: string | null = this.readTextSafe(this.getSingBoxConfigTokenPath());
    return raw !== null && /^[a-zA-Z0-9_]+$/.test(raw.trim()) ? raw.trim() : '';
  }

  public hasRuntimeSingBoxConfig(): boolean {
    try {
      return fileIo.accessSync(this.getSingBoxConfigPath());
    } catch (_err) {
      return false;
    }
  }

  public loadSingBoxConfig(customPath?: string): string | null {
    const pathToRead: string = customPath !== undefined && customPath.length > 0
      ? customPath
      : this.getSingBoxConfigPath();
    return RuntimeConfigHandoff.isConfigPath(this.baseDir, pathToRead) ? this.readTextSafe(pathToRead) : null;
  }

  public ensureDir(): void {
    try {
      if (!fileIo.accessSync(this.baseDir)) {
        fileIo.mkdirSync(this.baseDir, true);
      }
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      hilog.error(LOG_DOMAIN, LOG_TAG, 'ensureDir failed code=%{public}d', error.code ?? -1);
    }
  }

  public writeAtomicText(targetPath: string, content: string): boolean {
    this.ensureDir();
    this.writeSeq += 1;
    const tmpPath: string = `${targetPath}.${this.writerTag}.${Date.now()}.${this.writeSeq}.tmp`;
    let file: fileIo.File | null = null;
    try {
      file = fileIo.openSync(
        tmpPath,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC
      );
      fileIo.writeSync(file.fd, content);
      fileIo.closeSync(file.fd);
      file = null;
      fileIo.renameSync(tmpPath, targetPath);
      return true;
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      hilog.error(LOG_DOMAIN, LOG_TAG, 'writeAtomicText failed code=%{public}d', error.code ?? -1);
      if (file !== null) {
        try {
          fileIo.closeSync(file.fd);
        } catch (_closeErr) {
          // ignore close failure
        }
      }
      try {
        if (fileIo.accessSync(tmpPath)) {
          fileIo.unlinkSync(tmpPath);
        }
      } catch (_unlinkErr) {
        // ignore temp cleanup failure
      }
      return false;
    }
  }

  public readTextSafe(targetPath: string): string | null {
    try {
      if (!fileIo.accessSync(targetPath)) {
        return null;
      }
      return fileIo.readTextSync(targetPath);
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'readTextSafe failed code=%{public}d', error.code ?? -1);
      return null;
    }
  }

  public saveRequest(request: VpnProbeRequest): boolean {
    return this.writeAtomicText(this.getRequestPath(), JSON.stringify(request));
  }

  public loadRequest(): VpnProbeRequest | null {
    const raw: string | null = this.readTextSafe(this.getRequestPath());
    if (raw === null || raw.length === 0) {
      return null;
    }
    try {
      return JSON.parse(raw) as VpnProbeRequest;
    } catch (_err) {
      return null;
    }
  }

  public saveUiControlState(state: UiVpnControlState): boolean {
    const current: UiVpnControlState = this.loadUiControlState();
    if (current.generation > state.generation) {
      hilog.warn(
        LOG_DOMAIN,
        LOG_TAG,
        'Ignoring stale UI control write gen=%{public}d < current=%{public}d',
        state.generation,
        current.generation
      );
      return false;
    }
    const sig: string = EventLogBuffer.buildUiControlSignature(state);
    if (!this.logBuffer.shouldWriteSnapshot('ui_control', sig)) {
      return true;
    }
    // shouldWriteSnapshot reserves the signature before serialization and I/O.
    let written: boolean = false;
    try {
      written = this.writeAtomicText(this.getUiControlPath(), JSON.stringify(state));
      return written;
    } finally {
      if (!written) {
        this.logBuffer.invalidateSnapshotKey('ui_control');
      }
    }
  }

  public loadUiControlState(): UiVpnControlState {
    const raw: string | null = this.readTextSafe(this.getUiControlPath());
    if (raw === null || raw.length === 0) {
      return createDefaultUiControlState();
    }
    try {
      return JSON.parse(raw) as UiVpnControlState;
    } catch (_err) {
      return createDefaultUiControlState();
    }
  }

  public saveExtensionSnapshot(snapshot: ExtensionRuntimeSnapshot, forceWrite: boolean = false): boolean {
    const current: ExtensionRuntimeSnapshot = this.loadExtensionSnapshot();
    if (current.generation > snapshot.generation) {
      hilog.warn(
        LOG_DOMAIN,
        LOG_TAG,
        'Ignoring stale extension snapshot write gen=%{public}d < current=%{public}d',
        snapshot.generation,
        current.generation
      );
      return false;
    }
    // In a generation collision only an explicit, currently authorized UI
    // start can establish a new extension owner. Check disk only on conflict.
    let freshOwner: boolean = false;
    if (this.writerTag === 'ext' && current.generation === snapshot.generation &&
        (current.requestId ?? '').length > 0 && (snapshot.requestId ?? '').length > 0 &&
        current.requestId !== snapshot.requestId) {
      const ui: UiVpnControlState = this.loadUiControlState();
      if (snapshot.lifecycleState !== ExtensionLifecycleState.CREATED ||
          ui.generation !== snapshot.generation || ui.requestId !== snapshot.requestId ||
          ui.desiredAction !== DesiredVpnAction.START || ui.authorizationGranted === false) {
        return false;
      }
      freshOwner = true;
    }
    // Guard against late async same-generation ACTIVE/CREATED write-backs after terminal DESTROYED.
    if (
      !freshOwner && current.generation === snapshot.generation &&
      current.lifecycleState === ExtensionLifecycleState.DESTROYED &&
      !current.extensionAlive &&
      snapshot.lifecycleState !== ExtensionLifecycleState.DESTROYED &&
      snapshot.destroyResult !== VpnDestroyResult.FAILED
    ) {
      hilog.warn(
        LOG_DOMAIN,
        LOG_TAG,
        'Ignoring late non-terminal extension snapshot write over DESTROYED gen=%{public}d',
        snapshot.generation
      );
      return false;
    }
    const sig: string = EventLogBuffer.buildExtensionSnapshotSignature(snapshot);
    if (forceWrite || freshOwner) {
      this.logBuffer.invalidateSnapshotKey('ext_snapshot');
    }
    if (!this.logBuffer.shouldWriteSnapshot('ext_snapshot', sig)) {
      return true;
    }
    // Leave retry to the next ordinary event, including one with the same signature.
    let written: boolean = false;
    try {
      written = this.writeAtomicText(this.getExtensionSnapshotPath(), JSON.stringify(snapshot));
      return written;
    } finally {
      if (!written) {
        this.logBuffer.invalidateSnapshotKey('ext_snapshot');
      }
    }
  }

  public loadExtensionSnapshot(): ExtensionRuntimeSnapshot {
    const raw: string | null = this.readTextSafe(this.getExtensionSnapshotPath());
    if (raw === null || raw.length === 0) {
      return createDefaultExtensionSnapshot();
    }
    try {
      const parsed: LegacyExtensionSnapshotCompat = JSON.parse(raw) as LegacyExtensionSnapshotCompat;
      if (parsed === null || parsed === undefined || typeof parsed !== 'object') {
        return createDefaultExtensionSnapshot();
      }
      const normalizedReceipts: Array<RuntimeCommandReceipt> = RuntimeCommandQueue.extractReceiptsFromSnapshot(parsed);
      parsed.lastCommandReceipts = normalizedReceipts;
      return parsed;
    } catch (_err) {
      return createDefaultExtensionSnapshot();
    }
  }

  /**
   * A session has ended, and the record that takes the place of this one does not say so: a page in the background has found out
   * that the VPN is gone, or the system has started the VPN process again, without a configuration. The next page takes it from
   * here, in case the system ends the present one before the user has seen anything.
   * @param uiAtMs the time of the page's own record that goes with it. Whatever the user does writes another one.
   */
  public setEndedSessionAside(ext: ExtensionRuntimeSnapshot, uiAtMs: number): void {
    const aside: EndedSessionRecord = { ext: ext, uiAtMs: uiAtMs };
    this.writeAtomicText(this.getEndedSessionPath(), JSON.stringify(aside));
  }

  /** The system has turned down a start that nobody saw, and the page has written that down. Nothing has begun since. */
  public renewEndedSession(): void {
    const raw: string | null = this.readTextSafe(this.getEndedSessionPath());
    if (raw === null) {
      return;
    }
    try {
      const aside: EndedSessionRecord = JSON.parse(raw) as EndedSessionRecord;
      this.setEndedSessionAside(aside.ext, this.loadUiControlState().updatedAtMs);
    } catch (_err) {
      this.forgetEndedSession();
    }
  }

  /** For a page that starts. It counts once, and only if nothing has begun since. */
  public takeEndedSession(): ExtensionRuntimeSnapshot | null {
    const raw: string | null = this.readTextSafe(this.getEndedSessionPath());
    if (raw === null) {
      return null;
    }
    this.forgetEndedSession();
    try {
      const aside: EndedSessionRecord = JSON.parse(raw) as EndedSessionRecord;
      const last: ExtensionRuntimeSnapshot = this.loadExtensionSnapshot();
      return this.loadUiControlState().updatedAtMs === aside.uiAtMs && last.requestId === aside.ext.requestId && !last.extensionAlive
        ? aside.ext : null;
    } catch (_err) {
      return null;
    }
  }

  public forgetEndedSession(): void {
    this.removeSensitiveFile(this.getEndedSessionPath());
  }

  public loadReconciledSnapshot(osVpnCheck: SystemVpnActiveCheck): VpnProbeSnapshot {
    const uiControl: UiVpnControlState = this.loadUiControlState();
    const extSnap: ExtensionRuntimeSnapshot = this.loadExtensionSnapshot();
    return VpnStateReconciler.reconcile(uiControl, extSnap, osVpnCheck);
  }

  public loadSnapshot(): VpnProbeSnapshot {
    return this.loadReconciledSnapshot(SystemVpnActiveCheck.UNAVAILABLE);
  }

  /**
   * Batched O(1) append logger: buffers routine info events in bounded memory and flushes
   * immediately on warn/error, batch threshold, or flush interval, avoiding full-file rewrites.
   */
  public appendEvent(event: ProbeEvent): void {
    const now: number = Date.now();
    const res: LogEnqueueResult = this.logBuffer.enqueue(event, now);
    if (res.shouldFlushNow) {
      this.flushStream(res.sanitizedEvent.source, now);
    }
  }

  public flushPendingEvents(): void {
    const now: number = Date.now();
    this.flushStream('ui', now);
    this.flushStream('extension', now);
    this.flushStream('system', now);
  }

  public loadEvents(): Array<ProbeEvent> {
    this.flushPendingEvents();
    const uiEvents: Array<ProbeEvent> = this.readEventStreamIncremental(this.getUiEventsPath());
    const extEvents: Array<ProbeEvent> = this.readEventStreamIncremental(this.getExtensionEventsPath());
    const sysEvents: Array<ProbeEvent> = this.readEventStreamIncremental(this.getSystemEventsPath());
    return VpnStateReconciler.mergeEventStreams([uiEvents, extEvents, sysEvents], MAX_MERGED_EVENTS);
  }

  // A non-blocking, cross-process lock covers flush + compaction. A clear must never
  // race a rewrite, and a busy log file must never delay the VPN data plane.
  private lockEventFiles(exclusive: boolean): fileIo.File | null {
    this.ensureDir();
    let guard: fileIo.File | null = null;
    try {
      guard = fileIo.openSync(`${this.baseDir}/events.lock`, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE);
      guard.tryLock(exclusive);
      return guard;
    } catch (_busy) {
      if (guard !== null) {
        try {
          fileIo.closeSync(guard.fd);
        } catch (_closeErr) {}
      }
      return null;
    }
  }

  private unlockEventFiles(guard: fileIo.File): void {
    try {
      guard.unlock();
    } catch (_unlockErr) {}
    try {
      fileIo.closeSync(guard.fd);
    } catch (_closeErr) {}
  }

  // Clean up private reports and interrupted writes from earlier versions only.
  // Never follow a URI returned by the system document picker.
  private clearLegacyReportsAndTemps(): boolean {
    let ok: boolean = true;
    const paths: Array<string> = [this.getReportPath(), this.getStage2TelemetryPath()];
    try {
      const names: Array<string> = fileIo.listFileSync(this.baseDir);
      for (let i = 0; i < names.length; i++) {
        if (/^(stage1_report_sanitized[.]json|stage2_telemetry_sanitized[.]json|(ui|ext|sys)_events[.]jsonl)[.](ui|ext|sys)[.][0-9]+[.][0-9]+[.]tmp$/.test(names[i])) {
          paths.push(`${this.baseDir}/${names[i]}`);
        }
      }
    } catch (_listErr) {
      ok = false;
    }
    for (let i = 0; i < paths.length; i++) {
      try {
        if (fileIo.accessSync(paths[i])) {
          fileIo.unlinkSync(paths[i]);
        }
      } catch (_deleteErr) {
        ok = false;
      }
    }
    return ok;
  }

  public clearEvents(): boolean {
    this.logBuffer.clearBuffers();
    this.streamCursors.clear();
    const guard: fileIo.File | null = this.lockEventFiles(true);
    if (guard === null) {
      return false;
    }
    try {
      const cutoff: boolean = this.writeAtomicText(`${this.baseDir}/events.cleared`, String(Date.now()));
      const ui: boolean = this.writeAtomicText(this.getUiEventsPath(), '');
      const ext: boolean = this.writeAtomicText(this.getExtensionEventsPath(), '');
      const sys: boolean = this.writeAtomicText(this.getSystemEventsPath(), '');
      const reports: boolean = this.clearLegacyReportsAndTemps();
      return cutoff && ui && ext && sys && reports;
    } finally {
      this.unlockEventFiles(guard);
    }
  }

  private flushStream(source: 'ui' | 'extension' | 'system', nowMs: number): void {
    if (this.logBuffer.pendingCount(source) === 0) {
      return;
    }
    const guard: fileIo.File | null = this.lockEventFiles(false);
    if (guard === null) {
      return;
    }
    try {
      // Other processes may still have a pending batch from before the clear.
      const marker: string = `${this.baseDir}/events.cleared`;
      const cutoff: number = fileIo.accessSync(marker) ? Number(fileIo.readTextSync(marker)) : 0;
      const batch: Array<ProbeEvent> = this.logBuffer.drainStream(source, nowMs);
      const lines: Array<string> = [];
      for (let i = 0; i < batch.length; i++) {
        const event: ProbeEvent = batch[i];
        if (event.timestampMs > cutoff && (event.occurredAtMs === undefined || event.occurredAtMs <= 0 || event.occurredAtMs > cutoff)) {
          lines.push(JSON.stringify(event));
        }
      }
      if (lines.length > 0) {
        this.appendChunkAndCompactIfNeeded(this.selectEventStreamPath(source), `${lines.join('\n')}\n`);
      }
    } catch (_markerErr) {
      // Skip this flush if the cutoff cannot be verified.
    } finally {
      this.unlockEventFiles(guard);
    }
  }

  private appendChunkAndCompactIfNeeded(streamPath: string, chunk: string): void {
    this.ensureDir();
    let file: fileIo.File | null = null;
    try {
      file = fileIo.openSync(
        streamPath,
        fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE | fileIo.OpenMode.APPEND
      );
      fileIo.writeSync(file.fd, chunk);
      fileIo.closeSync(file.fd);
      file = null;
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'appendEvent chunk failed code=%{public}d', error.code ?? -1);
      if (file !== null) {
        try {
          fileIo.closeSync(file.fd);
        } catch (_closeErr) {
          // ignore close failure
        }
      }
      return;
    }

    try {
      const stat: fileIo.Stat = fileIo.statSync(streamPath);
      if (stat.size > STREAM_COMPACT_THRESHOLD_BYTES) {
        this.compactStreamFile(streamPath);
      }
    } catch (_statErr) {
      // ignore stat failure during compaction check
    }
  }

  private compactStreamFile(streamPath: string): void {
    const raw: string | null = this.readTextSafe(streamPath);
    if (raw === null || raw.length === 0) {
      return;
    }
    const lines: Array<string> = raw.split('\n');
    const kept: Array<string> = [];
    for (let i = 0; i < lines.length; i++) {
      const trimmed: string = lines[i].trim();
      if (trimmed.length > 0) {
        kept.push(trimmed);
      }
    }
    const startIdx: number = kept.length > MAX_EVENT_LINES_PER_STREAM
      ? kept.length - MAX_EVENT_LINES_PER_STREAM
      : 0;
    const trimmedLines: Array<string> = [];
    for (let i = startIdx; i < kept.length; i++) {
      trimmedLines.push(kept[i]);
    }
    this.writeAtomicText(streamPath, `${trimmedLines.join('\n')}\n`);
    this.streamCursors.delete(streamPath);
  }

  private selectEventStreamPath(source: 'ui' | 'extension' | 'system'): string {
    if (source === 'extension') {
      return this.getExtensionEventsPath();
    }
    if (source === 'system') {
      return this.getSystemEventsPath();
    }
    return this.getUiEventsPath();
  }

  private readEventStreamIncremental(streamPath: string): Array<ProbeEvent> {
    let fileSize: number = 0;
    try {
      if (!fileIo.accessSync(streamPath)) {
        this.streamCursors.delete(streamPath);
        return [];
      }
      fileSize = fileIo.statSync(streamPath).size;
    } catch (_err) {
      return [];
    }

    let cursor: StreamReadCursor | undefined = this.streamCursors.get(streamPath);
    if (cursor === undefined || fileSize < cursor.byteOffset) {
      cursor = {
        byteOffset: 0,
        partialTail: '',
        cachedEvents: []
      };
      this.streamCursors.set(streamPath, cursor);
      this.logBuffer.recordFullRead();
    }

    if (fileSize === cursor.byteOffset) {
      this.logBuffer.recordIncrementalRead();
      return this.copyEventArray(cursor.cachedEvents);
    }

    const deltaBytes: number = fileSize - cursor.byteOffset;
    if (deltaBytes <= 0) {
      return this.copyEventArray(cursor.cachedEvents);
    }

    let file: fileIo.File | null = null;
    try {
      file = fileIo.openSync(streamPath, fileIo.OpenMode.READ_ONLY);
      const buffer: ArrayBuffer = new ArrayBuffer(deltaBytes);
      const readLen: number = fileIo.readSync(file.fd, buffer, {
        offset: cursor.byteOffset,
        length: deltaBytes
      });
      fileIo.closeSync(file.fd);
      file = null;

      if (readLen > 0) {
        cursor.byteOffset += readLen;
        const chunkText: string = this.utf8Decoder.decodeToString(new Uint8Array(buffer, 0, readLen));
        const combined: string = cursor.partialTail + chunkText;
        const lines: Array<string> = combined.split('\n');
        cursor.partialTail = combined.endsWith('\n') ? '' : (lines.pop() ?? '');
        for (let i = 0; i < lines.length; i++) {
          const line: string = lines[i].trim();
          if (line.length === 0) {
            continue;
          }
          try {
            const parsed: ProbeEvent = JSON.parse(line) as ProbeEvent;
            cursor.cachedEvents.push(Sanitizer.sanitizeEvent(parsed));
          } catch (_parseErr) {
            // skip malformed line rather than crashing diagnostic view
          }
        }
        if (cursor.cachedEvents.length > MAX_EVENT_LINES_PER_STREAM) {
          cursor.cachedEvents = cursor.cachedEvents.slice(cursor.cachedEvents.length - MAX_EVENT_LINES_PER_STREAM);
        }
        this.logBuffer.recordIncrementalRead();
      }
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'readEventStreamIncremental failed code=%{public}d', error.code ?? -1);
      if (file !== null) {
        try {
          fileIo.closeSync(file.fd);
        } catch (_closeErr) {
          // ignore close failure
        }
      }
    }
    return this.copyEventArray(cursor.cachedEvents);
  }

  private copyEventArray(src: Array<ProbeEvent>): Array<ProbeEvent> {
    const out: Array<ProbeEvent> = [];
    for (let i = 0; i < src.length; i++) {
      out.push(src[i]);
    }
    return out;
  }
}
