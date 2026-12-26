# decimal_gda performance

<!-- historical-performance-baseline: 0.7.1 -->

## Measurement boundary

`just bench decimal-gda --target native` runs the current Maremark suite in
`tooling/src/bench/decimal_gda` and writes `.tmp/bench/decimal-gda.jsonl` plus its
analysis file. The independent quick fixture can be run with
`python3 tools/run_gda_benchmark.py`; it writes `.tmp/bench/gda-quick-native.json`
and uses three native runs per cell. Neither artifact is a universal speed
claim or a substitute for the conformance gate.

## Workload

The Maremark suite measures add, subtract, multiply, divide, FMA, and parse at
1, 9, 18, 34, and 128 decimal digits. It compares the core `GdaContext` path
with the full checked path and validates both against the core result before
reporting layer overhead.

The maximum precision is `999,999,999`. A previous debug-native probe of
`1 / 4` at this precision timed out after 40 seconds. The current extended
context detects this short exact quotient before padding the dividend.
A Wasm-GC release check at that precision returned `0.25` for `1 / 4` and
`2.00` for `sqrt(4.0000)`, both without flags. Results that actually need
all those digits, such as `1 / 3`, can still require substantial time and
memory.

## Reading results

`MAREMARK_JSONL` is the raw event stream and `MAREMARK_HOTSPOT` reports paired
core-versus-checked overhead. The quick fixture additionally records per-
operation medians and dispersion. Read these measurements only for the recorded target, toolchain, fixture and
workload, within the limits on the
[performance index](index.md#what-the-measurements-claim).

## Reproduction

```bash
just bench decimal-gda --target native
python3 tools/run_gda_benchmark.py
just bench all --target native
```

The conditions for comparing artifacts, and the fact that an explicit benchmark
command is required for measurement, are on the [performance index](index.md#measurement-method).

## Small-coefficient fast paths and the exponential

`add`, `subtract`, `multiply` and `divide` on operands whose coefficients are single-limb values (below 10^18) in an extended context of at most 18 digits (17 for `divide`) compute the exact sum, product or guarded quotient on `UInt64` pairs, round once to the precision with the context's rounding mode, and build the result and its flags directly, instead of going through the operand preparation, the normalization chain and the finalizer. The functions decline (and the general path answers) a NaN, an infinity, a zero, a wider coefficient or precision, a non-extended context, `ZeroFiveUp`, an exact zero sum, an exact quotient (whose preferred exponent the general path settles), exponents more than 19 places apart or near the implementation limits, and any result that would be clamped, subnormal, or beyond the exponent range of the context; the value, the flags and the next context are those of the general path. White-box tests compare 60,000 random operand pairs per operation over twelve precisions from 1 to 34, all eight rounding modes, narrow and wide exponent ranges, clamping, extended and basic contexts, all-nines and tie coefficients, cancelling sums and power-of-two and power-of-five divisors with the general path. Paired native runs at 16 digits: `add` 4.6 times, `multiply` 4.0 and `divide` 8.2 times faster; Wasm-GC 9.3, 10.2 and 7.8 times.

Before the plain-sum fast path of the [design page](../floating/design/decimal_gda.md#fast-paths-that-are-proven-equivalent), a 34-digit `add` made 28.9 allocations, and the native library libmpdec makes none; the method of this figure is not recorded.

The certified exponential of an argument below 1000 in magnitude, in a context that holds every result (extended, not clamped, `e_min` at most -999,999 and `e_max` at least 999,999), starts from the binary enclosure alone: its midpoint, converted to decimal and padded to `precision + 8` digits, picks the rounding cell, and the enclosure at about 3.33 bits per digit plus 12 guard bits and 4 per decade of the argument certifies it. Previously only arguments in [1, 10) took this attempt, and every other argument evaluated the Taylor series in decimal arithmetic at four bits per digit plus 64, which dominated the cost. A hard case (an enclosure that straddles a cell boundary) falls back to the conservative precision and the decimal series, as before. White-box tests compare the result with that of the former procedure for 400 random arguments of 1 to 40 digits and adjusted exponents from -40 to 3 and for 150 arguments chosen so that the exponential lies within 10^-60 of a rounding midpoint (6,000 and 2,000 in a one-off run): the value, flags and cohort are the same. Paired native runs of `exp`: 3.9 times faster at 16 digits, 8.2 at 34, 22 at 100 and 305 at 1,000 digits.

## Integer division and neighbors at 5000 digits

For a power-of-ten divisor, `divide_integer` shifts the coefficient toward
zero. For `remainder_near` the quotient instead rounds to nearest with ties
to even. When the aligned divisor is $10^k$, the coefficient kernel splits
the dividend at digit $k$ to recover both the quotient and the remainder.

A one-off native comparison used the [decimal workload and measurement
method](decimal.md#adjacent-values-and-remainders-at-5000-digits), with
the same 10,000-digit input and an extended `GdaContext` of precision
5,000. The table gives median microseconds per call against `d1903472`.
The quotient has discarded nonzero digits. The last row uses a divisor
outside the power-of-ten case.

| Operation | Calls per sample | Before (µs) | After (µs) |
| --- | ---: | ---: | ---: |
| `next_minus(x)` | 30 | 401.71 | 1.41 |
| `divide_integer(x, 1E+5000)` | 32 | 411.13 | 0.96 |
| `remainder(x, 1E+5000)` | 16 | 883.47 | 11.30 |
| `remainder_near(x, 1E+5000)` | 22 | 436.51 | 9.08 |
| `remainder_near(x, 2E+5000)` | 22 | 854.24 | 855.68 |

## Short exact results at high precision

The [division](../floating/design/decimal_gda.md#division) and
[square root](../floating/design/decimal_gda.md#square-root) paths can
compute short exact results without working at the full context precision.
A one-off comparison used the same [native build and pairing
method](decimal.md#adjacent-values-and-remainders-at-5000-digits) against
`d1903472`. The context had precision 10,000 and otherwise used the defaults.
Each case checked the value, its representation and the raised conditions.
Times are median microseconds per call. The two inexact cases measure the
cost of falling back to the full calculation.

| Operation | Calls per sample before / after | Before (µs) | After (µs) |
| --- | ---: | ---: | ---: |
| `divide(1, 4)` | 350 / 20,000 | 10.047 | 0.326 |
| `divide(1, 3)` | 350 / 350 | 6.297 | 6.297 |
| `sqrt(4)` | 24 / 20,000 | 597.723 | 0.248 |
| `sqrt(2)` | 24 / 24 | 625.235 | 631.292 |

## Semantic gate

The timing path is accepted only alongside the independent GDA state model and
the pinned legal scalar corpus: 64,986/64,986 current rows and 16,124/16,124
legacy rows pass at 0.7.1, as the [semantic gate](index.md#semantic-gate) of the
chapter requires. See [Conformance](../conformance/decimal_gda.md) and
[Design](../floating/design/decimal_gda.md).
