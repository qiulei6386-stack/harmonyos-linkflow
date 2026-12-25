// Host stand-ins for the HarmonyOS network APIs (net_protector.cpp). They count what they are told.
#include "net_protector.h"

static int updates = 0, resets = 0;

extern "C" int32_t LinkFlowProtectSocketCallback(int32_t) { return 0; }

namespace linkflow {
std::string ProbePhysicalNetJson() {
  return "{\"updates\":" + std::to_string(updates) + ",\"resets\":" + std::to_string(resets) + "}";
}
void UpdateCachedPhysicalNet(int32_t, bool) { updates++; }
void InvalidateCachedPhysicalNet() { resets++; }
}  // namespace linkflow
