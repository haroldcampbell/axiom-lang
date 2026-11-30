package http

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net"
	nethttp "net/http"
	"os/signal"
	"strconv"
	"syscall"
	"time"

	"axiom-lang/stdlib/authority"
)

const implementationMaxBytes = 1 << 20

const (
	StatusOK = iota
	StatusDenied
	StatusInvalidConfig
	StatusUnavailable
	StatusServeFailed
)

type Config struct {
	Address           string
	MaxRequestBytes   int
	MaxResponseBytes  int
	MaxConcurrent     int
	HandlerTimeoutMS  int
	ShutdownTimeoutMS int
}

type Request struct {
	Body    []byte
	context context.Context
}

type Response struct {
	Status int
	Body   []byte
}

func Cancelled(request Request) bool { return request.context.Err() != nil }

// MetricsJSON reports process peak RSS for the Darwin/arm64 M5 target. Darwin
// exposes Ru_maxrss in bytes. The newline makes the result safe for CLI logs.
func MetricsJSON() string {
	var usage syscall.Rusage
	if syscall.Getrusage(syscall.RUSAGE_SELF, &usage) != nil {
		return `{"peakRSSBytes":0}` + "\n"
	}
	return `{"peakRSSBytes":` + strconv.FormatInt(usage.Maxrss, 10) + "}" + "\n"
}

// Wait is a cancellation-aware delay for bounded request work.
func Wait(request Request, milliseconds int) bool {
	if milliseconds < 0 {
		return false
	}
	timer := time.NewTimer(time.Duration(milliseconds) * time.Millisecond)
	defer timer.Stop()
	select {
	case <-request.context.Done():
		return false
	case <-timer.C:
		return true
	}
}

func Serve(capability authority.Capability, config Config, handler func(Request) Response) int {
	if !authority.Check(capability, "network") {
		return StatusDenied
	}
	if !valid(config) || handler == nil {
		return StatusInvalidConfig
	}
	listener, err := net.Listen("tcp", config.Address)
	if err != nil {
		return StatusUnavailable
	}

	root, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()
	semaphore := make(chan struct{}, config.MaxConcurrent)
	mux := nethttp.NewServeMux()
	mux.HandleFunc("/", func(output nethttp.ResponseWriter, input *nethttp.Request) {
		if input.Method != nethttp.MethodPost {
			writeJSON(output, nethttp.StatusMethodNotAllowed, []byte(`{"error":"method"}`))
			return
		}
		select {
		case semaphore <- struct{}{}:
			defer func() { <-semaphore }()
		default:
			writeJSON(output, nethttp.StatusServiceUnavailable, []byte(`{"error":"busy"}`))
			return
		}
		body, readErr := io.ReadAll(nethttp.MaxBytesReader(output, input.Body, int64(config.MaxRequestBytes)))
		closeErr := input.Body.Close()
		if readErr != nil || closeErr != nil {
			writeJSON(output, nethttp.StatusRequestEntityTooLarge, []byte(`{"error":"request_too_large"}`))
			return
		}
		if !json.Valid(body) {
			writeJSON(output, nethttp.StatusBadRequest, []byte(`{"error":"malformed_json"}`))
			return
		}
		requestContext, cancel := context.WithTimeout(input.Context(), time.Duration(config.HandlerTimeoutMS)*time.Millisecond)
		defer cancel()
		result := make(chan Response, 1)
		go func() {
			defer func() {
				if recover() != nil {
					result <- Response{Status: nethttp.StatusInternalServerError, Body: []byte(`{"error":"handler_panic"}`)}
				}
			}()
			result <- handler(Request{Body: append([]byte(nil), body...), context: requestContext})
		}()
		select {
		case response := <-result:
			if response.Status < 100 || response.Status > 599 || len(response.Body) > config.MaxResponseBytes || !json.Valid(response.Body) {
				writeJSON(output, nethttp.StatusInternalServerError, []byte(`{"error":"invalid_response"}`))
				return
			}
			writeJSON(output, response.Status, response.Body)
		case <-requestContext.Done():
			writeJSON(output, nethttp.StatusGatewayTimeout, []byte(`{"error":"deadline"}`))
		}
	})

	server := &nethttp.Server{Handler: mux, ReadHeaderTimeout: time.Duration(config.HandlerTimeoutMS) * time.Millisecond}
	served := make(chan error, 1)
	go func() { served <- server.Serve(listener) }()
	select {
	case err = <-served:
		if errors.Is(err, nethttp.ErrServerClosed) {
			return StatusOK
		}
		return StatusServeFailed
	case <-root.Done():
		shutdown, cancel := context.WithTimeout(context.Background(), time.Duration(config.ShutdownTimeoutMS)*time.Millisecond)
		defer cancel()
		if err := server.Shutdown(shutdown); err != nil {
			_ = server.Close()
		}
		err = <-served
		if errors.Is(err, nethttp.ErrServerClosed) {
			return StatusOK
		}
		return StatusServeFailed
	}
}

func valid(config Config) bool {
	return config.Address != "" && config.MaxRequestBytes > 0 && config.MaxRequestBytes <= implementationMaxBytes &&
		config.MaxResponseBytes > 0 && config.MaxResponseBytes <= implementationMaxBytes && config.MaxConcurrent > 0 &&
		config.HandlerTimeoutMS > 0 && config.ShutdownTimeoutMS > 0
}

func writeJSON(output nethttp.ResponseWriter, status int, body []byte) {
	output.Header().Set("Content-Type", "application/json")
	output.WriteHeader(status)
	_, _ = output.Write(body)
}
