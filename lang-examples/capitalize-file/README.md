# Capitalize a file

This filter reads a file up to 1 MiB and writes its contents to stdout
with ASCII lowercase letters converted to uppercase. All other bytes
pass through unchanged, including line endings and UTF-8 bytes outside
ASCII.

With the [example setup](../README.md) in place, run from `axiom-lang`.

```sh
axiom build -o "$out/capitalize-file" lang-examples/capitalize-file/main.ax
printf 'Hello, Axiom!\nAlready UPPER.\n' > "$out/input.txt"
axiom run "$out/capitalize-file" -- "$out/input.txt" > "$out/uppercase.txt"
cat "$out/uppercase.txt"
```

Expected output

```text
HELLO, AXIOM!
ALREADY UPPER.
```

Use a different output path from the input. Shell redirection opens and
truncates the output file before the program runs.

## Read the code

- `cli.Args()` returns the arguments after the executable name.
- `fs.Open(path, false)` opens a read-only handle. The multiple assignment
  binds the handle and the success flag. The program calls `fs.Close` even
  when `io.Read` fails.
- `uppercaseASCII` uses an indexed loop to mutate the byte buffer. Converting
  it to `Text` lets `cli.Out` emit those bytes without adding a newline.
- `cli.Err` sends diagnostics to stderr. Usage errors exit with status 2.
  File errors exit with status 1.
