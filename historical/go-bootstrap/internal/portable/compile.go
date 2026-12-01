package portable

import (
	"encoding/base64"
	"fmt"
	"go/ast"
	"go/parser"
	"go/token"
	"strconv"
)

type Unit struct {
	Path   string
	Source string
}

func Compile(units []Unit, driver bool) ([]byte, error) {
	program := Program{Driver: driver, Entry: "axiomEntry"}
	if driver {
		program.Entry = "build"
	}
	for _, unit := range units {
		set := token.NewFileSet()
		file, err := parser.ParseFile(set, unit.Path, unit.Source, 0)
		if err != nil {
			return nil, fmt.Errorf("parse portable unit %s: %w", unit.Path, err)
		}
		module := file.Name.Name
		for _, declaration := range file.Decls {
			switch declaration := declaration.(type) {
			case *ast.FuncDecl:
				function, err := compileFunction(module, declaration.Type, declaration.Body)
				if err != nil {
					return nil, fmt.Errorf("compile %s: %w", declaration.Name.Name, err)
				}
				function.Name = declaration.Name.Name
				if declaration.Recv != nil && len(declaration.Recv.List) == 1 {
					function.Name = typeName(declaration.Recv.List[0].Type) + "." + function.Name
				}
				program.Functions = append(program.Functions, function)
			case *ast.GenDecl:
				if declaration.Tok != token.TYPE {
					continue
				}
				for _, specification := range declaration.Specs {
					typeSpecification := specification.(*ast.TypeSpec)
					structure, ok := typeSpecification.Type.(*ast.StructType)
					if !ok {
						continue
					}
					typeDeclaration := TypeDecl{Name: typeSpecification.Name.Name, Module: module}
					for _, field := range structure.Fields.List {
						for _, name := range field.Names {
							typeDeclaration.Fields = append(typeDeclaration.Fields, name.Name)
						}
					}
					program.Types = append(program.Types, typeDeclaration)
				}
			}
		}
	}
	return Encode(program)
}

func compileFunction(module string, functionType *ast.FuncType, body *ast.BlockStmt) (Function, error) {
	function := Function{Module: module}
	for _, field := range functionType.Params.List {
		for _, name := range field.Names {
			function.Params = append(function.Params, name.Name)
		}
	}
	statements, err := compileBlock(body)
	function.Body = statements
	return function, err
}

func compileBlock(block *ast.BlockStmt) ([]Stmt, error) {
	if block == nil {
		return nil, nil
	}
	result := make([]Stmt, 0, len(block.List))
	for _, statement := range block.List {
		compiled, err := compileStmt(statement)
		if err != nil {
			return nil, err
		}
		result = append(result, compiled...)
	}
	return result, nil
}

func compileStmt(statement ast.Stmt) ([]Stmt, error) {
	switch statement := statement.(type) {
	case *ast.BlockStmt:
		body, err := compileBlock(statement)
		return []Stmt{{Op: "block", Body: body}}, err
	case *ast.ReturnStmt:
		expressions, err := compileExprs(statement.Results)
		return []Stmt{{Op: "return", Exprs: expressions}}, err
	case *ast.ExprStmt:
		expression, err := compileExpr(statement.X)
		return []Stmt{{Op: "expr", Expr: &expression}}, err
	case *ast.AssignStmt:
		left, err := compileExprs(statement.Lhs)
		if err != nil {
			return nil, err
		}
		right, err := compileExprs(statement.Rhs)
		if len(left) == 2 && len(right) == 1 && right[0].Op == "index" {
			right[0].Token = "comma-ok"
		}
		return []Stmt{{Op: "assign", Token: statement.Tok.String(), Left: left, Exprs: right}}, err
	case *ast.IncDecStmt:
		expression, err := compileExpr(statement.X)
		return []Stmt{{Op: "incdec", Token: statement.Tok.String(), Expr: &expression}}, err
	case *ast.DeclStmt:
		declaration := statement.Decl.(*ast.GenDecl)
		var result []Stmt
		for _, specification := range declaration.Specs {
			value, ok := specification.(*ast.ValueSpec)
			if !ok {
				continue
			}
			expressions, err := compileExprs(value.Values)
			if err != nil {
				return nil, err
			}
			if len(value.Names) == 2 && len(expressions) == 1 && expressions[0].Op == "index" {
				expressions[0].Token = "comma-ok"
			}
			names := make([]string, len(value.Names))
			types := make([]Type, len(value.Names))
			var declared Type
			if value.Type != nil {
				declared, err = compileType(value.Type)
				if err != nil {
					return nil, err
				}
			}
			for index, name := range value.Names {
				names[index] = name.Name
				types[index] = declared
			}
			result = append(result, Stmt{Op: "declare", Names: names, Types: types, Exprs: expressions})
		}
		return result, nil
	case *ast.IfStmt:
		condition, err := compileExpr(statement.Cond)
		if err != nil {
			return nil, err
		}
		body, err := compileBlock(statement.Body)
		if err != nil {
			return nil, err
		}
		otherwise, err := compileElse(statement.Else)
		if err != nil {
			return nil, err
		}
		var initial *Stmt
		if statement.Init != nil {
			compiled, err := compileStmt(statement.Init)
			if err != nil || len(compiled) != 1 {
				return nil, fmt.Errorf("unsupported if initializer")
			}
			initial = &compiled[0]
		}
		return []Stmt{{Op: "if", Expr: &condition, Body: body, Else: otherwise, Init: initial}}, nil
	case *ast.ForStmt:
		var condition *Expr
		if statement.Cond != nil {
			compiled, err := compileExpr(statement.Cond)
			if err != nil {
				return nil, err
			}
			condition = &compiled
		}
		body, err := compileBlock(statement.Body)
		if err != nil {
			return nil, err
		}
		initial, err := compileOptionalStmt(statement.Init)
		if err != nil {
			return nil, err
		}
		post, err := compileOptionalStmt(statement.Post)
		if err != nil {
			return nil, err
		}
		return []Stmt{{Op: "for", Expr: condition, Body: body, Init: initial, Post: post}}, nil
	case *ast.RangeStmt:
		expression, err := compileExpr(statement.X)
		if err != nil {
			return nil, err
		}
		body, err := compileBlock(statement.Body)
		if err != nil {
			return nil, err
		}
		names := []string{"", ""}
		if identifier, ok := statement.Key.(*ast.Ident); ok {
			names[0] = identifier.Name
		}
		if identifier, ok := statement.Value.(*ast.Ident); ok {
			names[1] = identifier.Name
		}
		return []Stmt{{Op: "range", Token: statement.Tok.String(), Expr: &expression, Body: body, Names: names}}, nil
	case *ast.SwitchStmt:
		var expression *Expr
		if statement.Tag != nil {
			compiled, err := compileExpr(statement.Tag)
			if err != nil {
				return nil, err
			}
			expression = &compiled
		}
		var cases []Case
		for _, item := range statement.Body.List {
			clause := item.(*ast.CaseClause)
			expressions, err := compileExprs(clause.List)
			if err != nil {
				return nil, err
			}
			body, err := compileStatements(clause.Body)
			if err != nil {
				return nil, err
			}
			cases = append(cases, Case{Exprs: expressions, Body: body})
		}
		initial, err := compileOptionalStmt(statement.Init)
		if err != nil {
			return nil, err
		}
		return []Stmt{{Op: "switch", Expr: expression, Cases: cases, Init: initial}}, nil
	case *ast.BranchStmt:
		name := ""
		if statement.Label != nil {
			name = statement.Label.Name
		}
		return []Stmt{{Op: "branch", Token: statement.Tok.String(), Name: name}}, nil
	case *ast.LabeledStmt:
		body, err := compileStmt(statement.Stmt)
		return []Stmt{{Op: "label", Name: statement.Label.Name, Body: body}}, err
	case *ast.EmptyStmt:
		return nil, nil
	default:
		return nil, fmt.Errorf("unsupported portable statement %T", statement)
	}
}

func compileStatements(statements []ast.Stmt) ([]Stmt, error) {
	var result []Stmt
	for _, statement := range statements {
		compiled, err := compileStmt(statement)
		if err != nil {
			return nil, err
		}
		result = append(result, compiled...)
	}
	return result, nil
}

func compileElse(statement ast.Stmt) ([]Stmt, error) {
	if statement == nil {
		return nil, nil
	}
	if block, ok := statement.(*ast.BlockStmt); ok {
		return compileBlock(block)
	}
	compiled, err := compileStmt(statement)
	return compiled, err
}

func compileOptionalStmt(statement ast.Stmt) (*Stmt, error) {
	if statement == nil {
		return nil, nil
	}
	compiled, err := compileStmt(statement)
	if err != nil || len(compiled) != 1 {
		return nil, fmt.Errorf("unsupported portable loop statement")
	}
	return &compiled[0], nil
}

func compileExprs(expressions []ast.Expr) ([]Expr, error) {
	result := make([]Expr, len(expressions))
	for index, expression := range expressions {
		compiled, err := compileExpr(expression)
		if err != nil {
			return nil, err
		}
		result[index] = compiled
	}
	return result, nil
}

func compileExpr(expression ast.Expr) (Expr, error) {
	switch expression := expression.(type) {
	case *ast.Ident:
		return Expr{Op: "name", Name: expression.Name}, nil
	case *ast.BasicLit:
		text := expression.Value
		if expression.Kind == token.STRING || expression.Kind == token.CHAR {
			value, err := strconv.Unquote(text)
			if err != nil {
				return Expr{}, err
			}
			text = value
		}
		kind := expression.Kind.String()
		if expression.Kind == token.STRING {
			kind = "STRING_BASE64"
			text = base64.RawStdEncoding.EncodeToString([]byte(text))
		}
		return Expr{Op: "literal", Token: kind, Text: text}, nil
	case *ast.BinaryExpr:
		left, err := compileExpr(expression.X)
		if err != nil {
			return Expr{}, err
		}
		right, err := compileExpr(expression.Y)
		return Expr{Op: "binary", Token: expression.Op.String(), X: &left, Y: &right}, err
	case *ast.UnaryExpr:
		value, err := compileExpr(expression.X)
		return Expr{Op: "unary", Token: expression.Op.String(), X: &value}, err
	case *ast.ParenExpr:
		return compileExpr(expression.X)
	case *ast.CallExpr:
		function, err := compileExpr(expression.Fun)
		if err != nil {
			return Expr{}, err
		}
		arguments, err := compileExprs(expression.Args)
		return Expr{Op: "call", X: &function, Args: arguments}, err
	case *ast.SelectorExpr:
		value, err := compileExpr(expression.X)
		return Expr{Op: "select", Name: expression.Sel.Name, X: &value}, err
	case *ast.IndexExpr:
		value, err := compileExpr(expression.X)
		if err != nil {
			return Expr{}, err
		}
		index, err := compileExpr(expression.Index)
		return Expr{Op: "index", X: &value, Y: &index}, err
	case *ast.SliceExpr:
		value, err := compileExpr(expression.X)
		if err != nil {
			return Expr{}, err
		}
		arguments := []Expr{}
		for _, bound := range []ast.Expr{expression.Low, expression.High} {
			if bound == nil {
				arguments = append(arguments, Expr{Op: "missing"})
			} else {
				compiled, err := compileExpr(bound)
				if err != nil {
					return Expr{}, err
				}
				arguments = append(arguments, compiled)
			}
		}
		return Expr{Op: "slice", X: &value, Args: arguments}, nil
	case *ast.CompositeLit:
		typeExpression, err := compileType(expression.Type)
		if err != nil {
			return Expr{}, err
		}
		result := Expr{Op: "composite", Type: &typeExpression}
		for _, element := range expression.Elts {
			if pair, ok := element.(*ast.KeyValueExpr); ok {
				key, err := compileExpr(pair.Key)
				if err != nil {
					return Expr{}, err
				}
				value, err := compileExpr(pair.Value)
				if err != nil {
					return Expr{}, err
				}
				result.Elements = append(result.Elements, Element{Key: &key, Value: value})
			} else {
				value, err := compileExpr(element)
				if err != nil {
					return Expr{}, err
				}
				result.Elements = append(result.Elements, Element{Value: value})
			}
		}
		return result, nil
	case *ast.FuncLit:
		function, err := compileFunction("", expression.Type, expression.Body)
		return Expr{Op: "function", Function: &function}, err
	case *ast.StarExpr:
		value, err := compileExpr(expression.X)
		return Expr{Op: "deref", X: &value}, err
	case *ast.TypeAssertExpr:
		value, err := compileExpr(expression.X)
		if err != nil {
			return Expr{}, err
		}
		asserted, err := compileType(expression.Type)
		return Expr{Op: "assert", X: &value, Type: &asserted}, err
	default:
		if typeExpression, err := compileType(expression); err == nil {
			return Expr{Op: "type", Type: &typeExpression}, nil
		}
		return Expr{}, fmt.Errorf("unsupported portable expression %T", expression)
	}
}

func compileType(expression ast.Expr) (Type, error) {
	switch expression := expression.(type) {
	case *ast.Ident:
		return Type{Kind: "named", Name: expression.Name}, nil
	case *ast.SelectorExpr:
		return Type{Kind: "named", Name: typeName(expression)}, nil
	case *ast.StarExpr:
		element, err := compileType(expression.X)
		return Type{Kind: "pointer", Elem: &element}, err
	case *ast.ArrayType:
		element, err := compileType(expression.Elt)
		if err != nil {
			return Type{}, err
		}
		length := -1
		if expression.Len != nil {
			literal, ok := expression.Len.(*ast.BasicLit)
			if !ok {
				return Type{}, fmt.Errorf("nonliteral array length")
			}
			length, err = strconv.Atoi(literal.Value)
			if err != nil {
				return Type{}, err
			}
		}
		return Type{Kind: "slice", Elem: &element, Length: length}, nil
	case *ast.MapType:
		key, err := compileType(expression.Key)
		if err != nil {
			return Type{}, err
		}
		element, err := compileType(expression.Value)
		return Type{Kind: "map", Key: &key, Elem: &element}, err
	case *ast.FuncType:
		return Type{Kind: "function"}, nil
	case *ast.InterfaceType:
		return Type{Kind: "any"}, nil
	default:
		return Type{}, fmt.Errorf("unsupported portable type %T", expression)
	}
}

func typeName(expression ast.Expr) string {
	switch expression := expression.(type) {
	case *ast.Ident:
		return expression.Name
	case *ast.SelectorExpr:
		return typeName(expression.X) + "." + expression.Sel.Name
	case *ast.StarExpr:
		return typeName(expression.X)
	}
	return ""
}
