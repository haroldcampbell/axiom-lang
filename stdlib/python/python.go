package python

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"time"

	"axiom-lang/stdlib/authority"
)

const implementationMaxOutput = 1 << 20

const runner = `import importlib,json,sys
value=json.load(sys.stdin)
fn=getattr(importlib.import_module(sys.argv[1]),sys.argv[2])
json.dump(fn(value),sys.stdout,separators=(",",":"),sort_keys=True)
sys.stdout.write("\n")
`

const (
	StatusOK = iota
	StatusDenied
	StatusInvalid
	StatusUnavailable
	StatusException
	StatusTimeout
	StatusOutputLimit
)

type Result struct {
	JSON   string
	Error  string
	Status int
}

func Call(capability authority.Capability, executable, module, function, inputJSON string, timeoutMS, maxOutput int) Result {
	if !authority.Check(capability, "process") {
		return Result{Status: StatusDenied}
	}
	if !filepath.IsAbs(executable) || module == "" || function == "" || timeoutMS <= 0 || maxOutput < 0 || maxOutput > implementationMaxOutput || !json.Valid([]byte(inputJSON)) {
		return Result{Status: StatusInvalid}
	}
	ctx, cancel := context.WithTimeout(context.Background(), time.Duration(timeoutMS)*time.Millisecond)
	defer cancel()
	command := exec.CommandContext(ctx, executable, "-c", runner, module, function)
	command.Stdin = bytes.NewBufferString(inputJSON)
	stdout := &limitedBuffer{remaining: maxOutput}
	stderr := &limitedBuffer{remaining: 4096}
	command.Stdout, command.Stderr = stdout, stderr
	err := command.Run()
	if errors.Is(ctx.Err(), context.DeadlineExceeded) {
		return Result{Error: stderr.String(), Status: StatusTimeout}
	}
	if stdout.exceeded {
		return Result{Error: stderr.String(), Status: StatusOutputLimit}
	}
	if err != nil {
		var execError *exec.Error
		var pathError *os.PathError
		if errors.Is(err, exec.ErrNotFound) || errors.As(err, &execError) || errors.As(err, &pathError) {
			return Result{Error: stderr.String(), Status: StatusUnavailable}
		}
		return Result{Error: stderr.String(), Status: StatusException}
	}
	if !json.Valid(stdout.Bytes()) {
		return Result{Error: "Python returned invalid JSON", Status: StatusException}
	}
	return Result{JSON: string(stdout.Bytes()), Status: StatusOK}
}

type limitedBuffer struct {
	bytes.Buffer
	remaining int
	exceeded  bool
}

func (buffer *limitedBuffer) Write(value []byte) (int, error) {
	original := len(value)
	if len(value) > buffer.remaining {
		value = value[:buffer.remaining]
		buffer.exceeded = true
	}
	_, _ = buffer.Buffer.Write(value)
	buffer.remaining -= len(value)
	return original, nil
}
