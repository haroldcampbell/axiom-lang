package portable

import (
	"encoding/base64"
	"errors"
	"fmt"
	"io"
	"math"
	"os"
	"reflect"
	"sort"
	"strconv"
	"strings"
)

const maxCallDepth = 1024

type Host interface {
	Call(name string, arguments []any) ([]any, bool, error)
	Get(value any, name string) (any, bool, error)
	Set(value any, name string, replacement any) (bool, error)
	CallMethod(value any, name string, arguments []any) ([]any, bool, error)
}

type EmptyHost struct{}

func (EmptyHost) Call(string, []any) ([]any, bool, error) { return nil, false, nil }
func (EmptyHost) Get(any, string) (any, bool, error)      { return nil, false, nil }
func (EmptyHost) Set(any, string, any) (bool, error)      { return false, nil }
func (EmptyHost) CallMethod(any, string, []any) ([]any, bool, error) {
	return nil, false, nil
}

type Runtime struct {
	program   Program
	functions map[string]Function
	types     map[string]TypeDecl
	host      Host
	depth     int
}

type ExitError struct{ Status int }

func (err ExitError) Error() string { return fmt.Sprintf("exit %d", err.Status) }

type cell struct{ value any }

type environment struct {
	parent *environment
	values map[string]*cell
}

type symbol string
type multiValue []any

type closure struct {
	function Function
	env      *environment
}

type recordValue struct {
	typeName string
	fields   map[string]any
}

type mapValue struct {
	element Type
	entries map[string]any
}

type sliceValue struct {
	items   []any
	element Type
}

// Strings copies a portable or host string slice across the host-ABI boundary.
func Strings(value any) []string {
	var items []any
	switch values := value.(type) {
	case *sliceValue:
		items = values.items
	case []any:
		items = values
	case []string:
		return append([]string(nil), values...)
	default:
		return nil
	}
	result := make([]string, len(items))
	for index, item := range items {
		result[index], _ = item.(string)
	}
	return result
}

type arrayValue struct {
	items   []any
	element Type
}

type flow struct {
	kind   string
	values []any
}

func NewRuntime(program Program, host Host) *Runtime {
	if host == nil {
		host = EmptyHost{}
	}
	runtime := &Runtime{program: program, functions: map[string]Function{}, types: map[string]TypeDecl{}, host: host}
	if aware, ok := host.(interface{ BindRuntime(*Runtime) }); ok {
		aware.BindRuntime(runtime)
	}
	for _, function := range program.Functions {
		runtime.functions[qualified(function.Module, function.Name)] = function
	}
	for _, declaration := range program.Types {
		runtime.types[qualified(declaration.Module, declaration.Name)] = declaration
	}
	return runtime
}

func (runtime *Runtime) CallValue(callable any, arguments []any) ([]any, error) {
	return runtime.call(callable, arguments, nil, "")
}

func Run(artifact []byte, host Host, stdout, stderr io.Writer, arguments []string) int {
	program, err := Decode(artifact)
	if err != nil {
		fmt.Fprintf(stderr, "artifact: %v\n", err)
		return 2
	}
	runtime := NewRuntime(program, host)
	values, err := runtime.Call(program.Entry, nil)
	if err != nil {
		var exit ExitError
		if errors.As(err, &exit) {
			return exit.Status
		}
		fmt.Fprintf(stderr, "runtime: %v\n", err)
		return 2
	}
	if program.Driver {
		if len(values) != 1 {
			fmt.Fprintln(stderr, "runtime: compiler entry returned an invalid result")
			return 2
		}
		return int(asInteger(values[0]))
	}
	if len(values) != 1 {
		fmt.Fprintln(stderr, "runtime: entry returned an invalid result")
		return 2
	}
	fmt.Fprintln(stdout, asInteger(values[0]))
	return 0
}

func stringValues(values []string) []any {
	result := make([]any, len(values))
	for index, value := range values {
		result[index] = value
	}
	return result
}

func (runtime *Runtime) Call(name string, arguments []any) ([]any, error) {
	function, ok := runtime.functions[name]
	if !ok {
		return nil, fmt.Errorf("unknown function %s", name)
	}
	return runtime.callFunction(function, nil, arguments)
}

func (runtime *Runtime) callFunction(function Function, captured *environment, arguments []any) ([]any, error) {
	if runtime.depth >= maxCallDepth {
		return nil, errors.New("call depth limit exceeded")
	}
	if len(arguments) != len(function.Params) {
		return nil, fmt.Errorf("%s expects %d arguments, received %d", function.Name, len(function.Params), len(arguments))
	}
	runtime.depth++
	defer func() { runtime.depth-- }()
	env := &environment{parent: captured, values: map[string]*cell{}}
	for index, name := range function.Params {
		env.values[name] = &cell{value: arguments[index]}
	}
	result, err := runtime.exec(function.Body, env, function.Module)
	if err != nil {
		return nil, err
	}
	if result.kind == "return" {
		return result.values, nil
	}
	return nil, nil
}

func (runtime *Runtime) exec(statements []Stmt, env *environment, module string) (flow, error) {
	for index := 0; index < len(statements); index++ {
		statement := statements[index]
		result, err := runtime.execStmt(statement, env, module)
		if result.kind == "goto" && err == nil {
			target := -1
			for candidate, item := range statements {
				if item.Op == "label" && item.Name == result.values[0].(string) {
					target = candidate
					break
				}
			}
			if target < 0 {
				return flow{}, fmt.Errorf("unknown label %s", result.values[0])
			}
			index = target - 1
			continue
		}
		if err != nil || result.kind != "" {
			return result, err
		}
	}
	return flow{}, nil
}

func (runtime *Runtime) execStmt(statement Stmt, env *environment, module string) (flow, error) {
	switch statement.Op {
	case "block":
		return runtime.exec(statement.Body, &environment{parent: env, values: map[string]*cell{}}, module)
	case "return":
		values, err := runtime.evalList(statement.Exprs, env, module)
		return flow{kind: "return", values: values}, err
	case "expr":
		_, err := runtime.eval(*statement.Expr, env, module)
		return flow{}, err
	case "declare":
		values, err := runtime.evalList(statement.Exprs, env, module)
		if err != nil {
			return flow{}, err
		}
		for index, name := range statement.Names {
			var value any
			if index < len(values) {
				value = values[index]
			}
			if index < len(statement.Types) && statement.Types[index].Kind == "slice" && statement.Types[index].Length >= 0 {
				value = cloneArray(value)
			}
			env.values[name] = &cell{value: value}
		}
		return flow{}, nil
	case "assign":
		values, err := runtime.evalList(statement.Exprs, env, module)
		if err != nil {
			return flow{}, err
		}
		if len(values) != len(statement.Left) {
			return flow{}, fmt.Errorf("assignment count mismatch")
		}
		for index, left := range statement.Left {
			value := values[index]
			if statement.Token != "=" && statement.Token != ":=" {
				current, err := runtime.eval(left, env, module)
				if err != nil {
					return flow{}, err
				}
				value, err = binaryOp(strings.TrimSuffix(statement.Token, "="), current, value)
				if err != nil {
					return flow{}, err
				}
			}
			if err := runtime.assign(left, value, env, module, statement.Token == ":="); err != nil {
				return flow{}, err
			}
		}
		return flow{}, nil
	case "incdec":
		current, err := runtime.eval(*statement.Expr, env, module)
		if err != nil {
			return flow{}, err
		}
		delta := int64(1)
		if statement.Token == "--" {
			delta = -1
		}
		return flow{}, runtime.assign(*statement.Expr, asInteger(current)+delta, env, module, false)
	case "if":
		scope := &environment{parent: env, values: map[string]*cell{}}
		if statement.Init != nil {
			if result, err := runtime.execStmt(*statement.Init, scope, module); err != nil || result.kind != "" {
				return result, err
			}
		}
		condition, err := runtime.eval(*statement.Expr, scope, module)
		if err != nil {
			return flow{}, err
		}
		if truth(condition) {
			return runtime.exec(statement.Body, scope, module)
		}
		return runtime.exec(statement.Else, scope, module)
	case "for":
		scope := &environment{parent: env, values: map[string]*cell{}}
		if statement.Init != nil {
			if result, err := runtime.execStmt(*statement.Init, scope, module); err != nil || result.kind != "" {
				return result, err
			}
		}
		for {
			if statement.Expr != nil {
				condition, err := runtime.eval(*statement.Expr, scope, module)
				if err != nil {
					return flow{}, err
				}
				if !truth(condition) {
					break
				}
			}
			result, err := runtime.exec(statement.Body, scope, module)
			if err != nil || result.kind == "return" {
				return result, err
			}
			if result.kind == "break" {
				break
			}
			if statement.Post != nil {
				if _, err := runtime.execStmt(*statement.Post, scope, module); err != nil {
					return flow{}, err
				}
			}
		}
		return flow{}, nil
	case "range":
		value, err := runtime.eval(*statement.Expr, env, module)
		if err != nil {
			return flow{}, err
		}
		items := rangeItems(value)
		for _, item := range items {
			scope := &environment{parent: env, values: map[string]*cell{}}
			for index, name := range statement.Names {
				if name != "" {
					scope.values[name] = &cell{value: item[index]}
				}
			}
			result, err := runtime.exec(statement.Body, scope, module)
			if err != nil || result.kind == "return" {
				return result, err
			}
			if result.kind == "break" {
				break
			}
		}
		return flow{}, nil
	case "switch":
		scope := &environment{parent: env, values: map[string]*cell{}}
		if statement.Init != nil {
			if result, err := runtime.execStmt(*statement.Init, scope, module); err != nil || result.kind != "" {
				return result, err
			}
		}
		var target any = true
		if statement.Expr != nil {
			value, err := runtime.eval(*statement.Expr, scope, module)
			if err != nil {
				return flow{}, err
			}
			target = value
		}
		fallingThrough := false
		for _, branch := range statement.Cases {
			matched := fallingThrough || len(branch.Exprs) == 0
			for _, expression := range branch.Exprs {
				value, err := runtime.eval(expression, scope, module)
				if err != nil {
					return flow{}, err
				}
				if equal(target, value) {
					matched = true
					break
				}
			}
			if matched {
				result, err := runtime.exec(branch.Body, scope, module)
				if result.kind == "break" {
					return flow{}, err
				}
				if result.kind == "fallthrough" && err == nil {
					fallingThrough = true
					continue
				}
				return result, err
			}
		}
		return flow{}, nil
	case "branch":
		if statement.Token == "goto" {
			return flow{kind: "goto", values: []any{statement.Name}}, nil
		}
		return flow{kind: statement.Token}, nil
	case "label":
		return runtime.exec(statement.Body, env, module)
	default:
		return flow{}, fmt.Errorf("unsupported statement %s", statement.Op)
	}
}

func (runtime *Runtime) evalList(expressions []Expr, env *environment, module string) ([]any, error) {
	var result []any
	for _, expression := range expressions {
		value, err := runtime.eval(expression, env, module)
		if err != nil {
			return nil, err
		}
		if multiple, ok := value.(multiValue); ok {
			result = append(result, multiple...)
		} else {
			result = append(result, value)
		}
	}
	return result, nil
}

func (runtime *Runtime) eval(expression Expr, env *environment, module string) (any, error) {
	switch expression.Op {
	case "name":
		if value, ok := env.get(expression.Name); ok {
			return value, nil
		}
		switch expression.Name {
		case "true":
			return true, nil
		case "false":
			return false, nil
		case "nil":
			return nil, nil
		}
		return symbol(expression.Name), nil
	case "literal":
		switch expression.Token {
		case "INT":
			return strconv.ParseInt(expression.Text, 0, 64)
		case "CHAR":
			runes := []rune(expression.Text)
			if len(runes) != 1 {
				return nil, errors.New("invalid character literal")
			}
			return int64(runes[0]), nil
		case "STRING_BASE64":
			value, err := base64.RawStdEncoding.DecodeString(expression.Text)
			return string(value), err
		default:
			return expression.Text, nil
		}
	case "binary":
		left, err := runtime.eval(*expression.X, env, module)
		if err != nil {
			return nil, err
		}
		if expression.Token == "&&" && !truth(left) {
			return false, nil
		}
		if expression.Token == "||" && truth(left) {
			return true, nil
		}
		right, err := runtime.eval(*expression.Y, env, module)
		if err != nil {
			return nil, err
		}
		return binaryOp(expression.Token, left, right)
	case "unary":
		if expression.Token == "&" && expression.X.Op == "name" {
			if target, ok := env.find(expression.X.Name); ok {
				reflected := reflect.ValueOf(target.value)
				if reflected.IsValid() && reflected.Kind() == reflect.Pointer {
					return target.value, nil
				}
				return target, nil
			}
			return nil, fmt.Errorf("unknown address target %s", expression.X.Name)
		}
		if expression.Token == "-" && expression.X.Op == "literal" && expression.X.Token == "INT" {
			return strconv.ParseInt("-"+expression.X.Text, 0, 64)
		}
		value, err := runtime.eval(*expression.X, env, module)
		if err != nil {
			return nil, err
		}
		switch expression.Token {
		case "!":
			return !truth(value), nil
		case "-":
			return -asInteger(value), nil
		case "+":
			return asInteger(value), nil
		default:
			return nil, fmt.Errorf("unsupported unary operator %s", expression.Token)
		}
	case "select":
		value, err := runtime.eval(*expression.X, env, module)
		if err != nil {
			return nil, err
		}
		if name, ok := value.(symbol); ok {
			if selected, ok, err := runtime.host.Get(string(name), expression.Name); ok || err != nil {
				return selected, err
			}
			return symbol(string(name) + "." + expression.Name), nil
		}
		if record, ok := value.(*recordValue); ok {
			return record.fields[expression.Name], nil
		}
		if selected, ok, err := runtime.host.Get(value, expression.Name); ok || err != nil {
			return selected, err
		}
		return methodValue{receiver: value, name: expression.Name}, nil
	case "index":
		value, err := runtime.eval(*expression.X, env, module)
		if err != nil {
			return nil, err
		}
		index, err := runtime.eval(*expression.Y, env, module)
		if err != nil {
			return nil, err
		}
		if expression.Token == "comma-ok" {
			item, present, err := indexValueOK(value, index)
			return multiValue{item, present}, err
		}
		return indexValue(value, index)
	case "slice":
		value, err := runtime.eval(*expression.X, env, module)
		if err != nil {
			return nil, err
		}
		low, high := int64(0), int64(-1)
		if expression.Args[0].Op != "missing" {
			bound, err := runtime.eval(expression.Args[0], env, module)
			if err != nil {
				return nil, err
			}
			low = asInteger(bound)
		}
		if expression.Args[1].Op != "missing" {
			bound, err := runtime.eval(expression.Args[1], env, module)
			if err != nil {
				return nil, err
			}
			high = asInteger(bound)
		}
		return slice(value, low, high)
	case "call":
		callable, err := runtime.eval(*expression.X, env, module)
		if err != nil {
			return nil, err
		}
		arguments, err := runtime.evalList(expression.Args, env, module)
		if err != nil {
			return nil, err
		}
		values, err := runtime.call(callable, arguments, env, module)
		if err != nil {
			return nil, err
		}
		if len(values) == 1 {
			return values[0], nil
		}
		return multiValue(values), nil
	case "composite":
		return runtime.composite(expression, env, module)
	case "function":
		function := *expression.Function
		function.Module = module
		return closure{function: function, env: env}, nil
	case "deref":
		value, err := runtime.eval(*expression.X, env, module)
		if pointer, ok := value.(*cell); ok {
			return pointer.value, err
		}
		return nil, errors.New("cannot dereference value")
	case "assert":
		value, err := runtime.eval(*expression.X, env, module)
		if err != nil {
			return nil, err
		}
		if matchesType(value, *expression.Type) {
			return multiValue{convert(*expression.Type, value), true}, nil
		}
		return multiValue{zero(*expression.Type), false}, nil
	case "type":
		return typeValue{value: *expression.Type}, nil
	default:
		return nil, fmt.Errorf("unsupported expression %s", expression.Op)
	}
}

type methodValue struct {
	receiver any
	name     string
}

type typeValue struct{ value Type }

func (runtime *Runtime) call(callable any, arguments []any, env *environment, module string) ([]any, error) {
	switch callable := callable.(type) {
	case closure:
		return runtime.callFunction(callable.function, callable.env, arguments)
	case methodValue:
		if values, ok, err := runtime.host.CallMethod(callable.receiver, callable.name, arguments); ok || err != nil {
			return values, err
		}
		return nil, fmt.Errorf("unknown method %s on %T", callable.name, callable.receiver)
	case typeValue:
		if len(arguments) != 1 {
			return nil, errors.New("conversion expects one argument")
		}
		return []any{convert(callable.value, arguments[0])}, nil
	case symbol:
		name := string(callable)
		if name == "path.WithTemp" {
			if len(arguments) != 1 {
				return nil, errors.New("path.WithTemp expects one argument")
			}
			file, err := os.CreateTemp("", "axiom-file-")
			if err != nil {
				return []any{false}, nil
			}
			path := file.Name()
			if err := file.Close(); err != nil {
				_ = os.Remove(path)
				return []any{false}, nil
			}
			values, callErr := runtime.call(arguments[0], []any{path}, env, module)
			removeErr := os.Remove(path)
			if callErr != nil {
				return nil, callErr
			}
			if len(values) != 1 {
				return nil, errors.New("path.WithTemp callback returned an invalid result")
			}
			return []any{truth(values[0]) && removeErr == nil}, nil
		}
		if values, ok, err := runtime.builtin(name, arguments); ok || err != nil {
			return values, err
		}
		qualifiedName := name
		if !strings.Contains(name, ".") && module != "" && module != "main" {
			qualifiedName = qualified(module, name)
		}
		if function, ok := runtime.functions[qualifiedName]; ok {
			return runtime.callFunction(function, nil, arguments)
		}
		if function, ok := runtime.functions[name]; ok {
			return runtime.callFunction(function, nil, arguments)
		}
		var suffixMatch *Function
		for candidateName, candidate := range runtime.functions {
			if strings.HasSuffix(candidateName, "."+name) {
				if suffixMatch != nil {
					suffixMatch = nil
					break
				}
				copy := candidate
				suffixMatch = &copy
			}
		}
		if suffixMatch != nil {
			return runtime.callFunction(*suffixMatch, nil, arguments)
		}
		if values, ok, err := runtime.host.Call(name, arguments); ok || err != nil {
			return values, err
		}
		if isTypeName(name) {
			if len(arguments) != 1 {
				return nil, errors.New("conversion expects one argument")
			}
			return []any{convert(Type{Kind: "named", Name: name}, arguments[0])}, nil
		}
		return nil, fmt.Errorf("unknown function %s", name)
	default:
		return nil, fmt.Errorf("value is not callable")
	}
}

func (runtime *Runtime) builtin(name string, arguments []any) ([]any, bool, error) {
	switch name {
	case "len":
		if len(arguments) != 1 {
			return nil, true, errors.New("len expects one argument")
		}
		return []any{int64(length(arguments[0]))}, true, nil
	case "make":
		if len(arguments) == 0 {
			return nil, true, errors.New("make expects a type")
		}
		typed, ok := arguments[0].(typeValue)
		if !ok {
			return nil, true, errors.New("make expects a type")
		}
		switch typed.value.Kind {
		case "map":
			return []any{&mapValue{element: *typed.value.Elem, entries: map[string]any{}}}, true, nil
		case "slice":
			length := 0
			if len(arguments) > 1 {
				length = int(asInteger(arguments[1]))
			}
			items := make([]any, length)
			for index := range items {
				items[index] = zero(*typed.value.Elem)
			}
			return []any{&sliceValue{items: items, element: *typed.value.Elem}}, true, nil
		default:
			return nil, true, errors.New("unsupported make type")
		}
	case "new":
		if len(arguments) != 1 {
			return nil, true, errors.New("new expects a type")
		}
		typed, ok := arguments[0].(typeValue)
		if ok {
			return []any{&cell{value: zero(typed.value)}}, true, nil
		}
		if name, ok := arguments[0].(symbol); ok && isTypeName(string(name)) {
			return []any{&cell{value: zero(Type{Kind: "named", Name: string(name)})}}, true, nil
		}
		return nil, true, errors.New("new expects a type")
	case "append":
		if len(arguments) < 2 {
			return nil, true, errors.New("append expects values")
		}
		slice, ok := arguments[0].(*sliceValue)
		if !ok {
			return nil, true, errors.New("append expects a slice")
		}
		items := append(slice.items, arguments[1:]...)
		return []any{&sliceValue{items: items, element: slice.element}}, true, nil
	case "cap":
		if len(arguments) != 1 {
			return nil, true, errors.New("cap expects one argument")
		}
		switch value := arguments[0].(type) {
		case *sliceValue:
			return []any{int64(cap(value.items))}, true, nil
		case *arrayValue:
			return []any{int64(len(value.items))}, true, nil
		case []byte:
			return []any{int64(cap(value))}, true, nil
		}
		return []any{int64(0)}, true, nil
	case "copy":
		if len(arguments) != 2 {
			return nil, true, errors.New("copy expects two arguments")
		}
		return []any{int64(copyValues(arguments[0], arguments[1]))}, true, nil
	case "delete":
		if len(arguments) != 2 {
			return nil, true, errors.New("delete expects map and key")
		}
		mapping := arguments[0].(*mapValue)
		delete(mapping.entries, mapKey(arguments[1]))
		return nil, true, nil
	case "clear":
		if len(arguments) != 1 {
			return nil, true, errors.New("clear expects one argument")
		}
		switch value := arguments[0].(type) {
		case *mapValue:
			clear(value.entries)
		case *sliceValue:
			for index := range value.items {
				value.items[index] = zero(value.element)
			}
		case *arrayValue:
			for index := range value.items {
				value.items[index] = zero(value.element)
			}
		case []byte:
			clear(value)
		}
		return nil, true, nil
	}
	return nil, false, nil
}

func (runtime *Runtime) composite(expression Expr, env *environment, module string) (any, error) {
	typeName := expression.Type.Name
	if expression.Type.Kind == "map" {
		value := &mapValue{element: *expression.Type.Elem, entries: map[string]any{}}
		for _, element := range expression.Elements {
			key, err := runtime.eval(*element.Key, env, module)
			if err != nil {
				return nil, err
			}
			item, err := runtime.eval(element.Value, env, module)
			if err != nil {
				return nil, err
			}
			value.entries[mapKey(key)] = item
		}
		return value, nil
	}
	if expression.Type.Kind == "slice" {
		items := []any{}
		for _, element := range expression.Elements {
			item, err := runtime.eval(element.Value, env, module)
			if err != nil {
				return nil, err
			}
			items = append(items, item)
		}
		if expression.Type.Length >= 0 {
			return &arrayValue{items: items, element: *expression.Type.Elem}, nil
		}
		return &sliceValue{items: items, element: *expression.Type.Elem}, nil
	}
	declaration, ok := runtime.types[qualified(module, typeName)]
	if !ok {
		declaration = runtime.types[typeName]
	}
	value := &recordValue{typeName: typeName, fields: map[string]any{}}
	for index, element := range expression.Elements {
		name := ""
		if element.Key != nil {
			name = element.Key.Name
		} else if index < len(declaration.Fields) {
			name = declaration.Fields[index]
		}
		item, err := runtime.eval(element.Value, env, module)
		if err != nil {
			return nil, err
		}
		value.fields[name] = item
	}
	return value, nil
}

func (runtime *Runtime) assign(target Expr, value any, env *environment, module string, define bool) error {
	switch target.Op {
	case "name":
		if define {
			if existing, ok := env.values[target.Name]; ok {
				existing.value = value
			} else {
				env.values[target.Name] = &cell{value: value}
			}
			return nil
		}
		if targetCell, ok := env.find(target.Name); ok {
			if _, array := targetCell.value.(*arrayValue); array {
				value = cloneArray(value)
			}
			targetCell.value = value
			return nil
		}
		return fmt.Errorf("unknown assignment target %s", target.Name)
	case "select":
		receiver, err := runtime.eval(*target.X, env, module)
		if err != nil {
			return err
		}
		if record, ok := receiver.(*recordValue); ok {
			record.fields[target.Name] = value
			return nil
		}
		if ok, err := runtime.host.Set(receiver, target.Name, value); ok || err != nil {
			return err
		}
		return fmt.Errorf("unknown field %s", target.Name)
	case "index":
		receiver, err := runtime.eval(*target.X, env, module)
		if err != nil {
			return err
		}
		index, err := runtime.eval(*target.Y, env, module)
		if err != nil {
			return err
		}
		switch receiver := receiver.(type) {
		case *sliceValue:
			position := int(asInteger(index))
			if position < 0 || position >= len(receiver.items) {
				return errors.New("index out of range")
			}
			receiver.items[position] = value
		case *mapValue:
			receiver.entries[mapKey(index)] = value
		case *arrayValue:
			position := int(asInteger(index))
			if position < 0 || position >= len(receiver.items) {
				return errors.New("index out of range")
			}
			receiver.items[position] = value
		default:
			reflected := reflect.ValueOf(receiver)
			if reflected.Kind() != reflect.Slice {
				return errors.New("value is not index-assignable")
			}
			position := int(asInteger(index))
			if position < 0 || position >= reflected.Len() {
				return errors.New("index out of range")
			}
			converted, err := reflectedValue(value, reflected.Type().Elem())
			if err != nil {
				return err
			}
			reflected.Index(position).Set(converted)
		}
		return nil
	case "deref":
		receiver, err := runtime.eval(*target.X, env, module)
		if err != nil {
			return err
		}
		pointer, ok := receiver.(*cell)
		if !ok {
			return errors.New("cannot assign through value")
		}
		pointer.value = value
		return nil
	default:
		return errors.New("unsupported assignment target")
	}
}

func (env *environment) find(name string) (*cell, bool) {
	for scope := env; scope != nil; scope = scope.parent {
		if value, ok := scope.values[name]; ok {
			return value, true
		}
	}
	return nil, false
}

func (env *environment) get(name string) (any, bool) {
	value, ok := env.find(name)
	if !ok {
		return nil, false
	}
	return value.value, true
}

func binaryOp(operator string, left, right any) (any, error) {
	switch operator {
	case "==":
		return equal(left, right), nil
	case "!=":
		return !equal(left, right), nil
	case "&&":
		return truth(left) && truth(right), nil
	case "||":
		return truth(left) || truth(right), nil
	case "+":
		if text, ok := left.(string); ok {
			return text + fmt.Sprint(right), nil
		}
		return asInteger(left) + asInteger(right), nil
	case "-":
		return asInteger(left) - asInteger(right), nil
	case "*":
		return asInteger(left) * asInteger(right), nil
	case "/":
		if asInteger(right) == 0 {
			return nil, errors.New("division by zero")
		}
		return asInteger(left) / asInteger(right), nil
	case "%":
		return asInteger(left) % asInteger(right), nil
	case "<":
		return compare(left, right) < 0, nil
	case "<=":
		return compare(left, right) <= 0, nil
	case ">":
		return compare(left, right) > 0, nil
	case ">=":
		return compare(left, right) >= 0, nil
	case "&":
		return asInteger(left) & asInteger(right), nil
	case "|":
		return asInteger(left) | asInteger(right), nil
	case "^":
		return asInteger(left) ^ asInteger(right), nil
	case "&^":
		return asInteger(left) &^ asInteger(right), nil
	case "<<":
		return asInteger(left) << uint(asInteger(right)), nil
	case ">>":
		return asInteger(left) >> uint(asInteger(right)), nil
	}
	return nil, fmt.Errorf("unsupported binary operator %s", operator)
}

func truth(value any) bool {
	result, ok := value.(bool)
	return ok && result
}

func asInteger(value any) int64 {
	switch value := value.(type) {
	case int:
		return int64(value)
	case int32:
		return int64(value)
	case int64:
		return value
	case byte:
		return int64(value)
	}
	return 0
}

func equal(left, right any) bool {
	switch left := left.(type) {
	case int64, int32, int, byte:
		return asInteger(left) == asInteger(right)
	case string:
		right, ok := right.(string)
		return ok && left == right
	case bool:
		right, ok := right.(bool)
		return ok && left == right
	case nil:
		return right == nil
	default:
		return left == right
	}
}

func compare(left, right any) int {
	if leftText, ok := left.(string); ok {
		rightText, _ := right.(string)
		return strings.Compare(leftText, rightText)
	}
	leftInteger, rightInteger := asInteger(left), asInteger(right)
	if leftInteger < rightInteger {
		return -1
	}
	if leftInteger > rightInteger {
		return 1
	}
	return 0
}

func indexValue(value, index any) (any, error) {
	switch value := value.(type) {
	case string:
		position := int(asInteger(index))
		if position < 0 || position >= len(value) {
			return nil, errors.New("index out of range")
		}
		return int64(value[position]), nil
	case *sliceValue:
		position := int(asInteger(index))
		if position < 0 || position >= len(value.items) {
			return nil, errors.New("index out of range")
		}
		return value.items[position], nil
	case *arrayValue:
		position := int(asInteger(index))
		if position < 0 || position >= len(value.items) {
			return nil, errors.New("index out of range")
		}
		return value.items[position], nil
	case *mapValue:
		item, ok := value.entries[mapKey(index)]
		if !ok {
			return zero(value.element), nil
		}
		return item, nil
	default:
		reflected := reflect.ValueOf(value)
		if reflected.Kind() != reflect.Slice && reflected.Kind() != reflect.Array {
			return nil, errors.New("value is not indexable")
		}
		position := int(asInteger(index))
		if position < 0 || position >= reflected.Len() {
			return nil, errors.New("index out of range")
		}
		return reflected.Index(position).Interface(), nil
	}
}

func indexValueOK(value, index any) (any, bool, error) {
	if mapping, ok := value.(*mapValue); ok {
		item, present := mapping.entries[mapKey(index)]
		if !present {
			item = zero(mapping.element)
		}
		return item, present, nil
	}
	item, err := indexValue(value, index)
	return item, err == nil, err
}

func slice(value any, low, high int64) (any, error) {
	switch value := value.(type) {
	case string:
		if high < 0 {
			high = int64(len(value))
		}
		if low < 0 || high < low || high > int64(len(value)) {
			return nil, errors.New("slice bounds out of range")
		}
		return value[low:high], nil
	case *sliceValue:
		if high < 0 {
			high = int64(len(value.items))
		}
		if low < 0 || high < low || high > int64(cap(value.items)) {
			return nil, errors.New("slice bounds out of range")
		}
		return &sliceValue{items: value.items[low:high], element: value.element}, nil
	case *arrayValue:
		if high < 0 {
			high = int64(len(value.items))
		}
		if low < 0 || high < low || high > int64(len(value.items)) {
			return nil, errors.New("slice bounds out of range")
		}
		return &sliceValue{items: value.items[low:high], element: value.element}, nil
	default:
		reflected := reflect.ValueOf(value)
		if !reflected.IsValid() || (reflected.Kind() != reflect.Slice && reflected.Kind() != reflect.Array) {
			return nil, errors.New("value is not sliceable")
		}
		if high < 0 {
			high = int64(reflected.Len())
		}
		if low < 0 || high < low || high > int64(reflected.Len()) {
			return nil, errors.New("slice bounds out of range")
		}
		result := make([]any, high-low)
		for index := low; index < high; index++ {
			result[index-low] = reflected.Index(int(index)).Interface()
		}
		return &sliceValue{items: result, element: Type{Kind: "any"}}, nil
	}
}

func length(value any) int {
	switch value := value.(type) {
	case string:
		return len(value)
	case *sliceValue:
		return len(value.items)
	case *arrayValue:
		return len(value.items)
	case *mapValue:
		return len(value.entries)
	}
	reflected := reflect.ValueOf(value)
	if reflected.IsValid() && (reflected.Kind() == reflect.Slice || reflected.Kind() == reflect.Array || reflected.Kind() == reflect.Map) {
		return reflected.Len()
	}
	return 0
}

func rangeItems(value any) [][2]any {
	var result [][2]any
	switch value := value.(type) {
	case *sliceValue:
		for index, item := range value.items {
			result = append(result, [2]any{int64(index), item})
		}
	case *arrayValue:
		for index, item := range value.items {
			result = append(result, [2]any{int64(index), item})
		}
	case string:
		for index, item := range value {
			result = append(result, [2]any{int64(index), int64(item)})
		}
	case *mapValue:
		keys := make([]string, 0, len(value.entries))
		for key := range value.entries {
			keys = append(keys, key)
		}
		sort.Strings(keys)
		for _, key := range keys {
			result = append(result, [2]any{keyValue(key), value.entries[key]})
		}
	}
	reflected := reflect.ValueOf(value)
	if reflected.IsValid() && (reflected.Kind() == reflect.Slice || reflected.Kind() == reflect.Array) {
		for index := 0; index < reflected.Len(); index++ {
			result = append(result, [2]any{int64(index), reflected.Index(index).Interface()})
		}
	}
	return result
}

func mapKey(value any) string {
	switch value := value.(type) {
	case string:
		return "s:" + value
	case bool:
		return "b:" + strconv.FormatBool(value)
	default:
		return "i:" + strconv.FormatInt(asInteger(value), 10)
	}
}

func keyValue(value string) any {
	if strings.HasPrefix(value, "s:") {
		return value[2:]
	}
	if strings.HasPrefix(value, "b:") {
		return value == "b:true"
	}
	result, _ := strconv.ParseInt(strings.TrimPrefix(value, "i:"), 10, 64)
	return result
}

func zero(value Type) any {
	if value.Kind == "pointer" {
		return (*cell)(nil)
	}
	if value.Kind == "slice" && value.Length >= 0 {
		items := make([]any, value.Length)
		for index := range items {
			items[index] = zero(*value.Elem)
		}
		return &arrayValue{items: items, element: *value.Elem}
	}
	if value.Kind == "named" {
		switch value.Name {
		case "bool":
			return false
		case "string", "text":
			return ""
		case "int", "int32", "i32", "byte":
			return int64(0)
		}
	}
	return nil
}

func cloneArray(value any) any {
	array, ok := value.(*arrayValue)
	if !ok {
		return value
	}
	return &arrayValue{items: append([]any(nil), array.items...), element: array.element}
}

func copyValues(target, source any) int {
	if bytes, ok := target.([]byte); ok {
		return copy(bytes, Bytes(source))
	}
	targetItems := valueItems(target)
	sourceItems := valueItems(source)
	return copy(targetItems, sourceItems)
}

func valueItems(value any) []any {
	switch value := value.(type) {
	case *sliceValue:
		return value.items
	case *arrayValue:
		return value.items
	}
	return nil
}

func convert(target Type, value any) any {
	if target.Kind == "slice" && target.Elem != nil && target.Elem.Name == "byte" {
		switch value := value.(type) {
		case string:
			return []byte(value)
		case []byte:
			return append([]byte(nil), value...)
		case *sliceValue:
			return Bytes(value)
		}
	}
	switch target.Name {
	case "string", "text":
		if bytes, ok := value.([]byte); ok {
			return string(bytes)
		}
		if _, ok := value.(*sliceValue); ok {
			return string(Bytes(value))
		}
		return fmt.Sprint(value)
	case "bool":
		return truth(value)
	case "byte":
		return int64(byte(asInteger(value)))
	case "int32", "i32":
		integer := asInteger(value)
		if integer > math.MaxInt32 || integer < math.MinInt32 {
			return int64(int32(integer))
		}
		return integer
	case "int":
		return asInteger(value)
	}
	return value
}

func matchesType(value any, target Type) bool {
	if value == nil {
		return target.Kind == "pointer" || target.Kind == "slice" || target.Kind == "map" || target.Kind == "any"
	}
	if target.Kind == "any" {
		return true
	}
	switch target.Name {
	case "string", "text":
		_, ok := value.(string)
		return ok
	case "bool":
		_, ok := value.(bool)
		return ok
	case "byte", "int", "int32", "i32":
		switch value.(type) {
		case int, int32, int64, byte:
			return true
		}
	}
	return false
}

func reflectedValue(value any, target reflect.Type) (reflect.Value, error) {
	if value == nil {
		return reflect.Zero(target), nil
	}
	reflected := reflect.ValueOf(value)
	if reflected.Type().AssignableTo(target) {
		return reflected, nil
	}
	if reflected.Type().ConvertibleTo(target) {
		return reflected.Convert(target), nil
	}
	integer := asInteger(value)
	switch target.Kind() {
	case reflect.Int, reflect.Int8, reflect.Int16, reflect.Int32, reflect.Int64:
		converted := reflect.New(target).Elem()
		converted.SetInt(integer)
		return converted, nil
	case reflect.Uint, reflect.Uint8, reflect.Uint16, reflect.Uint32, reflect.Uint64:
		converted := reflect.New(target).Elem()
		converted.SetUint(uint64(integer))
		return converted, nil
	}
	return reflect.Value{}, fmt.Errorf("cannot convert %T to %s", value, target)
}

func Bytes(value any) []byte {
	if data, ok := value.([]byte); ok {
		return data
	}
	if values, ok := value.(*sliceValue); ok {
		data := make([]byte, len(values.items))
		for index, item := range values.items {
			data[index] = byte(asInteger(item))
		}
		return data
	}
	return nil
}

func Record(value any) (string, map[string]any, bool) {
	record, ok := value.(*recordValue)
	if !ok {
		return "", nil, false
	}
	fields := make(map[string]any, len(record.fields))
	for name, field := range record.fields {
		fields[name] = field
	}
	return record.typeName, fields, true
}

func NewRecord(typeName string, fields map[string]any) any {
	copyOfFields := make(map[string]any, len(fields))
	for name, field := range fields {
		copyOfFields[name] = field
	}
	return &recordValue{typeName: typeName, fields: copyOfFields}
}

func isTypeName(name string) bool {
	switch name {
	case "int", "int32", "i32", "byte", "string", "text", "bool":
		return true
	}
	return false
}
