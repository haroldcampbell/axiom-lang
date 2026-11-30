package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"sort"
	"strconv"
	"sync"
	"sync/atomic"
	"time"
)

type Report struct {
	Samples              int     `json:"samples"`
	Failures             int     `json:"failures"`
	TransportFailures    int     `json:"transportFailures"`
	NonOKResponses       int     `json:"nonOKResponses"`
	LastTransportError   string  `json:"lastTransportError,omitempty"`
	ThroughputPerSecond  float64 `json:"throughputPerSecond"`
	P50Milliseconds      float64 `json:"p50Milliseconds"`
	P95Milliseconds      float64 `json:"p95Milliseconds"`
	P99Milliseconds      float64 `json:"p99Milliseconds"`
	Concurrency          int     `json:"concurrency"`
	DurationSeconds      float64 `json:"durationSeconds"`
	SlowRequestTraceFile string  `json:"slowRequestTraceFile"`
}

func main() {
	if len(os.Args) != 5 {
		fmt.Fprintln(os.Stderr, "usage: load URL CONCURRENCY DURATION_SECONDS TRACE_FILE")
		os.Exit(2)
	}
	concurrency, _ := strconv.Atoi(os.Args[2])
	duration, _ := strconv.Atoi(os.Args[3])
	if concurrency <= 0 || duration <= 0 {
		os.Exit(2)
	}
	transport := &http.Transport{MaxIdleConns: concurrency, MaxIdleConnsPerHost: concurrency}
	defer transport.CloseIdleConnections()
	client := &http.Client{Timeout: 2 * time.Second, Transport: transport}
	deadline := time.Now().Add(time.Duration(duration) * time.Second)
	start := time.Now()
	var mutex sync.Mutex
	var latencies []time.Duration
	var failures atomic.Int64
	var transportFailures atomic.Int64
	var nonOKResponses atomic.Int64
	var slow time.Duration
	var slowStart time.Time
	var lastTransportError string
	var workers sync.WaitGroup
	for range concurrency {
		workers.Add(1)
		go func() {
			defer workers.Done()
			for time.Now().Before(deadline) {
				began := time.Now()
				response, err := client.Post(os.Args[1], "application/json", bytes.NewBufferString(`{"value":42}`))
				elapsed := time.Since(began)
				if err != nil {
					failures.Add(1)
					transportFailures.Add(1)
					mutex.Lock()
					lastTransportError = err.Error()
					mutex.Unlock()
				} else {
					_, _ = io.Copy(io.Discard, response.Body)
					_ = response.Body.Close()
					if response.StatusCode != 200 {
						failures.Add(1)
						nonOKResponses.Add(1)
					}
				}
				mutex.Lock()
				latencies = append(latencies, elapsed)
				if elapsed > slow {
					slow, slowStart = elapsed, began
				}
				mutex.Unlock()
			}
		}()
	}
	workers.Wait()
	elapsed := time.Since(start)
	sort.Slice(latencies, func(i, j int) bool { return latencies[i] < latencies[j] })
	percentile := func(value float64) float64 {
		if len(latencies) == 0 {
			return 0
		}
		index := int(float64(len(latencies)-1) * value)
		return float64(latencies[index].Microseconds()) / 1000
	}
	trace := map[string]any{"start": slowStart.UTC().Format(time.RFC3339Nano), "durationMilliseconds": float64(slow.Microseconds()) / 1000, "status": "completed"}
	traceData, _ := json.MarshalIndent(trace, "", "  ")
	_ = os.WriteFile(os.Args[4], append(traceData, '\n'), 0o600)
	report := Report{Samples: len(latencies), Failures: int(failures.Load()), TransportFailures: int(transportFailures.Load()), NonOKResponses: int(nonOKResponses.Load()), LastTransportError: lastTransportError, ThroughputPerSecond: float64(len(latencies)) / elapsed.Seconds(), P50Milliseconds: percentile(.50), P95Milliseconds: percentile(.95), P99Milliseconds: percentile(.99), Concurrency: concurrency, DurationSeconds: elapsed.Seconds(), SlowRequestTraceFile: os.Args[4]}
	_ = json.NewEncoder(os.Stdout).Encode(report)
}
