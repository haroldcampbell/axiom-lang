package fs

import "axiom-lang/stdlib/internal/handles"

func Open(path string, write bool) (int, bool) { return handles.Open(path, write) }
func Close(handle int) bool                    { return handles.Close(handle) }
