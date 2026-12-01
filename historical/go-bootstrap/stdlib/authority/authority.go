package authority

import (
	"crypto/rand"
	"os"
	"strings"
	"sync"
)

// Capability is an opaque, process-local proof of host-granted authority.
// Its fields deliberately remain private so Axiom code cannot construct one.
type Capability struct {
	scope string
	nonce [32]byte
}

var (
	once   sync.Once
	secret [32]byte
	ready  bool
)

func initialize() {
	_, err := rand.Read(secret[:])
	ready = err == nil
}

// Request returns authority only when the host included scope in
// AXIOM_CAPABILITIES. The comma-separated grant is read for each request so a
// test can narrow authority, while the nonce stays local to this process.
func Request(scope string) (Capability, bool) {
	if !granted(scope) {
		return Capability{}, false
	}
	once.Do(initialize)
	if !ready {
		return Capability{}, false
	}
	return Capability{scope: scope, nonce: secret}, true
}

func Check(capability Capability, scope string) bool {
	once.Do(initialize)
	return ready && scope != "" && capability.scope == scope && capability.nonce == secret
}

func granted(scope string) bool {
	if scope == "" {
		return false
	}
	for _, candidate := range strings.Split(os.Getenv("AXIOM_CAPABILITIES"), ",") {
		if strings.TrimSpace(candidate) == scope {
			return true
		}
	}
	return false
}
