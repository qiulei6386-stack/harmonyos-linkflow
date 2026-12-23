package engine

import (
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

type crashingWorker struct{ list []int }

func (w *crashingWorker) step(i int) int { return w.list[i] }

// Runs in a child process: a worker goroutine dies the way a packet worker would.
func TestCrashReportChild(t *testing.T) {
	mode := os.Getenv("LF_CRASH_MODE")
	if mode == "" {
		t.Skip("run by TestCrashReportSurvivesTheProcess")
	}
	keepCrashReport(os.Getenv("LF_CRASH_DIR"))
	done := make(chan struct{})
	go func() {
		w := &crashingWorker{}
		switch mode {
		case "index":
			_ = w.step(5)
		case "nil":
			w = nil
			_ = w.step(0)
		case "message":
			panic("dial edge.example.test 203.0.113.9 token=abc")
		}
		// An intentional panic must finish writing its report and terminate the child.
		// A deferred close would let the test runner exit while the panic is unwinding.
		close(done)
	}()
	<-done
}

func TestCrashReportSurvivesTheProcess(t *testing.T) {
	for mode, want := range map[string]string{
		"index":   "index_out_of_range at engine.(*crashingWorker).step",
		"nil":     "nil_pointer at engine.(*crashingWorker).step",
		"message": "other at engine.TestCrashReportChild.func1",
	} {
		dir := t.TempDir()
		child := exec.Command(os.Args[0], "-test.run=^TestCrashReportChild$")
		child.Env = append(os.Environ(), "LF_CRASH_MODE="+mode, "LF_CRASH_DIR="+dir)
		if err := child.Run(); err == nil {
			t.Fatalf("%s: the child survived", mode)
		}
		report, err := os.ReadFile(filepath.Join(dir, crashReportName))
		if err != nil {
			t.Fatal(err)
		}
		got := crashClass(string(report))
		if !strings.HasPrefix(got, want) {
			t.Errorf("%s: %q, want %q...", mode, got, want)
		}
		if strings.ContainsAny(got, "0123456789") && mode == "message" && strings.Contains(got, "203.0") || strings.Contains(got, "token") {
			t.Errorf("%s: the message leaked: %q", mode, got)
		}
	}
	if got := crashClass(""); got != "" {
		t.Errorf("a clean exit was reported as %q", got)
	}
}
