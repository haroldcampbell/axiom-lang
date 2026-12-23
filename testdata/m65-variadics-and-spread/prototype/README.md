# M65 design-spike prototype fixtures

Probe programs from the Ideas 48 and 51 design spike. They are not the
approved conformance fixtures: case numbers, expected diagnostics and the
test harness come with the approved M65 spec. Each `.out` is the output of
a dev install built from this branch (`axiom build` then `axiom run`; the
last line is the value `main` returns).

| File | What it probes |
| --- | --- |
| `basic.ax` | Idea 48's call table, Idea 51's literal example, `[4]i32{0, a...}`, `append(xs, xs...)`, calls through a function value and a function literal |
| `hard.ax` | Storage isolation, fixed-array rows copied and slice rows shared, point-in-time spreads, left-to-right order, generic inference, forwarding, nil sources |
| `generic.ax` | Variadic calls inside a generic body |
| `ops.ax`, `ops.dis` | Packing cost as VM instructions, against an ordinary `[]i32` parameter |
| `rejects.txt` | One statement per line and its first diagnostic |
