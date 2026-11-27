package path

import (
	"os"
	"path/filepath"
)

func Join(base, name string) string { return filepath.Join(base, name) }

func WithTemp(callback func(string) bool) (ok bool) {
	file, err := os.CreateTemp("", "axiom-file-")
	if err != nil {
		return false
	}
	defer func() {
		if os.Remove(file.Name()) != nil {
			ok = false
		}
	}()
	if file.Close() != nil {
		return false
	}
	return callback(file.Name())
}
