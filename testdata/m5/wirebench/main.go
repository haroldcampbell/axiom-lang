package main

import (
	"encoding/json"
	"fmt"
	"os"
	"runtime"
	"time"

	"axiom-lang/stdlib/wire"
)

const recordCount = 10000

type Result struct {
	Format                 string  `json:"format"`
	Records                int     `json:"records"`
	WireBytes              int     `json:"wireBytes"`
	EncodeRecordsPerSecond float64 `json:"encodeRecordsPerSecond"`
	DecodeRecordsPerSecond float64 `json:"decodeRecordsPerSecond"`
	PeakHeapBytes          uint64  `json:"peakHeapBytes"`
	TerminalStatus         int     `json:"terminalStatus"`
}

func main() {
	records := make([]wire.Record, recordCount)
	for index := range records {
		records[index] = wire.Record{ID: int32(index), Name: fmt.Sprintf("query-row-%05d", index), Active: index%2 == 0}
	}
	formats := []struct {
		id   int
		name string
	}{{wire.FormatProtobuf, "protobuf"}, {wire.FormatMessagePack, "messagepack"}, {wire.FormatGob, "gob"}}
	results := make([]Result, 0, len(formats))
	for _, format := range formats {
		runtime.GC()
		var before, encodedMemory, decodedMemory runtime.MemStats
		runtime.ReadMemStats(&before)
		encodeStart := time.Now()
		stream, ok := wire.EncodeStream(format.id, records, 4096, 64<<20)
		encodeDuration := time.Since(encodeStart)
		if !ok {
			fmt.Fprintln(os.Stderr, "encode failed", format.name)
			os.Exit(1)
		}
		runtime.ReadMemStats(&encodedMemory)
		decodeStart := time.Now()
		decoded := wire.DecodeStream(format.id, stream, wire.Limits{MaxFrames: recordCount, MaxFrameBytes: 4096, MaxTotalBytes: 64 << 20, MaxStringBytes: 64, MaxNesting: 8})
		decodeDuration := time.Since(decodeStart)
		runtime.ReadMemStats(&decodedMemory)
		if decoded.Status != wire.StatusEOF || len(decoded.Records) != recordCount {
			fmt.Fprintln(os.Stderr, "decode failed", format.name, decoded.Status, len(decoded.Records))
			os.Exit(1)
		}
		peak := max(before.HeapAlloc, encodedMemory.HeapAlloc, decodedMemory.HeapAlloc)
		results = append(results, Result{Format: format.name, Records: recordCount, WireBytes: len(stream), EncodeRecordsPerSecond: recordCount / encodeDuration.Seconds(), DecodeRecordsPerSecond: recordCount / decodeDuration.Seconds(), PeakHeapBytes: peak, TerminalStatus: decoded.Status})
	}
	encoder := json.NewEncoder(os.Stdout)
	encoder.SetIndent("", "  ")
	if err := encoder.Encode(results); err != nil {
		panic(err)
	}
}
