package engine

import (
	"os"
	"strconv"
	"strings"
)

// ParseProcNetDev extracts kernel byte, packet, error, and drop counters for ifaceName
// from Linux/OpenHarmony /proc/net/dev text.
func ParseProcNetDev(content string, ifaceName string) (RuntimeTrafficStats, bool) {
	target := strings.TrimSpace(ifaceName)
	if target == "" {
		return RuntimeTrafficStats{}, false
	}

	lines := strings.Split(content, "\n")
	for _, rawLine := range lines {
		colonIdx := strings.IndexByte(rawLine, ':')
		if colonIdx <= 0 {
			continue
		}
		name := strings.TrimSpace(rawLine[:colonIdx])
		if name != target {
			continue
		}
		fields := strings.Fields(rawLine[colonIdx+1:])
		if len(fields) < 12 {
			continue
		}
		rxBytes, err0 := strconv.ParseUint(fields[0], 10, 64)
		rxPkts, err1 := strconv.ParseUint(fields[1], 10, 64)
		rxErrs, err2 := strconv.ParseUint(fields[2], 10, 64)
		rxDrops, err3 := strconv.ParseUint(fields[3], 10, 64)
		txBytes, err8 := strconv.ParseUint(fields[8], 10, 64)
		txPkts, err9 := strconv.ParseUint(fields[9], 10, 64)
		txErrs, err10 := strconv.ParseUint(fields[10], 10, 64)
		txDrops, err11 := strconv.ParseUint(fields[11], 10, 64)
		if err0 != nil || err1 != nil || err2 != nil || err3 != nil ||
			err8 != nil || err9 != nil || err10 != nil || err11 != nil {
			continue
		}
		return RuntimeTrafficStats{
			TunInterface: target,
			RxBytes:      rxBytes,
			TxBytes:      txBytes,
			RxPackets:    rxPkts,
			TxPackets:    txPkts,
			RxErrors:     rxErrs,
			TxErrors:     txErrs,
			RxDrops:      rxDrops,
			TxDrops:      txDrops,
		}, true
	}
	return RuntimeTrafficStats{}, false
}

// ReadProcNetDevStats queries live kernel counters for ifaceName on Linux/HarmonyOS.
func ReadProcNetDevStats(ifaceName string) (RuntimeTrafficStats, bool) {
	if strings.TrimSpace(ifaceName) == "" {
		return RuntimeTrafficStats{}, false
	}
	raw, err := os.ReadFile("/proc/net/dev")
	if err != nil {
		return RuntimeTrafficStats{}, false
	}
	return ParseProcNetDev(string(raw), ifaceName)
}

// CountOpenFds returns the number of open file descriptors in /proc/self/fd, or -1 if unavailable.
func CountOpenFds() int {
	entries, err := os.ReadDir("/proc/self/fd")
	if err != nil {
		return -1
	}
	return len(entries)
}

// ParseProcStatusVmRss parses the VmRSS line (in kB) from /proc/self/status and returns bytes.
func ParseProcStatusVmRss(content string) uint64 {
	lines := strings.Split(content, "\n")
	for _, line := range lines {
		if !strings.HasPrefix(line, "VmRSS:") {
			continue
		}
		fields := strings.Fields(line[len("VmRSS:"):])
		if len(fields) == 0 {
			return 0
		}
		kb, err := strconv.ParseUint(fields[0], 10, 64)
		if err != nil {
			return 0
		}
		return kb * 1024
	}
	return 0
}

// ReadProcessRssBytes returns the current process resident set size in bytes, or 0 if unavailable.
func ReadProcessRssBytes() uint64 {
	raw, err := os.ReadFile("/proc/self/status")
	if err != nil {
		return 0
	}
	return ParseProcStatusVmRss(string(raw))
}
