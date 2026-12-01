package compiler

import "fmt"

type Diagnostic struct {
	Code    string
	Message string
	Span    Span
}

func (d *Diagnostic) Error() string {
	return d.Code + ": " + d.Message
}

// Location converts a byte offset to a one-based line and column. CRLF is one
// line ending and a tab occupies one source column, as required by M1.
func Location(source []byte, offset int) (line, column int) {
	line, column = 1, 1
	if offset < 0 {
		offset = 0
	}
	if offset > len(source) {
		offset = len(source)
	}
	for i := 0; i < offset; {
		switch source[i] {
		case '\r':
			if i+1 < offset && source[i+1] == '\n' {
				i += 2
				line++
				column = 1
				continue
			}
		case '\n':
			i++
			line++
			column = 1
			continue
		}
		i++
		column++
	}
	return line, column
}

func RenderDiagnostic(path string, source []byte, diagnostic *Diagnostic) string {
	line, column := Location(source, diagnostic.Span.Start)
	return fmt.Sprintf("%s:%d:%d: %s: %s", path, line, column, diagnostic.Code, diagnostic.Message)
}
