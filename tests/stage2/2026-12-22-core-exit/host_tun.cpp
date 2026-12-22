// A synthetic TUN: one end of a packet socket pair.
#include <node_api.h>
#include <sys/socket.h>
#include <unistd.h>

// The host exercise only needs an EOF and a full duplex file descriptor.
// AF_UNIX SOCK_SEQPACKET is unavailable on macOS.
#ifdef __APPLE__
static constexpr int kSocketType = SOCK_STREAM;
#else
static constexpr int kSocketType = SOCK_SEQPACKET;
#endif

static int g_pair[2] = {-1, -1};

static napi_value OpenTun(napi_env env, napi_callback_info) {
  napi_value out = nullptr;
  napi_create_int32(env, socketpair(AF_UNIX, kSocketType, 0, g_pair) == 0 ? g_pair[0] : -1, &out);
  return out;
}

// The system closes the tunnel's other end: the core's reader sees EOF.
static napi_value RevokeTun(napi_env, napi_callback_info) {
  for (int &fd : g_pair) {
    if (fd >= 0) close(fd);
    fd = -1;
  }
  return nullptr;
}

static napi_value Init(napi_env env, napi_value exports) {
  napi_property_descriptor d[] = {
      {"openTun", nullptr, OpenTun, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"revokeTun", nullptr, RevokeTun, nullptr, nullptr, nullptr, napi_default, nullptr},
  };
  napi_define_properties(env, exports, 2, d);
  return exports;
}
NAPI_MODULE(host_tun, Init)
