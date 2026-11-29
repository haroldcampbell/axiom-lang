package compiler

import (
	"os"
	"path/filepath"
	"testing"
)

func TestConformanceFixtures(t *testing.T) {
	tests := []struct {
		name  string
		value int32
		code  string
		span  Span
	}{
		{name: "returns-42.ax", value: 42},
		{name: "wrong-return-type.ax", code: "AX005", span: Span{30, 34}},
		{name: "literal-out-of-range.ax", code: "AX003", span: Span{30, 40}},
		{name: "addition-overflow.ax", code: "AX004", span: Span{41, 42}},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			path := filepath.Join("..", "..", "testdata", "m41", "regressions", "conformance", test.name)
			source, err := os.ReadFile(path)
			if err != nil {
				t.Fatal(err)
			}
			value, diagnostic := Compile(source)
			if test.code == "" {
				if diagnostic != nil || value.I32 != test.value {
					t.Fatalf("Compile() = (%d, %v), want (%d, nil)", value.I32, diagnostic, test.value)
				}
				return
			}
			if diagnostic == nil || diagnostic.Code != test.code || diagnostic.Span != test.span {
				t.Fatalf("Compile() diagnostic = %#v, want code %s span %#v", diagnostic, test.code, test.span)
			}
		})
	}
}
