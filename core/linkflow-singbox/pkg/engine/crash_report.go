package engine

import (
	"io"
	"os"
	"path/filepath"
	"regexp"
	"runtime/debug"
	"strings"
	"sync"
)

const crashReportName = "core-crash.txt"

var (
	crashReportOnce sync.Once
	previousCrash   string
)

// keepCrashReport makes the Go runtime leave its report of a fatal error in dir, once per process, and returns
// the class of the report an earlier process left there. Without it the report goes to stderr, which an
// extension does not keep, and the crash looks the same as a kill by the system. Nothing is written unless the
// process is already dying.
func keepCrashReport(dir string) string {
	if dir == "" {
		return ""
	}
	crashReportOnce.Do(func() {
		path := filepath.Join(dir, crashReportName)
		if f, err := os.Open(path); err == nil {
			report, _ := io.ReadAll(io.LimitReader(f, 64<<10))
			f.Close()
			previousCrash = crashClass(string(report))
		}
		if os.MkdirAll(dir, 0o700) != nil {
			return
		}
		f, err := os.OpenFile(path, os.O_CREATE|os.O_TRUNC|os.O_WRONLY, 0o600)
		if err != nil {
			return
		}
		_ = debug.SetCrashOutput(f, debug.CrashOptions{}) // keeps a duplicate of its own
		f.Close()
	})
	return previousCrash
}

var crashClasses = []struct{ text, class string }{
	{"concurrent map", "concurrent_map"},
	{"out of memory", "out_of_memory"},
	{"stack overflow", "stack_overflow"},
	{"invalid memory address", "nil_pointer"},
	{"index out of range", "index_out_of_range"},
	{"slice bounds out of range", "slice_bounds"},
	{"assignment to entry in nil map", "nil_map"},
	{"closed channel", "closed_channel"},
	{"negative WaitGroup", "waitgroup"},
	{"interface conversion", "type_assertion"},
	{"unlock of unlocked", "mutex"},
}

var crashFrame = regexp.MustCompile(`^[A-Za-z0-9_.()*\[\]-]{1,70}$`)

// crashClass reduces a runtime report to a fixed class and the innermost functions. A panic value can hold an
// address or a name, so its text is matched, never copied.
func crashClass(report string) string {
	start := strings.Index(report, "panic: ")
	if i := strings.Index(report, "fatal error: "); i >= 0 && (start < 0 || i < start) {
		start = i
	}
	if start < 0 {
		return ""
	}
	class := "other"
	head, stack, _ := strings.Cut(report[start:], "\ngoroutine ")
	for _, c := range crashClasses {
		if strings.Contains(head, c.text) {
			class = c.class
			break
		}
	}
	var frames []string
	for _, line := range strings.Split(stack, "\n") {
		if line == "" || strings.HasPrefix(line, "created by ") {
			break // the crashing goroutine only
		}
		end := strings.LastIndexByte(line, '(')
		if line[0] == '\t' || end <= 0 {
			continue
		}
		name := line[:end]
		name = name[strings.LastIndexByte(name, '/')+1:]
		if strings.HasPrefix(name, "runtime.") || name == "panic" || !crashFrame.MatchString(name) {
			continue
		}
		if frames = append(frames, name); len(frames) == 3 {
			break
		}
	}
	if len(frames) == 0 {
		return class
	}
	return class + " at " + strings.Join(frames, " < ")
}
