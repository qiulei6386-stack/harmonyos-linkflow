import linkflowNapi from 'liblinkflow_napi.so';
import type { MemoryReliefSnapshot } from '../common/ProbeModels';
import { Sanitizer } from '../common/Sanitizer';
import type { CoreRuntimeMetricsSnapshot } from './TelemetryMetrics';
import { TelemetryMetrics } from './TelemetryMetrics';

export interface NativeCoreActionResult {
  ok: boolean;
  loaded: boolean;
  running: boolean;
  sessionId: number;
  tunFd: number;
  errorCode: string;
  errorMessage: string;
  detail: string;
}

export interface NativeLibraryProbeResult {
  ok: boolean;
  loaded: boolean;
  version: string;
  coreLinked: boolean;
  errorCode: string;
  errorMessage: string;
}

export interface NativePhysicalNetResult {
  ok: boolean;
  netId: number;
  bearer: string;
  validated: boolean;
  errorCode: number;
  message: string;
}

export interface NativeConfigCheckResult {
  valid: boolean;
  errors: Array<string>;
  warnings: Array<string>;
}

interface RawNapiPayload {
  ok?: boolean;
  loaded?: boolean;
  running?: boolean;
  sessionId?: number;
  tunFd?: number;
  version?: string;
  coreLinked?: boolean;
  netId?: number;
  bearer?: string;
  validated?: boolean;
  valid?: boolean;
  errors?: Array<string>;
  warnings?: Array<string>;
  errorCode?: string | number;
  errorMessage?: string;
  message?: string;
  detail?: string;
  status?: RawNapiStatus;
}

interface RawNapiStatus {
  coreLinked?: boolean;
}

interface NativeMetricsPayload extends CoreRuntimeMetricsSnapshot {
  ok?: boolean;
}

interface NativeStatusPayload {
  sessionId: number;
  memoryRelief?: MemoryReliefSnapshot;
}

export class NativeCoreAdapter {
  public static probeCoreLibrary(): NativeLibraryProbeResult {
    try {
      const raw: string = linkflowNapi.probeCoreLibrary();
      const parsed: RawNapiPayload = JSON.parse(raw) as RawNapiPayload;
      const errCodeStr: string = parsed.errorCode !== undefined ? String(parsed.errorCode) : '';
      return {
        ok: parsed.ok === true,
        loaded: parsed.loaded === true,
        version: parsed.version ?? '',
        coreLinked: parsed.status !== undefined && parsed.status.coreLinked === true,
        errorCode: errCodeStr,
        errorMessage: Sanitizer.redactText(parsed.errorMessage ?? '')
      };
    } catch (err) {
      const msg: string = err instanceof Error ? err.message : String(err);
      return {
        ok: false,
        loaded: false,
        version: '',
        coreLinked: false,
        errorCode: 'NAPI_BRIDGE_ERROR',
        errorMessage: Sanitizer.redactText(msg)
      };
    }
  }

  public static probePhysicalNet(): NativePhysicalNetResult {
    try {
      const raw: string = linkflowNapi.probePhysicalNet();
      const parsed: RawNapiPayload = JSON.parse(raw) as RawNapiPayload;
      const codeNum: number = typeof parsed.errorCode === 'number' ? parsed.errorCode : 0;
      return {
        ok: parsed.ok === true,
        netId: parsed.netId ?? 0,
        bearer: parsed.bearer ?? 'NONE',
        validated: parsed.validated === true,
        errorCode: codeNum,
        message: Sanitizer.redactText(parsed.message ?? '')
      };
    } catch (err) {
      const msg: string = err instanceof Error ? err.message : String(err);
      return {
        ok: false,
        netId: 0,
        bearer: 'NONE',
        validated: false,
        errorCode: -1,
        message: Sanitizer.redactText(msg)
      };
    }
  }

  public static checkConfig(configJson: string): NativeConfigCheckResult {
    try {
      const raw: string = linkflowNapi.checkConfig(configJson);
      const parsed: RawNapiPayload = JSON.parse(raw) as RawNapiPayload;
      if (parsed.errorCode === 'CORE_LIBRARY_UNAVAILABLE') {
        return {
          valid: false,
          errors: [Sanitizer.redactText(parsed.errorMessage ?? 'libsingbox.so unavailable')],
          warnings: []
        };
      }
      return {
        valid: parsed.valid === true,
        errors: parsed.errors ?? [],
        warnings: parsed.warnings ?? []
      };
    } catch (err) {
      const msg: string = err instanceof Error ? err.message : String(err);
      return {
        valid: false,
        errors: [`NAPI checkConfig error: ${Sanitizer.redactText(msg)}`],
        warnings: []
      };
    }
  }

  public static startCore(
    tunFd: number,
    configJson: string,
    workDir: string,
    cacheDir: string,
    memLimitMb: number
  ): NativeCoreActionResult {
    try {
      const raw: string = linkflowNapi.startCore(tunFd, configJson, workDir, cacheDir, memLimitMb);
      return NativeCoreAdapter.parseActionResult(raw);
    } catch (err) {
      const msg: string = err instanceof Error ? err.message : String(err);
      return {
        ok: false,
        loaded: false,
        running: false,
        sessionId: 0,
        tunFd: -1,
        errorCode: 'NAPI_BRIDGE_ERROR',
        errorMessage: Sanitizer.redactText(msg),
        detail: ''
      };
    }
  }

  public static stopCore(): NativeCoreActionResult {
    try {
      const raw: string = linkflowNapi.stopCore();
      return NativeCoreAdapter.parseActionResult(raw);
    } catch (err) {
      const msg: string = err instanceof Error ? err.message : String(err);
      return {
        ok: false,
        loaded: false,
        running: false,
        sessionId: 0,
        tunFd: -1,
        errorCode: 'NAPI_BRIDGE_ERROR',
        errorMessage: Sanitizer.redactText(msg),
        detail: ''
      };
    }
  }

  public static notifyNetworkChange(
    netType: string,
    netId: number,
    available: boolean
  ): NativeCoreActionResult {
    try {
      const raw: string = linkflowNapi.notifyNetworkChange(netType, netId, available);
      return NativeCoreAdapter.parseActionResult(raw);
    } catch (err) {
      const msg: string = err instanceof Error ? err.message : String(err);
      return {
        ok: false,
        loaded: false,
        running: false,
        sessionId: 0,
        tunFd: -1,
        errorCode: 'NAPI_BRIDGE_ERROR',
        errorMessage: Sanitizer.redactText(msg),
        detail: ''
      };
    }
  }

  public static requestMemoryRelief(sessionId: number): boolean {
    try {
      return linkflowNapi.requestMemoryRelief(sessionId);
    } catch (_err) {
      return false;
    }
  }

  /**
   * What became of the memory warnings. Unlike getCoreMetrics() this scans no descriptors and no socket tables, so it
   * can be asked while memory is short.
   */
  public static getMemoryRelief(sessionId: number): MemoryReliefSnapshot | null {
    try {
      const status: NativeStatusPayload = JSON.parse(linkflowNapi.getCoreStatus()) as NativeStatusPayload;
      return status.sessionId === sessionId && status.memoryRelief !== undefined ? status.memoryRelief : null;
    } catch (_err) {
      return null;
    }
  }

  public static updatePowerMode(powerMode: string): NativeCoreActionResult {
    try {
      const raw: string = linkflowNapi.updatePowerMode(powerMode);
      return NativeCoreAdapter.parseActionResult(raw);
    } catch (err) {
      const msg: string = err instanceof Error ? err.message : String(err);
      return {
        ok: false,
        loaded: false,
        running: false,
        sessionId: 0,
        tunFd: -1,
        errorCode: 'NAPI_BRIDGE_ERROR',
        errorMessage: Sanitizer.redactText(msg),
        detail: ''
      };
    }
  }

  public static getCoreMetrics(): CoreRuntimeMetricsSnapshot | null {
    try {
      const raw: string = linkflowNapi.getCoreMetrics();
      const parsed: NativeMetricsPayload = JSON.parse(raw) as NativeMetricsPayload;
      if (parsed.ok === false || !Number.isSafeInteger(parsed.sessionId) || parsed.sessionId < 0 ||
          typeof parsed.running !== 'boolean' ||
          (parsed.tunChannelAlive !== undefined && typeof parsed.tunChannelAlive !== 'boolean')) {
        return null;
      }
      if (parsed.routingDecisions !== undefined) {
        parsed.routingDecisions = parsed.running && parsed.tunChannelAlive !== false
          ? TelemetryMetrics.normalizeRoutingDecisions(parsed.routingDecisions) : undefined;
      }
      if (parsed.nodeFailover !== undefined) {
        parsed.nodeFailover = parsed.running && parsed.tunChannelAlive !== false
          ? TelemetryMetrics.normalizeNodeFailover(parsed.nodeFailover) : undefined;
      }
      return parsed;
    } catch (_err) {
      return null;
    }
  }

  /**
   * Installs (null clears) the one listener told when a running core session ends by itself, never for
   * stopCore(). Event-driven: it adds no timer, polling or traffic. False when the bridge cannot do it.
   */
  public static setCoreExitListener(listener: ((sessionId: number) => void) | null): boolean {
    try {
      return linkflowNapi.setCoreExitListener(listener) === true;
    } catch (_err) {
      return false;
    }
  }

  private static parseActionResult(raw: string): NativeCoreActionResult {
    const parsed: RawNapiPayload = JSON.parse(raw) as RawNapiPayload;
    const errCodeStr: string = parsed.errorCode !== undefined ? String(parsed.errorCode) : '';
    return {
      ok: parsed.ok === true,
      loaded: parsed.loaded !== false,
      running: parsed.running === true,
      sessionId: parsed.sessionId ?? 0,
      tunFd: parsed.tunFd ?? -1,
      errorCode: errCodeStr,
      errorMessage: Sanitizer.redactText(parsed.errorMessage ?? ''),
      detail: Sanitizer.redactText(parsed.detail ?? '')
    };
  }
}
