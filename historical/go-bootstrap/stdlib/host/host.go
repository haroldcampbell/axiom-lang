package host

import (
	"crypto/sha256"
	"fmt"
	"os"
	"sync/atomic"

	"axiom-lang/stdlib/authority"
)

const (
	StatusOK = iota
	StatusDenied
	StatusError
	StatusPanic
)

type Result struct {
	Value  string
	Status int
}

type ResourceStats struct {
	Opened int
	Closed int
}

var opened atomic.Int64
var closed atomic.Int64

// Call is the documented Go-package adapter used by the M5 boundary fixture.
// Values are copied strings and all panics are contained at this boundary.
func Call(capability authority.Capability, operation, input string) (result Result) {
	if !authority.Check(capability, "host") {
		return Result{Status: StatusDenied}
	}
	defer func() {
		if recover() != nil {
			result = Result{Status: StatusPanic}
		}
	}()
	file, err := os.CreateTemp("", "axiom-host-")
	if err != nil {
		return Result{Status: StatusError}
	}
	opened.Add(1)
	defer func() {
		_ = os.Remove(file.Name())
		_ = file.Close()
		closed.Add(1)
	}()
	switch operation {
	case "sha256":
		digest := sha256.Sum256([]byte(input))
		return Result{Value: fmt.Sprintf("%x", digest), Status: StatusOK}
	case "error":
		return Result{Status: StatusError}
	case "panic":
		panic("contained host panic")
	default:
		return Result{Status: StatusError}
	}
}

func Stats() ResourceStats {
	return ResourceStats{Opened: int(opened.Load()), Closed: int(closed.Load())}
}
