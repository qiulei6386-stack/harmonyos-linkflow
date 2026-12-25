import { FormExtensionAbility, formBindingData, formInfo, formProvider } from '@kit.FormKit';
import { ConfigurationConstant, Want } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { PrivacyConsent } from '../common/PrivacyConsent';
import { ProbeBridge } from '../common/ProbeBridge';
import { SystemVpnActiveCheck } from '../common/ProbeModels';
import type { ExtensionRuntimeSnapshot, VpnProbeSnapshot } from '../common/ProbeModels';
import { AppSettingsStore } from '../core/AppSettingsStore';
import type { AppSettingsDocument } from '../core/AppSettingsStore';
import { LocaleManager } from '../core/LocaleManager';
import type { ResolvedAppLocale } from '../core/LocaleManager';
import {
  ActiveWidgetFormRegistry,
  WidgetAndLiveViewAdapter
} from '../core/WidgetAndLiveViewAdapter';
import type { FormBindingPayload } from '../core/WidgetAndLiveViewAdapter';
import { SandboxFileStorageBackend } from '../services/SandboxFileStorageBackend';

const LOG_DOMAIN: number = 0xD005;
const LOG_TAG: string = 'LinkFlowForm';

interface WidgetEventMessage {
  event?: string;
}

/**
 * HarmonyOS @kit.FormKit FormExtensionAbility for LinkFlow's desktop status card.
 *
 * Lifecycle & trust guarantees:
 * - Persists active form IDs in sandbox storage on add/cast and cleans up on remove.
 * - Reads reconciled bridge + extension snapshots directly so stale snapshots (> 90s)
 *   degrade honestly to "正在核对连接" instead of displaying stale connected state.
 * - Strictly event-driven (`updateEnabled: false` in form_config.json): zero background timers.
 * - Clicking card actions routes through EntryAbility (never bypasses VPN authorization or scope checks).
 */
export default class LinkFlowFormAbility extends FormExtensionAbility {
  private buildCurrentPayload(): FormBindingPayload {
    if (!PrivacyConsent.isAccepted(this.context)) {
      return WidgetAndLiveViewAdapter.privacyPlaceholder();
    }
    const filesDir: string = this.context.filesDir;
    const storage: SandboxFileStorageBackend = new SandboxFileStorageBackend(filesDir);
    const settingsStore: AppSettingsStore = new AppSettingsStore(storage);
    const settings: AppSettingsDocument = settingsStore.getSnapshot();
    const sysDark: boolean = this.context.config.colorMode !== ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
    const isDark: boolean = AppSettingsStore.resolveEffectiveTheme(settings.themePreference, sysDark) === 'dark';
    const sysLang: string = typeof this.context.config.language === 'string' ? this.context.config.language : '';
    const locale: ResolvedAppLocale = LocaleManager.resolveLocale(settings.languagePreference ?? 'system', sysLang);

    const bridge: ProbeBridge = new ProbeBridge(filesDir, 'ui');
    const reconciled: VpnProbeSnapshot = bridge.loadReconciledSnapshot(SystemVpnActiveCheck.UNAVAILABLE);
    const extSnap: ExtensionRuntimeSnapshot = bridge.loadExtensionSnapshot();
    const hasSelectedProfile: boolean = WidgetAndLiveViewAdapter.hasPersistedSelectedProfile(storage);
    return WidgetAndLiveViewAdapter.buildWidgetCardFromPersistedSnapshots(
      reconciled,
      extSnap,
      locale,
      isDark,
      Date.now(),
      hasSelectedProfile,
      true
    );
  }

  private extractFormId(want: Want): string {
    try {
      if (want.parameters !== undefined && want.parameters !== null) {
        const raw: Object | undefined = want.parameters[formInfo.FormParam.IDENTITY_KEY];
        if (typeof raw === 'string' && raw.trim().length > 0) {
          return raw.trim();
        }
      }
    } catch (_err) {
      // ignore missing parameter
    }
    return '';
  }

  onAddForm(want: Want): formBindingData.FormBindingData {
    const formId: string = this.extractFormId(want);
    if (formId.length > 0 && PrivacyConsent.isAccepted(this.context)) {
      try {
        const reg: ActiveWidgetFormRegistry = new ActiveWidgetFormRegistry(
          new SandboxFileStorageBackend(this.context.filesDir)
        );
        reg.addFormId(formId);
      } catch (_regErr) {
        hilog.warn(LOG_DOMAIN, LOG_TAG, 'Failed to persist added formId');
      }
    }
    const payload: FormBindingPayload = this.buildCurrentPayload();
    hilog.info(LOG_DOMAIN, LOG_TAG, 'onAddForm status=%{public}s', payload.statusText);
    return formBindingData.createFormBindingData(payload);
  }

  onCastToNormalForm(formId: string): void {
    if (formId.trim().length > 0 && PrivacyConsent.isAccepted(this.context)) {
      try {
        const reg: ActiveWidgetFormRegistry = new ActiveWidgetFormRegistry(
          new SandboxFileStorageBackend(this.context.filesDir)
        );
        reg.addFormId(formId);
      } catch (_err) {
        hilog.warn(LOG_DOMAIN, LOG_TAG, 'Failed to persist cast formId');
      }
    }
  }

  onUpdateForm(formId: string): void {
    if (formId.trim().length === 0) {
      return;
    }
    // A widget added before consent can enroll on its next explicit refresh.
    this.onCastToNormalForm(formId);
    const payload: FormBindingPayload = this.buildCurrentPayload();
    const binding: formBindingData.FormBindingData = formBindingData.createFormBindingData(payload);
    formProvider.updateForm(formId, binding).catch((err: BusinessError) => {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'onUpdateForm failed code=%{public}d', err?.code ?? -1);
    });
  }

  onFormEvent(formId: string, message: string): void {
    let eventName: string = 'refresh_status';
    try {
      const parsed: WidgetEventMessage = JSON.parse(message) as WidgetEventMessage;
      if (typeof parsed.event === 'string' && parsed.event.length > 0) {
        eventName = parsed.event;
      }
    } catch (_parseErr) {
      eventName = 'refresh_status';
    }
    if (eventName === 'refresh_status') {
      this.onUpdateForm(formId);
    }
  }

  onRemoveForm(formId: string): void {
    if (formId.trim().length > 0) {
      try {
        const reg: ActiveWidgetFormRegistry = new ActiveWidgetFormRegistry(
          new SandboxFileStorageBackend(this.context.filesDir)
        );
        reg.removeFormId(formId);
      } catch (_err) {
        hilog.warn(LOG_DOMAIN, LOG_TAG, 'Failed to remove formId');
      }
    }
    hilog.info(LOG_DOMAIN, LOG_TAG, 'onRemoveForm completed');
  }

  onAcquireFormState(_want: Want): formInfo.FormState {
    return formInfo.FormState.READY;
  }
}
