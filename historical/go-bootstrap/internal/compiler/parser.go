package compiler

type expression interface {
	expressionSpan() Span
}

type integerExpression struct {
	digits   string
	negative bool
	span     Span
}

func (e *integerExpression) expressionSpan() Span { return e.span }

type booleanExpression struct {
	value bool
	span  Span
}

func (e *booleanExpression) expressionSpan() Span { return e.span }

type groupExpression struct {
	inner expression
	span  Span
}

func (e *groupExpression) expressionSpan() Span { return e.span }

type additionExpression struct {
	left  expression
	right expression
	op    Span
	span  Span
}

func (e *additionExpression) expressionSpan() Span { return e.span }

type program struct {
	result expression
}

type parser struct {
	tokens []token
	index  int
}

func parse(tokens []token) (program, *Diagnostic) {
	p := &parser{tokens: tokens}
	for _, kind := range []tokenKind{tokenFn, tokenMain, tokenLParen, tokenRParen, tokenArrow, tokenI32, tokenLBrace, tokenReturn} {
		if diag := p.expect(kind); diag != nil {
			return program{}, diag
		}
	}
	result, diag := p.parseExpression()
	if diag != nil {
		return program{}, diag
	}
	for _, kind := range []tokenKind{tokenSemicolon, tokenRBrace, tokenEOF} {
		if diag := p.expect(kind); diag != nil {
			return program{}, diag
		}
	}
	return program{result: result}, nil
}

func (p *parser) parseExpression() (expression, *Diagnostic) {
	left, diag := p.parsePrimary()
	if diag != nil {
		return nil, diag
	}
	for p.current().kind == tokenPlus {
		op := p.advance()
		right, diag := p.parsePrimary()
		if diag != nil {
			return nil, diag
		}
		left = &additionExpression{
			left: left, right: right, op: op.span,
			span: Span{Start: left.expressionSpan().Start, End: right.expressionSpan().End},
		}
	}
	return left, nil
}

func (p *parser) parsePrimary() (expression, *Diagnostic) {
	tok := p.current()
	switch tok.kind {
	case tokenMinus:
		minus := p.advance()
		decimal := p.current()
		if decimal.kind != tokenDecimal {
			return nil, unexpected(decimal, "expected decimal literal after '-'")
		}
		p.advance()
		return &integerExpression{digits: decimal.text, negative: true, span: Span{minus.span.Start, decimal.span.End}}, nil
	case tokenDecimal:
		p.advance()
		return &integerExpression{digits: tok.text, span: tok.span}, nil
	case tokenTrue, tokenFalse:
		p.advance()
		return &booleanExpression{value: tok.kind == tokenTrue, span: tok.span}, nil
	case tokenLParen:
		open := p.advance()
		inner, diag := p.parseExpression()
		if diag != nil {
			return nil, diag
		}
		close := p.current()
		if diag := p.expect(tokenRParen); diag != nil {
			return nil, diag
		}
		return &groupExpression{inner: inner, span: Span{open.span.Start, close.span.End}}, nil
	default:
		return nil, unexpected(tok, "expected expression")
	}
}

func (p *parser) current() token { return p.tokens[p.index] }

func (p *parser) advance() token {
	tok := p.current()
	if p.index < len(p.tokens)-1 {
		p.index++
	}
	return tok
}

func (p *parser) expect(kind tokenKind) *Diagnostic {
	if p.current().kind != kind {
		return unexpected(p.current(), "unexpected token")
	}
	p.advance()
	return nil
}

func unexpected(tok token, message string) *Diagnostic {
	return &Diagnostic{Code: "AX002", Message: message, Span: tok.span}
}
