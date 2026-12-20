import { formBindingData, formProvider } from '@kit.FormKit';
import { liveViewManager } from '@kit.LiveViewKit';
import { BusinessError } from '@kit.BasicServicesKit';
import {
  ActiveWidgetFormRegistry,
  WidgetAndLiveViewAdapter,
  WidgetSyncCoordinator
} from '../core/WidgetAndLiveViewAdapter';
import type {
  FormBindingPayload,
  LiveViewUnavailableReason,
  QuickSurfaceCapabilityState,
  WidgetFormUpdateOutcome,
  WidgetSyncResult
} from '../core/WidgetAndLiveViewAdapter';
import { SandboxFileStorageBackend } from './SandboxFileStorageBackend';

/**
 * HarmonyOS SDK 26.0.0.105 live capability prober & event-driven FormKit desktop card updater.
 *
 * Platform honesty & power guarantees:
 * 1. FormKit (@kit.FormKit): checks `canIUse('SystemCapability.Ability.Form')`, caches active
 *    form IDs in memory via WidgetSyncCoordinator (reloaded ONLY on foreground/explicit refresh,
 *    zero per-refresh disk reads), and pushes `formProvider.updateForm` ONLY on non-volatile
 *    visual state changes (no per-second pushes, failure-aware bounded retries for failed cards).
 * 2. LiveViewKit (@kit.LiveViewKit): checks `canIUse('SystemCapability.LiveView.LiveViewService')`
 *    and calls `await liveViewManager.isLiveViewEnabled()`. Because HarmonyOS SDK 26.0.0.105
 *    does NOT declare a VPN-specific Live View scene, `liveViewVpnSceneApproved` remains `false`
 *    and LinkFlow NEVER calls `startLiveView` with an unrelated business scene (taxi/delivery/flight/timer).
 */
export class HarmonyQuickSurfaceService {
  public static redactDesktopWidgets(filesDir: string): void {
    const service: HarmonyQuickSurfaceService = new HarmonyQuickSurfaceService();
    service.syncDesktopWidgetFormsAsync(filesDir, WidgetAndLiveViewAdapter.privacyPlaceholder(), true)
      .catch((_error: BusinessError) => {
        // The next OS refresh independently checks consent before any snapshot read.
      });
  }

  private cachedFilesDir: string = '';
  private syncCoordinator: WidgetSyncCoordinator | null = null;

  private ensureCoordinator(filesDir: string): WidgetSyncCoordinator {
    if (this.syncCoordinator === null || this.cachedFilesDir !== filesDir) {
      this.cachedFilesDir = filesDir;
      const reg: ActiveWidgetFormRegistry = new ActiveWidgetFormRegistry(new SandboxFileStorageBackend(filesDir));
      this.syncCoordinator = new WidgetSyncCoordinator(reg);
    }
    return this.syncCoordinator;
  }

  public invalidateFormCache(): void {
    if (this.syncCoordinator !== null) {
      this.syncCoordinator.invalidateFormCache();
    }
  }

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
        const coord: WidgetSyncCoordinator = this.ensureCoordinator(filesDir);
        coord.invalidateFormCache();
        activeFormCount = coord.getCachedFormIds().length;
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
   * signature actually changed (or force === true, or bounded retry for previously failed forms).
   * Uses cached form IDs (zero disk reads on steady-state refreshes) and never commits a signature
   * when any card update fails.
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

    const coord: WidgetSyncCoordinator = this.ensureCoordinator(filesDir);
    const res: WidgetSyncResult = await coord.syncAsync(
      payload,
      async (formId: string, latestPayload: FormBindingPayload): Promise<WidgetFormUpdateOutcome> => {
        try {
          const binding: formBindingData.FormBindingData = formBindingData.createFormBindingData(latestPayload);
          await formProvider.updateForm(formId, binding);
          return { ok: true, errorCode: 0 };
        } catch (err) {
          const bErr: BusinessError = err as BusinessError;
          return {
            ok: false,
            errorCode: bErr !== undefined && bErr !== null && typeof bErr.code === 'number' ? bErr.code : -1
          };
        }
      },
      force
    );
    return res.updatedCount;
  }

  public resetSyncDeduplication(): void {
    if (this.syncCoordinator !== null) {
      this.syncCoordinator.resetSyncDeduplication();
    }
  }
}
