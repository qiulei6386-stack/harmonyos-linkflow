#include <napi/native_api.h>

#include <cstdint>
#include <dlfcn.h>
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
  static void* mod = dlopen("libfdtest.so", RTLD_NOW|RTLD_LOCAL);
  if(!mod) return CreateStringResult(env,"dlopen");
  auto fn = reinterpret_cast<int (*)(char*,int)>(dlsym(mod, "LinkFlowFdTest"));
  if(!fn) return CreateStringResult(env,"symbol");
  char out[2048] = {};
  int n = fn(out, sizeof(out));
  return CreateStringResult(env, n>0 && n<sizeof(out) ? std::string(out,n) : "size");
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

}  // namespace

EXTERN_C_START
static napi_value Init(napi_env env, napi_value exports) {
  napi_property_descriptor desc[] = {
      {"probeCoreLibrary", nullptr, ProbeCoreLibrary, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"probePhysicalNet", nullptr, ProbePhysicalNet, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"checkConfig", nullptr, CheckConfig, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"startCore", nullptr, StartCore, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"stopCore", nullptr, StopCore, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"notifyNetworkChange", nullptr, NotifyNetworkChange, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"updatePowerMode", nullptr, UpdatePowerMode, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"getCoreStatus", nullptr, GetCoreStatus, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"getCoreMetrics", nullptr, GetCoreMetrics, nullptr, nullptr, nullptr, napi_default, nullptr},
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
