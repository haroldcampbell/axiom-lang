package build

import (
	"fmt"
	"os"
	"path/filepath"

	"axiom-lang/internal/compiler"
)

type SourceError struct {
	Path       string
	Source     []byte
	Diagnostic *compiler.Diagnostic
}

func (err *SourceError) Error() string {
	return compiler.RenderDiagnostic(err.Path, err.Source, err.Diagnostic)
}

type OperationalError struct {
	Stage string
	Err   error
}

func (err *OperationalError) Error() string {
	return fmt.Sprintf("%s: %v", err.Stage, err.Err)
}

func (err *OperationalError) Unwrap() error { return err.Err }

// Request contains test seams only at the publication boundary. Production
// callers leave BeforePublish nil.
type Request struct {
	Input         string
	Output        string
	Backend       Backend
	BeforePublish func() error
}

func Run(request Request) error {
	if _, err := os.Lstat(request.Output); err == nil {
		return operation("publication", fmt.Errorf("output already exists: %s", request.Output))
	} else if !os.IsNotExist(err) {
		return operation("publication", fmt.Errorf("inspect output: %w", err))
	}

	source, err := os.ReadFile(request.Input)
	if err != nil {
		return operation("input", err)
	}
	value, diagnostic := compiler.Compile(source)
	if diagnostic != nil {
		return &SourceError{Path: request.Input, Source: source, Diagnostic: diagnostic}
	}

	directory := filepath.Dir(request.Output)
	prefix := "." + filepath.Base(request.Output) + ".axiom-"
	stage, err := os.CreateTemp(directory, prefix)
	if err != nil {
		return operation("publication", fmt.Errorf("create staged output: %w", err))
	}
	stagePath := stage.Name()
	if err := stage.Close(); err != nil {
		os.Remove(stagePath)
		return operation("publication", fmt.Errorf("close staged output: %w", err))
	}
	defer os.Remove(stagePath)

	if err := request.Backend.Emit(value, stagePath); err != nil {
		return operation("backend", err)
	}
	if request.BeforePublish != nil {
		if err := request.BeforePublish(); err != nil {
			return operation("publication", err)
		}
	}
	// A hard link is an atomic no-clobber publication on the sibling
	// filesystem: an output created by a competing build makes Link fail.
	if err := os.Link(stagePath, request.Output); err != nil {
		return operation("publication", err)
	}
	return nil
}

func operation(stage string, err error) *OperationalError {
	return &OperationalError{Stage: stage, Err: err}
}
