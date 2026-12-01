package build

import (
	"os"
	"os/exec"
	"path/filepath"
	"testing"

	"axiom-lang/internal/compiler"
)

func TestGoBackendNativePrograms(t *testing.T) {
	goExecutable := os.Getenv("AXIOM_GO")
	if goExecutable == "" {
		t.Skip("AXIOM_GO is not set")
	}
	for _, test := range []struct {
		name  string
		value int32
		want  string
	}{
		{name: "negative", value: -42, want: "-42\n"},
		{name: "zero", value: 0, want: "0\n"},
		{name: "positive", value: 42, want: "42\n"},
	} {
		t.Run(test.name, func(t *testing.T) {
			output := filepath.Join(t.TempDir(), "program")
			if err := (GoBackend{Executable: goExecutable}).Emit(compiler.Value{I32: test.value}, output); err != nil {
				t.Fatalf("Emit() error = %v", err)
			}
			// Program arguments are intentionally irrelevant to the M1 wrapper.
			stdout, err := exec.Command(output, "ignored").Output()
			if err != nil {
				t.Fatalf("program failed: %v", err)
			}
			if string(stdout) != test.want {
				t.Fatalf("program stdout = %q, want %q", stdout, test.want)
			}
		})
	}
}
