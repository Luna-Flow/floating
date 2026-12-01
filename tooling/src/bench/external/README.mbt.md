# `bench/external`

Maremark benchmarks of `floating` against MPFR (`binary`), MPFI (`interval`),
libmpdec (`decimal_gda`, and `decimal` in the IEEE context of its package) and
decNumber 3.68 (`decimal_gda_decnumber`) on the same operands. The package times
the five kinds on the cases of an operand file written by
`tools/external_baseline.py`, checks every result against the reference result
for the same operands, and streams versioned `mmka_1` JSONL. A case that the
library refuses (the `decimal` elementary functions at 1000 digits, whose default
`e_max` is above the certified range) is `unsupported` and is not timed. An
interval operand `x` is the interval `[x, x + ulp]`. The C side
is `tools/external_baseline.c`; the runner alternates the two in seeded AB/BA
order and reduces both to net ratios: every case runs a second implementation,
`null` (the same loop without the library call), and each block is a pair of the
case and its null.

```sh
just bench external run
just bench external run --preset quick
just bench external probe                 # check every case against the references, no timing
just bench external run --decnumber-src DIR   # with the pinned decNumber 3.68 sources
```

The timed test is skipped during normal correctness runs; the plan and
parsing tests run everywhere. See `doc/manual/performance/external.md`
for the method, the machine and the measured ratios.
