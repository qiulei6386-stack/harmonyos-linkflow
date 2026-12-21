// Independent test overlay. Only the parser (not the native library loader) is exercised.
package engine

import (
    "fmt"
    "io"
    "os"
    "testing"
)

func TestLinkFlowReviewParse(t *testing.T) {
    raw, err := io.ReadAll(os.Stdin)
    if err != nil { t.Fatal(err) }
    spec, ok := parseMini(string(raw))
    fmt.Printf("PARSED=%t EXITS=%d\n", ok, len(spec.Exits))
}
