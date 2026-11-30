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

## Semantic gate

Performance evidence is subordinate to enclosure correctness. The 0.7.1
interval gate passes 4,656/4,656 selected strict ITF1788 cases, including the
integer-power regression boundary, as the [semantic gate](index.md#semantic-gate)
of the chapter requires. See [Conformance](../conformance/interval.md) and
[Design](../floating/design/interval.md).
