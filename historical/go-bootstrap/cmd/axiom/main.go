package main

import (
	"os"

	"axiom-lang/internal/command"
)

func main() {
	os.Exit(command.Main(os.Args[1:], command.Dependencies{}))
}
