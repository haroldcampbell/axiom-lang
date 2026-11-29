package conformance

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"

	m1 "axiom-lang/internal/compiler"
)

type diagnostic struct {
	Path  string `json:"path"`
	Code  string `json:"code"`
	Start int    `json:"start"`
	End   int    `json:"end"`
}

func TestStages(t *testing.T) {
	artifacts := os.Getenv("AXIOM_M2_ARTIFACTS")
	if artifacts == "" {
		t.Skip("run scripts/verify-m2.sh to build seed, A1, and A2")
	}
	root := filepath.Join("..", "..", "testdata", "m41", "regressions")
	for _, stage := range []string{"seed", "a1", "a2"} {
		t.Run(stage, func(t *testing.T) {
			stage := filepath.Join(artifacts, stage)
			checkPrograms(t, stage, root)
			checkDiagnostics(t, stage, root)
			checkOperationalFailures(t, stage, root)
		})
	}
}

func checkPrograms(t *testing.T, stage, root string) {
	t.Helper()
	for _, tc := range []struct {
		input  string
		status int
		stdout string
		stderr string
	}{
		{"conformance/returns-42.ax", 0, "42\n", ""},
		{"m2/201-functions-and-closures.ax", 0, "42\n", ""},
		{"m2/212-runtime-bounds.ax", 2, "", "runtime: runtime error: index out of range"},
		{"m2/221-multiple-results.ax", 0, "42\n", ""},
		{"m2/224-records-and-collections.ax", 0, "42\n", ""},
	} {
		t.Run(tc.input, func(t *testing.T) {
			output := filepath.Join(t.TempDir(), "program")
			stdout, stderr, status := run(t, "", "", stage, "build", "-o", output, filepath.Join(root, tc.input))
			if status != 0 || stdout != "" || stderr != "" {
				t.Fatalf("build = (%d, %q, %q)", status, stdout, stderr)
			}
			stdout, stderr, status = run(t, "", "", output)
			if status != tc.status || stdout != tc.stdout ||
				(tc.stderr == "" && stderr != "") || !strings.HasPrefix(stderr, tc.stderr) {
				t.Fatalf("program = (%d, %q, %q), want (%d, %q, prefix %q)", status, stdout, stderr, tc.status, tc.stdout, tc.stderr)
			}
		})
	}
}

func checkDiagnostics(t *testing.T, stage, root string) {
	t.Helper()
	for _, tc := range []struct {
		input       string
		diagnosedIn string
		code        string
		start, end  int
	}{
		{"conformance/wrong-return-type.ax", "", "AX005", 30, 34},
		{"conformance/literal-out-of-range.ax", "", "AX003", 30, 40},
		{"conformance/addition-overflow.ax", "", "AX004", 41, 42},
		{"m2/202-invalid-condition.ax", "", "AX102", 49, 50},
		{"m2/203-missing-return.ax", "", "AX102", 67, 68},
		{"m2/204-wrong-argument.ax", "", "AX102", 133, 137},
		{"m2/205-wrong-arity.ax", "", "AX102", 121, 129},
		{"m2/206-wrong-callback-signature.ax", "", "AX102", 76, 78},
		{"m2/207-mutable-capture.ax", "", "AX102", 110, 115},
		{"m2/208-private-member.ax", "", "AX102", 68, 75},
		{"m2/209-missing-module.ax", "", "AX104", 19, 26},
		{"m2/210-import-cycle.ax", "m2/cycle.ax", "AX104", 0, 6},
		{"m2/211-malformed-expression.ax", "", "AX101", 50, 51},
		{"m2/213-omitted-result-arrow.ax", "", "AX101", 25, 28},
		{"m2/214-parameter-assignment.ax", "", "AX102", 53, 58},
		{"m2/215-duplicate-import.ax", "", "AX103", 34, 41},
		{"m2/216-duplicate-declaration.ax", "", "AX102", 57, 63},
		{"m2/217-unexpected-eof.ax", "", "AX101", 30, 30},
		{"m2/218-transformed-token.ax", "", "AX102", 46, 50},
		{"m2/imported/219-imported-diagnostic.ax", "m2/imported/broken.ax", "AX101", 42, 43},
		{"m2/220-dangling-result-arrow.ax", "", "AX101", 29, 31},
		{"m2/222-captured-assignment.ax", "", "AX102", 123, 128},
		{"m2/223-missing-entry.ax", "", "AX102", 0, 6},
	} {
		t.Run(tc.input, func(t *testing.T) {
			input := filepath.Join(root, tc.input)
			wantPath := input
			if tc.diagnosedIn != "" {
				wantPath = filepath.Join(root, tc.diagnosedIn)
			}
			want := diagnostic{wantPath, tc.code, tc.start, tc.end}
			data, err := os.ReadFile(wantPath)
			if err != nil {
				t.Fatal(err)
			}
			line, column := m1.Location(data, tc.start)
			for _, format := range []string{"", "json"} {
				output := filepath.Join(t.TempDir(), "program")
				stdout, stderr, status := run(t, format, "", stage, "build", "-o", output, input)
				if status != 1 || stdout != "" {
					t.Fatalf("build = (%d, %q, %q), want source rejection", status, stdout, stderr)
				}
				if format == "json" {
					var got diagnostic
					if err := json.Unmarshal([]byte(stderr), &got); err != nil || got != want {
						t.Fatalf("JSON diagnostic = %q (%v), want %+v", stderr, err, want)
					}
				} else if prefix := fmt.Sprintf("%s:%d:%d: %s: ", wantPath, line, column, tc.code); !strings.HasPrefix(stderr, prefix) {
					t.Fatalf("text diagnostic = %q, want prefix %q", stderr, prefix)
				}
				assertAbsent(t, output)
			}
		})
	}
}

func checkOperationalFailures(t *testing.T, stage, root string) {
	t.Helper()
	dir := t.TempDir()
	valid := filepath.Join(root, "m2", "201-functions-and-closures.ax")
	existing := filepath.Join(dir, "existing")
	oversized := filepath.Join(dir, "oversized.ax")
	importer := filepath.Join(dir, "importer.ax")
	if err := os.WriteFile(existing, []byte("sentinel"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(oversized, make([]byte, (1<<20)+1), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(importer, []byte("module importer\nuse oversized\nfn main() -> i32 { return oversized.Value() }\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	for _, tc := range []struct{ name, input, output, tool, prefix, detail string }{
		{"absent", filepath.Join(dir, "missing.ax"), filepath.Join(dir, "absent-output"), "", "input:", ""},
		{"limit", oversized, filepath.Join(dir, "limit-output"), "", "input:", "1048576-byte input limit"},
		{"import-limit", importer, filepath.Join(dir, "import-limit-output"), "", "input:", "1048576-byte input limit"},
		{"existing", valid, existing, "", "publication:", ""},
		{"backend", valid, filepath.Join(dir, "backend-output"), filepath.Join(dir, "missing-go"), "backend:", ""},
	} {
		t.Run(tc.name, func(t *testing.T) {
			stdout, stderr, status := run(t, "", tc.tool, stage, "build", "-o", tc.output, tc.input)
			if status != 2 || stdout != "" || !strings.HasPrefix(stderr, tc.prefix) || !strings.Contains(stderr, tc.detail) {
				t.Fatalf("operational failure = (%d, %q, %q)", status, stdout, stderr)
			}
			if tc.output == existing {
				got, err := os.ReadFile(existing)
				if err != nil || string(got) != "sentinel" {
					t.Fatalf("existing bytes = %q (%v)", got, err)
				}
			} else {
				assertAbsent(t, tc.output)
			}
		})
	}
	entries, err := os.ReadDir(dir)
	if err != nil || len(entries) != 3 {
		t.Fatalf("unexpected files after failed builds: %v (%v)", entries, err)
	}
}

func assertAbsent(t *testing.T, file string) {
	t.Helper()
	if _, err := os.Lstat(file); !os.IsNotExist(err) {
		t.Fatalf("expected no artifact at %s, got %v", file, err)
	}
}

func run(t *testing.T, format, tool, name string, args ...string) (string, string, int) {
	t.Helper()
	cmd := exec.Command(name, args...)
	cmd.Env = append(os.Environ(), "AXIOM_DIAGNOSTIC_FORMAT="+format)
	if tool != "" {
		cmd.Env = append(cmd.Env, "AXIOM_GO="+tool)
	}
	var stdout, stderr bytes.Buffer
	cmd.Stdout, cmd.Stderr = &stdout, &stderr
	status := 0
	if err := cmd.Run(); err != nil {
		var exit *exec.ExitError
		if !errors.As(err, &exit) {
			t.Fatal(err)
		}
		status = exit.ExitCode()
	}
	return stdout.String(), stderr.String(), status
}
