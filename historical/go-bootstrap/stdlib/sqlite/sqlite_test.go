package sqlite

import (
	"path/filepath"
	"testing"

	"axiom-lang/stdlib/authority"
)

func TestSQLiteLifecycle(t *testing.T) {
	t.Setenv("AXIOM_CAPABILITIES", "database")
	capability, _ := authority.Request("database")
	before := Stats()
	handle, status := Open(capability, filepath.Join(t.TempDir(), "m5.db"))
	if status != StatusOK {
		t.Fatalf("open status %d", status)
	}
	for _, statement := range []string{
		"create table values_m5 (value text unique)",
		"insert into values_m5 values ('axiom')",
	} {
		if status = Exec(handle, statement); status != StatusOK {
			t.Fatalf("exec %q status %d", statement, status)
		}
	}
	if result := QueryText(handle, "select value from values_m5"); result.Status != StatusOK || !result.Value.Valid || result.Value.Value != "axiom" {
		t.Fatalf("query result %#v", result)
	}
	if status = Exec(handle, "insert into values_m5 values ('axiom')"); status != StatusSQL {
		t.Fatalf("duplicate status %d", status)
	}
	if status = Close(handle); status != StatusOK || Close(handle) != StatusInvalidHandle {
		t.Fatalf("close status %d", status)
	}
	after := Stats()
	if after.DatabasesOpened-before.DatabasesOpened != 1 || after.DatabasesClosed-before.DatabasesClosed != 1 ||
		after.StatementsOpened-before.StatementsOpened != after.StatementsClosed-before.StatementsClosed {
		t.Fatalf("resource mismatch before=%#v after=%#v", before, after)
	}
}
