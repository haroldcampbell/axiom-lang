package build

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"

	"axiom-lang/internal/compiler"
)

type Backend interface {
	Emit(value compiler.Value, output string) error
}

type GoBackend struct {
	Executable string
}

func (backend GoBackend) Emit(value compiler.Value, output string) error {
	if !filepath.IsAbs(backend.Executable) {
		return fmt.Errorf("Go executable path must be absolute")
	}
	workspace, err := os.MkdirTemp("", "axiom-go-backend-")
	if err != nil {
		return fmt.Errorf("create backend workspace: %w", err)
	}
	defer os.RemoveAll(workspace)

	source := []byte("package main\n\nimport \"fmt\"\n\nfunc main() { fmt.Println(" + strconv.FormatInt(int64(value.I32), 10) + ") }\n")
	input := filepath.Join(workspace, "main.go")
	if err := os.WriteFile(input, source, 0o600); err != nil {
		return fmt.Errorf("write generated Go source: %w", err)
	}

	command := exec.Command(backend.Executable, "build", "-o", output, input)
	command.Env = append(os.Environ(), "GOTOOLCHAIN=local")
	combined, err := command.CombinedOutput()
	if err != nil {
		if len(combined) > 0 {
			return fmt.Errorf("Go build failed: %w: %s", err, combined)
		}
		return fmt.Errorf("Go build failed: %w", err)
	}
	return nil
}
