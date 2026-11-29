package command

import (
	"bytes"
	"os"
	"path/filepath"
	"strings"
	"testing"

	buildpkg "axiom-lang/internal/build"
	"axiom-lang/internal/compiler"
)

type backendFunc func(compiler.Value, string) error

func (function backendFunc) Emit(value compiler.Value, output string) error {
	return function(value, output)
}

func TestMainUsageErrors(t *testing.T) {
	for _, args := range [][]string{
		nil,
		{"compile", "-o", "out", "in.ax"},
		{"build", "in.ax"},
		{"build", "-o", "one", "-o", "two", "in.ax"},
		{"build", "--output", "out", "in.ax"},
	} {
		var stderr bytes.Buffer
		if status := Main(args, Dependencies{Stderr: &stderr}); status != 2 {
			t.Fatalf("Main(%q) = %d, want 2", args, status)
		}
		if !strings.Contains(stderr.String(), "usage:") {
			t.Fatalf("Main(%q) stderr = %q, want usage", args, stderr.String())
		}
	}
}

func TestMainRequiresAbsoluteVerifiedToolchainPath(t *testing.T) {
	var stderr bytes.Buffer
	status := Main([]string{"build", "-o", "out", "in.ax"}, Dependencies{
		Stderr: &stderr, Getenv: func(string) string { return "go" },
	})
	if status != 2 || !strings.Contains(stderr.String(), "AXIOM_GO") {
		t.Fatalf("Main() = %d, stderr %q", status, stderr.String())
	}
}

func TestMainSourceFailure(t *testing.T) {
	directory := t.TempDir()
	input := filepath.Join(directory, "input.ax")
	if err := os.WriteFile(input, []byte("fn main() -> i32 { return true; }"), 0o600); err != nil {
		t.Fatal(err)
	}
	var stderr bytes.Buffer
	status := Main([]string{"build", "-o", filepath.Join(directory, "out"), input}, Dependencies{
		Stderr: &stderr,
		Getenv: func(string) string { return "/verified/go" },
		Backend: func(string) buildpkg.Backend {
			return backendFunc(func(compiler.Value, string) error {
				t.Fatal("backend called for rejected source")
				return nil
			})
		},
	})
	if status != 1 || !strings.Contains(stderr.String(), "AX005") {
		t.Fatalf("Main() = %d, stderr %q", status, stderr.String())
	}
}

func TestMainSuccess(t *testing.T) {
	directory := t.TempDir()
	input := filepath.Join(directory, "input.ax")
	output := filepath.Join(directory, "out")
	if err := os.WriteFile(input, []byte("fn main() -> i32 { return 42; }"), 0o600); err != nil {
		t.Fatal(err)
	}
	var stderr bytes.Buffer
	status := Main([]string{"build", "-o", output, input}, Dependencies{
		Stderr: &stderr,
		Getenv: func(string) string { return "/verified/go" },
		Backend: func(string) buildpkg.Backend {
			return backendFunc(func(_ compiler.Value, stage string) error {
				return os.WriteFile(stage, []byte("artifact"), 0o700)
			})
		},
	})
	if status != 0 || stderr.Len() != 0 {
		t.Fatalf("Main() = %d, stderr %q", status, stderr.String())
	}
}
