# bench/external API

## Purpose

`bench/external` holds the benchmark that times `floating` on an operand file
shared with a C harness for MPFR, MPFI, libmpdec and decNumber. All
content is in `*_test.mbt` files built on the [`bench`](../bench.md) toolkit,
and it exports no MoonBit items. This page records the cases it defines; the
[tutorial](../../tutorial/bench/external.md) shows how to run them, the
[design page](../../design/bench/external.md) explains the method, and the
[performance page](../../../performance/external.md) holds the measured
ratios.

## Importing

The package is test-only and exports no items, so there is nothing to import
from it. Its tests import the toolkit as `@benchkit`, the packages under test,
Maremark, the file and environment access of the runner, and the async
runtime:

```moonbit nocheck
import {
  "Luna-Flow/floating-tools/bench" @benchkit,
  "Luna-Flow/floating/binary",
  "Luna-Flow/floating/decimal" @decimal_core,
  "Luna-Flow/floating/decimal_gda" @gda,
  "Luna-Flow/floating/interval" @ivl,
  "Luna-Flow/mare_mark/env_detect",
  "Luna-Flow/mare_mark/event",
  "Luna-Flow/mare_mark/experiment",
  "Luna-Flow/mare_mark/fixture",
  "Luna-Flow/mare_mark/model",
  "Luna-Flow/mare_mark/runner",
  "moonbitlang/async",
  "moonbitlang/core/env",
  "moonbitlang/core/string",
  "moonbitlang/x/fs",
} for "test"
```

## Benchmark cases

| Case | Scale | Implementation | Oracle |
| --- | --- | --- | --- |
| `external/binary/OP` for `add`, `mul`, `div`, `sqrt`, `exp`, `ln`, `sin` | 53, 128, 512, 2048, 8192 bits | `floating` (`Binary` methods at the scale as precision, round to nearest even) | the MPFR result for each operand, bit for bit |
| `external/decimal_gda/OP` for `add`, `mul`, `div`, `sqrt`, `exp`, `ln` | 16, 34, 100, 1000 digits | `floating` (`decimal_gda` functions in a context of the scale as precision, `HalfEven`, exponent range ±999999) | the libmpdec result for each operand, as text (sign, coefficient, exponent: the cohort included) |
| `external/interval/OP` with the binary operations | 53, 128, 512, 2048, 8192 bits | `interval` on a value and its successor as the two endpoints | MPFI enclosure |
| `external/decimal/OP` with the decimal operations | 16, 34, 100, 1000 digits | `decimal` in the IEEE context of the row | libmpdec with `allcr=1` |
| `external/decimal_gda_decnumber/OP` with the decimal operations | 16, 34, 100, 1000 digits | `decimal_gda` on the same inputs as the libmpdec comparison | decNumber 3.68 |

The first four grids contain 118 distinct package, operation and precision
combinations. The optional decNumber grid adds 24 comparisons. The separate
`_check` cases test the reference contexts before timing.

Each case pairs `floating` with `null`, which reads from `expected_values`
and stores the result without calling the library. The comparator checks
both outputs against the canonical text in `expected`. Each implementation
has its own output array during dataset validation. The timed blocks
reuse a shared array. Maremark calibrates the two implementations
separately and interleaves their blocks, paired by block number.

One iteration of the timed function is one pass over the eight operand sets of
the case, so a reported time per operation is the observation divided by
eight. The scales and the operation list come from the operand file: the test
runs the cases named by `EXTBENCH_CASES`, in that order, or every case of the
file.

The inputs of the test are environment variables set by the runner:

| Variable | Meaning |
| --- | --- |
| `EXTBENCH_VERSION` | Library version from `library/moon.mod` for both the floating and null implementations |
| `EXTBENCH_MOON_FLAGS` | Moon test mode and target recorded in the benchmark events |
| `EXTBENCH_INPUTS` | operand file (required) |
| `EXTBENCH_REFERENCE` | Reference file for the selected grids, omitted by the standalone `quick` command |
| `EXTBENCH_PROBE` | Set to `1` to check results without timing and print one `EXTBENCH_PROBE=` line per case |
| `EXTBENCH_CASES` | comma-separated `kind/op/size`, in measurement order |
| `EXTBENCH_SEED`, `EXTBENCH_ROUND` | Maremark seed and the round number copied to the log |
| `EXTBENCH_WARMUP_ITERATIONS`, `EXTBENCH_WARMUP_US`, `EXTBENCH_TARGET_BATCH_US`, `EXTBENCH_MIN_BATCH`, `EXTBENCH_MAX_BATCH`, `EXTBENCH_MAX_SAMPLE_US`, `EXTBENCH_EXPLORATORY`, `EXTBENCH_CONFIRMATORY` | the measurement protocol, the same numbers the C harness receives |

The performance test is built for native, wasm (run by `moonrun`) and js (run by
node), which is how the runner measures the floating side on those runtimes
(`--target`). It is not built for wasm-gc: the module initialiser of the
`moonbitlang/async` dependency (a cast between two struct types) is rejected by the
runtime at validation there. The environment variables and the files are read the
same way on the three targets.

Ordinary tests cover the plans, exact parsing, interval endpoints, canonical
text, context checks and the probe's mismatch count. They also check that
the two validation outputs stay distinct on all five grids. On native,
wasm and js a runner test supplies a wrong binary reference and checks
that only `null` passes.

The timing test `external baseline floating` has
`#skip("performance benchmark")`. It prints a `MAREMARK_JSONL=` line per
event and a line beginning with `EXTBENCH_CASE=kind/op/size round=R
passed=P failed=F` per case. The final line gives `EXTBENCH_FAILED=N`
when all cases have reference data. Otherwise `EXTBENCH_NOT_VALIDATED=`
lists the cases without a reference.

## Complete public interface

The package exports no MoonBit items.

<!-- generated-api-start -->
```mbti
// Generated file, DON'T EDIT IT
package "Luna-Flow/floating-tools/bench/external"

// Values

// Errors

// Types and methods

// Type aliases

// Traits
```
<!-- generated-api-end -->
