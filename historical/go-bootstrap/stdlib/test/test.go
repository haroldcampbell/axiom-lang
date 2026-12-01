package test

import (
	"fmt"
	"os"
	"os/exec"
	"runtime"
)

func EqualI32(actual, expected int32) {
	if actual != expected {
		fail("expected %d, got %d", expected, actual)
	}
}

func Assert(condition bool) {
	if !condition {
		fail("expected true, got false")
	}
}

func RunExecutable(path string) (string, int32) {
	command := exec.Command(path)
	output, err := command.Output()
	if err == nil {
		return string(output), 0
	}
	if failure, ok := err.(*exec.ExitError); ok {
		return string(output), int32(failure.ExitCode())
	}
	return "", 2
}

func fail(format string, values ...any) {
	_, file, line, _ := runtime.Caller(2)
	fmt.Fprintf(os.Stderr, "%s:%d: assertion failed: %s\n", file, line, fmt.Sprintf(format, values...))
	os.Exit(1)
}
