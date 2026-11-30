# `bench/binary`

Maremark benchmarks for binary arithmetic. The package compares `BigInt`,
`Binary`, and `BinaryChecked` on exact arithmetic inputs and measures the full
elementary-function matrix.

```sh
just bench binary
just bench elementary
just bench pown
```

All timed tests are skipped during normal correctness runs and emit versioned
`mmka_1` JSONL when explicitly selected by the unified benchmark runner.

`just bench pown` times `Binary::pown_ctx` at precision 53 for four bases
(`3`, `1.1`, `8`, `10`) and eleven exponents from 1 to 40. To compare two
builds, run `sh tools/benchmark_ab.sh pown <base-worktree> <head-worktree> <outdir>`
(alternating runs; copy the suite files into the base worktree if it lacks
them) and print the ratio table with `tools/benchmark_compare.py`. Use AC power
and a quiet machine.
