import { fileIo } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  ProbeEvent,
  Stage1Report,
  VpnProbeRequest,
  VpnProbeSnapshot,
  createIdleVpnSnapshot
} from './ProbeModels';
import { Sanitizer } from './Sanitizer';

const LOG_DOMAIN: number = 0xD001;
const LOG_TAG: string = 'LinkFlowProbe';
const MAX_EVENT_LINES: number = 500;

export class ProbeBridge {
  private readonly baseDir: string;

  public constructor(filesDir: string) {
    this.baseDir = `${filesDir}/stage1_probe`;
  }

  public getBaseDir(): string {
    return this.baseDir;
  }

  public getRequestPath(): string {
    return `${this.baseDir}/probe_request.json`;
  }

  public getSnapshotPath(): string {
    return `${this.baseDir}/vpn_snapshot.json`;
  }

  public getEventsPath(): string {
    return `${this.baseDir}/probe_events.jsonl`;
  }

  public getReportPath(): string {
    return `${this.baseDir}/stage1_report_sanitized.json`;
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
    const tmpPath: string = `${targetPath}.tmp`;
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
          // ignore close failure on cleanup path
        }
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

  public saveSnapshot(snapshot: VpnProbeSnapshot): boolean {
    return this.writeAtomicText(this.getSnapshotPath(), JSON.stringify(snapshot));
  }

  public loadSnapshot(): VpnProbeSnapshot {
    const raw: string | null = this.readTextSafe(this.getSnapshotPath());
    if (raw === null || raw.length === 0) {
      return createIdleVpnSnapshot();
    }
    try {
      return JSON.parse(raw) as VpnProbeSnapshot;
    } catch (_err) {
      return createIdleVpnSnapshot();
    }
  }

  public appendEvent(event: ProbeEvent): void {
    const cleanEvent: ProbeEvent = Sanitizer.sanitizeEvent(event);
    const events: Array<ProbeEvent> = this.loadEvents();
    events.push(cleanEvent);
    const startIdx: number = events.length > MAX_EVENT_LINES ? events.length - MAX_EVENT_LINES : 0;
    const lines: Array<string> = [];
    for (let i = startIdx; i < events.length; i++) {
      lines.push(JSON.stringify(events[i]));
    }
    this.writeAtomicText(this.getEventsPath(), lines.join('\n'));
  }

  public loadEvents(): Array<ProbeEvent> {
    const raw: string | null = this.readTextSafe(this.getEventsPath());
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

  public clearEvents(): void {
    this.writeAtomicText(this.getEventsPath(), '');
  }

  public writeSanitizedReport(report: Stage1Report): string | null {
    const sanitized: Stage1Report = Sanitizer.sanitizeReport(report);
    const ok: boolean = this.writeAtomicText(
      this.getReportPath(),
      JSON.stringify(sanitized, null, 2)
    );
    return ok ? this.getReportPath() : null;
  }
}
