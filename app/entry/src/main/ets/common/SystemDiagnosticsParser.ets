import { Sanitizer } from './Sanitizer';

interface TerminatedProcessDetail {
  process_name?: string;
}

interface FaultSignalView {
  signo?: number;
}

interface FaultExceptionView {
  name?: string;
  signal?: FaultSignalView;
}

export interface SafeAppEventParamView {
  last_exit_detail_info?: string | TerminatedProcessDetail;
  process_name?: string;
  crash_type?: string;
  exception?: FaultExceptionView;
  time?: number | string;
  reason?: string;
  foreground?: boolean;
  bundle_version?: string;
  resource_type?: string;
  pss_memory?: number;
  rss_memory?: number;
  cpu_usage?: number;
  foreground_usage?: number;
  background_usage?: number;
  background_energy?: number | Array<number>;
  foreground_energy?: number | Array<number>;
  total_power?: number;
  cpu_power?: number | Array<number>;
  network_power?: number | Array<number>;
  wifi_power?: number | Array<number>;
  cellular_power?: number | Array<number>;
  modem_power?: number | Array<number>;
  misc_power?: number | Array<number>;
}

export interface LastExitDetailSubset {
  exitSubReason?: number;
  exitMsg?: string;
  rss?: number;
  pss?: number;
  timestamp?: number;
  processState?: number;
  killReason?: string;
}

export interface AppKilledDiagnosticRecord {
  occurredAtMs: number;
  receivedAtMs: number;
  deliveryDelayMs: number;
  isDelayedDelivery: boolean;
  reason: string;
  foreground: boolean | null;
}

export interface ParsedSystemDiagnosticEvent {
  eventName: string;
  occurredAtMs: number;
  receivedAtMs: number;
  deliveryDelayMs: number;
  isDelayedDelivery: boolean;
  sanitizedSummary: string;
  appKilledRecord: AppKilledDiagnosticRecord | null;
  batteryUsageSummary: string;
}

/** One of this app's processes ended. Read back from the stored event line, which holds nothing else about it. */
export interface ProcessEndNotice {
  kind: 'killed' | 'crash' | 'freeze';
  role: 'vpn' | 'ui' | 'unknown';
  occurredAtMs: number;
  receivedAtMs: number;
  reason: string;
  foreground: boolean | null;
}

export interface ParsedLastExitSummary {
  exitReasonCode: number;
  exitReasonLabel: string;
  occurredAtMs: number;
  receivedAtMs: number;
  sanitizedSummary: string;
}

export class SystemDiagnosticsParser {
  public static normalizeEpochMs(rawTime: number | string | undefined | null): number {
    if (rawTime === undefined || rawTime === null) {
      return 0;
    }
    let numeric: number = 0;
    if (typeof rawTime === 'number') {
      numeric = rawTime;
    } else if (typeof rawTime === 'string') {
      const trimmed: string = rawTime.trim();
      if (trimmed.length === 0) {
        return 0;
      }
      numeric = Number(trimmed);
    }
    if (!Number.isFinite(numeric) || numeric <= 0) {
      return 0;
    }
    // Unix seconds (< 1e12) -> milliseconds; already ms (>= 1e12) -> round as-is
    return numeric < 1000000000000 ? Math.round(numeric * 1000) : Math.round(numeric);
  }

  public static labelLastExitReason(code: number): string {
    // AbilityConstant.LastExitReason retains the deprecated value 1.
    // Do not renumber the remaining values when adding a new label.
    switch (code) {
      case 0:
        return 'UNKNOWN';
      case 1:
        return 'ABILITY_NOT_RESPONDING';
      case 2:
        return 'NORMAL';
      case 3:
        return 'CPP_CRASH';
      case 4:
        return 'JS_ERROR';
      case 5:
        return 'APP_FREEZE';
      case 6:
        return 'PERFORMANCE_CONTROL';
      case 7:
        return 'RESOURCE_CONTROL';
      case 8:
        return 'UPGRADE';
      case 9:
        return 'USER_REQUEST';
      case 10:
        return 'SIGNAL';
      default:
        return `REASON_${code}`;
    }
  }

  public static labelThermalLevel(level: number): string {
    switch (level) {
      case 0:
        return 'COOL(0)';
      case 1:
        return 'NORMAL(1)';
      case 2:
        return 'WARM(2)';
      case 3:
        return 'HOT(3)';
      case 4:
        return 'OVERHEATED(4)';
      case 5:
        return 'WARNING(5)';
      case 6:
        return 'EMERGENCY(6)';
      case 7:
        return 'ESCAPE(7)';
      default:
        return `UNKNOWN(${level})`;
    }
  }

  // API 26 APP_KILLED may arrive on a later launch. Retain only the
  // role of an exact match, never the OS detail, process name or PID.
  private static exitRole(raw: string | TerminatedProcessDetail | undefined, bundle: string): string {
    if (!bundle || !raw) {
      return 'unknown';
    }
    try {
      if (typeof raw === 'string' && raw.length > 4096) {
        return 'unknown';
      }
      const data: TerminatedProcessDetail = typeof raw === 'string' ?
        JSON.parse(raw) as TerminatedProcessDetail : raw;
      if (data?.process_name === bundle + ':vpn') {
        return 'vpn';
      }
      return data?.process_name === bundle ? 'ui' : 'unknown';
    } catch (_err) {
      return 'unknown';
    }
  }

  // APP_CRASH and APP_FREEZE carry stacks, messages and logs. Keep only which of our processes it was and the
  // system's own name for the fault (NativeCrash, SIGABRT's number, TypeError, THREAD_BLOCK_6S and the like).
  private static appendFaultClass(parts: Array<string>, params: SafeAppEventParamView, bundle: string): void {
    const named: TerminatedProcessDetail = { process_name: params.process_name };
    parts.push('processRole=' + SystemDiagnosticsParser.exitRole(
      params.process_name !== undefined ? named : params.last_exit_detail_info, bundle));
    const identifier: RegExp = /^[A-Za-z][A-Za-z0-9_]{0,39}$/;
    if (typeof params.crash_type === 'string' && identifier.test(params.crash_type)) {
      parts.push('type=' + params.crash_type);
    }
    const signo: number | undefined = params.exception?.signal?.signo;
    if (typeof signo === 'number' && Number.isInteger(signo) && signo > 0 && signo < 65) {
      parts.push(`signal=${signo}`);
    }
    const fault: string | undefined = params.exception?.name;
    if (typeof fault === 'string' && identifier.test(fault)) {
      parts.push('fault=' + fault);
    }
  }

  public static parseAppEvent(
    eventName: string,
    rawParamsJson: string,
    receivedAtMs: number,
    ownBundle: string = ''
  ): ParsedSystemDiagnosticEvent {
    const safeName: string = Sanitizer.redactText(eventName.trim());
    try {
      const parsed: SafeAppEventParamView = JSON.parse(rawParamsJson) as SafeAppEventParamView;
      const occurredAtMs: number = SystemDiagnosticsParser.normalizeEpochMs(parsed.time);
      const delayMs: number = occurredAtMs > 0 && receivedAtMs >= occurredAtMs
        ? receivedAtMs - occurredAtMs
        : -1;
      const isDelayed: boolean = delayMs > 5000;

      const parts: Array<string> = [];
      parts.push(`occurredMs=${occurredAtMs > 0 ? occurredAtMs : 'unknown'}`);
      parts.push(`receivedMs=${receivedAtMs}`);
      if (delayMs >= 0) {
        parts.push(`delayMs=${delayMs}`);
      }
      if (safeName === 'APP_KILLED') {
        parts.push('processRole=' + SystemDiagnosticsParser.exitRole(parsed.last_exit_detail_info, ownBundle));
      } else if (safeName === 'APP_CRASH' || safeName === 'APP_FREEZE') {
        SystemDiagnosticsParser.appendFaultClass(parts, parsed, ownBundle);
      }
      SystemDiagnosticsParser.appendSafeField(parts, 'reason', parsed.reason);
      SystemDiagnosticsParser.appendSafeField(parts, 'foreground', parsed.foreground);
      SystemDiagnosticsParser.appendSafeField(parts, 'bundle_version', parsed.bundle_version);
      SystemDiagnosticsParser.appendSafeField(parts, 'resource_type', parsed.resource_type);
      SystemDiagnosticsParser.appendSafeField(parts, 'pss_memory', parsed.pss_memory);
      SystemDiagnosticsParser.appendSafeField(parts, 'rss_memory', parsed.rss_memory);
      SystemDiagnosticsParser.appendSafeField(parts, 'cpu_usage', parsed.cpu_usage);
      SystemDiagnosticsParser.appendSafeField(parts, 'foreground_usage', parsed.foreground_usage);
      SystemDiagnosticsParser.appendSafeField(parts, 'background_usage', parsed.background_usage);
      SystemDiagnosticsParser.appendSafeField(parts, 'background_energy', parsed.background_energy);
      SystemDiagnosticsParser.appendSafeField(parts, 'foreground_energy', parsed.foreground_energy);
      SystemDiagnosticsParser.appendSafeField(parts, 'total_power', parsed.total_power);
      SystemDiagnosticsParser.appendSafeField(parts, 'cpu_power', parsed.cpu_power);
      SystemDiagnosticsParser.appendSafeField(parts, 'network_power', parsed.network_power);
      SystemDiagnosticsParser.appendSafeField(parts, 'wifi_power', parsed.wifi_power);
      SystemDiagnosticsParser.appendSafeField(parts, 'cellular_power', parsed.cellular_power);
      SystemDiagnosticsParser.appendSafeField(parts, 'modem_power', parsed.modem_power);
      SystemDiagnosticsParser.appendSafeField(parts, 'misc_power', parsed.misc_power);

      const joined: string = parts.join(', ');
      let summary: string = Sanitizer.redactText(`HiAppEvent ${safeName}: ${joined}`);
      if (summary.length > 260) {
        summary = `${summary.slice(0, 257)}...`;
      }

      let killedRec: AppKilledDiagnosticRecord | null = null;
      if (safeName === 'APP_KILLED') {
        const cleanReason: string = typeof parsed.reason === 'string' && parsed.reason.trim().length > 0
          ? Sanitizer.redactText(parsed.reason.trim()).slice(0, 64)
          : 'unspecified';
        killedRec = {
          occurredAtMs: occurredAtMs,
          receivedAtMs: receivedAtMs,
          deliveryDelayMs: delayMs,
          isDelayedDelivery: isDelayed,
          reason: cleanReason,
          foreground: typeof parsed.foreground === 'boolean' ? parsed.foreground : null
        };
      }

      const batterySummary: string = safeName === 'BATTERY_USAGE' ? summary : '';
      return {
        eventName: safeName,
        occurredAtMs: occurredAtMs,
        receivedAtMs: receivedAtMs,
        deliveryDelayMs: delayMs,
        isDelayedDelivery: isDelayed,
        sanitizedSummary: summary,
        appKilledRecord: killedRec,
        batteryUsageSummary: batterySummary
      };
    } catch (_err) {
      const fallback: string = Sanitizer.redactText(
        `HiAppEvent ${safeName}: occurredMs=unknown, receivedMs=${receivedAtMs}, params_unavailable`
      );
      return {
        eventName: safeName,
        occurredAtMs: 0,
        receivedAtMs: receivedAtMs,
        deliveryDelayMs: -1,
        isDelayedDelivery: false,
        sanitizedSummary: fallback.slice(0, 260),
        appKilledRecord: safeName === 'APP_KILLED'
          ? {
              occurredAtMs: 0,
              receivedAtMs: receivedAtMs,
              deliveryDelayMs: -1,
              isDelayedDelivery: false,
              reason: 'params_unavailable',
              foreground: null
            }
          : null,
        batteryUsageSummary: ''
      };
    }
  }

  /** The inverse of `parseAppEvent` for the three events that end a process; null for every other line. */
  public static readEndNotice(message: string, occurredAtMs: number, receivedAtMs: number): ProcessEndNotice | null {
    const name: RegExpExecArray | null = /^HiAppEvent (APP_KILLED|APP_CRASH|APP_FREEZE): /.exec(message);
    if (name === null) {
      return null;
    }
    const role: RegExpExecArray | null = /, processRole=(vpn|ui)(?=,|$)/.exec(message);
    const reason: RegExpExecArray | null = /, reason=([A-Za-z][A-Za-z0-9_]{0,39})(?=,|$)/.exec(message);
    const foreground: RegExpExecArray | null = /, foreground=(true|false)(?=,|$)/.exec(message);
    return {
      kind: name[1] === 'APP_KILLED' ? 'killed' : (name[1] === 'APP_CRASH' ? 'crash' : 'freeze'),
      role: role === null ? 'unknown' : (role[1] === 'vpn' ? 'vpn' : 'ui'),
      occurredAtMs: occurredAtMs,
      receivedAtMs: receivedAtMs,
      reason: reason !== null ? reason[1] : '',
      foreground: foreground !== null ? foreground[1] === 'true' : null
    };
  }

  public static formatLastExitSummary(
    lastExitReason: number,
    lastExitMessage: string,
    detail: LastExitDetailSubset | undefined,
    receivedAtMs: number
  ): ParsedLastExitSummary {
    const label: string = SystemDiagnosticsParser.labelLastExitReason(lastExitReason);
    const occurredAtMs: number = detail !== undefined
      ? SystemDiagnosticsParser.normalizeEpochMs(detail.timestamp)
      : 0;

    const parts: Array<string> = [
      `reason=${label}(${lastExitReason})`,
      `occurredMs=${occurredAtMs > 0 ? occurredAtMs : 'unknown'}`,
      `receivedMs=${receivedAtMs}`
    ];
    if (detail !== undefined) {
      SystemDiagnosticsParser.appendSafeField(parts, 'subReason', detail.exitSubReason);
      SystemDiagnosticsParser.appendSafeField(parts, 'killReason', detail.killReason);
      SystemDiagnosticsParser.appendSafeField(parts, 'rssKB', detail.rss);
      SystemDiagnosticsParser.appendSafeField(parts, 'pssKB', detail.pss);
      SystemDiagnosticsParser.appendSafeField(parts, 'procState', detail.processState);
      SystemDiagnosticsParser.appendSafeField(parts, 'exitMsg', detail.exitMsg);
    }
    if (lastExitMessage.trim().length > 0) {
      SystemDiagnosticsParser.appendSafeField(parts, 'msg', lastExitMessage);
    }

    let summary: string = Sanitizer.redactText(`LastExit: ${parts.join(', ')}`);
    if (summary.length > 260) {
      summary = `${summary.slice(0, 257)}...`;
    }
    return {
      exitReasonCode: lastExitReason,
      exitReasonLabel: label,
      occurredAtMs: occurredAtMs,
      receivedAtMs: receivedAtMs,
      sanitizedSummary: summary
    };
  }

  private static appendSafeField(
    parts: Array<string>,
    key: string,
    val: string | number | boolean | Array<number> | undefined
  ): void {
    if (val === undefined || val === null) {
      return;
    }
    if (typeof val === 'boolean') {
      parts.push(`${key}=${val ? 'true' : 'false'}`);
      return;
    }
    if (typeof val === 'number') {
      if (Number.isFinite(val)) {
        parts.push(`${key}=${Math.round(val * 100) / 100}`);
      }
      return;
    }
    if (typeof val === 'string') {
      const clean: string = Sanitizer.redactText(val.trim());
      if (clean.length > 0) {
        const bounded: string = clean.length > 48 ? `${clean.slice(0, 45)}...` : clean;
        parts.push(`${key}=${bounded}`);
      }
      return;
    }
    if (Array.isArray(val)) {
      const nums: Array<string> = [];
      const limit: number = val.length > 4 ? 4 : val.length;
      for (let i = 0; i < limit; i++) {
        const item: number = val[i];
        if (typeof item === 'number' && Number.isFinite(item)) {
          nums.push(`${Math.round(item * 100) / 100}`);
        }
      }
      if (nums.length > 0) {
        const suffix: string = val.length > 4 ? ',...' : '';
        parts.push(`${key}=[${nums.join(',')}${suffix}]`);
      }
    }
  }
}
