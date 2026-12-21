import {
  ConnectionState,
  ExtensionLifecycleState,
  SplitTunnelMode,
  Stage1ProbePhase
} from '../common/ProbeModels';
import type { ExtensionRuntimeSnapshot, VpnProbeSnapshot } from '../common/ProbeModels';
import type { RoutingFallbackPolicy } from '../common/SplitScopeFingerprint';
import type { EffectiveSplitResolution } from './SplitTunnelStore';

export interface ActiveRuntimeScopeReceipt {
  active: boolean;
  generation: number;
  requestId: string;
  coreSessionId: number;
  appliedSplitMode: SplitTunnelMode;
  appliedSplitCount: number;
  appliedTrustedApplications: Array<string>;
  appliedRoutingPolicy: RoutingFallbackPolicy;
  appliedScopeFingerprint: string;
  appliedScopeSummary: string;
  appliedAtMs: number;
}

export interface ScopeSyncStatus {
  /** Scope evidence is available independently of the route predictor after a cold reattach. */
  activeReceipt?: ActiveRuntimeScopeReceipt;
  isSessionActive: boolean;
  hasReceipt: boolean;
  hasPendingChanges: boolean;
  activeSummaryText: string;
  draftSummaryText: string;
  activeFingerprint: string;
  draftFingerprint: string;
  canReconnectApply: boolean;
  canRevertDraft: boolean;
  pendingStatusBadgeZh: string;
}

/**
 * Tracks the authoritative running-session split-tunnel scope strictly from the live VPN Extension's
 * same-session ACTIVE receipt.
 *
 * Security & truthfulness invariants:
 * 1. NEVER marks an edited draft as active before the VPN Extension actually creates the tunnel and starts sing-box.
 * 2. REJECTS stale generation callbacks, mismatched requestId callbacks, ERROR / AUTH_DENIED / DESTROYED snapshots,
 *    and unattached data planes so failed or late callbacks can NEVER overwrite active state or mark a draft active.
 * 3. Clears active receipt immediately when session stops, fails, requires action, or Extension is destroyed.
 */
export class ActiveScopeReceiptTracker {
  private receipt: ActiveRuntimeScopeReceipt = ActiveScopeReceiptTracker.createEmptyReceipt();

  public static createEmptyReceipt(): ActiveRuntimeScopeReceipt {
    return {
      active: false,
      generation: 0,
      requestId: '',
      coreSessionId: 0,
      appliedSplitMode: SplitTunnelMode.ALLOW_LIST,
      appliedSplitCount: 0,
      appliedTrustedApplications: [],
      appliedRoutingPolicy: 'overseas_proxy',
      appliedScopeFingerprint: '',
      appliedScopeSummary: '',
      appliedAtMs: 0
    };
  }

  public clear(): void {
    this.receipt = ActiveScopeReceiptTracker.createEmptyReceipt();
  }

  public getReceipt(): ActiveRuntimeScopeReceipt {
    return {
      active: this.receipt.active,
      generation: this.receipt.generation,
      requestId: this.receipt.requestId,
      coreSessionId: this.receipt.coreSessionId,
      appliedSplitMode: this.receipt.appliedSplitMode,
      appliedSplitCount: this.receipt.appliedSplitCount,
      appliedTrustedApplications: this.receipt.appliedTrustedApplications.slice(),
      appliedRoutingPolicy: this.receipt.appliedRoutingPolicy,
      appliedScopeFingerprint: this.receipt.appliedScopeFingerprint,
      appliedScopeSummary: this.receipt.appliedScopeSummary,
      appliedAtMs: this.receipt.appliedAtMs
    };
  }

  /**
   * Reconciles active scope receipt strictly from the live running session's Extension snapshot.
   * Rejects stale generations, mismatched request IDs, errors, auth denials, and inactive states.
   */
  public reconcileFromRuntime(
    connState: ConnectionState,
    expectedMinExtGen: number,
    expectedRequestId: string,
    extSnap: ExtensionRuntimeSnapshot,
    vpnSnap: VpnProbeSnapshot
  ): ActiveRuntimeScopeReceipt {
    if (
      connState === ConnectionState.DISCONNECTED ||
      connState === ConnectionState.FAILED ||
      connState === ConnectionState.ACTION_REQUIRED
    ) {
      this.clear();
      return this.getReceipt();
    }

    // A late teardown from another attempt may reuse the same generation.
    // Preserve only the known current receipt, never a superseded session.
    if (this.receipt.active && this.receipt.generation === extSnap.generation &&
      this.receipt.generation >= expectedMinExtGen && expectedRequestId.length > 0 &&
      this.receipt.requestId === expectedRequestId && extSnap.requestId.length > 0 &&
      extSnap.requestId !== expectedRequestId &&
      vpnSnap.phase !== Stage1ProbePhase.ERROR && vpnSnap.phase !== Stage1ProbePhase.AUTH_DENIED) {
      return this.getReceipt();
    }
    if (
      extSnap.lifecycleState === ExtensionLifecycleState.DESTROYED ||
      extSnap.lifecycleState === ExtensionLifecycleState.ERROR ||
      extSnap.lifecycleState === ExtensionLifecycleState.TEARDOWN_STARTED ||
      extSnap.phase === Stage1ProbePhase.ERROR ||
      extSnap.phase === Stage1ProbePhase.AUTH_DENIED ||
      vpnSnap.phase === Stage1ProbePhase.ERROR ||
      vpnSnap.phase === Stage1ProbePhase.AUTH_DENIED
    ) {
      if (extSnap.generation >= this.receipt.generation) {
        this.clear();
      }
      return this.getReceipt();
    }

    // Only accept receipts from a genuinely active, error-free, attached running session
    const isTrulyActive: boolean = connState === ConnectionState.CONNECTED &&
      extSnap.extensionAlive &&
      extSnap.coreRunning === true &&
      extSnap.lifecycleState === ExtensionLifecycleState.ACTIVE &&
      extSnap.dataPlaneAttached &&
      extSnap.tunFd >= 0 &&
      extSnap.lastErrorCode === 0;

    if (!isTrulyActive) {
      return this.getReceipt();
    }

    // Reject stale generation callbacks
    if (expectedMinExtGen > 0 && extSnap.generation < expectedMinExtGen) {
      return this.getReceipt();
    }
    if (this.receipt.active && extSnap.generation < this.receipt.generation) {
      return this.getReceipt();
    }

    // Reject mismatched requestId callbacks for the same generation (prevents old failed/cancelled attempt polluting active receipt)
    if (
      expectedRequestId.length > 0 &&
      extSnap.requestId.length > 0 &&
      extSnap.requestId !== expectedRequestId
    ) {
      return this.getReceipt();
    }

    const coreSessId: number = extSnap.coreMetrics !== undefined ? extSnap.coreMetrics.sessionId : 0;
    const appliedFp: string = extSnap.appliedScopeFingerprint !== undefined ? extSnap.appliedScopeFingerprint.trim() : '';
    const appliedPolicy: RoutingFallbackPolicy = extSnap.appliedRoutingPolicy !== undefined
      ? extSnap.appliedRoutingPolicy
      : 'overseas_proxy';
    const appliedTrusted: Array<string> = Array.isArray(extSnap.appliedTrustedApplications)
      ? extSnap.appliedTrustedApplications.slice()
      : [];
    const fallbackSummary: string = ActiveScopeReceiptTracker.buildFallbackSummary(
      extSnap.activeSplitMode,
      extSnap.appliedSplitCount,
      appliedPolicy
    );
    const appliedSummary: string = extSnap.appliedScopeSummary !== undefined && extSnap.appliedScopeSummary.trim().length > 0
      ? extSnap.appliedScopeSummary.trim()
      : fallbackSummary;

    this.receipt = {
      active: true,
      generation: extSnap.generation,
      requestId: extSnap.requestId,
      coreSessionId: coreSessId,
      appliedSplitMode: extSnap.activeSplitMode,
      appliedSplitCount: extSnap.appliedSplitCount,
      appliedTrustedApplications: appliedTrusted,
      appliedRoutingPolicy: appliedPolicy,
      appliedScopeFingerprint: appliedFp,
      appliedScopeSummary: appliedSummary,
      appliedAtMs: extSnap.updatedAtMs > 0 ? extSnap.updatedAtMs : Date.now()
    };
    return this.getReceipt();
  }

  public compareWithDraft(
    connState: ConnectionState,
    draftResolution: EffectiveSplitResolution,
    hasRevertSnapshot: boolean,
    isVerifyingConnection: boolean = false
  ): ScopeSyncStatus {
    const isSessionActive: boolean = !isVerifyingConnection &&
      connState === ConnectionState.CONNECTED &&
      this.receipt.active;
    const draftFp: string = draftResolution.candidateScopeFingerprint;
    const activeFp: string = this.receipt.appliedScopeFingerprint;

    if (!isSessionActive) {
      return {
        isSessionActive: false,
        hasReceipt: false,
        hasPendingChanges: false,
        activeSummaryText: isVerifyingConnection ? '正在核对连接状态…' : '已选择，连接后生效',
        draftSummaryText: draftResolution.summaryText,
        activeFingerprint: '',
        draftFingerprint: draftFp,
        canReconnectApply: false,
        canRevertDraft: false,
        pendingStatusBadgeZh: isVerifyingConnection ? '正在核对连接' : '已选择，连接后生效'
      };
    }

    // The fingerprint binds the user's intent. Check the actual application list
    // separately so a partial handoff cannot be mistaken for a matching receipt.
    const expected: Array<string> = Array.isArray(draftResolution.trustedApplications)
      ? draftResolution.trustedApplications : [];
    const applied: Array<string> = this.receipt.appliedTrustedApplications;
    const multiApp: boolean = draftResolution.mode === SplitTunnelMode.ALLOW_LIST && expected.length > 1;
    let membershipDiffers: boolean = false;
    if (draftResolution.mode === SplitTunnelMode.ALLOW_LIST && expected.length > 0 && (multiApp || applied.length > 0)) {
      const names: Set<string> = new Set<string>();
      for (let i = 0; i < applied.length; i++) {
        names.add(applied[i]);
      }
      membershipDiffers = this.receipt.appliedSplitCount !== expected.length || applied.length !== expected.length ||
        names.size !== expected.length || !expected.every((name: string): boolean => names.has(name));
    } else if (draftResolution.mode === SplitTunnelMode.BYPASS_LIST) {
      // Blocked names stay in the app. The extension proves only count + scope.
      const exclusions: Array<string> = draftResolution.blockedApplications ?? [];
      membershipDiffers = activeFp.length === 0 || draftFp.length === 0 ||
        this.receipt.appliedSplitCount !== exclusions.length || applied.length !== 0 ||
        new Set<string>(exclusions).size !== exclusions.length;
    } else if (draftResolution.mode === SplitTunnelMode.ALL_APPS) {
      membershipDiffers = this.receipt.appliedSplitCount !== 0 || applied.length !== 0;
    } else if (draftResolution.mode === SplitTunnelMode.ALLOW_LIST && expected.length === 1) {
      // Legacy single-browser receipts may omit names but must still match the count.
      membershipDiffers = this.receipt.appliedSplitCount !== 1;
    }
    const fingerprintDiffers: boolean = membershipDiffers ||
      this.receipt.appliedSplitMode !== draftResolution.mode ||
      this.receipt.appliedRoutingPolicy !== draftResolution.routingPolicy ||
      (multiApp && (activeFp.length === 0 || draftFp.length === 0)) ||
      (activeFp.length > 0 && draftFp.length > 0 && activeFp !== draftFp);

    const canReconnectApply: boolean = fingerprintDiffers &&
      draftResolution.valid &&
      !draftResolution.requiresScopeConfirmation;

    return {
      activeReceipt: this.getReceipt(),
      isSessionActive: true,
      hasReceipt: true,
      hasPendingChanges: fingerprintDiffers,
      activeSummaryText: this.receipt.appliedScopeSummary,
      draftSummaryText: draftResolution.summaryText,
      activeFingerprint: activeFp,
      draftFingerprint: draftFp,
      canReconnectApply: canReconnectApply,
      canRevertDraft: fingerprintDiffers && hasRevertSnapshot,
      pendingStatusBadgeZh: fingerprintDiffers ? '已修改，重连后生效' : '已开启分流'
    };
  }

  private static buildFallbackSummary(
    mode: SplitTunnelMode,
    splitCount: number,
    policy: RoutingFallbackPolicy
  ): string {
    const modeZh: string = mode === SplitTunnelMode.ALL_APPS
      ? '手机全部应用'
      : (mode === SplitTunnelMode.BYPASS_LIST ? `绕过名单（排除 ${splitCount} 个应用）` : (splitCount === 1 ? '只管 1 个应用' : `只管 ${splitCount} 个应用`));
    const policyZh: string = policy === 'designated_only'
      ? '仅指定网站用 VPN'
      : (policy === 'global_proxy' ? '所选应用都走 VPN' : '按网站自动选择直连或 VPN');
    return `${modeZh} · ${policyZh}`;
  }
}
