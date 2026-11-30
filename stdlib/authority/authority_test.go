package authority

import "testing"

func TestCapabilitiesAreScopedAndUnforgeable(t *testing.T) {
	t.Setenv("AXIOM_CAPABILITIES", "network, store")
	network, ok := Request("network")
	if !ok || !Check(network, "network") || Check(network, "store") {
		t.Fatal("network capability did not retain its scope")
	}
	if Check(Capability{}, "network") {
		t.Fatal("zero capability was accepted")
	}
	if _, ok := Request("process"); ok {
		t.Fatal("ungranted process capability was issued")
	}
}
