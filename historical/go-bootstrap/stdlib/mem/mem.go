package mem

import "axiom-lang/stdlib/internal/handles"

func Allocate(size int) ([]byte, bool) {
	if size < 0 || size > handles.Limit {
		return nil, false
	}
	return make([]byte, size), true
}
