package host

import (
	"testing"

	"axiom-lang/stdlib/authority"
)

func TestCallContainsFailuresAndClosesResources(t *testing.T) {
	t.Setenv("AXIOM_CAPABILITIES", "host")
	capability, _ := authority.Request("host")
	before := Stats()
	if result := Call(capability, "sha256", "axiom"); result.Status != StatusOK || len(result.Value) != 64 {
		t.Fatalf("digest result %#v", result)
	}
	if result := Call(capability, "error", ""); result.Status != StatusError {
		t.Fatalf("error result %#v", result)
	}
	if result := Call(capability, "panic", ""); result.Status != StatusPanic {
		t.Fatalf("panic result %#v", result)
	}
	after := Stats()
	if after.Opened-before.Opened != 3 || after.Closed-before.Closed != 3 {
		t.Fatalf("resource mismatch before=%#v after=%#v", before, after)
	}
}
