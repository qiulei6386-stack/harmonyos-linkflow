import { Sanitizer } from './Sanitizer';

export const VPN_STATE_COMMON_EVENT: string = 'com.qiulei.linkflow.VPN_STATE';

/** Marks the Want of a connection. Connecting creates the ability of the VPN if there is none; that is never a start. */
export const VPN_LINK_PARAM: string = 'linkflowProcessLink';

export const VPN_EVENT_CODE_CONNECTING: number = 1;
export const VPN_EVENT_CODE_CORE_READY: number = 2;
export const VPN_EVENT_CODE_RUNNING: number = 3;
export const VPN_EVENT_CODE_DISCONNECTED: number = 4;
export const VPN_EVENT_CODE_ERROR: number = 5;
export const VPN_EVENT_CODE_RECOVERY: number = 6;
export const VPN_EVENT_CODE_POWER_APPLIED: number = 7;

export type LifecycleScenarioTag =
  | 'UI_HIDDEN'
  | 'UI_BACKGROUND'
  | 'UI_FROZEN'
  | 'LAUNCHER_PROCESS_EXITED'
  | 'VPN_EXT_RECLAIMED'
  | 'USER_FORCE_STOPPED';

export interface CrossProcessStatePayload {
  epoch: number;
  requestId: string;
  code: number;
  tunFd: number;
  coreRunning: boolean;
  note: string;
  sentAtMs: number;
}

export class VpnEventProtocol {
  public static serializePayload(payload: CrossProcessStatePayload): string {
    const clean: CrossProcessStatePayload = {
      epoch: payload.epoch,
      requestId: Sanitizer.redactText(payload.requestId),
      code: payload.code,
      tunFd: payload.tunFd,
      coreRunning: payload.coreRunning,
      note: Sanitizer.redactText(payload.note).slice(0, 180),
      sentAtMs: payload.sentAtMs
    };
    return JSON.stringify(clean);
  }

  public static parsePayload(raw: string | undefined | null): CrossProcessStatePayload | null {
    if (raw === undefined || raw === null || raw.length === 0) {
      return null;
    }
    try {
      const parsed: CrossProcessStatePayload = JSON.parse(raw) as CrossProcessStatePayload;
      if (typeof parsed.epoch !== 'number' || typeof parsed.code !== 'number') {
        return null;
      }
      return {
        epoch: parsed.epoch,
        requestId: typeof parsed.requestId === 'string' ? Sanitizer.redactText(parsed.requestId) : '',
        code: parsed.code,
        tunFd: typeof parsed.tunFd === 'number' ? parsed.tunFd : -1,
        coreRunning: parsed.coreRunning === true,
        note: typeof parsed.note === 'string' ? Sanitizer.redactText(parsed.note) : '',
        sentAtMs: typeof parsed.sentAtMs === 'number' ? parsed.sentAtMs : 0
      };
    } catch (_err) {
      return null;
    }
  }

  /**
   * Epoch isolation guard following Huawei Enterprise VPN Keepalive guide:
   * drops late events emitted by an older session epoch so they never corrupt the active session.
   */
  public static shouldAcceptEvent(incomingEpoch: number, activeEpoch: number): boolean {
    if (incomingEpoch < 0 || activeEpoch < 0) {
      return false;
    }
    return incomingEpoch >= activeEpoch;
  }
}
