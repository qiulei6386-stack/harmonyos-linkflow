export const probeCoreLibrary: () => string;
export const probePhysicalNet: () => string;
export const checkConfig: (configJson: string) => string;
export const startCore: (
  tunFd: number,
  configJson: string,
  workDir: string,
  cacheDir: string,
  memLimitMb: number
) => string;
export const stopCore: () => string;
export const notifyNetworkChange: (netType: string, netId: number, available: boolean) => string;
export const requestMemoryRelief: (sessionId: number) => boolean;
export const updatePowerMode: (powerMode: string) => string;
export const getCoreStatus: () => string;
export const getCoreMetrics: () => string;
export const setCoreExitListener: (listener: ((sessionId: number) => void) | null) => boolean;
