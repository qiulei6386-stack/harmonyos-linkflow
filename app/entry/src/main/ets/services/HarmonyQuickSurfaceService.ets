import { formBindingData, formProvider } from '@kit.FormKit';
import { liveViewManager } from '@kit.LiveViewKit';
import { BusinessError } from '@kit.BasicServicesKit';
import {
  ActiveWidgetFormRegistry,
  WidgetAndLiveViewAdapter
} from '../core/WidgetAndLiveViewAdapter';
import type {
  FormBindingPayload,
  LiveViewUnavailableReason,
  QuickSurfaceCapabilityState
} from '../core/WidgetAndLiveViewAdapter';
import { SandboxFileStorageBackend } from './SandboxFileStorageBackend';

/**
 * HarmonyOS SDK 26.0.0.105 live capability prober & event-driven FormKit desktop card updater.
 *
 * Platform honesty guarantees:
 * 1. FormKit (@kit.FormKit): checks `canIUse('SystemCapability.Ability.Form')`, tracks active
 *    form IDs persisted by LinkFlowFormAbility, and pushes `formProvider.updateForm` ONLY on
 *    visual state changes (strictly event-driven, zero polling).
 * 2. LiveViewKit (@kit.LiveViewKit): checks `canIUse('SystemCapability.LiveView.LiveViewService')`
 *    and calls `await liveViewManager.isLiveViewEnabled()`. Because HarmonyOS SDK 26.0.0.105
 *    does NOT declare a VPN-specific Live View scene, `liveViewVpnSceneApproved` remains `false`
 *    and LinkFlow NEVER calls `startLiveView` with an unrelated business scene (taxi/delivery/flight/timer).
 */
export class HarmonyQuickSurfaceService {
  private lastSyncedSignature: string = '';
  private lastSyncedFormCount: number = -1;

  public async probeCapabilitiesAsync(filesDir: string): Promise<QuickSurfaceCapabilityState> {
    const nowMs: number = Date.now();
    let formKitAvailable: boolean = false;
    try {
      formKitAvailable = canIUse('SystemCapability.Ability.Form');
    } catch (_formCapErr) {
      formKitAvailable = false;
    }

    let activeFormCount: number = 0;
    if (filesDir.length > 0) {
      try {
        const reg: ActiveWidgetFormRegistry = new ActiveWidgetFormRegistry(new SandboxFileStorageBackend(filesDir));
        activeFormCount = reg.loadFormIds().length;
      } catch (_regErr) {
        activeFormCount = 0;
      }
    }

    let liveViewSysCapAvailable: boolean = false;
    try {
      liveViewSysCapAvailable = canIUse('SystemCapability.LiveView.LiveViewService');
    } catch (_lvCapErr) {
      liveViewSysCapAvailable = false;
    }

    let liveViewEnabledBySystem: boolean = false;
    let reason: LiveViewUnavailableReason = 'NO_SYSCAP';
    if (liveViewSysCapAvailable) {
      try {
        liveViewEnabledBySystem = await liveViewManager.isLiveViewEnabled();
        if (!liveViewEnabledBySystem) {
          reason = 'DISABLED_BY_SYSTEM';
        } else {
          // HarmonyOS SDK 26.0.0.105 Live View scene enum does not include a VPN-specific scene.
          // Never impersonate delivery/taxi/flight/timer scenes or fabricate approval.
          reason = 'NO_VPN_SCENE_APPROVAL';
        }
      } catch (_lvErr) {
        liveViewEnabledBySystem = false;
        reason = 'PROBE_FAILED';
      }
    }

    return {
      formKitAvailable: formKitAvailable,
      activeFormCount: activeFormCount,
      liveViewSysCapAvailable: liveViewSysCapAvailable,
      liveViewEnabledBySystem: liveViewEnabledBySystem,
      liveViewVpnSceneApproved: false,
      liveViewUnavailableReason: reason,
      probedAtMs: nowMs
    };
  }

  /**
   * Event-driven desktop card sync: invokes `formProvider.updateForm` ONLY when visual content
   * signature or registered form count actually changed (or force === true). Prunes invalid/removed
   * form IDs reported by the OS cleanly.
   */
  public async syncDesktopWidgetFormsAsync(
    filesDir: string,
    payload: FormBindingPayload,
    force: boolean = false
  ): Promise<number> {
    if (filesDir.length === 0) {
      return 0;
    }
    let formKitOk: boolean = false;
    try {
      formKitOk = canIUse('SystemCapability.Ability.Form');
    } catch (_capErr) {
      formKitOk = false;
    }
    if (!formKitOk) {
      return 0;
    }

    const registry: ActiveWidgetFormRegistry = new ActiveWidgetFormRegistry(new SandboxFileStorageBackend(filesDir));
    const formIds: Array<string> = registry.loadFormIds();
    if (formIds.length === 0) {
      this.lastSyncedFormCount = 0;
      return 0;
    }

    const sig: string = WidgetAndLiveViewAdapter.buildCardSignature(payload);
    if (!force && sig === this.lastSyncedSignature && formIds.length === this.lastSyncedFormCount) {
      return 0;
    }

    const binding: formBindingData.FormBindingData = formBindingData.createFormBindingData(payload);
    const invalidIds: Array<string> = [];
    let updatedCount: number = 0;
    for (let i = 0; i < formIds.length; i++) {
      const formId: string = formIds[i];
      try {
        await formProvider.updateForm(formId, binding);
        updatedCount += 1;
      } catch (err) {
        const bErr: BusinessError = err as BusinessError;
        // 16501001: form ID does not exist / was removed from launcher
        if (bErr !== undefined && bErr !== null && bErr.code === 16501001) {
          invalidIds.push(formId);
        }
      }
    }

    if (invalidIds.length > 0) {
      const remaining: Array<string> = registry.pruneFormIds(invalidIds);
      this.lastSyncedFormCount = remaining.length;
    } else {
      this.lastSyncedFormCount = formIds.length;
    }
    this.lastSyncedSignature = sig;
    return updatedCount;
  }

  public resetSyncDeduplication(): void {
    this.lastSyncedSignature = '';
    this.lastSyncedFormCount = -1;
  }
}
