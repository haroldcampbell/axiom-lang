package build

import (
	"errors"
	"os"
	"path/filepath"
	"testing"

	"axiom-lang/internal/compiler"
)

type backendFunc func(compiler.Value, string) error

func (function backendFunc) Emit(value compiler.Value, output string) error {
	return function(value, output)
}

func TestRunPublishesSuccessfulArtifact(t *testing.T) {
	directory := t.TempDir()
	input := writeInput(t, directory, validSource)
	output := filepath.Join(directory, "program")
	err := Run(Request{
		Input: input, Output: output,
		Backend: backendFunc(func(value compiler.Value, stage string) error {
			if value.I32 != 42 {
				t.Fatalf("backend value = %d, want 42", value.I32)
			}
			return os.WriteFile(stage, []byte("artifact"), 0o700)
		}),
	})
	if err != nil {
		t.Fatalf("Run() error = %v", err)
	}
	assertBytes(t, output, "artifact")
	assertNoStagingFiles(t, directory)
}

func TestRunRejectsSourceWithoutOutput(t *testing.T) {
	directory := t.TempDir()
	input := writeInput(t, directory, "fn main() -> i32 { return true; }")
	output := filepath.Join(directory, "program")
	err := Run(Request{Input: input, Output: output, Backend: backendFunc(unexpectedBackend(t))})
	var sourceError *SourceError
	if !errors.As(err, &sourceError) || sourceError.Diagnostic.Code != "AX005" {
		t.Fatalf("Run() error = %v, want AX005 SourceError", err)
	}
	assertAbsent(t, output)
}

func TestRunDoesNotClobberExistingOutput(t *testing.T) {
	directory := t.TempDir()
	input := writeInput(t, directory, validSource)
	output := filepath.Join(directory, "program")
	if err := os.WriteFile(output, []byte("sentinel"), 0o600); err != nil {
		t.Fatal(err)
	}
	err := Run(Request{Input: input, Output: output, Backend: backendFunc(unexpectedBackend(t))})
	assertOperationalStage(t, err, "publication")
	assertBytes(t, output, "sentinel")
}

func TestRunTreatsSymlinkAsExistingOutput(t *testing.T) {
	directory := t.TempDir()
	input := writeInput(t, directory, validSource)
	target := filepath.Join(directory, "target")
	if err := os.WriteFile(target, []byte("sentinel"), 0o600); err != nil {
		t.Fatal(err)
	}
	output := filepath.Join(directory, "program")
	if err := os.Symlink(target, output); err != nil {
		t.Fatal(err)
	}
	err := Run(Request{Input: input, Output: output, Backend: backendFunc(unexpectedBackend(t))})
	assertOperationalStage(t, err, "publication")
	assertBytes(t, target, "sentinel")
}

func TestRunCleansUpAfterBackendFailure(t *testing.T) {
	directory := t.TempDir()
	input := writeInput(t, directory, validSource)
	output := filepath.Join(directory, "program")
	err := Run(Request{
		Input: input, Output: output,
		Backend: backendFunc(func(compiler.Value, string) error { return errors.New("injected failure") }),
	})
	assertOperationalStage(t, err, "backend")
	assertAbsent(t, output)
	assertNoStagingFiles(t, directory)
}

func TestRunLosesPublicationRaceWithoutClobberingWinner(t *testing.T) {
	directory := t.TempDir()
	input := writeInput(t, directory, validSource)
	output := filepath.Join(directory, "program")
	err := Run(Request{
		Input: input, Output: output,
		Backend: backendFunc(func(_ compiler.Value, stage string) error {
			return os.WriteFile(stage, []byte("loser"), 0o700)
		}),
		BeforePublish: func() error {
			return os.WriteFile(output, []byte("winner"), 0o700)
		},
	})
	assertOperationalStage(t, err, "publication")
	assertBytes(t, output, "winner")
	assertNoStagingFiles(t, directory)
}

func TestRunReportsMissingInput(t *testing.T) {
	directory := t.TempDir()
	err := Run(Request{
		Input: filepath.Join(directory, "missing.ax"), Output: filepath.Join(directory, "program"),
		Backend: backendFunc(unexpectedBackend(t)),
	})
	assertOperationalStage(t, err, "input")
}

func unexpectedBackend(t *testing.T) func(compiler.Value, string) error {
	t.Helper()
	return func(compiler.Value, string) error {
		t.Fatal("backend called unexpectedly")
		return nil
	}
}

func writeInput(t *testing.T, directory, source string) string {
	t.Helper()
	path := filepath.Join(directory, "input.ax")
	if err := os.WriteFile(path, []byte(source), 0o600); err != nil {
		t.Fatal(err)
	}
	return path
}

func assertOperationalStage(t *testing.T, err error, stage string) {
	t.Helper()
	var operational *OperationalError
	if !errors.As(err, &operational) || operational.Stage != stage {
		t.Fatalf("error = %v, want OperationalError stage %q", err, stage)
	}
}

func assertBytes(t *testing.T, path, want string) {
	t.Helper()
	contents, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if string(contents) != want {
		t.Fatalf("%s = %q, want %q", path, contents, want)
	}
}

func assertAbsent(t *testing.T, path string) {
	t.Helper()
	if _, err := os.Lstat(path); !os.IsNotExist(err) {
		t.Fatalf("Lstat(%s) error = %v, want not exist", path, err)
	}
}

func assertNoStagingFiles(t *testing.T, directory string) {
	t.Helper()
	matches, err := filepath.Glob(filepath.Join(directory, ".program.axiom-*"))
	if err != nil {
		t.Fatal(err)
	}
	if len(matches) != 0 {
		t.Fatalf("staging files remain: %v", matches)
	}
}

const validSource = "fn main() -> i32 { return 20 + 22; }"
