import type {
  CommandEnqueueResult,
  CriticalCommandQueueDocument,
  ExtensionRuntimeSnapshot,
  LegacyExtensionSnapshotCompat,
  RuntimeCommandReceipt,
  RuntimePreferenceSnapshot,
  UiRuntimeCommand,
  UiRuntimeCommandAction,
  VpnProbeRequest
} from './ProbeModels';

export const MAX_CRITICAL_COMMAND_QUEUE_LEN: number = 16;
export const MAX_RUNTIME_COMMAND_RECEIPTS: number = 32;

export interface InitialPreferencesResolution {
  userLowPowerMode: boolean;
  userBaseMemLimitMb: number;
  autoReconnectEnabled: boolean;
  allowBackgroundRun: boolean;
  allowFreeOsMemoryOnDrop: boolean;
  uiVisible: boolean;
  appliedPrefsRevision: number;
  source: 'persisted_newer' | 'request_baseline';
}

export interface CommandEvaluationOutcome {
  accepted: boolean;
  reason: string;
  oneShotKey: string;
  nextLastSeq: number;
  nextLastUiInstanceId: string;
  nextLastUpdatedAtMs: number;
}

export interface CriticalQueueEnqueueOutput {
  doc: CriticalCommandQueueDocument;
  result: CommandEnqueueResult;
}

/**
 * Pure, zero-kit helper shared by ProbeBridge, LinkFlowVpnExtensionAbility, ConnectionController,
 * and offline Node tests:
 * 1. Separates coalescable SYNC_METRICS from critical one-shot commands in a single-writer bounded FIFO queue
 *    (UI process is the SOLE writer of ui_runtime_cmd_queue.json; Extension is the SOLE writer of
 *    extension_snapshot.json and its canonical `lastCommandReceipts`).
 * 2. Resolves initial Extension user preferences so newer ui_runtime_prefs.json changes made during
 *    VPN authorization wait NEVER get overwritten by an older startup VpnProbeRequest.
 * 3. Deduplicates and validates critical commands by (generation, uiInstanceId, seq, action) and
 *    emits bounded accept/reject receipts.
 */
export class RuntimeCommandQueue {
  public static isCriticalAction(action: UiRuntimeCommandAction): boolean {
    return action !== 'SYNC_METRICS';
  }

  public static createEmptyQueue(generation: number = 0, nowMs: number = 0): CriticalCommandQueueDocument {
    return {
      schemaVersion: 1,
      generation: generation,
      entries: [],
      updatedAtMs: nowMs
    };
  }

  /**
   * Reads persisted command receipts from an ExtensionRuntimeSnapshot, preferring canonical
   * `lastCommandReceipts` and falling back strictly to legacy `recentCommandReceipts` only when
   * canonical receipts are absent. Always returns a defensive copy.
   */
  public static extractReceiptsFromSnapshot(
    extSnap: ExtensionRuntimeSnapshot | LegacyExtensionSnapshotCompat | null | undefined
  ): Array<RuntimeCommandReceipt> {
    if (extSnap === null || extSnap === undefined) {
      return [];
    }
    if (Array.isArray(extSnap.lastCommandReceipts) && extSnap.lastCommandReceipts.length > 0) {
      return extSnap.lastCommandReceipts.slice();
    }
    const legacy: LegacyExtensionSnapshotCompat = extSnap as LegacyExtensionSnapshotCompat;
    if (Array.isArray(legacy.recentCommandReceipts) && legacy.recentCommandReceipts.length > 0) {
      return legacy.recentCommandReceipts.slice();
    }
    if (Array.isArray(extSnap.lastCommandReceipts)) {
      return [];
    }
    return [];
  }

  public static buildOneShotKey(cmd: UiRuntimeCommand): string {
    const uiId: string = cmd.uiInstanceId !== undefined ? cmd.uiInstanceId : '';
    return `${uiId}|${cmd.generation}|${cmd.seq}|${cmd.action}`;
  }

  public static buildReceiptKey(receipt: RuntimeCommandReceipt): string {
    return `${receipt.uiInstanceId}|${receipt.generation}|${receipt.seq}|${receipt.action}`;
  }

  public static buildHandledKeysFromReceipts(
    receipts: Array<RuntimeCommandReceipt> | null | undefined,
    generation: number
  ): Array<string> {
    const keys: Array<string> = [];
    if (!Array.isArray(receipts)) {
      return keys;
    }
    const seen: Set<string> = new Set<string>();
    for (let i = 0; i < receipts.length; i++) {
      const r: RuntimeCommandReceipt = receipts[i];
      if (generation > 0 && r.generation > 0 && r.generation !== generation) {
        continue;
      }
      const key: string = RuntimeCommandQueue.buildReceiptKey(r);
      if (!seen.has(key)) {
        seen.add(key);
        keys.push(key);
      }
    }
    return keys;
  }

  public static findMatchingReceipt(
    receipts: Array<RuntimeCommandReceipt> | null | undefined,
    generation: number,
    uiInstanceId: string,
    seq: number,
    action: string
  ): RuntimeCommandReceipt | null {
    if (!Array.isArray(receipts) || seq <= 0) {
      return null;
    }
    for (let i = receipts.length - 1; i >= 0; i--) {
      const r: RuntimeCommandReceipt = receipts[i];
      if (
        r.seq === seq &&
        r.action === action &&
        r.uiInstanceId === uiInstanceId &&
        (generation <= 0 || r.generation === generation)
      ) {
        return r;
      }
    }
    return null;
  }

  /**
   * Reclaims already-handled commands from the critical queue using handled one-shot keys and/or
   * persisted receipts so active capacity stays bounded without losing unprocessed commands.
   */
  public static pruneHandledEntries(
    existing: CriticalCommandQueueDocument | null,
    handledKeys: Array<string>,
    receipts: Array<RuntimeCommandReceipt> | null | undefined = undefined,
    nowMs: number = Date.now()
  ): CriticalCommandQueueDocument {
    const base: CriticalCommandQueueDocument = existing !== null && existing !== undefined
      ? {
        schemaVersion: 1,
        generation: typeof existing.generation === 'number' && existing.generation >= 0 ? existing.generation : 0,
        entries: Array.isArray(existing.entries) ? existing.entries.slice() : [],
        updatedAtMs: typeof existing.updatedAtMs === 'number' ? existing.updatedAtMs : 0
      }
      : RuntimeCommandQueue.createEmptyQueue(0, 0);

    const handledSet: Set<string> = new Set<string>(handledKeys);
    if (Array.isArray(receipts)) {
      for (let i = 0; i < receipts.length; i++) {
        handledSet.add(RuntimeCommandQueue.buildReceiptKey(receipts[i]));
      }
    }
    if (handledSet.size === 0 || base.entries.length === 0) {
      return base;
    }

    const remaining: Array<UiRuntimeCommand> = [];
    let prunedAny: boolean = false;
    for (let i = 0; i < base.entries.length; i++) {
      const key: string = RuntimeCommandQueue.buildOneShotKey(base.entries[i]);
      if (handledSet.has(key)) {
        prunedAny = true;
      } else {
        remaining.push(base.entries[i]);
      }
    }
    if (!prunedAny) {
      return base;
    }
    return {
      schemaVersion: 1,
      generation: base.generation,
      entries: remaining,
      updatedAtMs: nowMs
    };
  }

  public static enqueue(
    existing: CriticalCommandQueueDocument | null,
    cmd: UiRuntimeCommand,
    nowMs: number = Date.now(),
    ackedReceipts?: Array<RuntimeCommandReceipt>
  ): CriticalQueueEnqueueOutput {
    const rawBase: CriticalCommandQueueDocument = existing !== null && existing !== undefined
      ? {
        schemaVersion: 1,
        generation: typeof existing.generation === 'number' && existing.generation >= 0 ? existing.generation : 0,
        entries: Array.isArray(existing.entries) ? existing.entries.slice() : [],
        updatedAtMs: typeof existing.updatedAtMs === 'number' ? existing.updatedAtMs : 0
      }
      : RuntimeCommandQueue.createEmptyQueue(0, 0);

    // Reclaim already-acknowledged entries before checking capacity
    const base: CriticalCommandQueueDocument = Array.isArray(ackedReceipts) && ackedReceipts.length > 0
      ? RuntimeCommandQueue.pruneHandledEntries(rawBase, [], ackedReceipts, nowMs)
      : rawBase;

    // Reject strictly stale-generation writes
    if (base.generation > 0 && cmd.generation > 0 && cmd.generation < base.generation) {
      return {
        doc: base,
        result: {
          ok: false,
          duplicate: false,
          droppedOldest: false,
          queueLength: base.entries.length,
          rejectedReason: 'ERR_STALE_GENERATION',
          errorMessage: `stale_generation_rejected:${cmd.generation}<${base.generation}`
        }
      };
    }

    // New session generation supersedes queued commands from an older generation
    if (cmd.generation > 0 && base.generation > 0 && cmd.generation > base.generation) {
      base.entries = [];
      base.generation = cmd.generation;
    } else if (cmd.generation > 0 && base.generation === 0) {
      base.generation = cmd.generation;
    }

    const incomingKey: string = RuntimeCommandQueue.buildOneShotKey(cmd);
    for (let i = 0; i < base.entries.length; i++) {
      if (RuntimeCommandQueue.buildOneShotKey(base.entries[i]) === incomingKey) {
        return {
          doc: base,
          result: {
            ok: true,
            duplicate: true,
            droppedOldest: false,
            queueLength: base.entries.length,
            rejectedReason: '',
            errorMessage: ''
          }
        };
      }
    }

    // Bounded capacity guard: NEVER silently drop oldest unhandled commands and report ok=true!
    if (base.entries.length >= MAX_CRITICAL_COMMAND_QUEUE_LEN) {
      return {
        doc: base,
        result: {
          ok: false,
          duplicate: false,
          droppedOldest: false,
          queueLength: base.entries.length,
          rejectedReason: 'ERR_CMD_QUEUE_FULL',
          errorMessage: `critical_cmd_queue_full:${base.entries.length}/${MAX_CRITICAL_COMMAND_QUEUE_LEN}`
        }
      };
    }

    base.entries.push(cmd);
    base.updatedAtMs = nowMs;

    return {
      doc: base,
      result: {
        ok: true,
        duplicate: false,
        droppedOldest: false,
        queueLength: base.entries.length,
        rejectedReason: '',
        errorMessage: ''
      }
    };
  }

  /**
   * Resolves initial Extension preferences at session startup/rebuild so that:
   * - Request baseline supplies initial intent for this generation.
   * - If ui_runtime_prefs.json already holds a NEWER revision (e.g. user toggled low-power mode or
   *   auto-reconnect while waiting for the system VPN authorization dialog), the newer persisted
   *   snapshot WINS cleanly and `appliedPrefsRevision` matches the exact applied revision & values!
   * - An older startup VpnProbeRequest NEVER overwrites a newer persisted revision and NEVER emits
   *   a mismatched receipt claiming rev=N was applied when rev=N-1 values were actually loaded.
   */
  public static resolveInitialPreferences(
    request: VpnProbeRequest,
    persisted: RuntimePreferenceSnapshot | null,
    myGen: number
  ): InitialPreferencesResolution {
    let reqLowPower: boolean = false;
    if (request.userLowPowerMode !== undefined) {
      reqLowPower = request.userLowPowerMode;
    } else if (typeof request.desiredPowerMode === 'string') {
      const dm: string = request.desiredPowerMode.trim().toLowerCase();
      if (dm === 'power_save' || dm === 'screen_off' || dm.indexOf('power_save:') === 0 || dm.indexOf('screen_off:') === 0) {
        reqLowPower = true;
      }
    }
    let reqMemMb: number = reqLowPower ? 32 : 40;
    if (request.userBaseMemLimitMb !== undefined && request.userBaseMemLimitMb >= 24) {
      reqMemMb = Math.round(request.userBaseMemLimitMb);
    } else if (request.memLimitMb !== undefined && request.memLimitMb >= 24) {
      reqMemMb = Math.round(request.memLimitMb);
    }
    const reqAutoReconnect: boolean = request.autoReconnectEnabled !== undefined ? request.autoReconnectEnabled : true;
    const reqAllowBg: boolean = request.allowBackgroundRun !== undefined ? request.allowBackgroundRun : true;
    const reqAllowFreeOs: boolean = request.allowFreeOsMemoryOnDrop !== undefined ? request.allowFreeOsMemoryOnDrop : true;
    const reqRev: number = typeof request.prefsRevision === 'number' && request.prefsRevision > 0
      ? Math.round(request.prefsRevision)
      : 0;
    const reqCreatedMs: number = typeof request.createdAtMs === 'number' ? request.createdAtMs : 0;

    if (
      persisted !== null &&
      persisted !== undefined &&
      (persisted.generation === 0 || persisted.generation === myGen)
    ) {
      const persistedIsStrictlyNewerByRev: boolean = persisted.prefsRevision > reqRev;
      const persistedIsNewerWhenReqRevUnset: boolean =
        reqRev === 0 &&
        persisted.prefsRevision > 0 &&
        (reqCreatedMs <= 0 || persisted.updatedAtMs >= reqCreatedMs);

      if (persistedIsStrictlyNewerByRev || persistedIsNewerWhenReqRevUnset) {
        return {
          userLowPowerMode: persisted.userLowPowerMode,
          userBaseMemLimitMb: persisted.userBaseMemLimitMb >= 24
            ? Math.round(persisted.userBaseMemLimitMb)
            : (persisted.userLowPowerMode ? 32 : 40),
          autoReconnectEnabled: persisted.autoReconnectEnabled,
          allowBackgroundRun: persisted.allowBackgroundRun,
          allowFreeOsMemoryOnDrop: persisted.allowFreeOsMemoryOnDrop,
          uiVisible: persisted.uiVisible,
          appliedPrefsRevision: persisted.prefsRevision,
          source: 'persisted_newer'
        };
      }
    }

    const baselineUiVisible: boolean = persisted !== null && persisted !== undefined && (persisted.generation === 0 || persisted.generation === myGen)
      ? persisted.uiVisible
      : true;
    const baselineRev: number = reqRev > 0
      ? reqRev
      : (persisted !== null && persisted !== undefined && (persisted.generation === 0 || persisted.generation === myGen)
        ? persisted.prefsRevision
        : 0);

    return {
      userLowPowerMode: reqLowPower,
      userBaseMemLimitMb: reqMemMb,
      autoReconnectEnabled: reqAutoReconnect,
      allowBackgroundRun: reqAllowBg,
      allowFreeOsMemoryOnDrop: reqAllowFreeOs,
      uiVisible: baselineUiVisible,
      appliedPrefsRevision: baselineRev,
      source: 'request_baseline'
    };
  }

  public static evaluateCommand(
    cmd: UiRuntimeCommand,
    activeGeneration: number,
    lastUiInstanceId: string,
    lastHandledSeq: number,
    lastHandledUpdatedAtMs: number,
    handledOneShotKeys: Array<string>,
    isDestroyingOrManualStopped: boolean
  ): CommandEvaluationOutcome {
    const key: string = RuntimeCommandQueue.buildOneShotKey(cmd);
    const incomingUiId: string = cmd.uiInstanceId !== undefined ? cmd.uiInstanceId : '';

    if (isDestroyingOrManualStopped && (cmd.action === 'TRIGGER_GRADED_RECOVERY' || cmd.action === 'RESET_NETWORK')) {
      return {
        accepted: false,
        reason: 'rejected_manual_stop_or_teardown',
        oneShotKey: key,
        nextLastSeq: lastHandledSeq,
        nextLastUiInstanceId: lastUiInstanceId,
        nextLastUpdatedAtMs: lastHandledUpdatedAtMs
      };
    }

    if (cmd.generation > 0 && activeGeneration > 0 && cmd.generation !== activeGeneration) {
      return {
        accepted: false,
        reason: `rejected_generation_mismatch:${cmd.generation}!=${activeGeneration}`,
        oneShotKey: key,
        nextLastSeq: lastHandledSeq,
        nextLastUiInstanceId: lastUiInstanceId,
        nextLastUpdatedAtMs: lastHandledUpdatedAtMs
      };
    }

    for (let i = 0; i < handledOneShotKeys.length; i++) {
      if (handledOneShotKeys[i] === key) {
        return {
          accepted: false,
          reason: 'rejected_duplicate_oneshot',
          oneShotKey: key,
          nextLastSeq: lastHandledSeq,
          nextLastUiInstanceId: lastUiInstanceId,
          nextLastUpdatedAtMs: lastHandledUpdatedAtMs
        };
      }
    }

    if (incomingUiId.length > 0 && lastUiInstanceId.length > 0 && incomingUiId !== lastUiInstanceId) {
      if (cmd.updatedAtMs < lastHandledUpdatedAtMs) {
        return {
          accepted: false,
          reason: 'rejected_older_ui_instance_timestamp',
          oneShotKey: key,
          nextLastSeq: lastHandledSeq,
          nextLastUiInstanceId: lastUiInstanceId,
          nextLastUpdatedAtMs: lastHandledUpdatedAtMs
        };
      }
    } else if (cmd.seq <= lastHandledSeq) {
      return {
        accepted: false,
        reason: `rejected_stale_seq:${cmd.seq}<=${lastHandledSeq}`,
        oneShotKey: key,
        nextLastSeq: lastHandledSeq,
        nextLastUiInstanceId: lastUiInstanceId,
        nextLastUpdatedAtMs: lastHandledUpdatedAtMs
      };
    }

    return {
      accepted: true,
      reason: 'accepted',
      oneShotKey: key,
      nextLastSeq: cmd.seq,
      nextLastUiInstanceId: incomingUiId.length > 0 ? incomingUiId : lastUiInstanceId,
      nextLastUpdatedAtMs: cmd.updatedAtMs >= lastHandledUpdatedAtMs ? cmd.updatedAtMs : lastHandledUpdatedAtMs
    };
  }

  public static appendReceipt(
    existing: Array<RuntimeCommandReceipt>,
    receipt: RuntimeCommandReceipt
  ): Array<RuntimeCommandReceipt> {
    const out: Array<RuntimeCommandReceipt> = existing.slice();
    out.push(receipt);
    while (out.length > MAX_RUNTIME_COMMAND_RECEIPTS) {
      out.shift();
    }
    return out;
  }
}
