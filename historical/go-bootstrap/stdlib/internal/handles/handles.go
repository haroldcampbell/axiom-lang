package handles

import (
	"os"
	"sync"
)

const Limit = 1 << 20

var openFiles = struct {
	sync.Mutex
	next int
	open map[int]*os.File
}{open: make(map[int]*os.File)}

func Open(path string, write bool) (int, bool) {
	mode := os.O_RDONLY
	if write {
		mode = os.O_WRONLY | os.O_CREATE | os.O_TRUNC
	}
	file, err := os.OpenFile(path, mode, 0o600)
	if err != nil {
		return 0, false
	}
	openFiles.Lock()
	defer openFiles.Unlock()
	openFiles.next++
	handle := openFiles.next
	openFiles.open[handle] = file
	return handle, true
}

func Close(handle int) bool {
	openFiles.Lock()
	file := openFiles.open[handle]
	delete(openFiles.open, handle)
	openFiles.Unlock()
	return file != nil && file.Close() == nil
}

func File(handle int) *os.File {
	openFiles.Lock()
	defer openFiles.Unlock()
	return openFiles.open[handle]
}
