#ifndef LINKFLOW_NET_PROTECTOR_H
#define LINKFLOW_NET_PROTECTOR_H

#include <cstdint>
#include <string>

namespace linkflow {

struct PhysicalNetInfo {
  bool found = false;
  int32_t netId = 0;
  std::string bearer = "NONE";
  bool validated = false;
  int32_t errorCode = 0;
  std::string message;
};

/** Discovers the highest-priority active non-VPN physical network via OH_NetConn APIs. */
PhysicalNetInfo FindBestPhysicalNet();

/** Binds sockFd directly to the active non-VPN physical network using OH_NetConn_BindSocket. */
int32_t ProtectSocketFd(int32_t sockFd);

/** Updates cached physical network handle only when confirmed non-VPN & available. */
void UpdateCachedPhysicalNet(int32_t netId, bool available);

/** Clears cached physical network handle prior to core network-change reset. */
void InvalidateCachedPhysicalNet();

/** Returns a sanitized JSON string describing current physical network availability & bind readiness. */
std::string ProbePhysicalNetJson();

}  // namespace linkflow

extern "C" int32_t LinkFlowProtectSocketCallback(int32_t sockFd);

#endif  // LINKFLOW_NET_PROTECTOR_H
