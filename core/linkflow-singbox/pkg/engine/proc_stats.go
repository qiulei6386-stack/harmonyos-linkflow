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

func parseProcNetTableInodes(content string, inodeCol int, kind string, out map[string]string) {
	lines := strings.Split(content, "\n")
	for i := 1; i < len(lines); i++ {
		fields := strings.Fields(lines[i])
		if len(fields) <= inodeCol {
			continue
		}
		inode := fields[inodeCol]
		if inode == "" || inode == "0" {
			continue
		}
		if _, exists := out[inode]; !exists {
			out[inode] = kind
		}
	}
}

// ParseProcNetSocketInodes builds a transient in-memory map from socket inode string
// to protocol family ("tcp", "udp", "unix", "netlink"). The map is never serialized.
func ParseProcNetSocketInodes(tcp4, tcp6, udp4, udp6, unixSock, netlink string) map[string]string {
	out := make(map[string]string, 64)
	parseProcNetTableInodes(tcp4, 9, "tcp", out)
	parseProcNetTableInodes(tcp6, 9, "tcp", out)
	parseProcNetTableInodes(udp4, 9, "udp", out)
	parseProcNetTableInodes(udp6, 9, "udp", out)
	parseProcNetTableInodes(unixSock, 6, "unix", out)
	parseProcNetTableInodes(netlink, 9, "netlink", out)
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

func readProcTextBestEffort(path string) string {
	raw, err := os.ReadFile(path)
	if err != nil {
		return ""
	}
	return string(raw)
}

// CollectFdBreakdown inspects /proc/self/fd (and best-effort /proc/net/* socket tables)
// to produce sanitized per-category FD counts. If /proc/self/fd is unreadable, Total=-1.
func CollectFdBreakdown() FdBreakdown {
	entries, err := os.ReadDir("/proc/self/fd")
	if err != nil {
		return FdBreakdown{Total: -1}
	}
	targets := make([]string, 0, len(entries))
	hasSocket := false
	for _, e := range entries {
		link, err := os.Readlink("/proc/self/fd/" + e.Name())
		if err != nil {
			targets = append(targets, "")
			continue
		}
		if strings.HasPrefix(link, "socket:[") {
			hasSocket = true
		}
		targets = append(targets, link)
	}
	var socketKinds map[string]string
	if hasSocket {
		socketKinds = ParseProcNetSocketInodes(
			readProcTextBestEffort("/proc/net/tcp"),
			readProcTextBestEffort("/proc/net/tcp6"),
			readProcTextBestEffort("/proc/net/udp"),
			readProcTextBestEffort("/proc/net/udp6"),
			readProcTextBestEffort("/proc/net/unix"),
			readProcTextBestEffort("/proc/net/netlink"),
		)
	}
	return ClassifyProcFdTargets(targets, socketKinds)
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
