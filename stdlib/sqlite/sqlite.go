package sqlite

/*
#cgo darwin LDFLAGS: -lsqlite3
#include <sqlite3.h>
#include <stdlib.h>
*/
import "C"

import (
	"sync"
	"sync/atomic"
	"unsafe"

	"axiom-lang/stdlib/authority"
)

const (
	StatusOK = iota
	StatusDenied
	StatusInvalidHandle
	StatusUnavailable
	StatusSQL
)

type NullableText struct {
	Valid bool
	Value string
}

type QueryResult struct {
	Value  NullableText
	Status int
}

type ResourceStats struct {
	DatabasesOpened  int
	DatabasesClosed  int
	StatementsOpened int
	StatementsClosed int
}

var (
	mutex            sync.Mutex
	databases        = map[int]*C.sqlite3{}
	nextHandle       = 1
	dbOpened         atomic.Int64
	dbClosed         atomic.Int64
	statementsOpened atomic.Int64
	statementsClosed atomic.Int64
)

func Open(capability authority.Capability, path string) (int, int) {
	if !authority.Check(capability, "database") {
		return 0, StatusDenied
	}
	cpath := C.CString(path)
	defer C.free(unsafe.Pointer(cpath))
	var database *C.sqlite3
	if C.sqlite3_open_v2(cpath, &database, C.SQLITE_OPEN_READWRITE|C.SQLITE_OPEN_CREATE, nil) != C.SQLITE_OK {
		if database != nil {
			C.sqlite3_close(database)
		}
		return 0, StatusUnavailable
	}
	mutex.Lock()
	handle := nextHandle
	nextHandle++
	databases[handle] = database
	mutex.Unlock()
	dbOpened.Add(1)
	return handle, StatusOK
}

func Close(handle int) int {
	mutex.Lock()
	database := databases[handle]
	if database != nil {
		delete(databases, handle)
	}
	mutex.Unlock()
	if database == nil {
		return StatusInvalidHandle
	}
	if C.sqlite3_close(database) != C.SQLITE_OK {
		return StatusSQL
	}
	dbClosed.Add(1)
	return StatusOK
}

func Exec(handle int, sql string) int {
	database := lookup(handle)
	if database == nil {
		return StatusInvalidHandle
	}
	statement, status := prepare(database, sql)
	if status != StatusOK {
		return status
	}
	defer finalize(statement)
	if result := C.sqlite3_step(statement); result != C.SQLITE_DONE {
		return StatusSQL
	}
	return StatusOK
}

func QueryText(handle int, sql string) QueryResult {
	database := lookup(handle)
	if database == nil {
		return QueryResult{Status: StatusInvalidHandle}
	}
	statement, status := prepare(database, sql)
	if status != StatusOK {
		return QueryResult{Status: status}
	}
	defer finalize(statement)
	if C.sqlite3_step(statement) != C.SQLITE_ROW {
		return QueryResult{Status: StatusSQL}
	}
	if C.sqlite3_column_type(statement, 0) == C.SQLITE_NULL {
		return QueryResult{Value: NullableText{Valid: false}, Status: StatusOK}
	}
	value := C.sqlite3_column_text(statement, 0)
	return QueryResult{Value: NullableText{Valid: true, Value: C.GoString((*C.char)(unsafe.Pointer(value)))}, Status: StatusOK}
}

func Stats() ResourceStats {
	return ResourceStats{
		DatabasesOpened: int(dbOpened.Load()), DatabasesClosed: int(dbClosed.Load()),
		StatementsOpened: int(statementsOpened.Load()), StatementsClosed: int(statementsClosed.Load()),
	}
}

func lookup(handle int) *C.sqlite3 {
	mutex.Lock()
	defer mutex.Unlock()
	return databases[handle]
}

func prepare(database *C.sqlite3, sql string) (*C.sqlite3_stmt, int) {
	csql := C.CString(sql)
	defer C.free(unsafe.Pointer(csql))
	var statement *C.sqlite3_stmt
	if C.sqlite3_prepare_v2(database, csql, -1, &statement, nil) != C.SQLITE_OK {
		return nil, StatusSQL
	}
	statementsOpened.Add(1)
	return statement, StatusOK
}

func finalize(statement *C.sqlite3_stmt) {
	if statement != nil {
		C.sqlite3_finalize(statement)
		statementsClosed.Add(1)
	}
}
