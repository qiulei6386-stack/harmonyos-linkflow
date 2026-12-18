/**
 * Pure ArkTS coordinator for bounded async L3 TUN rebuilds.
 *
 * Guarantees that if `destroyOld()` or `createTunnel()` resolves AFTER the 45s
 * L3 timeout already escalated the session into L4 TERMINAL_FAILURE (or after
 * generation rollover / user stop / authorization revoke), the late operation:
 *   1. NEVER invokes `startCore()`
 *   2. NEVER writes an `ACTIVE` snapshot
 *   3. ONLY cleans up its own temporary `THandle` created during that expired attempt.
 */
export interface TunnelRebuildStepOps<THandle> {
  isOperationActive: (generation: number, operationId: number) => boolean;
  stopCore: () => void;
  destroyOldConnection: () => Promise<void>;
  createTemporaryHandle: () => THandle;
  protectHandle: (handle: THandle) => Promise<void>;
  createTunnelFd: (handle: THandle) => Promise<number>;
  destroyTemporaryHandle: (handle: THandle, tunFd: number, stage: string) => Promise<void>;
  startCoreAndActivate: (handle: THandle, tunFd: number) => boolean;
}

export interface TunnelRebuildExecutionResult {
  completed: boolean;
  expired: boolean;
  expiredStage: string;
  cleanedTempHandle: boolean;
  startedCore: boolean;
}

export class TunnelRebuildGuard {
  public static async runGuardedRebuild<THandle>(
    generation: number,
    operationId: number,
    ops: TunnelRebuildStepOps<THandle>
  ): Promise<TunnelRebuildExecutionResult> {
    if (!ops.isOperationActive(generation, operationId)) {
      return {
        completed: false,
        expired: true,
        expiredStage: 'before_start',
        cleanedTempHandle: false,
        startedCore: false
      };
    }

    ops.stopCore();
    await ops.destroyOldConnection();

    if (!ops.isOperationActive(generation, operationId)) {
      return {
        completed: false,
        expired: true,
        expiredStage: 'after_destroy_old',
        cleanedTempHandle: false,
        startedCore: false
      };
    }

    const tempHandle: THandle = ops.createTemporaryHandle();
    if (!ops.isOperationActive(generation, operationId)) {
      await ops.destroyTemporaryHandle(tempHandle, -1, 'after_create_handle');
      return {
        completed: false,
        expired: true,
        expiredStage: 'after_create_handle',
        cleanedTempHandle: true,
        startedCore: false
      };
    }

    await ops.protectHandle(tempHandle);
    if (!ops.isOperationActive(generation, operationId)) {
      await ops.destroyTemporaryHandle(tempHandle, -1, 'after_protect');
      return {
        completed: false,
        expired: true,
        expiredStage: 'after_protect',
        cleanedTempHandle: true,
        startedCore: false
      };
    }

    let tunFd: number = -1;
    try {
      tunFd = await ops.createTunnelFd(tempHandle);
    } catch (_err) {
      await ops.destroyTemporaryHandle(tempHandle, -1, 'create_failed');
      return {
        completed: false,
        expired: !ops.isOperationActive(generation, operationId),
        expiredStage: 'create_failed',
        cleanedTempHandle: true,
        startedCore: false
      };
    }

    if (!ops.isOperationActive(generation, operationId)) {
      await ops.destroyTemporaryHandle(tempHandle, tunFd, 'after_create_tun');
      return {
        completed: false,
        expired: true,
        expiredStage: 'after_create_tun',
        cleanedTempHandle: true,
        startedCore: false
      };
    }

    const started: boolean = ops.startCoreAndActivate(tempHandle, tunFd);
    if (!started) {
      await ops.destroyTemporaryHandle(tempHandle, tunFd, 'core_start_failed');
      return {
        completed: false,
        expired: false,
        expiredStage: 'core_start_failed',
        cleanedTempHandle: true,
        startedCore: false
      };
    }

    return {
      completed: true,
      expired: false,
      expiredStage: '',
      cleanedTempHandle: false,
      startedCore: true
    };
  }
}
