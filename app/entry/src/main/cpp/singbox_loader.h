#ifndef LINKFLOW_SINGBOX_LOADER_H
#define LINKFLOW_SINGBOX_LOADER_H

#include <cstdint>
#include <string>

namespace linkflow {

std::string ProbeCoreLibraryJson();
std::string CheckConfigJson(const std::string& configJson);
std::string StartCoreJson(
    int32_t tunFd,
    const std::string& configJson,
    const std::string& workDir,
    const std::string& cacheDir,
    int32_t memLimitMb
);
std::string StopCoreJson();
std::string NotifyNetworkChangeJson(const std::string& netType, int32_t netId, bool available);
bool RequestMemoryRelief(int64_t sessionId);
std::string UpdatePowerModeJson(const std::string& powerMode);
std::string GetCoreStatusJson();
std::string GetCoreMetricsJson();

/** Called on a core thread when a running session's packet loop ended by itself. Must not call the core. */
using CoreExitHandler = void (*)(int64_t sessionId);

/** Set once at module load, before the core library is loaded. */
void SetCoreExitHandler(CoreExitHandler handler);

}  // namespace linkflow

#endif  // LINKFLOW_SINGBOX_LOADER_H
