// The bridge translates only the fixed compiler sources for the seed build.
package main

import (
	"bytes"
	"fmt"
	"go/scanner"
	"go/token"
	"os"
	"strings"
)

var words = map[string]string{
	"fn": "func", "let": "var", "i32": "int32", "text": "string",
}

func main() {
	if len(os.Args) != 4 {
		panic("usage: bridge PACKAGE INPUT OUTPUT")
	}
	input, err := os.ReadFile(os.Args[2])
	check(err)
	_, body, ok := bytes.Cut(input, []byte("\n"))
	if !ok {
		panic("missing compiler module header")
	}
	var output bytes.Buffer
	fmt.Fprintln(&output, "package "+os.Args[1])
	for bytes.HasPrefix(body, []byte("use ")) {
		var line []byte
		line, body, _ = bytes.Cut(body, []byte("\n"))
		name := strings.TrimSpace(string(line[4:]))
		if library, ok := strings.CutPrefix(name, "std."); ok {
			fmt.Fprintf(&output, "import %s %q\n", library, "axiom-lang/stdlib/"+library)
		} else {
			fmt.Fprintf(&output, "import %s %q\n", name, "axiom-lang/modules/"+name)
		}
	}
	file := token.NewFileSet().AddFile(os.Args[2], -1, len(body))
	var scan scanner.Scanner
	scan.Init(file, body, nil, scanner.ScanComments)
	cursor := 0
	for {
		pos, kind, word := scan.Scan()
		if kind == token.EOF {
			break
		}
		at := file.Offset(pos)
		if at < cursor {
			continue
		}
		if replacement, ok := words[word]; ok && kind == token.IDENT {
			if word == "text" && bytes.HasPrefix(bytes.TrimLeft(body[at+len(word):], " \t\r\n"), []byte(".")) {
				continue
			}
			output.Write(body[cursor:at])
			output.WriteString(replacement)
			cursor = at + len(word)
		} else if kind == token.SUB && at+1 < len(body) && body[at+1] == '>' {
			output.Write(body[cursor:at])
			output.WriteByte(' ')
			cursor = at + 2
		}
	}
	output.Write(body[cursor:])
	check(os.WriteFile(os.Args[3], output.Bytes(), 0o600))
}

func check(err error) {
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(2)
	}
}
