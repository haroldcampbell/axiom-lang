package collections

import "axiom-lang/stdlib/mem"

func Grow(values []byte, length int) ([]byte, bool) {
	if length < len(values) {
		return nil, false
	}
	newValues, ok := mem.Allocate(length)
	if ok {
		copy(newValues, values)
	}
	return newValues, ok
}

func Get(values []byte, index int) (byte, bool) {
	if index < 0 || index >= len(values) {
		return 0, false
	}
	return values[index], true
}

func Set(values []byte, index int, value byte) bool {
	if index < 0 || index >= len(values) {
		return false
	}
	values[index] = value
	return true
}
