package cli

import (
	"fmt"
	"io"
	"os"
)

const maxInput = 1 << 20

func Args() []string { return append([]string(nil), os.Args[1:]...) }

// In reads raw bytes through EOF or the first byte beyond limit.
func In(limit int) ([]byte, bool) {
	return readInput(os.Stdin, limit)
}

func readInput(input io.Reader, limit int) ([]byte, bool) {
	if limit < 0 || limit > maxInput {
		return nil, false
	}
	data, err := io.ReadAll(io.LimitReader(input, int64(limit)+1))
	if err != nil || len(data) > limit {
		return nil, false
	}
	return data, true
}

func Out(value string)  { fmt.Fprint(os.Stdout, value) }
func Err(value string)  { fmt.Fprint(os.Stderr, value) }
func Exit(status int32) { os.Exit(int(status)) }
