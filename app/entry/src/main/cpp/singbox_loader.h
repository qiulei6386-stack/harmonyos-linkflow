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
std::string UpdatePowerModeJson(const std::string& powerMode);
std::string GetCoreStatusJson();
std::string GetCoreMetricsJson();

}  // namespace linkflow

#endif  // LINKFLOW_SINGBOX_LOADER_H
