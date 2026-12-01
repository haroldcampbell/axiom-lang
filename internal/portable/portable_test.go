package portable

import (
	"bytes"
	"testing"
)

const languageFixture = `package main
type Pair struct { Left int32; Right int32 }
func apply(value int32, operation func(int32) int32) int32 { return operation(value) }
func axiomEntry() int32 {
	pair := Pair{Left: 20, Right: 21}
	values := []int32{pair.Left, pair.Right}
	extra := map[string]int32{"one": 1}
	return apply(values[0]+values[1], func(value int32) int32 { return value+extra["one"] })
}
`

type runtimeAwareHost struct {
	EmptyHost
	runtime *Runtime
}

func (host *runtimeAwareHost) BindRuntime(runtime *Runtime) { host.runtime = runtime }

func TestNewRuntimeBindsRuntimeAwareHost(t *testing.T) {
	host := &runtimeAwareHost{}
	runtime := NewRuntime(Program{}, host)
	if host.runtime != runtime {
		t.Fatal("runtime-aware host was not bound")
	}
}

func TestCompileRunDeterministic(t *testing.T) {
	first, err := Compile([]Unit{{Path: "source.go", Source: languageFixture}}, false)
	if err != nil {
		t.Fatal(err)
	}
	second, err := Compile([]Unit{{Path: "renamed.go", Source: languageFixture}}, false)
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(first, second) {
		t.Fatal("equivalent builds differ")
	}
	var stdout, stderr bytes.Buffer
	if status := Run(first, nil, &stdout, &stderr, nil); status != 0 {
		t.Fatalf("status %d, stderr %s", status, stderr.String())
	}
	if stdout.String() != "42\n" || stderr.Len() != 0 {
		t.Fatalf("stdout %q, stderr %q", stdout.String(), stderr.String())
	}
}

func TestCompilePreservesInvalidUTF8StringBytes(t *testing.T) {
	artifact, err := Compile([]Unit{{Path: "source.go", Source: "package main\nfunc axiomEntry() int32 { if len(\"\\xff\") == 1 { return 42 }; return 0 }\n"}}, false)
	if err != nil {
		t.Fatal(err)
	}
	var stdout, stderr bytes.Buffer
	if status := Run(artifact, nil, &stdout, &stderr, nil); status != 0 {
		t.Fatalf("status %d, stderr %s", status, stderr.String())
	}
	if stdout.String() != "42\n" {
		t.Fatalf("stdout %q", stdout.String())
	}
}

func TestCompileConvertsTextToBytes(t *testing.T) {
	artifact, err := Compile([]Unit{{Path: "source.go", Source: "package main\nfunc axiomEntry() int32 { return int32(len([]byte(\"axiom\"))) }\n"}}, false)
	if err != nil {
		t.Fatal(err)
	}
	var stdout, stderr bytes.Buffer
	if status := Run(artifact, nil, &stdout, &stderr, nil); status != 0 {
		t.Fatalf("status %d, stderr %s", status, stderr.String())
	}
	if stdout.String() != "5\n" {
		t.Fatalf("stdout %q", stdout.String())
	}
}

func TestCompileBootstrapControlForms(t *testing.T) {
	source := `package main
func axiomEntry() int32 {
    var value any = int32(20)
    number, ok := value.(int32)
    _, wrong := value.(string)
    if !ok || wrong { return -1 }
    switch number { case 20: number++; fallthrough; default: number *= 2 }
    goto done
done:
    return number
}`
	artifact, err := Compile([]Unit{{Path: "source.go", Source: source}}, false)
	if err != nil {
		t.Fatal(err)
	}
	var stdout, stderr bytes.Buffer
	if status := Run(artifact, nil, &stdout, &stderr, nil); status != 0 {
		t.Fatalf("status %d, stderr %s", status, stderr.String())
	}
	if stdout.String() != "42\n" {
		t.Fatalf("stdout %q", stdout.String())
	}
}

func TestDecodeRejectsCorruption(t *testing.T) {
	artifact, err := Compile([]Unit{{Path: "source.go", Source: languageFixture}}, false)
	if err != nil {
		t.Fatal(err)
	}
	for _, mutation := range []func([]byte) []byte{
		func(value []byte) []byte { value[0] ^= 1; return value },
		func(value []byte) []byte { value[8]++; return value },
		func(value []byte) []byte { value[len(value)-1] ^= 1; return value },
		func(value []byte) []byte { return value[:len(value)-1] },
		func(value []byte) []byte { return append(value, 0) },
	} {
		copyOfArtifact := append([]byte(nil), artifact...)
		if _, err := Decode(mutation(copyOfArtifact)); err == nil {
			t.Fatal("corrupt artifact accepted")
		}
	}
}
