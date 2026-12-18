#include "net_protector.h"

#include <hilog/log.h>
#include <network/netmanager/net_connection.h>
#include <network/netmanager/net_connection_type.h>

#include <sstream>

namespace linkflow {
namespace {

constexpr unsigned int kLogDomain = 0xD001;
constexpr const char* kLogTag = "LinkFlowNapiNet";

std::string EscapeJson(const std::string& input) {
  std::ostringstream out;
  for (char ch : input) {
    switch (ch) {
      case '"':
        out << "\\\"";
        break;
      case '\\':
        out << "\\\\";
        break;
      case '\n':
        out << "\\n";
        break;
      case '\r':
        out << "\\r";
        break;
      case '\t':
        out << "\\t";
        break;
      default:
        out << ch;
        break;
    }
  }
  return out.str();
}

bool HasNetCapability(const NetConn_NetCapabilities& caps, NetConn_NetCap target) {
  for (int32_t i = 0; i < caps.netCapsSize && i < NETCONN_MAX_CAP_SIZE; ++i) {
    if (caps.netCaps[i] == target) {
      return true;
    }
  }
  return false;
}

bool HasBearer(const NetConn_NetCapabilities& caps, NetConn_NetBearerType target) {
  for (int32_t i = 0; i < caps.bearerTypesSize && i < NETCONN_MAX_BEARER_TYPE_SIZE; ++i) {
    if (caps.bearerTypes[i] == target) {
      return true;
    }
  }
  return false;
}

std::string PrimaryBearerLabel(const NetConn_NetCapabilities& caps) {
  if (HasBearer(caps, NETCONN_BEARER_ETHERNET)) {
    return "ETHERNET";
  }
  if (HasBearer(caps, NETCONN_BEARER_WIFI)) {
    return "WIFI";
  }
  if (HasBearer(caps, NETCONN_BEARER_CELLULAR)) {
    return "CELLULAR";
  }
  if (HasBearer(caps, NETCONN_BEARER_BLUETOOTH)) {
    return "BLUETOOTH";
  }
  return "OTHER";
}

int32_t ScorePhysicalCandidate(const NetConn_NetCapabilities& caps) {
  if (HasBearer(caps, NETCONN_BEARER_VPN)) {
    return -1;
  }
  if (!HasNetCapability(caps, NETCONN_NET_CAPABILITY_NOT_VPN) ||
      !HasNetCapability(caps, NETCONN_NET_CAPABILITY_INTERNET)) {
    return -1;
  }
  int32_t score = 0;
  if (HasNetCapability(caps, NETCONN_NET_CAPABILITY_VALIDATED)) {
    score += 100;
  }
  if (HasBearer(caps, NETCONN_BEARER_ETHERNET)) {
    score += 30;
  } else if (HasBearer(caps, NETCONN_BEARER_WIFI)) {
    score += 20;
  } else if (HasBearer(caps, NETCONN_BEARER_CELLULAR)) {
    score += 10;
  }
  return score;
}

}  // namespace

PhysicalNetInfo FindBestPhysicalNet() {
  PhysicalNetInfo best;
  NetConn_NetHandleList list{};
  int32_t rc = OH_NetConn_GetAllNets(&list);
  if (rc == 0) {
    int32_t bestScore = -1;
    for (int32_t i = 0; i < list.netHandleListSize && i < NETCONN_MAX_NET_SIZE; ++i) {
      NetConn_NetCapabilities caps{};
      int32_t capRc = OH_NetConn_GetNetCapabilities(&list.netHandles[i], &caps);
      if (capRc != 0) {
        continue;
      }
      int32_t score = ScorePhysicalCandidate(caps);
      if (score > bestScore) {
        bestScore = score;
        best.found = true;
        best.netId = list.netHandles[i].netId;
        best.bearer = PrimaryBearerLabel(caps);
        best.validated = HasNetCapability(caps, NETCONN_NET_CAPABILITY_VALIDATED);
        best.errorCode = 0;
        best.message = "Physical non-VPN network discovered via OH_NetConn_GetAllNets";
      }
    }
    if (best.found) {
      return best;
    }
  } else {
    best.errorCode = rc;
    best.message = "OH_NetConn_GetAllNets failed";
  }

  // Fallback check via OH_NetConn_GetDefaultNet (system excludes VPN by API contract)
  NetConn_NetHandle defHandle{};
  int32_t defRc = OH_NetConn_GetDefaultNet(&defHandle);
  if (defRc == 0 && defHandle.netId > 0) {
    NetConn_NetCapabilities defCaps{};
    if (OH_NetConn_GetNetCapabilities(&defHandle, &defCaps) == 0 &&
        !HasBearer(defCaps, NETCONN_BEARER_VPN)) {
      best.found = true;
      best.netId = defHandle.netId;
      best.bearer = PrimaryBearerLabel(defCaps);
      best.validated = HasNetCapability(defCaps, NETCONN_NET_CAPABILITY_VALIDATED);
      best.errorCode = 0;
      best.message = "Physical non-VPN network discovered via OH_NetConn_GetDefaultNet";
      return best;
    }
  } else if (best.errorCode == 0) {
    best.errorCode = defRc;
    best.message = "No active non-VPN physical network available";
  }

  return best;
}

int32_t ProtectSocketFd(int32_t sockFd) {
  if (sockFd < 0) {
    return -1;
  }
  PhysicalNetInfo physical = FindBestPhysicalNet();
  if (!physical.found || physical.netId <= 0) {
    OH_LOG_Print(LOG_APP, LOG_WARN, kLogDomain, kLogTag,
                 "ProtectSocketFd(%d): no physical net available (err=%d)",
                 sockFd, physical.errorCode);
    return physical.errorCode != 0 ? physical.errorCode : -1101;
  }
  NetConn_NetHandle target{};
  target.netId = physical.netId;
  int32_t bindRc = OH_NetConn_BindSocket(sockFd, &target);
  if (bindRc != 0) {
    OH_LOG_Print(LOG_APP, LOG_WARN, kLogDomain, kLogTag,
                 "OH_NetConn_BindSocket(fd=%d, netId=%d) failed rc=%d",
                 sockFd, target.netId, bindRc);
  }
  return bindRc;
}

std::string ProbePhysicalNetJson() {
  PhysicalNetInfo info = FindBestPhysicalNet();
  std::ostringstream out;
  out << "{"
      << "\"ok\":" << (info.found ? "true" : "false") << ","
      << "\"netId\":" << info.netId << ","
      << "\"bearer\":\"" << EscapeJson(info.bearer) << "\","
      << "\"validated\":" << (info.validated ? "true" : "false") << ","
      << "\"errorCode\":" << info.errorCode << ","
      << "\"message\":\"" << EscapeJson(info.message) << "\""
      << "}";
  return out.str();
}

}  // namespace linkflow

extern "C" int32_t LinkFlowProtectSocketCallback(int32_t sockFd) {
  return linkflow::ProtectSocketFd(sockFd);
}
