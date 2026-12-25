import {
  ConnectionState,
  DesiredVpnAction,
  ExtensionLifecycleState,
  SplitTunnelMode,
  Stage1ProbePhase,
  SystemVpnActiveCheck,
  TUNNEL_REBUILD_MARKER_TTL_MS,
  VpnDestroyResult,
  createIdleVpnSnapshot
} from './ProbeModels';
import type {
  ExtensionRuntimeSnapshot,
  ProbeEvent,
  UiVpnControlState,
  VpnProbeSnapshot
} from './ProbeModels';

export class VpnStateReconciler {
  public static readonly REATTACH_FRESHNESS_WINDOW_MS: number = 15000;

  // STOP can advance the generation while retaining the previous request.
  // This predicate addresses collisions within one generation only.
  public static hasOwnerConflict(gen: number, requestId: string, ext: ExtensionRuntimeSnapshot): boolean {
    return gen === ext.generation && (requestId ?? '').length > 0 &&
      (ext.requestId ?? '').length > 0 && requestId !== ext.requestId;
  }

  /**
   * Returns true ONLY when the extension runtime snapshot is provably fresh (within maxFreshAgeMs)
   * or has demonstrably advanced past the pre-check baseline (proving the live LinkFlow extension
   * responded to our SYNC_METRICS probe rather than belonging to a stale crash/upgrade or another VPN app).
   */
  public static isSnapshotFreshForReattach(
    extSnap: ExtensionRuntimeSnapshot,
    nowMs: number,
    baselineExtUpdatedAtMs: number = 0,
    maxFreshAgeMs: number = VpnStateReconciler.REATTACH_FRESHNESS_WINDOW_MS
  ): boolean {
    if (!extSnap.extensionAlive || extSnap.coreRunning !== true || extSnap.tunFd < 0) {
      return false;
    }
    if (baselineExtUpdatedAtMs > 0 && extSnap.updatedAtMs > baselineExtUpdatedAtMs) {
      return true;
    }
    if (extSnap.updatedAtMs > 0 && nowMs >= extSnap.updatedAtMs && (nowMs - extSnap.updatedAtMs) <= maxFreshAgeMs) {
      return true;
    }
    if (
      extSnap.coreMetrics !== undefined &&
      extSnap.coreMetrics.sampledAtMs > 0 &&
      nowMs >= extSnap.coreMetrics.sampledAtMs &&
      (nowMs - extSnap.coreMetrics.sampledAtMs) <= maxFreshAgeMs
    ) {
      return true;
    }
    return false;
  }

  public static isPausedOfflineRebuild(extSnap: ExtensionRuntimeSnapshot): boolean {
    const r = extSnap.recoverySummary;
    return extSnap.generation > 0 && typeof extSnap.requestId === 'string' && extSnap.requestId.length > 0 &&
      extSnap.extensionAlive === true && extSnap.lifecycleState === ExtensionLifecycleState.ERROR &&
      extSnap.phase === Stage1ProbePhase.ERROR && extSnap.connectionStateMirror === ConnectionState.RETRYING &&
      extSnap.lastErrorCode === 0 && !extSnap.coreErrorCode && extSnap.tunFd === -1 &&
      extSnap.dataPlaneAttached === false && extSnap.coreRunning === false && extSnap.appliedAutoReconnectEnabled === true &&
      !extSnap.rebuildMarker && r !== undefined && r.episodeStage === 'OFFLINE_PAUSED' && r.hasActiveFault &&
      typeof r.pausedRebuildOperationId === 'number' && r.pausedRebuildOperationId > 0;
  }

  /** The VPN process is repairing its connection by itself, or waits for a network to do so. It has not given up. */
  public static isRepairingItself(ext: ExtensionRuntimeSnapshot): boolean {
    const stage: string = ext.recoverySummary?.episodeStage ?? '';
    return stage === 'RECOVERY_SCHEDULED' || stage === 'RECOVERY_IN_FLIGHT' || stage === 'OFFLINE_PAUSED';
  }

  /**
   * True while the SAME generation of the extension owns a bounded L3 TUN rebuild.
   * Accepts either the in-memory recovery summary mirrored into the snapshot or the persisted
   * `rebuildMarker` (written before the old TUN is destroyed). The marker must name this
   * snapshot's generation, carry a real operation id, and not be past its deadline.
   */
  public static isSameGenerationRebuildInFlight(extSnap: ExtensionRuntimeSnapshot, nowMs: number): boolean {
    const marker = extSnap.rebuildMarker;
    if (marker !== undefined && marker !== null) {
      // A marker is authoritative: once it is expired, malformed, or names another generation, a
      // lingering `pendingRebuildOpId > 0` in the mirrored summary must NOT keep the window open,
      // otherwise an extension that crashed mid-rebuild would look "recovering" forever.
      if (
        typeof marker.operationId !== 'number' ||
        marker.operationId <= 0 ||
        marker.generation !== extSnap.generation ||
        typeof marker.startedAtMs !== 'number' ||
        typeof marker.deadlineAtMs !== 'number' ||
        marker.startedAtMs <= 0 ||
        marker.startedAtMs > nowMs ||
        marker.deadlineAtMs <= nowMs
      ) {
        return false;
      }
      // Never trust a deadline further out than one bounded rebuild window.
      return (nowMs - marker.startedAtMs) < TUNNEL_REBUILD_MARKER_TTL_MS;
    }
    // A paused extension has no TUN. Its receipt must be fresh, just like a rebuild
    // marker. Never let an old pause record stand in for a running extension forever.
    if (VpnStateReconciler.isPausedOfflineRebuild(extSnap)) {
      return extSnap.updatedAtMs > 0 && extSnap.updatedAtMs <= nowMs &&
        (nowMs - extSnap.updatedAtMs) < TUNNEL_REBUILD_MARKER_TTL_MS;
    }
    // Snapshots written by builds that predate the marker: accept the mirrored summary only while
    // the snapshot itself is recent, using the same bounded window.
    const summaryInFlight: boolean = extSnap.recoverySummary !== undefined &&
      extSnap.recoverySummary !== null &&
      extSnap.recoverySummary.episodeStage === 'RECOVERY_IN_FLIGHT' &&
      extSnap.recoverySummary.pendingRebuildOpId !== undefined &&
      extSnap.recoverySummary.pendingRebuildOpId > 0;
    if (!summaryInFlight) {
      return false;
    }
    return extSnap.updatedAtMs > 0 &&
      extSnap.updatedAtMs <= nowMs &&
      (nowMs - extSnap.updatedAtMs) < TUNNEL_REBUILD_MARKER_TTL_MS;
  }

  // -2005 marks every terminal recovery outcome, including revoked consent, local configuration
  // and rate limits. Only the known transport faults can trigger a backup. Preserve every other
  // cause, even if a previous fault in this session used the entire recovery budget.
  public static terminalRecoveryCode(vpn: VpnProbeSnapshot, ext: ExtensionRuntimeSnapshot): string {
    if (vpn.phase === Stage1ProbePhase.AUTH_DENIED || vpn.lastErrorCode === 2203001) {
      return 'AUTH_DENIED';
    }
    const raw: string = vpn.coreErrorCode !== undefined && vpn.coreErrorCode.length > 0
      ? vpn.coreErrorCode
      : (ext.coreErrorCode ?? '');
    const code: number = vpn.lastErrorCode !== 0 ? vpn.lastErrorCode : ext.lastErrorCode;
    if (raw.length === 0) {
      return code !== 0 ? `VPN_${code}` : 'ERR_RECOVERY_CAUSE_UNKNOWN';
    }
    switch (raw) {
      case 'ERR_RECOVERY_TERMINAL_L4':
      case 'FAKE_CONNECTION':
      case 'FAKE_TUNNEL_FAILURE':
      case 'FAKE_DNS_ERROR':
      case 'FAKE_VERIFY_SAMPLE_TIMEOUT':
      case 'ERR_TUN_IO_EXITED':
      case 'ERR_CORE_NOT_RUNNING':
      case 'ERR_NET_NOTIFY':
        // An explicit system error outranks a stale transport failure.
        return code === -2005 || code === 0 ? 'ERR_RECOVERY_TERMINAL_L4' : `VPN_${code}`;
      default:
        return raw;
    }
  }

  public static reconcile(
    uiControl: UiVpnControlState,
    extSnap: ExtensionRuntimeSnapshot,
    osVpnCheck: SystemVpnActiveCheck,
    nowMs: number = Date.now()
  ): VpnProbeSnapshot {
    // A reused generation cannot transfer a live tunnel, failure or teardown
    // receipt between two named requests. Legacy snapshots may lack an ID.
    const differentOwner: boolean = VpnStateReconciler.hasOwnerConflict(uiControl.generation, uiControl.requestId, extSnap);
    const extMatchesUi: boolean = extSnap.generation === uiControl.generation && !differentOwner;
    const extStale: boolean = extSnap.generation < uiControl.generation;

    // 1. Handle STOP intent (authoritative reconciliation without fixed-delay guessing)
    if (uiControl.desiredAction === DesiredVpnAction.STOP) {
      // stopVpnProbe bumps uiControl.generation (startGen + 1) while sharing the same requestId.
      const extBelongsToStop: boolean = (!extStale && !differentOwner) ||
        (uiControl.requestId.length > 0 && extSnap.requestId === uiControl.requestId);

      // Explicit destroy() failure reported by extension for this stopped session
      if (extBelongsToStop && extSnap.destroyResult === VpnDestroyResult.FAILED) {
        const failSnap: VpnProbeSnapshot = createIdleVpnSnapshot();
        failSnap.phase = Stage1ProbePhase.ERROR;
        failSnap.connectionStateMirror = ConnectionState.FAILED;
        failSnap.requestId = uiControl.requestId;
        failSnap.generation = uiControl.generation;
        failSnap.updatedAtMs = Math.max(uiControl.updatedAtMs, extSnap.updatedAtMs);
        failSnap.tunFd = extSnap.tunFd;
        failSnap.previousTunFd = extSnap.previousTunFd;
        failSnap.protectProcessNetStatus = extSnap.protectProcessNetStatus;
        failSnap.authorizationGranted = uiControl.authorizationGranted;
        failSnap.lastErrorCode = extSnap.lastErrorCode !== 0 ? extSnap.lastErrorCode : -1;
        failSnap.lastErrorMessage = extSnap.lastErrorMessage.length > 0
          ? extSnap.lastErrorMessage
          : 'VpnConnection.destroy() failed';
        failSnap.activeSplitMode = uiControl.activeSplitMode;
        failSnap.extensionAlive = extSnap.extensionAlive;
        failSnap.osVpnCheck = osVpnCheck;
        failSnap.note = 'VPN teardown failed in extension destroy(); check error details.';
        return failSnap;
      }

      // If stopVpnExtensionAbility itself failed and system hasn't cleared the VPN
      if (uiControl.lastErrorCode !== 0 && !uiControl.stopConfirmedBySystem) {
        const uiFailSnap: VpnProbeSnapshot = createIdleVpnSnapshot();
        uiFailSnap.phase = Stage1ProbePhase.ERROR;
        uiFailSnap.connectionStateMirror = ConnectionState.FAILED;
        uiFailSnap.requestId = uiControl.requestId;
        uiFailSnap.generation = uiControl.generation;
        uiFailSnap.updatedAtMs = uiControl.updatedAtMs;
        uiFailSnap.tunFd = extBelongsToStop && extSnap.extensionAlive ? extSnap.tunFd : -1;
        uiFailSnap.previousTunFd = extBelongsToStop ? extSnap.previousTunFd : -1;
        uiFailSnap.protectProcessNetStatus = extSnap.protectProcessNetStatus;
        uiFailSnap.authorizationGranted = uiControl.authorizationGranted;
        uiFailSnap.lastErrorCode = uiControl.lastErrorCode;
        uiFailSnap.lastErrorMessage = uiControl.lastErrorMessage;
        uiFailSnap.activeSplitMode = uiControl.activeSplitMode;
        uiFailSnap.extensionAlive = extBelongsToStop ? extSnap.extensionAlive : false;
        uiFailSnap.osVpnCheck = osVpnCheck;
        uiFailSnap.note = 'stopVpnExtensionAbility() failed; real system error preserved.';
        return uiFailSnap;
      }

      const extExitedOrDestroyed: boolean = extBelongsToStop && (
        !extSnap.extensionAlive ||
        extSnap.lifecycleState === ExtensionLifecycleState.DESTROYED ||
        extSnap.lifecycleState === ExtensionLifecycleState.TEARDOWN_STARTED ||
        extSnap.lifecycleState === ExtensionLifecycleState.IDLE
      );
      const extDestroySucceeded: boolean = extBelongsToStop && extSnap.destroyResult === VpnDestroyResult.SUCCEEDED;

      // Case A: Extension confirmed destroy() succeeded and OS no longer reports an active VPN net
      if (extDestroySucceeded && osVpnCheck !== SystemVpnActiveCheck.VPN_STILL_ACTIVE) {
        const idleSnap: VpnProbeSnapshot = createIdleVpnSnapshot();
        idleSnap.requestId = uiControl.requestId;
        idleSnap.generation = uiControl.generation;
        idleSnap.updatedAtMs = Math.max(uiControl.updatedAtMs, extSnap.updatedAtMs);
        idleSnap.tunFd = -1;
        idleSnap.previousTunFd = extSnap.previousTunFd >= 0 ? extSnap.previousTunFd : extSnap.tunFd;
        idleSnap.protectProcessNetStatus = extSnap.protectProcessNetStatus;
        idleSnap.authorizationGranted = uiControl.authorizationGranted;
        idleSnap.activeSplitMode = uiControl.activeSplitMode;
        idleSnap.extensionAlive = false;
        idleSnap.osVpnCheck = osVpnCheck;
        idleSnap.note = 'VpnExtensionAbility stopped and VpnConnection.destroy() confirmed (tunFd=-1).';
        return idleSnap;
      }

      // Case B: stopVpnExtensionAbility resolved cleanly AND either OS confirms no active BEARER_VPN
      // or OS net check is unavailable while extension synchronously marked teardown/exit
      // stopVpnProbe ALWAYS bumps the generation, so `extStale` is true for every ordinary stop of a
      // running session. Treating it as teardown evidence would report "已断开" the moment the OS
      // check is unavailable even though the same session's extension is still alive and ACTIVE.
      // A stale snapshot only counts when it belongs to a DIFFERENT (older, unrelated) session.
      const unrelatedStaleExt: boolean = extStale && !extBelongsToStop;
      const confirmedBySystemAndNoActiveVpn: boolean = uiControl.stopConfirmedBySystem && (
        osVpnCheck === SystemVpnActiveCheck.NO_VPN ||
        (osVpnCheck === SystemVpnActiveCheck.UNAVAILABLE && (extExitedOrDestroyed || unrelatedStaleExt))
      );
      if (confirmedBySystemAndNoActiveVpn) {
        const prevFd: number = extBelongsToStop && extSnap.previousTunFd >= 0
          ? extSnap.previousTunFd
          : (extBelongsToStop && extSnap.tunFd >= 0 ? extSnap.tunFd : -1);
        const recoveredSnap: VpnProbeSnapshot = createIdleVpnSnapshot();
        recoveredSnap.requestId = uiControl.requestId;
        recoveredSnap.generation = uiControl.generation;
        recoveredSnap.updatedAtMs = Math.max(uiControl.updatedAtMs, extSnap.updatedAtMs);
        recoveredSnap.tunFd = -1;
        recoveredSnap.previousTunFd = prevFd;
        recoveredSnap.protectProcessNetStatus = extSnap.protectProcessNetStatus;
        recoveredSnap.authorizationGranted = uiControl.authorizationGranted;
        recoveredSnap.activeSplitMode = uiControl.activeSplitMode;
        recoveredSnap.extensionAlive = false;
        recoveredSnap.osVpnCheck = osVpnCheck;
        recoveredSnap.note = osVpnCheck === SystemVpnActiveCheck.NO_VPN
          ? 'stopVpnExtensionAbility confirmed and system reports zero active BEARER_VPN networks (tunFd=-1).'
          : 'stopVpnExtensionAbility confirmed and extension teardown recorded before exit (tunFd=-1).';
        return recoveredSnap;
      }

      // Case C: System still reports active VPN or stopVpnExtensionAbility is still in flight -> stay STOPPING honestly
      const stoppingSnap: VpnProbeSnapshot = createIdleVpnSnapshot();
      stoppingSnap.phase = Stage1ProbePhase.STOPPING;
      stoppingSnap.connectionStateMirror = ConnectionState.DISCONNECTING;
      stoppingSnap.requestId = uiControl.requestId;
      stoppingSnap.generation = uiControl.generation;
      stoppingSnap.updatedAtMs = Math.max(uiControl.updatedAtMs, extSnap.updatedAtMs);
      stoppingSnap.tunFd = extBelongsToStop && extSnap.extensionAlive ? extSnap.tunFd : -1;
      stoppingSnap.previousTunFd = extBelongsToStop ? extSnap.previousTunFd : -1;
      stoppingSnap.protectProcessNetStatus = extSnap.protectProcessNetStatus;
      stoppingSnap.authorizationGranted = uiControl.authorizationGranted;
      stoppingSnap.activeSplitMode = uiControl.activeSplitMode;
      stoppingSnap.extensionAlive = extBelongsToStop ? extSnap.extensionAlive : false;
      stoppingSnap.lastErrorCode = uiControl.lastErrorCode;
      stoppingSnap.lastErrorMessage = uiControl.lastErrorMessage;
      stoppingSnap.osVpnCheck = osVpnCheck;
      stoppingSnap.note = osVpnCheck === SystemVpnActiveCheck.VPN_STILL_ACTIVE
        ? 'Stop requested, waiting for system BEARER_VPN interface teardown.'
        : uiControl.note;
      return stoppingSnap;
    }

    // 2. Handle START intent
    if (uiControl.desiredAction === DesiredVpnAction.START) {
      if (uiControl.phase === Stage1ProbePhase.AUTH_DENIED || uiControl.phase === Stage1ProbePhase.ERROR) {
        const uiBlocked: VpnProbeSnapshot = createIdleVpnSnapshot();
        uiBlocked.phase = uiControl.phase;
        uiBlocked.connectionStateMirror = uiControl.connectionStateMirror;
        uiBlocked.requestId = uiControl.requestId;
        uiBlocked.generation = uiControl.generation;
        uiBlocked.updatedAtMs = uiControl.updatedAtMs;
        uiBlocked.tunFd = -1;
        uiBlocked.authorizationGranted = uiControl.authorizationGranted;
        uiBlocked.lastErrorCode = uiControl.lastErrorCode;
        uiBlocked.lastErrorMessage = uiControl.lastErrorMessage;
        uiBlocked.activeSplitMode = uiControl.activeSplitMode;
        uiBlocked.extensionAlive = false;
        uiBlocked.osVpnCheck = osVpnCheck;
        uiBlocked.note = uiControl.note;
        return uiBlocked;
      }

      // Neither an older generation nor another request can acknowledge this START.
      if (extStale || differentOwner) {
        const pendingSnap: VpnProbeSnapshot = createIdleVpnSnapshot();
        pendingSnap.phase = Stage1ProbePhase.REQUESTING_AUTH;
        pendingSnap.connectionStateMirror = ConnectionState.CONNECTING;
        pendingSnap.requestId = uiControl.requestId;
        pendingSnap.generation = uiControl.generation;
        pendingSnap.updatedAtMs = uiControl.updatedAtMs;
        pendingSnap.tunFd = -1;
        pendingSnap.authorizationGranted = uiControl.authorizationGranted;
        pendingSnap.activeSplitMode = uiControl.activeSplitMode;
        pendingSnap.extensionAlive = false;
        pendingSnap.osVpnCheck = osVpnCheck;
        pendingSnap.note = uiControl.note;
        return pendingSnap;
      }

      // Extension snapshot matches or supersedes current start generation
      if (
        !extSnap.extensionAlive &&
        (extSnap.lifecycleState === ExtensionLifecycleState.DESTROYED ||
          extSnap.lifecycleState === ExtensionLifecycleState.TEARDOWN_STARTED ||
          extSnap.lifecycleState === ExtensionLifecycleState.IDLE)
      ) {
        // OS or system VPN settings stopped the extension externally while UI still desired START
        const extEnded: VpnProbeSnapshot = createIdleVpnSnapshot();
        extEnded.phase = Stage1ProbePhase.IDLE;
        extEnded.connectionStateMirror = ConnectionState.DISCONNECTED;
        extEnded.requestId = extSnap.requestId.length > 0 ? extSnap.requestId : uiControl.requestId;
        extEnded.generation = Math.max(uiControl.generation, extSnap.generation);
        extEnded.updatedAtMs = Math.max(uiControl.updatedAtMs, extSnap.updatedAtMs);
        extEnded.tunFd = -1;
        extEnded.previousTunFd = extSnap.previousTunFd;
        extEnded.protectProcessNetStatus = extSnap.protectProcessNetStatus;
        extEnded.authorizationGranted = uiControl.authorizationGranted;
        extEnded.lastErrorCode = extSnap.lastErrorCode;
        extEnded.lastErrorMessage = extSnap.lastErrorMessage;
        extEnded.activeSplitMode = extSnap.activeSplitMode;
        extEnded.extensionAlive = false;
        extEnded.osVpnCheck = osVpnCheck;
        extEnded.note = 'VPN extension exited externally (system settings disconnect or OS service reclamation).';
        return extEnded;
      }

      if (extSnap.lifecycleState === ExtensionLifecycleState.ERROR || extSnap.phase === Stage1ProbePhase.ERROR || extSnap.phase === Stage1ProbePhase.AUTH_DENIED) {
        const extErr: VpnProbeSnapshot = createIdleVpnSnapshot();
        extErr.phase = extSnap.phase;
        extErr.connectionStateMirror = extSnap.connectionStateMirror;
        extErr.dataPlaneAttached = false;
        extErr.requestId = extSnap.requestId.length > 0 ? extSnap.requestId : uiControl.requestId;
        extErr.generation = extSnap.generation;
        extErr.updatedAtMs = Math.max(uiControl.updatedAtMs, extSnap.updatedAtMs);
        extErr.tunFd = -1;
        extErr.previousTunFd = extSnap.previousTunFd;
        extErr.protectProcessNetStatus = extSnap.protectProcessNetStatus;
        extErr.authorizationGranted = uiControl.authorizationGranted;
        extErr.lastErrorCode = extSnap.lastErrorCode;
        extErr.lastErrorMessage = extSnap.lastErrorMessage;
        extErr.coreErrorCode = extSnap.coreErrorCode;
        extErr.activeSplitMode = extSnap.activeSplitMode;
        extErr.appliedSplitCount = extSnap.appliedSplitCount;
        extErr.extensionAlive = extSnap.extensionAlive;
        extErr.osVpnCheck = osVpnCheck;
        extErr.note = extSnap.note;
        return extErr;
      }

      if (extMatchesUi || extSnap.generation > uiControl.generation) {
        const inActiveL3Rebuild: boolean = VpnStateReconciler.isSameGenerationRebuildInFlight(extSnap, nowMs);
        const claimsAlreadyActiveTunnel: boolean = extSnap.lifecycleState === ExtensionLifecycleState.ACTIVE &&
          (extSnap.extensionAlive || extSnap.tunFd >= 0 || extSnap.dataPlaneAttached);

        // P0 Stale-Reattach Guard: if persisted snapshot claims an already-active TUN while the OS
        // authoritatively reports ZERO BEARER_VPN interfaces (and no L3 rebuild is in flight),
        // the prior extension/tunnel is gone — never surface fake CONNECTED or stale tunFd!
        if (osVpnCheck === SystemVpnActiveCheck.NO_VPN && claimsAlreadyActiveTunnel && !inActiveL3Rebuild) {
          const staleCleared: VpnProbeSnapshot = createIdleVpnSnapshot();
          staleCleared.phase = Stage1ProbePhase.IDLE;
          staleCleared.connectionStateMirror = ConnectionState.DISCONNECTED;
          staleCleared.dataPlaneAttached = false;
          staleCleared.requestId = extSnap.requestId.length > 0 ? extSnap.requestId : uiControl.requestId;
          staleCleared.generation = Math.max(uiControl.generation, extSnap.generation);
          staleCleared.updatedAtMs = Math.max(uiControl.updatedAtMs, extSnap.updatedAtMs);
          staleCleared.tunFd = -1;
          staleCleared.previousTunFd = extSnap.previousTunFd >= 0 ? extSnap.previousTunFd : extSnap.tunFd;
          staleCleared.protectProcessNetStatus = extSnap.protectProcessNetStatus;
          staleCleared.authorizationGranted = uiControl.authorizationGranted;
          staleCleared.activeSplitMode = extSnap.activeSplitMode;
          staleCleared.appliedSplitCount = 0;
          staleCleared.extensionAlive = false;
          staleCleared.osVpnCheck = osVpnCheck;
          staleCleared.note = 'OS verified zero active BEARER_VPN networks; cleared stale active snapshot (tunFd=-1).';
          return staleCleared;
        }

        const activeSnap: VpnProbeSnapshot = {
          phase: extSnap.phase === Stage1ProbePhase.IDLE ? Stage1ProbePhase.REQUESTING_AUTH : extSnap.phase,
          connectionStateMirror: extSnap.phase === Stage1ProbePhase.IDLE
            ? ConnectionState.CONNECTING
            : extSnap.connectionStateMirror,
          dataPlaneAttached: extSnap.dataPlaneAttached,
          requestId: extSnap.requestId.length > 0 ? extSnap.requestId : uiControl.requestId,
          generation: extSnap.generation,
          updatedAtMs: Math.max(uiControl.updatedAtMs, extSnap.updatedAtMs),
          tunFd: extSnap.tunFd,
          previousTunFd: extSnap.previousTunFd,
          protectProcessNetStatus: extSnap.protectProcessNetStatus,
          authorizationGranted: uiControl.authorizationGranted !== null
            ? uiControl.authorizationGranted
            : (extSnap.tunFd >= 0 ? true : null),
          lastErrorCode: extSnap.lastErrorCode,
          lastErrorMessage: extSnap.lastErrorMessage,
          coreErrorCode: extSnap.coreErrorCode,
          activeSplitMode: extSnap.activeSplitMode,
          appliedSplitCount: extSnap.appliedSplitCount,
          extensionAlive: extSnap.extensionAlive,
          osVpnCheck: osVpnCheck,
          note: extSnap.note
        };
        return activeSnap;
      }
    }

    // 3. Initial NONE state: only surface extension if genuinely alive with active TUN fd AND OS has not confirmed NO_VPN
    if (
      osVpnCheck !== SystemVpnActiveCheck.NO_VPN &&
      extSnap.extensionAlive &&
      extSnap.tunFd >= 0 &&
      extSnap.lifecycleState === ExtensionLifecycleState.ACTIVE
    ) {
      return {
        phase: extSnap.phase,
        connectionStateMirror: extSnap.connectionStateMirror,
        dataPlaneAttached: extSnap.dataPlaneAttached,
        requestId: extSnap.requestId,
        generation: extSnap.generation,
        updatedAtMs: extSnap.updatedAtMs,
        tunFd: extSnap.tunFd,
        previousTunFd: extSnap.previousTunFd,
        protectProcessNetStatus: extSnap.protectProcessNetStatus,
        authorizationGranted: uiControl.authorizationGranted !== null ? uiControl.authorizationGranted : true,
        lastErrorCode: extSnap.lastErrorCode,
        lastErrorMessage: extSnap.lastErrorMessage,
        activeSplitMode: extSnap.activeSplitMode,
        appliedSplitCount: extSnap.appliedSplitCount,
        extensionAlive: true,
        osVpnCheck: osVpnCheck,
        note: extSnap.note
      };
    }

    const baseline: VpnProbeSnapshot = createIdleVpnSnapshot();
    baseline.generation = Math.max(uiControl.generation, extSnap.generation);
    baseline.previousTunFd = extSnap.previousTunFd;
    baseline.authorizationGranted = uiControl.authorizationGranted;
    baseline.activeSplitMode = SplitTunnelMode.ALL_APPS;
    baseline.osVpnCheck = osVpnCheck;
    return baseline;
  }

  public static mergeEventsChronologically(
    uiEvents: Array<ProbeEvent>,
    extEvents: Array<ProbeEvent>,
    maxLines: number
  ): Array<ProbeEvent> {
    return VpnStateReconciler.mergeEventStreams([uiEvents, extEvents], maxLines);
  }

  public static mergeEventStreams(
    streams: Array<Array<ProbeEvent>>,
    maxLines: number
  ): Array<ProbeEvent> {
    const seenIds: Set<string> = new Set<string>();
    const combined: Array<ProbeEvent> = [];
    for (let s = 0; s < streams.length; s++) {
      const list: Array<ProbeEvent> = streams[s];
      for (let i = 0; i < list.length; i++) {
        const ev: ProbeEvent = list[i];
        if (!seenIds.has(ev.id)) {
          seenIds.add(ev.id);
          combined.push(ev);
        }
      }
    }
    combined.sort((a: ProbeEvent, b: ProbeEvent): number => {
      if (a.timestampMs !== b.timestampMs) {
        return a.timestampMs - b.timestampMs;
      }
      if (a.source !== b.source) {
        return a.source < b.source ? -1 : 1;
      }
      if (a.id !== b.id) {
        return a.id < b.id ? -1 : 1;
      }
      return 0;
    });
    if (maxLines > 0 && combined.length > maxLines) {
      return combined.slice(combined.length - maxLines);
    }
    return combined;
  }
}
