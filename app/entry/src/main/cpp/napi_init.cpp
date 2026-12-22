#include <napi/native_api.h>

#include <cstdint>
#include <mutex>
#include <new>
#include <string>

#include "net_protector.h"
#include "singbox_loader.h"

namespace {

std::string ReadStringArg(napi_env env, napi_value val) {
  size_t len = 0;
  if (napi_get_value_string_utf8(env, val, nullptr, 0, &len) != napi_ok) {
    return "";
  }
  std::string out(len, '\0');
  size_t copied = 0;
  if (len > 0) {
    napi_get_value_string_utf8(env, val, &out[0], len + 1, &copied);
  }
  return out;
}

napi_value CreateStringResult(napi_env env, const std::string& s) {
  napi_value result = nullptr;
  napi_create_string_utf8(env, s.c_str(), s.size(), &result);
  return result;
}

napi_value ProbeCoreLibrary(napi_env env, napi_callback_info /*info*/) {
  return CreateStringResult(env, linkflow::ProbeCoreLibraryJson());
}

napi_value ProbePhysicalNet(napi_env env, napi_callback_info /*info*/) {
  return CreateStringResult(env, linkflow::ProbePhysicalNetJson());
}

napi_value CheckConfig(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value args[1] = {nullptr};
  napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
  if (argc < 1) {
    return CreateStringResult(env, "{\"valid\":false,\"errors\":[\"Missing configJson argument\"]}");
  }
  return CreateStringResult(env, linkflow::CheckConfigJson(ReadStringArg(env, args[0])));
}

napi_value StartCore(napi_env env, napi_callback_info info) {
  size_t argc = 5;
  napi_value args[5] = {nullptr};
  napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
  if (argc < 5) {
    return CreateStringResult(env, "{\"ok\":false,\"errorCode\":\"ERR_INVALID_ARGS\"}");
  }
  int32_t tunFd = -1;
  int32_t memLimitMb = 40;
  napi_get_value_int32(env, args[0], &tunFd);
  std::string configJson = ReadStringArg(env, args[1]);
  std::string workDir = ReadStringArg(env, args[2]);
  std::string cacheDir = ReadStringArg(env, args[3]);
  napi_get_value_int32(env, args[4], &memLimitMb);
  return CreateStringResult(
      env, linkflow::StartCoreJson(tunFd, configJson, workDir, cacheDir, memLimitMb));
}

napi_value StopCore(napi_env env, napi_callback_info /*info*/) {
  return CreateStringResult(env, linkflow::StopCoreJson());
}

napi_value NotifyNetworkChange(napi_env env, napi_callback_info info) {
  size_t argc = 3;
  napi_value args[3] = {nullptr};
  napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
  if (argc < 3) {
    return CreateStringResult(env, "{\"ok\":false,\"errorCode\":\"ERR_INVALID_ARGS\"}");
  }
  std::string netType = ReadStringArg(env, args[0]);
  int32_t netId = 0;
  bool available = false;
  napi_get_value_int32(env, args[1], &netId);
  napi_get_value_bool(env, args[2], &available);
  return CreateStringResult(env, linkflow::NotifyNetworkChangeJson(netType, netId, available));
}

napi_value RequestMemoryRelief(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value arg = nullptr;
  int64_t id = 0;
  double exact = 0;
  bool accepted = napi_get_cb_info(env, info, &argc, &arg, nullptr, nullptr) == napi_ok && argc == 1 &&
                  napi_get_value_double(env, arg, &exact) == napi_ok && exact > 0 && exact <= 9007199254740991.0 &&
                  napi_get_value_int64(env, arg, &id) == napi_ok && static_cast<double>(id) == exact &&
                  linkflow::RequestMemoryRelief(id);
  napi_value result = nullptr;
  napi_get_boolean(env, accepted, &result);
  return result;
}

napi_value UpdatePowerMode(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value args[1] = {nullptr};
  napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
  if (argc < 1) {
    return CreateStringResult(env, "{\"ok\":false,\"errorCode\":\"ERR_INVALID_ARGS\"}");
  }
  return CreateStringResult(env, linkflow::UpdatePowerModeJson(ReadStringArg(env, args[0])));
}

napi_value GetCoreStatus(napi_env env, napi_callback_info /*info*/) {
  return CreateStringResult(env, linkflow::GetCoreStatusJson());
}

napi_value GetCoreMetrics(napi_env env, napi_callback_info /*info*/) {
  return CreateStringResult(env, linkflow::GetCoreMetricsJson());
}

// The one ArkTS listener for a session that ended by itself. The core reports on its own thread; the
// thread-safe function carries only the session number to the ArkTS thread that registered it.
std::mutex g_exitMutex;
napi_threadsafe_function g_exitListener = nullptr;

void ForwardCoreExit(int64_t sessionId) {
  std::lock_guard<std::mutex> lock(g_exitMutex);
  if (g_exitListener == nullptr) {
    return;
  }
  auto* payload = new (std::nothrow) int64_t(sessionId);
  if (payload != nullptr &&
      napi_call_threadsafe_function(g_exitListener, payload, napi_tsfn_nonblocking) != napi_ok) {
    delete payload;
  }
}

void CallCoreExitListener(napi_env env, napi_value listener, void* /*context*/, void* data) {
  auto* payload = static_cast<int64_t*>(data);
  if (env != nullptr && listener != nullptr && payload != nullptr) {
    napi_value self = nullptr;
    napi_value arg = nullptr;
    if (napi_get_undefined(env, &self) == napi_ok && napi_create_int64(env, *payload, &arg) == napi_ok) {
      napi_call_function(env, self, listener, 1, &arg, nullptr);
    }
  }
  delete payload;
}

// setCoreExitListener(listener | null): replaces the listener. Returns whether one is installed.
napi_value SetCoreExitListener(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value args[1] = {nullptr};
  napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
  napi_valuetype type = napi_undefined;
  if (argc >= 1) {
    napi_typeof(env, args[0], &type);
  }
  napi_threadsafe_function next = nullptr;
  if (type == napi_function) {
    napi_value name = nullptr;
    napi_create_string_utf8(env, "linkflow_core_exit", NAPI_AUTO_LENGTH, &name);
    if (napi_create_threadsafe_function(env, args[0], nullptr, name, 0, 1, nullptr, nullptr, nullptr,
                                        CallCoreExitListener, &next) != napi_ok) {
      next = nullptr;
    }
  }
  napi_threadsafe_function previous = nullptr;
  {
    std::lock_guard<std::mutex> lock(g_exitMutex);
    previous = g_exitListener;
    g_exitListener = next;
  }
  if (previous != nullptr) {
    // Events still queued for the old listener are dropped with it.
    napi_release_threadsafe_function(previous, napi_tsfn_abort);
  }
  napi_value result = nullptr;
  napi_get_boolean(env, next != nullptr, &result);
  return result;
}

}  // namespace

EXTERN_C_START
static napi_value Init(napi_env env, napi_value exports) {
  linkflow::SetCoreExitHandler(ForwardCoreExit);
  napi_property_descriptor desc[] = {
      {"probeCoreLibrary", nullptr, ProbeCoreLibrary, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"probePhysicalNet", nullptr, ProbePhysicalNet, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"checkConfig", nullptr, CheckConfig, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"startCore", nullptr, StartCore, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"stopCore", nullptr, StopCore, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"notifyNetworkChange", nullptr, NotifyNetworkChange, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"requestMemoryRelief", nullptr, RequestMemoryRelief, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"updatePowerMode", nullptr, UpdatePowerMode, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"getCoreStatus", nullptr, GetCoreStatus, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"getCoreMetrics", nullptr, GetCoreMetrics, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"setCoreExitListener", nullptr, SetCoreExitListener, nullptr, nullptr, nullptr, napi_default, nullptr},
  };
  napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc);
  return exports;
}
EXTERN_C_END

static napi_module linkflowNapiModule = {
    .nm_version = 1,
    .nm_flags = 0,
    .nm_filename = nullptr,
    .nm_register_func = Init,
    .nm_modname = "linkflow_napi",
    .nm_priv = nullptr,
    .reserved = {nullptr},
};

extern "C" __attribute__((constructor)) void RegisterLinkFlowNapiModule(void) {
  napi_module_register(&linkflowNapiModule);
}
