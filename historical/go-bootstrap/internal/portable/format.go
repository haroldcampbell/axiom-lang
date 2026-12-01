package portable

import (
	"bytes"
	"crypto/sha256"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
)

const (
	FormatVersion   = 1
	HostABIVersion  = 1
	MaxArtifactSize = 16 << 20
)

var magic = [8]byte{'A', 'X', 'I', 'O', 'M', 'A', 'B', 'F'}

type Program struct {
	Schema    int        `json:"schema"`
	HostABI   int        `json:"hostABI"`
	Driver    bool       `json:"driver"`
	Entry     string     `json:"entry"`
	Functions []Function `json:"functions"`
	Types     []TypeDecl `json:"types"`
}

type Function struct {
	Name   string   `json:"name"`
	Module string   `json:"module"`
	Params []string `json:"params"`
	Body   []Stmt   `json:"body"`
}

type TypeDecl struct {
	Name   string   `json:"name"`
	Module string   `json:"module"`
	Fields []string `json:"fields"`
}

type Stmt struct {
	Op    string   `json:"op"`
	Name  string   `json:"name,omitempty"`
	Token string   `json:"token,omitempty"`
	Expr  *Expr    `json:"expr,omitempty"`
	Exprs []Expr   `json:"exprs,omitempty"`
	Left  []Expr   `json:"left,omitempty"`
	Body  []Stmt   `json:"body,omitempty"`
	Else  []Stmt   `json:"else,omitempty"`
	Init  *Stmt    `json:"init,omitempty"`
	Post  *Stmt    `json:"post,omitempty"`
	Cases []Case   `json:"cases,omitempty"`
	Names []string `json:"names,omitempty"`
	Types []Type   `json:"types,omitempty"`
}

type Case struct {
	Exprs []Expr `json:"exprs,omitempty"`
	Body  []Stmt `json:"body"`
}

type Expr struct {
	Op       string    `json:"op"`
	Name     string    `json:"name,omitempty"`
	Token    string    `json:"token,omitempty"`
	Text     string    `json:"text,omitempty"`
	Type     *Type     `json:"type,omitempty"`
	X        *Expr     `json:"x,omitempty"`
	Y        *Expr     `json:"y,omitempty"`
	Args     []Expr    `json:"args,omitempty"`
	Elements []Element `json:"elements,omitempty"`
	Function *Function `json:"function,omitempty"`
}

type Element struct {
	Key   *Expr `json:"key,omitempty"`
	Value Expr  `json:"value"`
}

type Type struct {
	Kind   string `json:"kind"`
	Name   string `json:"name,omitempty"`
	Key    *Type  `json:"key,omitempty"`
	Elem   *Type  `json:"elem,omitempty"`
	Length int    `json:"length,omitempty"`
}

func Encode(program Program) ([]byte, error) {
	program.Schema = FormatVersion
	program.HostABI = HostABIVersion
	payload, err := json.Marshal(program)
	if err != nil {
		return nil, fmt.Errorf("encode program: %w", err)
	}
	return SealJSON(payload)
}

// SealJSON frames an Axiom-produced canonical ABF payload. Decode performs
// the structural verification before publication or execution.
func SealJSON(payload []byte) ([]byte, error) {
	if len(payload) > MaxArtifactSize-52 {
		return nil, fmt.Errorf("artifact payload exceeds %d bytes", MaxArtifactSize-52)
	}
	digest := sha256.Sum256(payload)
	out := make([]byte, 52+len(payload))
	copy(out[:8], magic[:])
	binary.LittleEndian.PutUint16(out[8:10], FormatVersion)
	binary.LittleEndian.PutUint16(out[10:12], HostABIVersion)
	binary.LittleEndian.PutUint64(out[12:20], uint64(len(payload)))
	copy(out[20:52], digest[:])
	copy(out[52:], payload)
	return out, nil
}

func Decode(artifact []byte) (Program, error) {
	var program Program
	if len(artifact) < 52 {
		return program, errors.New("truncated Axiom binary header")
	}
	if len(artifact) > MaxArtifactSize {
		return program, fmt.Errorf("Axiom binary exceeds %d bytes", MaxArtifactSize)
	}
	if !bytes.Equal(artifact[:8], magic[:]) {
		return program, errors.New("invalid Axiom binary magic")
	}
	if version := binary.LittleEndian.Uint16(artifact[8:10]); version != FormatVersion {
		return program, fmt.Errorf("unsupported Axiom binary version %d", version)
	}
	if host := binary.LittleEndian.Uint16(artifact[10:12]); host != HostABIVersion {
		return program, fmt.Errorf("unsupported Axiom host ABI %d", host)
	}
	length := binary.LittleEndian.Uint64(artifact[12:20])
	if length > MaxArtifactSize-52 || length != uint64(len(artifact)-52) {
		return program, errors.New("invalid Axiom binary payload length")
	}
	payload := artifact[52:]
	digest := sha256.Sum256(payload)
	if !bytes.Equal(digest[:], artifact[20:52]) {
		return program, errors.New("invalid Axiom binary checksum")
	}
	decoder := json.NewDecoder(bytes.NewReader(payload))
	decoder.DisallowUnknownFields()
	if err := decoder.Decode(&program); err != nil {
		return Program{}, fmt.Errorf("decode Axiom binary: %w", err)
	}
	if program.Schema != FormatVersion || program.HostABI != HostABIVersion {
		return Program{}, errors.New("Axiom binary metadata does not match header")
	}
	if err := Verify(program); err != nil {
		return Program{}, err
	}
	return program, nil
}

func Verify(program Program) error {
	if len(program.Functions) == 0 || len(program.Functions) > 65535 {
		return errors.New("invalid Axiom function count")
	}
	seen := map[string]bool{}
	for _, function := range program.Functions {
		name := qualified(function.Module, function.Name)
		if function.Name == "" || seen[name] {
			return fmt.Errorf("invalid or duplicate Axiom function %q", name)
		}
		seen[name] = true
		if len(function.Params) > 255 {
			return fmt.Errorf("too many parameters in %s", name)
		}
	}
	if program.Entry == "" || !seen[program.Entry] {
		return fmt.Errorf("missing Axiom entry %q", program.Entry)
	}
	return nil
}

func qualified(module, name string) string {
	if module == "" || module == "main" {
		return name
	}
	return module + "." + name
}
