package compiler

import "math/big"

type valueType uint8

const (
	typeI32 valueType = iota
	typeBool
)

type checkedValue struct {
	type_ valueType
	i32   int32
}

var (
	minimumI32 = big.NewInt(-2147483648)
	maximumI32 = big.NewInt(2147483647)
)

func check(program program) (int32, *Diagnostic) {
	value, diag := evaluate(program.result)
	if diag != nil {
		return 0, diag
	}
	if value.type_ != typeI32 {
		return 0, typeMismatch(program.result.expressionSpan(), "return expression must have type i32")
	}
	return value.i32, nil
}

func evaluate(expr expression) (checkedValue, *Diagnostic) {
	switch expr := expr.(type) {
	case *integerExpression:
		integer := new(big.Int)
		if _, ok := integer.SetString(expr.digits, 10); !ok {
			panic("parser produced an invalid decimal literal")
		}
		if expr.negative {
			integer.Neg(integer)
		}
		if integer.Cmp(minimumI32) < 0 || integer.Cmp(maximumI32) > 0 {
			return checkedValue{}, &Diagnostic{Code: "AX003", Message: "integer literal is outside the i32 range", Span: expr.span}
		}
		return checkedValue{type_: typeI32, i32: int32(integer.Int64())}, nil
	case *booleanExpression:
		return checkedValue{type_: typeBool}, nil
	case *groupExpression:
		return evaluate(expr.inner)
	case *additionExpression:
		left, diag := evaluate(expr.left)
		if diag != nil {
			return checkedValue{}, diag
		}
		if left.type_ != typeI32 {
			return checkedValue{}, typeMismatch(expr.left.expressionSpan(), "addition operand must have type i32")
		}
		right, diag := evaluate(expr.right)
		if diag != nil {
			return checkedValue{}, diag
		}
		if right.type_ != typeI32 {
			return checkedValue{}, typeMismatch(expr.right.expressionSpan(), "addition operand must have type i32")
		}
		sum := int64(left.i32) + int64(right.i32)
		if sum < -2147483648 || sum > 2147483647 {
			return checkedValue{}, &Diagnostic{Code: "AX004", Message: "i32 addition overflows", Span: expr.op}
		}
		return checkedValue{type_: typeI32, i32: int32(sum)}, nil
	default:
		panic("unknown expression type")
	}
}

func typeMismatch(span Span, message string) *Diagnostic {
	return &Diagnostic{Code: "AX005", Message: message, Span: span}
}
