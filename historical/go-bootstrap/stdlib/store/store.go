package store

import (
	"crypto/sha256"
	"encoding/binary"
	"errors"
	"io"
	"os"
	"path/filepath"

	"axiom-lang/stdlib/authority"
)

const maxValue = 1 << 20
const headerSize = 8 + 8 + sha256.Size

var magic = [8]byte{'A', 'X', 'I', 'O', 'M', 'S', '1', '\n'}

const (
	StatusOK = iota
	StatusDenied
	StatusInvalid
	StatusUnavailable
	StatusCorrupt
)

type Result struct {
	Value  []byte
	Status int
}

func Write(capability authority.Capability, path string, value []byte) int {
	if !authority.Check(capability, "store") {
		return StatusDenied
	}
	if path == "" || len(value) > maxValue {
		return StatusInvalid
	}
	directory := filepath.Dir(path)
	file, err := os.CreateTemp(directory, ".axiom-store-")
	if err != nil {
		return StatusUnavailable
	}
	temporary := file.Name()
	committed := false
	defer func() {
		_ = file.Close()
		if !committed {
			_ = os.Remove(temporary)
		}
	}()
	record := encode(value)
	if _, err = file.Write(record); err != nil || file.Sync() != nil || file.Close() != nil {
		return StatusUnavailable
	}
	if os.Getenv("AXIOM_STORE_FAIL_BEFORE_RENAME") == "1" {
		return StatusUnavailable
	}
	if err = os.Rename(temporary, path); err != nil {
		return StatusUnavailable
	}
	committed = true
	dir, err := os.Open(directory)
	if err != nil {
		return StatusUnavailable
	}
	err = errors.Join(dir.Sync(), dir.Close())
	if err != nil {
		return StatusUnavailable
	}
	return StatusOK
}

func Read(capability authority.Capability, path string) Result {
	if !authority.Check(capability, "store") {
		return Result{Status: StatusDenied}
	}
	file, err := os.Open(path)
	if err != nil {
		return Result{Status: StatusUnavailable}
	}
	data, readErr := io.ReadAll(io.LimitReader(file, headerSize+maxValue+1))
	if errors.Join(readErr, file.Close()) != nil {
		return Result{Status: StatusUnavailable}
	}
	value, ok := decode(data)
	if !ok {
		return Result{Status: StatusCorrupt}
	}
	return Result{Value: value, Status: StatusOK}
}

func encode(value []byte) []byte {
	record := make([]byte, headerSize+len(value))
	copy(record, magic[:])
	binary.BigEndian.PutUint64(record[8:16], uint64(len(value)))
	digest := sha256.Sum256(value)
	copy(record[16:headerSize], digest[:])
	copy(record[headerSize:], value)
	return record
}

func decode(record []byte) ([]byte, bool) {
	if len(record) < headerSize || string(record[:8]) != string(magic[:]) {
		return nil, false
	}
	length := binary.BigEndian.Uint64(record[8:16])
	if length > maxValue || uint64(len(record)-headerSize) != length {
		return nil, false
	}
	value := record[headerSize:]
	digest := sha256.Sum256(value)
	if string(record[16:headerSize]) != string(digest[:]) {
		return nil, false
	}
	return append([]byte(nil), value...), true
}
