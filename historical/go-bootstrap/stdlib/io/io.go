package io

import (
	"io"

	"axiom-lang/stdlib/internal/handles"
)

func Read(handle, limit int) ([]byte, bool) {
	file := handles.File(handle)
	if file == nil || limit < 0 || limit > handles.Limit {
		return nil, false
	}
	data, err := io.ReadAll(io.LimitReader(file, int64(limit)+1))
	if err != nil || len(data) > limit {
		return nil, false
	}
	return data, true
}

func Write(handle int, data []byte) bool {
	file := handles.File(handle)
	if file == nil || len(data) > handles.Limit {
		return false
	}
	written, err := file.Write(data)
	return err == nil && written == len(data)
}
