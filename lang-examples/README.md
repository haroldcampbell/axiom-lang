# Axiom language examples

These programs use the installed distribution and build on the language and
library features shipped through M5.

| Example | What it demonstrates |
| --- | --- |
| [Game of Life](game-of-life/) | Nested loops, mutable slices, bounds checks, and terminal output |
| [Capitalize a file](capitalize-file/) | Command-line arguments, bounded file reads, byte mutation, and error reporting |
| [Fibonacci](fibonacci/) | Arguments and stdin, multiple return values, and integer arithmetic |
| [HTTP JSON service](http-json-service/) | Bounded requests, deadlines, graceful shutdown, metrics, and network authority |
| [Wire interchange](wire-interchange/) | Protocol Buffers, MessagePack and gob value round trips |

From the `axiom-lang` root on Apple Silicon macOS, install the checked-in M6
distribution and set up a scratch directory. Go, Python and Apple SDKs are not
used by these commands.

```sh
prefix=$(mktemp -d)
./scripts/install.sh "$prefix"
export PATH="$prefix/bin:$PATH"
out=$(mktemp -d)
```

Run the commands in each example's README from the same shell and directory.
Axiom refuses to overwrite an existing artifact, so use a fresh `out`
directory when rebuilding.

## Verify and maintain the examples

Run the example tests with the installed release from the child checkout.

```sh
axiom test --fixtures . test/examples
```

At each language milestone, verify the examples with the new installed compiler.
Review the examples and their READMEs for changes to syntax, APIs, or limits.
Update the examples when new features make them clearer. Add an example and
a behavior check when a milestone introduces a useful concept the existing
examples cannot demonstrate.

The network service remains an M5 host-ABI workload. The offline M6 default
gate verifies compilation and denied authority separately rather than opening
a listener.
