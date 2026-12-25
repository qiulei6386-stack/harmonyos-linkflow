#include "singbox_loader.h"

#include <dlfcn.h>
#include <hilog/log.h>

#include <atomic>
#include <mutex>
#include <sstream>

#include "include/linkflow_singbox.h"
#include "net_protector.h"

namespace linkflow {
namespace {

constexpr unsigned int kLogDomain = 0xD001;
constexpr const char* kLogTag = "LinkFlowNapiCore";

using FnVersion = const char* (*)();
using FnRegisterProtector = void (*)(LF_ProtectSocketFn);
using FnRegisterExit = void (*)(LF_CoreExitFn);
using FnCheckConfig = char* (*)(const char*);
using FnStart = char* (*)(int32_t, const char*, const char*, const char*, int32_t);
using FnStop = char* (*)();
using FnNotifyNet = char* (*)(const char*, int32_t, int32_t);
using FnUpdatePower = char* (*)(const char*);
using FnGetJson = char* (*)();
using FnFreeString = void (*)(char*);

struct CoreSymbols {
  void* handle = nullptr;
  bool attempted = false;
  bool loaded = false;
  std::string loadError;

  FnVersion version = nullptr;
  FnRegisterProtector registerProtector = nullptr;
  FnCheckConfig checkConfig = nullptr;
  FnStart start = nullptr;
  FnStop stop = nullptr;
  FnNotifyNet notifyNet = nullptr;
  FnUpdatePower updatePower = nullptr;
  decltype(&LF_RequestMemoryRelief) requestRelief = nullptr;
  FnGetJson getStatus = nullptr;
  FnGetJson getMetrics = nullptr;
  FnFreeString freeString = nullptr;
};

std::mutex g_loaderMutex;
CoreSymbols g_core;
std::atomic<CoreExitHandler> g_exitHandler{nullptr};

// Runs on a core thread. Never takes g_loaderMutex: the ArkTS thread may hold it while waiting for the core.
void OnCoreExit(int64_t sessionId) {
  CoreExitHandler handler = g_exitHandler.load(std::memory_order_acquire);
  if (handler != nullptr) {
    handler(sessionId);
  }
}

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

std::string BuildUnavailableJson(const std::string& errorCode, const std::string& msg) {
  std::ostringstream out;
  out << "{"
      << "\"ok\":false,"
      << "\"loaded\":false,"
      << "\"running\":false,"
      << "\"tunFd\":-1,"
      << "\"errorCode\":\"" << EscapeJson(errorCode) << "\","
      << "\"errorMessage\":\"" << EscapeJson(msg) << "\""
      << "}";
  return out.str();
}

void EnsureLoadedLocked() {
  if (g_core.loaded) {
    return;
  }

  g_core.attempted = true;
  dlerror();
  void* handle = dlopen("libsingbox.so", RTLD_NOW | RTLD_LOCAL);
  if (handle == nullptr) {
    const char* err = dlerror();
    g_core.loadError = err != nullptr ? err : "dlopen(libsingbox.so) returned nullptr";
    OH_LOG_Print(LOG_APP, LOG_WARN, kLogDomain, kLogTag,
                 "libsingbox.so not loaded: %{public}s", g_core.loadError.c_str());
    return;
  }

  auto resolve = [handle](const char* sym) -> void* {
    dlerror();
    return dlsym(handle, sym);
  };

  g_core.version = reinterpret_cast<FnVersion>(resolve("LF_Version"));
  g_core.registerProtector = reinterpret_cast<FnRegisterProtector>(resolve("LF_RegisterProtector"));
  g_core.checkConfig = reinterpret_cast<FnCheckConfig>(resolve("LF_CheckConfig"));
  g_core.start = reinterpret_cast<FnStart>(resolve("LF_Start"));
  g_core.stop = reinterpret_cast<FnStop>(resolve("LF_Stop"));
  g_core.notifyNet = reinterpret_cast<FnNotifyNet>(resolve("LF_NotifyNetworkChange"));
  g_core.updatePower = reinterpret_cast<FnUpdatePower>(resolve("LF_UpdatePowerMode"));
  g_core.getStatus = reinterpret_cast<FnGetJson>(resolve("LF_GetStatusJSON"));
  g_core.getMetrics = reinterpret_cast<FnGetJson>(resolve("LF_GetMetricsJSON"));
  g_core.freeString = reinterpret_cast<FnFreeString>(resolve("LF_FreeString"));

  if (!g_core.version || !g_core.registerProtector || !g_core.checkConfig ||
      !g_core.start || !g_core.stop || !g_core.notifyNet || !g_core.updatePower ||
      !g_core.getStatus || !g_core.getMetrics || !g_core.freeString) {
    g_core.loadError = "libsingbox.so loaded but missing required LF_* C-ABI symbol(s)";
    dlclose(handle);
    g_core.handle = nullptr;
    OH_LOG_Print(LOG_APP, LOG_ERROR, kLogDomain, kLogTag, "%{public}s", g_core.loadError.c_str());
    return;
  }

  g_core.requestRelief = reinterpret_cast<decltype(g_core.requestRelief)>(resolve("LF_RequestMemoryRelief"));
  g_core.handle = handle;
  g_core.loaded = true;
  g_core.loadError.clear();
  g_core.registerProtector(LinkFlowProtectSocketCallback);
  // Optional: a core built before this symbol existed still runs, only without the exit event.
  auto registerExit = reinterpret_cast<FnRegisterExit>(resolve("LF_RegisterExitCallback"));
  if (registerExit != nullptr) {
    registerExit(OnCoreExit);
  }
  OH_LOG_Print(LOG_APP, LOG_INFO, kLogDomain, kLogTag,
               "libsingbox.so dlopen + TLSDESC verification OK: %{public}s",
               g_core.version());
}

std::string ConsumeOwnedJson(char* raw) {
  if (raw == nullptr) {
    return BuildUnavailableJson("CORE_NULL_RESULT", "libsingbox C-ABI returned NULL string");
  }
  std::string out(raw);
  if (g_core.freeString != nullptr) {
    g_core.freeString(raw);
  }
  return out;
}

}  // namespace

void SetCoreExitHandler(CoreExitHandler handler) {
  g_exitHandler.store(handler, std::memory_order_release);
}

std::string ProbeCoreLibraryJson() {
  std::lock_guard<std::mutex> lock(g_loaderMutex);
  EnsureLoadedLocked();
  if (!g_core.loaded) {
    return BuildUnavailableJson(
        "CORE_LIBRARY_UNAVAILABLE",
        g_core.loadError.empty() ? "libsingbox.so unavailable" : g_core.loadError);
  }
  std::string ver = g_core.version != nullptr ? g_core.version() : "unknown";
  std::string status = ConsumeOwnedJson(g_core.getStatus());
  std::ostringstream out;
  out << "{"
      << "\"ok\":true,"
      << "\"loaded\":true,"
      << "\"version\":\"" << EscapeJson(ver) << "\","
      << "\"status\":" << status
      << "}";
  return out.str();
}

std::string CheckConfigJson(const std::string& configJson) {
  std::lock_guard<std::mutex> lock(g_loaderMutex);
  EnsureLoadedLocked();
  if (!g_core.loaded) {
    return BuildUnavailableJson("CORE_LIBRARY_UNAVAILABLE", g_core.loadError);
  }
  return ConsumeOwnedJson(g_core.checkConfig(configJson.c_str()));
}

std::string StartCoreJson(
    int32_t tunFd,
    const std::string& configJson,
    const std::string& workDir,
    const std::string& cacheDir,
    int32_t memLimitMb) {
  if (tunFd < 0) {
    return BuildUnavailableJson("ERR_INVALID_TUN_FD", "Refusing to start core with negative tunFd");
  }
  std::lock_guard<std::mutex> lock(g_loaderMutex);
  EnsureLoadedLocked();
  if (!g_core.loaded) {
    return BuildUnavailableJson("CORE_LIBRARY_UNAVAILABLE", g_core.loadError);
  }
  return ConsumeOwnedJson(g_core.start(
      tunFd,
      configJson.c_str(),
      workDir.c_str(),
      cacheDir.c_str(),
      memLimitMb));
}

std::string StopCoreJson() {
  std::lock_guard<std::mutex> lock(g_loaderMutex);
  if (!g_core.loaded) {
    return "{\"ok\":true,\"loaded\":false,\"running\":false,\"tunFd\":-1,\"detail\":\"libsingbox.so was not loaded\"}";
  }
  return ConsumeOwnedJson(g_core.stop());
}

std::string NotifyNetworkChangeJson(const std::string& netType, int32_t netId, bool available) {
  // Which nodes may be used says nothing of the network, and is said before the core starts.
  const bool aboutNodes = netType.rfind("NODES|", 0) == 0;
  if (netType == "RESET") {
    InvalidateCachedPhysicalNet();
  } else if (!aboutNodes) {
    UpdateCachedPhysicalNet(netId, available);
  }
  std::lock_guard<std::mutex> lock(g_loaderMutex);
  if (aboutNodes) {
    EnsureLoadedLocked();
  }
  if (!g_core.loaded) {
    return BuildUnavailableJson("CORE_LIBRARY_UNAVAILABLE", g_core.loadError);
  }
  return ConsumeOwnedJson(g_core.notifyNet(netType.c_str(), netId, available ? 1 : 0));
}

bool RequestMemoryRelief(int64_t sessionId) {
  std::unique_lock<std::mutex> lock(g_loaderMutex, std::try_to_lock);
  return lock.owns_lock() && g_core.loaded && g_core.requestRelief &&
         sessionId > 0 && g_core.requestRelief(sessionId) == 1;
}

std::string UpdatePowerModeJson(const std::string& powerMode) {
  std::lock_guard<std::mutex> lock(g_loaderMutex);
  if (!g_core.loaded) {
    return BuildUnavailableJson("CORE_LIBRARY_UNAVAILABLE", g_core.loadError);
  }
  return ConsumeOwnedJson(g_core.updatePower(powerMode.c_str()));
}

std::string GetCoreStatusJson() {
  std::lock_guard<std::mutex> lock(g_loaderMutex);
  if (!g_core.loaded) {
    return BuildUnavailableJson("CORE_LIBRARY_UNAVAILABLE", g_core.loadError);
  }
  return ConsumeOwnedJson(g_core.getStatus());
}

std::string GetCoreMetricsJson() {
  std::lock_guard<std::mutex> lock(g_loaderMutex);
  if (!g_core.loaded) {
    return BuildUnavailableJson("CORE_LIBRARY_UNAVAILABLE", g_core.loadError);
  }
  return ConsumeOwnedJson(g_core.getMetrics());
}

}  // namespace linkflow
