package main

import "C"
import (
	"encoding/json"
	"sync"
	"unsafe"
)

// Execute at most once per process even if the UI invokes the bridge repeatedly.
// The original toolchain can leave up to twelve sockets open until process exit.
var once sync.Once
var encoded []byte

func main() {}

//export LinkFlowFdTest
func LinkFlowFdTest(out *C.char, outSize C.int) (written C.int) {
	if out == nil || outSize <= 0 {
		return -1
	}
	*out = 0
	defer func() {
		if recover() != nil {
			*out = 0
			written = -3
		}
	}()
	once.Do(func() { encoded, _ = json.Marshal(run()) })
	if len(encoded) == 0 {
		return -3
	}
	if int(outSize) <= len(encoded) {
		return -2
	}
	dest := unsafe.Slice((*byte)(unsafe.Pointer(out)), len(encoded)+1)
	copy(dest, encoded)
	dest[len(encoded)] = 0
	return C.int(len(encoded))
}
