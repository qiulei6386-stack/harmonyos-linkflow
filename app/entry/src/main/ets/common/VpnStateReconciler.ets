import {
  ConnectionState,
  DesiredVpnAction,
  ExtensionLifecycleState,
  SplitTunnelMode,
  Stage1ProbePhase,
  SystemVpnActiveCheck,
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
  public static reconcile(
    uiControl: UiVpnControlState,
    extSnap: ExtensionRuntimeSnapshot,
    osVpnCheck: SystemVpnActiveCheck
  ): VpnProbeSnapshot {
    const extMatchesUi: boolean = extSnap.generation === uiControl.generation;
    const extStale: boolean = extSnap.generation < uiControl.generation;

    // 1. Handle STOP intent (authoritative reconciliation without fixed-delay guessing)
    if (uiControl.desiredAction === DesiredVpnAction.STOP) {
      // stopVpnProbe bumps uiControl.generation (startGen + 1) while sharing the same requestId.
      const extBelongsToStop: boolean = !extStale ||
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
        idleSnap.note = 'VpnExtensionAbility stopped and VpnConnection.destroy() confirmed (tunFd=-1).';
        return idleSnap;
      }

      // Case B: stopVpnExtensionAbility resolved cleanly AND either OS confirms no active BEARER_VPN
      // or OS net check is unavailable while extension synchronously marked teardown/exit
      const confirmedBySystemAndNoActiveVpn: boolean = uiControl.stopConfirmedBySystem && (
        osVpnCheck === SystemVpnActiveCheck.NO_VPN ||
        (osVpnCheck === SystemVpnActiveCheck.UNAVAILABLE && (extExitedOrDestroyed || extStale))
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
        uiBlocked.note = uiControl.note;
        return uiBlocked;
      }

      // If extension snapshot is strictly from an older generation, ignore stale extension data!
      if (extStale) {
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
        extErr.note = extSnap.note;
        return extErr;
      }

      if (extMatchesUi || extSnap.generation > uiControl.generation) {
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
          note: extSnap.note
        };
        return activeSnap;
      }
    }

    // 3. Initial NONE state: only surface extension if genuinely alive with active TUN fd
    if (extSnap.extensionAlive && extSnap.tunFd >= 0 && extSnap.lifecycleState === ExtensionLifecycleState.ACTIVE) {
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
        note: extSnap.note
      };
    }

    const baseline: VpnProbeSnapshot = createIdleVpnSnapshot();
    baseline.generation = Math.max(uiControl.generation, extSnap.generation);
    baseline.previousTunFd = extSnap.previousTunFd;
    baseline.authorizationGranted = uiControl.authorizationGranted;
    baseline.activeSplitMode = SplitTunnelMode.ALL_APPS;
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
