package compiler

// Span is a zero-based, half-open byte range in the original source.
type Span struct {
	Start int
	End   int
}

type Value struct {
	I32 int32
}

// Compile validates an M1 program and returns its constant I32 result.
func Compile(source []byte) (Value, *Diagnostic) {
	tokens, diag := lex(source)
	if diag != nil {
		return Value{}, diag
	}

	program, diag := parse(tokens)
	if diag != nil {
		return Value{}, diag
	}

	value, diag := check(program)
	if diag != nil {
		return Value{}, diag
	}
	return Value{I32: value}, nil
}
