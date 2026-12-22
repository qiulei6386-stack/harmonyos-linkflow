package main

/*
#include <stdint.h>
#include <stdlib.h>

typedef int32_t (*LF_ProtectSocketFn)(int32_t sock_fd);
typedef void (*LF_CoreExitFn)(int64_t session_id);

static int32_t lf_invoke_protector(LF_ProtectSocketFn fn, int32_t fd) {
    if (fn == NULL) {
        return -1;
    }
    return fn(fd);
}

static void lf_invoke_exit(LF_CoreExitFn fn, int64_t session_id) {
    if (fn != NULL) {
        fn(session_id);
    }
}
*/
import "C"

import (
	"encoding/json"
	"unsafe"

	"linkflow.local/core/pkg/engine"
)

func toCJSON(v any) *C.char {
	data, err := json.Marshal(v)
	if err != nil {
		fallback := `{"ok":false,"errorCode":"ERR_MARSHAL","errorMessage":"json marshal failed"}`
		return C.CString(fallback)
	}
	return C.CString(string(data))
}

//export LF_Version
func LF_Version() *C.char {
	// Static string literal managed cleanly via cached pointer to avoid caller free issues.
	return versionCStr
}

var versionCStr = C.CString(engine.VersionBanner())

//export LF_RegisterProtector
func LF_RegisterProtector(fn C.LF_ProtectSocketFn) {
	if fn == nil {
		engine.SetSocketProtector(nil)
		return
	}
	captured := fn
	engine.SetSocketProtector(func(fd int) int32 {
		return int32(C.lf_invoke_protector(captured, C.int32_t(fd)))
	})
}

//export LF_RegisterExitCallback
func LF_RegisterExitCallback(fn C.LF_CoreExitFn) {
	if fn == nil {
		engine.DefaultController().SetSessionExitObserver(nil)
		return
	}
	captured := fn
	engine.DefaultController().SetSessionExitObserver(func(sessionID uint64) {
		C.lf_invoke_exit(captured, C.int64_t(sessionID))
	})
}

//export LF_CheckConfig
func LF_CheckConfig(configJSON *C.char) *C.char {
	if configJSON == nil {
		return toCJSON(engine.ConfigValidationReport{
			Valid:  false,
			Errors: []string{"config_json pointer is NULL"},
		})
	}
	report := engine.DefaultController().CheckConfig(C.GoString(configJSON))
	return toCJSON(report)
}

//export LF_Start
func LF_Start(
	tunFd C.int32_t,
	configJSON *C.char,
	workDir *C.char,
	cacheDir *C.char,
	memLimitMB C.int32_t,
) *C.char {
	var cfg, wdir, cdir string
	if configJSON != nil {
		cfg = C.GoString(configJSON)
	}
	if workDir != nil {
		wdir = C.GoString(workDir)
	}
	if cacheDir != nil {
		cdir = C.GoString(cacheDir)
	}
	res := engine.DefaultController().Start(engine.StartParams{
		TunFd:      int(tunFd),
		ConfigJSON: cfg,
		WorkDir:    wdir,
		CacheDir:   cdir,
		MemLimitMB: int(memLimitMB),
	})
	return toCJSON(res)
}

//export LF_Stop
func LF_Stop() *C.char {
	return toCJSON(engine.DefaultController().Stop())
}

//export LF_NotifyNetworkChange
func LF_NotifyNetworkChange(netType *C.char, netID C.int32_t, available C.int32_t) *C.char {
	nt := ""
	if netType != nil {
		nt = C.GoString(netType)
	}
	res := engine.DefaultController().NotifyNetworkChange(nt, int(netID), available != 0)
	return toCJSON(res)
}

//export LF_RequestMemoryRelief
func LF_RequestMemoryRelief(sessionID C.int64_t) C.int32_t {
	if sessionID > 0 && engine.DefaultController().RequestMemoryRelief(uint64(sessionID)) {
		return 1
	}
	return 0
}

//export LF_UpdatePowerMode
func LF_UpdatePowerMode(powerMode *C.char) *C.char {
	pm := ""
	if powerMode != nil {
		pm = C.GoString(powerMode)
	}
	return toCJSON(engine.DefaultController().UpdatePowerMode(pm))
}

//export LF_GetStatusJSON
func LF_GetStatusJSON() *C.char {
	return toCJSON(engine.DefaultController().Status())
}

//export LF_GetMetricsJSON
func LF_GetMetricsJSON() *C.char {
	return toCJSON(engine.DefaultController().Metrics())
}

//export LF_FreeString
func LF_FreeString(ptr *C.char) {
	if ptr != nil && ptr != versionCStr {
		C.free(unsafe.Pointer(ptr))
	}
}

func main() {}
