# Performance

The performance chapter records reproducible measurements and the evidence for
target-specific dispatch of the numerical cores, without making API promises.
This page states how the measurements are made and how far a reader may carry
them; the pages below hold the workloads, the figures, the machines and the
commits.

## Pages

| Page | What it records |
| --- | --- |
| [binary](binary.md) | the contract of the `binary` fast paths, the measurement protocol, and the speedups of its kernels and functions in paired runs |
| [decimal](decimal.md) | the Maremark suite of `decimal`: add, multiply and divide at 9 to 512 digits on the kernel, core and checked paths |
| [decimal_gda](decimal_gda.md) | the Maremark suite and the quick fixture of `decimal_gda`, and the speedups of its small-coefficient fast paths and exponential |
| [interval](interval.md) | the Maremark suite of `interval`: add, multiply and divide at 53 to 2,048 bits on the kernel, core and checked paths |
| [external](external.md) | `floating` timed against MPFR and libmpdec on the same operands: method, machine and ratios |

## Measurement method

The suites of `binary`, `decimal`, `decimal_gda` and `interval` are Maremark
suites in `tooling/src/bench/<package>`. `just bench <suite> --target native`
runs one of them and `just bench all --target native` runs the four; both write
the raw events to `.tmp/bench/` as JSON lines. `MAREMARK_JSONL` is the raw event
stream and `MAREMARK_HOTSPOT` the paired analysis of the overhead of one layer
over the next (kernel to core, core to checked).

Each suite measures a grid of operations and precisions on the layers of its
package. Inputs and expected values are built outside the timed payload, and a
cell is accepted only after its outputs agree with a reference: an exact `BigInt`
result for `decimal`, an exact binary result read as a singleton enclosure for
`interval`, and the core result for the checked path of `decimal_gda`.

The external baseline is run differently: `just bench external run` times
`floating` against MPFR and libmpdec in native release builds, and
[external](external.md) holds its protocol.

Normal benchmark tests compile their plans but skip the timing, so an explicit
benchmark command is required for a measurement.

## What the measurements claim

A result describes the tree, the toolchain, the target and the workload that
produced it. It is useful for finding a hotspot. It does not establish a
universal crossover, a cross-target threshold, a fixed or release-wide latency
bound, or a speedup for every release. Artifacts are comparable only when the
target, the toolchain, the workload and the benchmark protocol are held
constant. A threshold chosen by auto-tune applies to the measured target only,
and every threshold change still needs correctness tests on all targets.

A figure that names an earlier release is the figure of that release's tree, and
the page that carries it marks that release as a historical baseline.

Equivalent performance of every target and every operation is not claimed. Where
`floating` is slower than MPFR or libmpdec, [external](external.md) says so as
measured, and nothing in the library was tuned for that comparison.

## Semantic gate

A performance figure never changes a result. In `binary`, public results, flags
and interchange bits are identical across algorithms and targets, and every fast
path keeps an exact fallback. No public API, rounding rule, error signal or
enclosure contract changes merely to improve a benchmark. A benchmark's own
equivalence check is necessary but not sufficient: an optimized route is
accepted only while the conformance gates of its package stay green. The claims
and the corpora of those gates are on [conformance](../conformance/index.md).

## Reproduce

```bash
just bench <suite> --target native
just bench all --target native
just bench external run
```

The suites are `binary`, `decimal`, `decimal-gda` and `interval`, and
`elementary` runs the elementary-function workload of the `binary` suite. The
independent quick fixture of `decimal_gda` is run with
`python3 tools/run_gda_benchmark.py` and is described on its page.
