package engine

import (
	"bufio"
	"bytes"
	"io"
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

// FdBreakdown reports strictly numeric, sanitized file-descriptor category counts
// without exposing filesystem paths, IP addresses, or raw kernel socket inodes.
// RegularFile equals RegularAppSandbox + RegularSystem + RegularProcSys + RegularTmpMem + RegularOther
// so Round 8 diagnostics can attribute ordinary-file FD fluctuations safely without logging paths.
type FdBreakdown struct {
	Total              int `json:"total"`
	SocketTotal        int `json:"socketTotal"`
	TcpSockets         int `json:"tcpSockets"`
	UdpSockets         int `json:"udpSockets"`
	UnixSockets        int `json:"unixSockets"`
	NetlinkSockets     int `json:"netlinkSockets"`
	OtherSockets       int `json:"otherSockets"`
	Pipe               int `json:"pipe"`
	AnonInodeEventpoll int `json:"anonInodeEventpoll"`
	AnonInodeOther     int `json:"anonInodeOther"`
	DevNode            int `json:"devNode"`
	RegularFile        int `json:"regularFile"`
	RegularAppSandbox  int `json:"regularAppSandbox"`
	RegularSystem      int `json:"regularSystem"`
	RegularProcSys     int `json:"regularProcSys"`
	RegularTmpMem      int `json:"regularTmpMem"`
	RegularOther       int `json:"regularOther"`
	Other              int `json:"other"`
}

func classifyRegularFileTarget(target string, b *FdBreakdown) {
	b.RegularFile++
	if strings.HasSuffix(target, " (deleted)") ||
		strings.HasPrefix(target, "/memfd:") ||
		strings.HasPrefix(target, "/tmp/") ||
		strings.HasPrefix(target, "/dev/shm/") ||
		strings.HasPrefix(target, "/ashmem") {
		b.RegularTmpMem++
		return
	}
	if strings.HasPrefix(target, "/proc/") || strings.HasPrefix(target, "/sys/") {
		b.RegularProcSys++
		return
	}
	if strings.HasPrefix(target, "/data/storage/") ||
		strings.HasPrefix(target, "/data/app/") ||
		strings.HasPrefix(target, "/data/user/") ||
		strings.HasPrefix(target, "/data/service/el") {
		b.RegularAppSandbox++
		return
	}
	if strings.HasPrefix(target, "/system/") ||
		strings.HasPrefix(target, "/vendor/") ||
		strings.HasPrefix(target, "/apex/") ||
		strings.HasPrefix(target, "/usr/") ||
		strings.HasPrefix(target, "/etc/") ||
		strings.HasPrefix(target, "/lib/") ||
		strings.HasPrefix(target, "/lib64/") ||
		strings.HasPrefix(target, "/product/") ||
		strings.HasPrefix(target, "/sys_prod/") ||
		strings.HasPrefix(target, "/chip_prod/") {
		b.RegularSystem++
		return
	}
	b.RegularOther++
}

var socketTables = [...]struct {
	file   string
	column int
	kind   string
}{
	{"tcp", 9, "tcp"}, {"tcp6", 9, "tcp"}, {"udp", 9, "udp"}, {"udp6", 9, "udp"},
	{"unix", 6, "unix"}, {"netlink", 9, "netlink"},
}

// A live sample only needs the sockets referenced by our own FDs. Never build
// a map of every socket on the device or retain the surrounding procfs text.
// remaining < 0 is the unfiltered mode used by ParseProcNetSocketInodes.
func scanSocketTable(r io.Reader, buf []byte, col int, kind string, out map[string]string, remaining int) int {
	s := bufio.NewScanner(r)
	s.Buffer(buf, bufio.MaxScanTokenSize)
	if !s.Scan() { // header
		return remaining
	}
	for remaining != 0 && s.Scan() {
		i := 0
		for field := range bytes.FieldsSeq(s.Bytes()) {
			if i < col {
				i++
				continue
			}
			if len(field) == 1 && field[0] == '0' {
				break
			}
			seen, wanted := out[string(field)]
			if seen == "" && (remaining < 0 || wanted) {
				out[string(field)] = kind
				if remaining > 0 {
					remaining--
				}
			}
			break
		}
	}
	// Partially available tables are best effort. Unresolved sockets remain Other.
	return remaining
}

// ParseProcNetSocketInodes builds a transient in-memory map from socket inode string
// to protocol family ("tcp", "udp", "unix", "netlink"). The map is never serialized.
func ParseProcNetSocketInodes(tcp4, tcp6, udp4, udp6, unixSock, netlink string) map[string]string {
	out := make(map[string]string, 64)
	buf := make([]byte, 4096)
	for i, text := range [...]string{tcp4, tcp6, udp4, udp6, unixSock, netlink} {
		table := socketTables[i]
		scanSocketTable(strings.NewReader(text), buf, table.column, table.kind, out, -1)
	}
	return out
}

// ClassifyProcFdTargets categorizes /proc/self/fd readlink targets into sanitized counts.
func ClassifyProcFdTargets(targets []string, socketKinds map[string]string) FdBreakdown {
	var b FdBreakdown
	b.Total = len(targets)
	for _, target := range targets {
		switch {
		case strings.HasPrefix(target, "socket:[") && strings.HasSuffix(target, "]"):
			b.SocketTotal++
			inode := target[len("socket:[") : len(target)-1]
			switch socketKinds[inode] {
			case "tcp":
				b.TcpSockets++
			case "udp":
				b.UdpSockets++
			case "unix":
				b.UnixSockets++
			case "netlink":
				b.NetlinkSockets++
			default:
				b.OtherSockets++
			}
		case strings.HasPrefix(target, "pipe:["):
			b.Pipe++
		case strings.HasPrefix(target, "anon_inode:"):
			if strings.Contains(target, "eventpoll") {
				b.AnonInodeEventpoll++
			} else {
				b.AnonInodeOther++
			}
		case strings.HasPrefix(target, "/dev/shm/"):
			classifyRegularFileTarget(target, &b)
		case strings.HasPrefix(target, "/dev/"):
			b.DevNode++
		case strings.HasPrefix(target, "/"):
			classifyRegularFileTarget(target, &b)
		default:
			b.Other++
		}
	}
	return b
}

// CollectFdBreakdown inspects /proc/self/fd (and best-effort /proc/net/* socket tables)
// to produce sanitized per-category FD counts. If /proc/self/fd is unreadable, Total=-1.
func CollectFdBreakdown() FdBreakdown {
	entries, err := os.ReadDir("/proc/self/fd")
	if err != nil {
		return FdBreakdown{Total: -1}
	}
	targets := make([]string, 0, len(entries))
	socketKinds := make(map[string]string)
	for _, e := range entries {
		link, err := os.Readlink("/proc/self/fd/" + e.Name())
		if err != nil {
			targets = append(targets, "")
			continue
		}
		if strings.HasPrefix(link, "socket:[") && strings.HasSuffix(link, "]") {
			socketKinds[link[len("socket:["):len(link)-1]] = ""
		}
		targets = append(targets, link)
	}
	if remaining := len(socketKinds); remaining > 0 {
		buf := make([]byte, 4096)
		for _, table := range socketTables {
			f, err := os.Open("/proc/net/" + table.file)
			if err != nil {
				continue
			}
			remaining = scanSocketTable(f, buf, table.column, table.kind, socketKinds, remaining)
			_ = f.Close()
			if remaining == 0 {
				break
			}
		}
	}
	return ClassifyProcFdTargets(targets, socketKinds)
}

// ProcessMemory tells what the resident memory of the process consists of, from one read of /proc/self/status. The system
// can drop file pages at any time and read them again. Anonymous ones are the process's own: they cost memory until it
// gives them back or they are compressed (swap).
type ProcessMemory struct {
	AnonBytes   uint64 `json:"anonBytes"`
	FileBytes   uint64 `json:"fileBytes"`
	SharedBytes uint64 `json:"sharedBytes"`
	SwapBytes   uint64 `json:"swapBytes"`
	PeakBytes   uint64 `json:"peakBytes"` // the most that was ever resident

	// GoBytes is what the Go runtime holds. With some 3 MiB that loading the core's library makes private, it is about the
	// core's share of anonBytes and swapBytes together. The rest belongs to the runtime of the App and to the system's
	// libraries, and nothing the core does gives it back.
	GoBytes uint64 `json:"goBytes"`
}

// procStatusBytes returns the value of one line (in kB) of /proc/self/status in bytes, or 0.
func procStatusBytes(content, name string) uint64 {
	for line := range strings.Lines(content) {
		value, ok := strings.CutPrefix(line, name)
		if !ok {
			continue
		}
		fields := strings.Fields(value)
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

// ParseProcStatusVmRss parses the VmRSS line (in kB) from /proc/self/status and returns bytes.
func ParseProcStatusVmRss(content string) uint64 { return procStatusBytes(content, "VmRSS:") }

func parseProcessMemory(status string) ProcessMemory {
	return ProcessMemory{
		AnonBytes:   procStatusBytes(status, "RssAnon:"),
		FileBytes:   procStatusBytes(status, "RssFile:"),
		SharedBytes: procStatusBytes(status, "RssShmem:"),
		SwapBytes:   procStatusBytes(status, "VmSwap:"),
		PeakBytes:   procStatusBytes(status, "VmHWM:"),
	}
}

// ReadProcessMemory returns the resident set size of this process in bytes and what it consists of, or zeros if unavailable.
func ReadProcessMemory() (rss uint64, memory ProcessMemory) {
	raw, err := os.ReadFile("/proc/self/status")
	if err != nil {
		return 0, ProcessMemory{}
	}
	status := string(raw)
	return ParseProcStatusVmRss(status), parseProcessMemory(status)
}

// ReadOomScoreAdj returns the system's own figure for which process goes first when memory runs short: the higher, the
// sooner, whatever its size. 0 is a figure like any other. nil means that it cannot be read.
func ReadOomScoreAdj() *int {
	raw, err := os.ReadFile("/proc/self/oom_score_adj")
	if err != nil {
		return nil
	}
	rank, err := strconv.Atoi(strings.TrimSpace(string(raw)))
	if err != nil {
		return nil
	}
	return &rank
}
