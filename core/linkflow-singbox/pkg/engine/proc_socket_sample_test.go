package engine

import (
	"fmt"
	"strings"
	"testing"
)

// Deliberately interleave unrelated sockets and two descriptors for a single socket.
func TestSocketSampleTracksOnlyOwnedInodes(t *testing.T) {
	buf := make([]byte, 128)
	want := map[string]string{"501": "", "502": "", "503": ""}
	row := " 0 1 2 3 4 5 6 7 8 "
	first := "header\n" + strings.Repeat(row+"400\n", 3000) + "missing columns\n" + row + "0\n" + row + "501\n" + row + "501\n"
	if left := scanSocketTable(strings.NewReader(first), buf, 9, "tcp", want, 3); left != 2 || len(want) != 3 || want["501"] != "tcp" {
		t.Fatalf("wrong filtered tcp sample (left=%d, matches=%d)", left, len(want))
	}
	unix := "header\n0 1 2 3 4 5 501\n0 1 2 3 4 5 502 /private/name\n"
	if left := scanSocketTable(strings.NewReader(unix), buf, 6, "unix", want, 2); left != 1 || len(want) != 3 || want["502"] != "unix" || want["501"] != "tcp" {
		t.Fatal("missing unix match or overwritten tcp kind")
	}
	targets := []string{"socket:[501]", "socket:[501]", "socket:[502]", "socket:[503]"}
	if got := ClassifyProcFdTargets(targets, want); got.SocketTotal != 4 || got.TcpSockets != 2 || got.UnixSockets != 1 || got.OtherSockets != 1 {
		t.Fatalf("wrong classification %+v", got)
	}
	// Matching every inode allows us to stop without scanning the rest of the table.
	reader := strings.NewReader("header\n" + row + "503\n" + first)
	if left := scanSocketTable(reader, buf, 9, "udp", want, 1); left != 0 || reader.Len() == 0 || want["503"] != "udp" {
		t.Fatal("expected an early stop with all descriptors accounted for")
	}
}

// Compare the previous all-socket map with one live filtered sample. The fixture
// is in memory; it measures allocation per scan, not process RSS or battery use.
func BenchmarkSocketSample(b *testing.B) {
	var sb strings.Builder
	sb.WriteString("header\n")
	for i := 1; i <= 4096; i++ {
		fmt.Fprintf(&sb, " 0: 0100007F:1F90 00000000:0000 0A 00000000:00000000 00:00000000 00000000 1000 0 %d 1 0\n", i)
	}
	table := sb.String()
	b.Run("Filtered", func(b *testing.B) {
		b.ReportAllocs()
		for b.Loop() {
			owned := map[string]string{"41": "", "4096": "", "8192": ""}
			if scanSocketTable(strings.NewReader(table), make([]byte, 4096), 9, "tcp", owned, len(owned)) != 1 {
				b.Fatal("bad match")
			}
		}
	})
}
