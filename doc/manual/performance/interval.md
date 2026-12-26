# interval performance

<!-- historical-performance-baseline: 0.7.1 -->

## Measurement boundary

`just bench interval --target native` runs the current Maremark suite in
`tooling/src/bench/interval` and writes `.tmp/bench/interval.jsonl` plus its
analysis file. The artifact measures layer cost on the current target; it is
not an IEEE 1788 completeness claim or a release-wide latency guarantee.

## Workload

The suite measures add, multiply, and divide at 53, 128, 512, and 2,048 bits.
Each cell compares the binary kernel, core `Interval`, and full checked path.
The expected value is an exact binary result, and the interval and checked outputs
must match it as singleton enclosures before timing observations are accepted.

## Reading results

`MAREMARK_JSONL` is the raw event stream and `MAREMARK_HOTSPOT` reports paired
kernel-to-core and core-to-checked overhead. A lower layer cost does not imply a
tighter enclosure: directed rounding, decorations, poles, and conservative
fallbacks remain semantic responsibilities of the core path.

## Reproduction

```sh
just bench interval --target native
just bench all --target native
```

Artifacts are comparable only under the conditions on the
[performance index](index.md#measurement-method), which also says that normal benchmark
tests skip timing.

## Directed roots, small sine arguments and reverse operations

The following separate microbenchmarks use 53-bit intervals.
The baseline is `d1903472`. Each comparison replaces only
the relevant interval source files in a copy of that library, keeping the
binary kernel fixed. The host was an AMD Ryzen 9 9950X running Windows,
with `moonc v1.0.0-rc3+59b6157b9` and `moon bench --release --target wasm-gc`.
Inputs are constructed outside `@bench.T::bench`. The timed closure passes
the result to `keep`. The two runs of each version in baseline, updated,
updated, baseline order each report a mean over ten batches. The entries
give the range of those two means, in nanoseconds per call.

| Operation | Input | Baseline | Updated |
| --- | --- | ---: | ---: |
| `rootn(1)` | $[1,4]$ | 72–73 | 8.9 |
| `rootn(2)` | $[1,4]$ | 198–200 | 125–126 |
| `rootn(2)` | $[-1,4]$ | 171–175 | 80–81 |
| `rootn(-2)` | $[1,4]$ | 275–285 | 172–177 |
| `rootn(-2)` | $[-1,4]$ | 237–241 | 120–121 |
| `sin` | $[0,0]$ | 1,280–1,290 | 253–278 |
| `sin` | $[-2^{-1000000},2^{-1000000}]$ | 4,460–4,750 | 691–712 |

Degree one returns the input with canonical zero endpoints. Even roots
avoid building an intersection with $[0,+\infty)$, and a clipped bound
needs only its known limit. Sine determines the critical indices from the
signs of bounds with magnitude below one. These cases have the same
numerical results in both versions. The tighter one-sided enclosures of
negative odd roots change the result and are excluded from the timing
comparison.

The same measurement procedure gives these times for reverse operations.
The prior is $[-5,5]$ wherever applicable. For reverse multiplication the
target is $[1,1]$ and the input column gives the known factor.

| Operation | Input | Baseline | Updated |
| --- | --- | ---: | ---: |
| `sqr_rev` | $[1,4]$ | 381–420 | 227–233 |
| `sqr_rev` | $[2,2]$ | 380–398 | 332–341 |
| `mul_rev` | $[1,4]$ | 206–208 | 176–183 |
| `mul_rev` | $[0,3]$ | 466 | 160–163 |
| `mul_rev` | $[-3,3]$ | 846–864 | 213–223 |
| `IntervalChecked::mul_rev_to_pair` | $[-3,3]$ | 1,810–1,840 | 257–258 |

Each square-root bound now uses one directed evaluation. For a factor
interval containing zero, each ray of the reverse product needs only one
quotient. The checked pair computes both components together. These
measurements use priors for which the endpoints are unchanged. A prior
touching only a strictly rounded bound can now give Empty, as described in
the [design](../floating/design/interval.md#reverse-multiplication-and-two-output-division).

## Semantic gate

Performance evidence is subordinate to enclosure correctness. The 0.7.1
interval gate passes 4,656/4,656 selected strict ITF1788 cases, including the
integer-power regression boundary, as the [semantic gate](index.md#semantic-gate)
of the chapter requires. See [Conformance](../conformance/interval.md) and
[Design](../floating/design/interval.md).
