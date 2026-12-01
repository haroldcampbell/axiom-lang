package python

import (
	"os/exec"
	"testing"

	"axiom-lang/stdlib/authority"
)

func TestPythonCall(t *testing.T) {
	executable, err := exec.LookPath("python3")
	if err != nil {
		t.Skip("python3 unavailable")
	}
	resolved, _ := exec.Command(executable, "-c", "import os,sys;print(os.path.realpath(sys.executable))").Output()
	path := string(resolved)
	path = path[:len(path)-1]
	t.Setenv("AXIOM_CAPABILITIES", "process")
	capability, _ := authority.Request("process")
	result := Call(capability, path, "statistics", "mean", "[2,4,6]", 2000, 1024)
	if result.Status != StatusOK || result.JSON != "4\n" {
		t.Fatalf("mean result %#v", result)
	}
	result = Call(capability, path, "statistics", "mean", "[]", 2000, 1024)
	if result.Status != StatusException {
		t.Fatalf("exception result %#v", result)
	}
	result = Call(capability, "/no/such/python", "statistics", "mean", "[]", 2000, 1024)
	if result.Status != StatusUnavailable {
		t.Fatalf("unavailable result %#v", result)
	}
}
