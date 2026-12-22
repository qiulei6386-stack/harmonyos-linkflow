#ifndef LINKFLOW_SINGBOX_ABI_H
#define LINKFLOW_SINGBOX_ABI_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/**
 * Callback invoked by the Go sing-box engine before dialing an outbound socket.
 * Must bind sock_fd to an active non-VPN physical network via OH_NetConn_BindSocket
 * so tunnel traffic never loops back into the TUN device.
 *
 * Returns 0 on success, or a non-zero HarmonyOS/errno error code on failure.
 */
typedef int32_t (*LF_ProtectSocketFn)(int32_t sock_fd);

/**
 * Told once, on a core thread, when a running session's packet loop ended by itself (never for LF_Stop).
 * Must return promptly and must not call back into LF_* functions.
 */
typedef void (*LF_CoreExitFn)(int64_t session_id);

/** Static version & license identifier string (do NOT pass to LF_FreeString). */
const char* LF_Version(void);

/** Registers or clears (NULL) the platform socket-protection callback. */
void LF_RegisterProtector(LF_ProtectSocketFn fn);

/** Registers or clears (NULL) the session-exit callback. Optional: older cores do not export it. */
void LF_RegisterExitCallback(LF_CoreExitFn fn);

/** Validates sing-box JSON config & anti-loopback DNS/TUN invariants. Caller frees result via LF_FreeString. */
char* LF_CheckConfig(const char* config_json);

/**
 * Starts the sing-box core bound to the HarmonyOS TUN file descriptor.
 * Note: The core duplicates tun_fd internally and does NOT fake success.
 * Caller must free returned JSON string via LF_FreeString.
 */
char* LF_Start(
    int32_t tun_fd,
    const char* config_json,
    const char* work_dir,
    const char* cache_dir,
    int32_t mem_limit_mb
);

/** Stops the running sing-box core cleanly and releases memory. Caller frees returned JSON string. */
char* LF_Stop(void);

/** Event-driven physical network switch/availability notification from NetConnection. Caller frees returned JSON. */
char* LF_NotifyNetworkChange(const char* net_type, int32_t net_id, int32_t available);

/** Updates Go GC / GOMEMLIMIT power profile ("normal" | "power_save" | "screen_off"). Caller frees returned JSON. */
char* LF_UpdatePowerMode(const char* power_mode);

/** Optional. Returns 1 when an asynchronous idle memory check was scheduled. */
int32_t LF_RequestMemoryRelief(int64_t session_id);

/** Returns sanitized JSON status snapshot. Caller frees returned string via LF_FreeString. */
char* LF_GetStatusJSON(void);

/** Returns sanitized Stage 2/3 telemetry metrics JSON. Caller frees returned string via LF_FreeString. */
char* LF_GetMetricsJSON(void);

/** Releases a heap string allocated by LF_* C-ABI functions. Safe to call with NULL. */
void LF_FreeString(char* ptr);

#ifdef __cplusplus
}
#endif

#endif /* LINKFLOW_SINGBOX_ABI_H */
