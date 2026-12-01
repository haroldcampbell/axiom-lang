package command

import (
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"

	buildpkg "axiom-lang/internal/build"
)

const usage = "usage: axiom build -o OUTPUT INPUT.ax"

type Dependencies struct {
	Stderr  io.Writer
	Getenv  func(string) string
	Backend func(string) buildpkg.Backend
}

func Main(args []string, dependencies Dependencies) int {
	if dependencies.Stderr == nil {
		dependencies.Stderr = os.Stderr
	}
	if dependencies.Getenv == nil {
		dependencies.Getenv = os.Getenv
	}
	if dependencies.Backend == nil {
		dependencies.Backend = func(path string) buildpkg.Backend {
			return buildpkg.GoBackend{Executable: path}
		}
	}

	if len(args) != 4 || args[0] != "build" || args[1] != "-o" || args[2] == "" || args[3] == "" {
		fmt.Fprintln(dependencies.Stderr, usage)
		return 2
	}
	goExecutable := dependencies.Getenv("AXIOM_GO")
	if goExecutable == "" || !filepath.IsAbs(goExecutable) {
		fmt.Fprintln(dependencies.Stderr, "toolchain: AXIOM_GO must name the absolute path to the verified Go executable")
		return 2
	}

	err := buildpkg.Run(buildpkg.Request{
		Input: args[3], Output: args[2], Backend: dependencies.Backend(goExecutable),
	})
	if err == nil {
		return 0
	}
	fmt.Fprintln(dependencies.Stderr, err)
	var sourceError *buildpkg.SourceError
	if errors.As(err, &sourceError) {
		return 1
	}
	return 2
}
