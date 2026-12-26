# decimal performance

<!-- historical-performance-baseline: 0.7.1 -->

## Method and scope

The command `just bench decimal --target native` runs the current Maremark suite
in `tooling/src/bench/decimal` and writes `.tmp/bench/decimal.jsonl` plus its
analysis file. This is a reproducible measurement artifact, not an immutable
release gate. The current branch has no checked-in decimal performance manifest
or threshold workflow; measurements use the Maremark suite below.

## Workload

The suite measures add, multiply, and divide at 9, 34, 128, and 512 decimal
digits. Each cell validates every output against an exact `BigInt` reference.
Input creation and expected-value construction stay outside the timed payload.

Each cell compares three paths:

| Path label | Implementation |
| --- | --- |
| `kernel/coefficient` | `BigInt` coefficient baseline |
| `core/decimal` | contextual `Decimal` path (`*_ctx` operations) |
| `full/checked` | full `DecimalChecked` path |

The reference exponent and precision implementation limits admit contexts up to
`999,999,999`. Such contexts are valid, though they can require very large
coefficient work: debug-native probes at the `999,999,999` limit took more
than 25 seconds for some `plus`, `min`, and `quantize` cases (method not
recorded). Choose a smaller precision for interactive work and treat the large
limit as a compatibility boundary.

## Reading results

`MAREMARK_JSONL` is the raw versioned event stream and `MAREMARK_HOTSPOT` is
the paired layer-overhead analysis. How far the results carry is stated on the
[performance index](index.md#what-the-measurements-claim).

## Reproduction

```bash
just bench decimal --target native
just bench all --target native
```

The all-suite run also covers binary, GDA, and interval kernels. Artifacts
are comparable only under the conditions on the
[performance index](index.md#what-the-measurements-claim).

## Adjacent values and remainders at 5000 digits

A one-off native comparison measured the decimal paths against `d1903472` on
a Ryzen 9 9950X running Windows x64, with `moonc v1.0.0-rc3+59b6157b9`,
Clang 23.1.8 at `-O2` and the system allocator. Both implementations ran in
the same executable, alternating the order of each pair. The table gives
the median microseconds per call over ten pairs after one warm-up pair.
The input was the first 10,000 digits of the repeating sequence `123456789`,
read at precision 10,000 before timing. The result context had precision
5,000 and the default exponent range and rounding.

| Operation | Calls per sample | Before (µs) | After (µs) |
| --- | ---: | ---: | ---: |
| `next_down_ctx(x)` | 30 | 401.87 | 1.52 |
| `remainder_ctx(x, 1E+5000)` | 22 | 423.14 | 5.57 |
| `remainder_ctx(x, 2E+5000)` | 22 | 415.94 | 417.49 |

The adjacent-value calculation needs the retained digits and whether any
discarded digit was nonzero. A single decimal shift supplies both. For an
aligned divisor of $10^k$, the remainder calculation splits the coefficient
at digit $k$ and keeps the quotient parity for ties. Other divisors still
use general division. The last row shows the cost on one such input.
These probes are separate from the Maremark suite.

## Semantic gate

Optimized decimal routes must pass coefficient differential tests and the
pinned IEEE decimal and GDA conformance gates before they are accepted, as the
[semantic gate](index.md#semantic-gate) of the chapter requires. See
[Conformance](../conformance/decimal.md) and [Design](../floating/design/decimal.md).
