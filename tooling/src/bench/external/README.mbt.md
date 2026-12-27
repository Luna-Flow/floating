# `bench/external`

Maremark benchmarks of `floating` against MPFR (`binary`), MPFI (`interval`),
libmpdec (`decimal_gda`, and `decimal` in the IEEE context of its package) and
decNumber 3.68 (`decimal_gda_decnumber`) on the same operands. The package times
the five kinds on the cases of an operand file written by
`tools/external_baseline.py` and streams versioned `mmka_1` JSONL. The probe
checks each result against the reference for the same operands. The runner
excludes unsupported and mismatched cases from timing. The IEEE decimal context
supports both `exp` and `ln` at 1,000 digits. An interval operand `x` stands
for `[x, x + ulp]`.

Dataset validation keeps the outputs of `floating` and `null` in separate
arrays until Maremark compares both with the reference. During timing they
reuse the original result buffer. Each block pairs the operation with
`null`, which runs the same loop without the library call. The runner
alternates the MoonBit and C programs in seeded AB/BA order and compares
their net times. The C implementation is in `tools/external_baseline.c`.

```sh
just bench external run
just bench external run --preset quick
just bench external probe                 # check every case against the references, no timing
just bench external run --decnumber-src DIR   # with the pinned decNumber 3.68 sources
```

The timed test is skipped during normal correctness runs; the plan and
parsing tests run everywhere. See `doc/manual/performance/external.md`
for the method, the machine and the measured ratios.
