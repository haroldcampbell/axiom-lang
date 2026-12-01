package store

import (
	"os"
	"path/filepath"
	"testing"

	"axiom-lang/stdlib/authority"
)

func TestDurableRoundTripAndCorruption(t *testing.T) {
	t.Setenv("AXIOM_CAPABILITIES", "store")
	capability, ok := authority.Request("store")
	if !ok {
		t.Fatal("store authority unavailable")
	}
	path := filepath.Join(t.TempDir(), "state")
	if status := Write(capability, path, []byte("acknowledged")); status != StatusOK {
		t.Fatalf("write status %d", status)
	}
	result := Read(capability, path)
	if result.Status != StatusOK || string(result.Value) != "acknowledged" {
		t.Fatalf("read result %#v", result)
	}
	record, _ := os.ReadFile(path)
	record[len(record)-1] ^= 1
	if err := os.WriteFile(path, record, 0o600); err != nil {
		t.Fatal(err)
	}
	if result = Read(capability, path); result.Status != StatusCorrupt || len(result.Value) != 0 {
		t.Fatalf("corrupt result %#v", result)
	}
}

func TestFailedWriteDoesNotReplaceAcknowledgedValue(t *testing.T) {
	t.Setenv("AXIOM_CAPABILITIES", "store")
	capability, _ := authority.Request("store")
	path := filepath.Join(t.TempDir(), "state")
	if Write(capability, path, []byte("old")) != StatusOK {
		t.Fatal("initial write failed")
	}
	t.Setenv("AXIOM_STORE_FAIL_BEFORE_RENAME", "1")
	if Write(capability, path, []byte("new")) != StatusUnavailable {
		t.Fatal("injected failure was acknowledged")
	}
	if result := Read(capability, path); result.Status != StatusOK || string(result.Value) != "old" {
		t.Fatalf("failed write replaced state: %#v", result)
	}
}
