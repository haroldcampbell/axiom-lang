package compiler

type tokenKind uint8

const (
	tokenEOF tokenKind = iota
	tokenName
	tokenDecimal
	tokenFn
	tokenMain
	tokenI32
	tokenReturn
	tokenTrue
	tokenFalse
	tokenLParen
	tokenRParen
	tokenLBrace
	tokenRBrace
	tokenArrow
	tokenSemicolon
	tokenPlus
	tokenMinus
)

type token struct {
	kind tokenKind
	text string
	span Span
}

func lex(source []byte) ([]token, *Diagnostic) {
	var tokens []token
	for i := 0; i < len(source); {
		start := i
		switch c := source[i]; {
		case c == ' ' || c == '\t' || c == '\n':
			i++
		case c == '\r':
			if i+1 >= len(source) || source[i+1] != '\n' {
				return nil, unsupportedByte(i)
			}
			i += 2
		case isLetter(c) || c == '_':
			i++
			for i < len(source) && (isLetter(source[i]) || isDigit(source[i]) || source[i] == '_') {
				i++
			}
			text := string(source[start:i])
			tokens = append(tokens, token{kind: wordKind(text), text: text, span: Span{start, i}})
		case isDigit(c):
			i++
			for i < len(source) && isDigit(source[i]) {
				i++
			}
			tokens = append(tokens, token{kind: tokenDecimal, text: string(source[start:i]), span: Span{start, i}})
		case c == '-' && i+1 < len(source) && source[i+1] == '>':
			i += 2
			tokens = append(tokens, token{kind: tokenArrow, text: "->", span: Span{start, i}})
		default:
			kind, ok := punctuationKind(c)
			if !ok {
				return nil, unsupportedByte(i)
			}
			i++
			tokens = append(tokens, token{kind: kind, text: string(c), span: Span{start, i}})
		}
	}
	tokens = append(tokens, token{kind: tokenEOF, span: Span{len(source), len(source)}})
	return tokens, nil
}

func unsupportedByte(offset int) *Diagnostic {
	return &Diagnostic{Code: "AX001", Message: "unsupported source byte", Span: Span{offset, offset + 1}}
}

func wordKind(word string) tokenKind {
	switch word {
	case "fn":
		return tokenFn
	case "main":
		return tokenMain
	case "i32":
		return tokenI32
	case "return":
		return tokenReturn
	case "true":
		return tokenTrue
	case "false":
		return tokenFalse
	default:
		return tokenName
	}
}

func punctuationKind(c byte) (tokenKind, bool) {
	switch c {
	case '(':
		return tokenLParen, true
	case ')':
		return tokenRParen, true
	case '{':
		return tokenLBrace, true
	case '}':
		return tokenRBrace, true
	case ';':
		return tokenSemicolon, true
	case '+':
		return tokenPlus, true
	case '-':
		return tokenMinus, true
	default:
		return 0, false
	}
}

func isLetter(c byte) bool { return c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' }
func isDigit(c byte) bool  { return c >= '0' && c <= '9' }
