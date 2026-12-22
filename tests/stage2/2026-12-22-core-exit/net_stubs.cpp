// Host stand-ins for the HarmonyOS network APIs (net_protector.cpp).
#include "net_protector.h"

extern "C" int32_t LinkFlowProtectSocketCallback(int32_t) { return 0; }

namespace linkflow {
std::string ProbePhysicalNetJson() { return "{\"ok\":false}"; }
void UpdateCachedPhysicalNet(int32_t, bool) {}
void InvalidateCachedPhysicalNet() {}
}  // namespace linkflow
