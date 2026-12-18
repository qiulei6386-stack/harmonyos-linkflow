import { fileIo } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  SystemVpnActiveCheck,
  createDefaultExtensionSnapshot,
  createDefaultUiControlState
} from './ProbeModels';
import type {
  ExtensionRuntimeSnapshot,
  ProbeEvent,
  Stage1Report,
  UiRuntimeCommand,
  UiVpnControlState,
  VpnProbeRequest,
  VpnProbeSnapshot
} from './ProbeModels';
import { Sanitizer } from './Sanitizer';
import { VpnStateReconciler } from './VpnStateReconciler';

const LOG_DOMAIN: number = 0xD001;
const LOG_TAG: string = 'LinkFlowProbe';
const MAX_EVENT_LINES_PER_STREAM: number = 300;
const MAX_MERGED_EVENTS: number = 500;

export class ProbeBridge {
  private readonly baseDir: string;
  private readonly writerTag: string;
  private writeSeq: number = 0;

  public constructor(filesDir: string, writerTag: string = 'ui') {
    this.baseDir = `${filesDir}/stage1_probe`;
    this.writerTag = writerTag;
  }

  public getBaseDir(): string {
    return this.baseDir;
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

  public getUiCommandPath(): string {
    return `${this.baseDir}/ui_runtime_command.json`;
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
    return `${this.baseDir}/singbox_runtime_config.json`;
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
    const target: string = this.getLocalProfileDraftPath();
    try {
      if (fileIo.accessSync(target)) {
        fileIo.unlinkSync(target);
      }
    } catch (_err) {
      // ignore missing draft file
    }
  }

  public saveUiRuntimeCommand(cmd: UiRuntimeCommand): boolean {
    return this.writeAtomicText(this.getUiCommandPath(), JSON.stringify(cmd));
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
    const target: string = this.getSingBoxConfigPath();
    const ok: boolean = this.writeAtomicText(target, configJson);
    return ok ? target : null;
  }

  public loadSingBoxConfig(customPath?: string): string | null {
    const pathToRead: string = customPath !== undefined && customPath.length > 0
      ? customPath
      : this.getSingBoxConfigPath();
    return this.readTextSafe(pathToRead);
  }

  public writeSanitizedStage2Report(payloadJson: string): string | null {
    const target: string = this.getStage2TelemetryPath();
    const cleanJson: string = Sanitizer.redactText(payloadJson);
    const ok: boolean = this.writeAtomicText(target, cleanJson);
    return ok ? target : null;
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
    return this.writeAtomicText(this.getUiControlPath(), JSON.stringify(state));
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

  public saveExtensionSnapshot(snapshot: ExtensionRuntimeSnapshot): boolean {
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
    return this.writeAtomicText(this.getExtensionSnapshotPath(), JSON.stringify(snapshot));
  }

  public loadExtensionSnapshot(): ExtensionRuntimeSnapshot {
    const raw: string | null = this.readTextSafe(this.getExtensionSnapshotPath());
    if (raw === null || raw.length === 0) {
      return createDefaultExtensionSnapshot();
    }
    try {
      return JSON.parse(raw) as ExtensionRuntimeSnapshot;
    } catch (_err) {
      return createDefaultExtensionSnapshot();
    }
  }

  public loadReconciledSnapshot(osVpnCheck: SystemVpnActiveCheck): VpnProbeSnapshot {
    const uiControl: UiVpnControlState = this.loadUiControlState();
    const extSnap: ExtensionRuntimeSnapshot = this.loadExtensionSnapshot();
    return VpnStateReconciler.reconcile(uiControl, extSnap, osVpnCheck);
  }

  public loadSnapshot(): VpnProbeSnapshot {
    return this.loadReconciledSnapshot(SystemVpnActiveCheck.UNAVAILABLE);
  }

  public appendEvent(event: ProbeEvent): void {
    const cleanEvent: ProbeEvent = Sanitizer.sanitizeEvent(event);
    const streamPath: string = this.selectEventStreamPath(cleanEvent.source);
    const events: Array<ProbeEvent> = this.readEventStream(streamPath);
    events.push(cleanEvent);
    const startIdx: number = events.length > MAX_EVENT_LINES_PER_STREAM
      ? events.length - MAX_EVENT_LINES_PER_STREAM
      : 0;
    const lines: Array<string> = [];
    for (let i = startIdx; i < events.length; i++) {
      lines.push(JSON.stringify(events[i]));
    }
    this.writeAtomicText(streamPath, lines.join('\n'));
  }

  public loadEvents(): Array<ProbeEvent> {
    const uiEvents: Array<ProbeEvent> = this.readEventStream(this.getUiEventsPath());
    const extEvents: Array<ProbeEvent> = this.readEventStream(this.getExtensionEventsPath());
    const sysEvents: Array<ProbeEvent> = this.readEventStream(this.getSystemEventsPath());
    return VpnStateReconciler.mergeEventStreams([uiEvents, extEvents, sysEvents], MAX_MERGED_EVENTS);
  }

  public clearEvents(): void {
    this.writeAtomicText(this.getUiEventsPath(), '');
    this.writeAtomicText(this.getExtensionEventsPath(), '');
    this.writeAtomicText(this.getSystemEventsPath(), '');
  }

  public writeSanitizedReport(report: Stage1Report): string | null {
    const sanitized: Stage1Report = Sanitizer.sanitizeReport(report);
    const ok: boolean = this.writeAtomicText(
      this.getReportPath(),
      JSON.stringify(sanitized, null, 2)
    );
    return ok ? this.getReportPath() : null;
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

  private readEventStream(streamPath: string): Array<ProbeEvent> {
    const raw: string | null = this.readTextSafe(streamPath);
    if (raw === null || raw.length === 0) {
      return [];
    }
    const lines: Array<string> = raw.split('\n');
    const result: Array<ProbeEvent> = [];
    for (let i = 0; i < lines.length; i++) {
      const line: string = lines[i].trim();
      if (line.length === 0) {
        continue;
      }
      try {
        const parsed: ProbeEvent = JSON.parse(line) as ProbeEvent;
        result.push(Sanitizer.sanitizeEvent(parsed));
      } catch (_err) {
        // skip malformed line rather than crashing diagnostic view
      }
    }
    return result;
  }
}
