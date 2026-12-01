package cli

import (
	"errors"
	"io"
	"strings"
	"testing"
	"testing/iotest"
)

func TestInputLimits(t *testing.T) {
	for _, limit := range []int{-1, maxInput + 1} {
		input := strings.NewReader("preserved")
		if data, ok := readInput(input, limit); ok || len(data) != 0 || input.Len() != len("preserved") {
			t.Fatalf("invalid limit %d: data %q, ok %v, unread %d", limit, data, ok, input.Len())
		}
	}
	if data, ok := readInput(strings.NewReader(""), 0); !ok || len(data) != 0 {
		t.Fatalf("empty input with zero limit: data %q, ok %v", data, ok)
	}
	if data, ok := readInput(strings.NewReader("abc"), 0); ok || len(data) != 0 {
		t.Fatalf("nonempty input with zero limit: data %q, ok %v", data, ok)
	}
	input := strings.NewReader(strings.Repeat("a", maxInput))
	if data, ok := readInput(input, maxInput); !ok || len(data) != maxInput {
		t.Fatalf("input at 1 MiB limit: length %d, ok %v", len(data), ok)
	}
	input = strings.NewReader("abc")
	if data, ok := readInput(input, 1); ok || len(data) != 0 || input.Len() != 1 {
		t.Fatalf("overflow: data %q, ok %v, unread %d", data, ok, input.Len())
	}
}

func TestInputDiscardsPartialReadOnError(t *testing.T) {
	input := io.MultiReader(strings.NewReader("ab"), iotest.ErrReader(errors.New("read failed")))
	if data, ok := readInput(input, 4); ok || len(data) != 0 {
		t.Fatalf("failed read returned data %q, ok %v", data, ok)
	}
}
