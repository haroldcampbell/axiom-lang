package compiler

import (
	"strings"
	"testing"
)

func TestCompileValues(t *testing.T) {
	tests := []struct {
		name   string
		expr   string
		value  int32
		ending string
	}{
		{name: "positive", expr: "20 + 22", value: 42},
		{name: "negative", expr: "-42", value: -42},
		{name: "zero", expr: "000", value: 0},
		{name: "minimum", expr: "-2147483648", value: -2147483648},
		{name: "maximum", expr: "2147483647", value: 2147483647},
		{name: "grouped overflow avoided", expr: "2147483647 + (1 + -1)", value: 2147483647},
		{name: "CRLF", expr: "20 + 22", value: 42, ending: "\r\n"},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			ending := test.ending
			if ending == "" {
				ending = "\n"
			}
			source := strings.Join([]string{"fn main() -> I32 {", "    return " + test.expr + ";", "}"}, ending)
			value, diagnostic := Compile([]byte(source))
			if diagnostic != nil {
				t.Fatalf("Compile() diagnostic = %v", diagnostic)
			}
			if value.I32 != test.value {
				t.Fatalf("Compile() value = %d, want %d", value.I32, test.value)
			}
		})
	}
}

func TestCompileDiagnostics(t *testing.T) {
	tests := []struct {
		name   string
		source string
		code   string
		span   Span
	}{
		{name: "wrong return", source: programSource("true"), code: "AX005", span: Span{30, 34}},
		{name: "literal high", source: programSource("2147483648"), code: "AX003", span: Span{30, 40}},
		{name: "literal low", source: programSource("-2147483649"), code: "AX003", span: Span{30, 41}},
		{name: "host capacity independent", source: programSource(strings.Repeat("9", 100)), code: "AX003", span: Span{30, 130}},
		{name: "overflow", source: programSource("2147483647 + 1"), code: "AX004", span: Span{41, 42}},
		{name: "left associative overflow", source: programSource("2147483647 + 1 + -1"), code: "AX004", span: Span{41, 42}},
		{name: "Bool left operand", source: programSource("true + 1"), code: "AX005", span: Span{30, 34}},
		{name: "Bool right operand", source: programSource("1 + false"), code: "AX005", span: Span{34, 39}},
		{name: "keyword whole match", source: "fn main_extra() -> I32 { return 1; }", code: "AX002", span: Span{3, 13}},
		{name: "split arrow", source: "fn main() - > I32 { return 1; }", code: "AX001", span: Span{12, 13}},
		{name: "missing close at EOF", source: "fn main() -> I32 { return 1;", code: "AX002", span: Span{28, 28}},
		{name: "trailing input", source: "fn main() -> I32 { return 1; } x", code: "AX002", span: Span{31, 32}},
		{name: "lone CR", source: "fn\rmain() -> I32 { return 1; }", code: "AX001", span: Span{2, 3}},
		{name: "unsupported byte wins over parse", source: "wat main() -> I32 { return 1; } @", code: "AX001", span: Span{32, 33}},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			_, diagnostic := Compile([]byte(test.source))
			if diagnostic == nil {
				t.Fatal("Compile() succeeded, want diagnostic")
			}
			if diagnostic.Code != test.code || diagnostic.Span != test.span {
				t.Fatalf("Compile() diagnostic = %s %#v, want %s %#v", diagnostic.Code, diagnostic.Span, test.code, test.span)
			}
		})
	}
}

func TestRenderedLocation(t *testing.T) {
	source := []byte("fn main() -> I32 {\r\n\treturn true;\r\n}")
	_, diagnostic := Compile(source)
	if diagnostic == nil {
		t.Fatal("Compile() succeeded, want diagnostic")
	}
	if got, want := RenderDiagnostic("input.ax", source, diagnostic), "input.ax:2:9: AX005: return expression must have type I32"; got != want {
		t.Fatalf("RenderDiagnostic() = %q, want %q", got, want)
	}
}

func programSource(expression string) string {
	return "fn main() -> I32 {\n    return " + expression + ";\n}\n"
}
