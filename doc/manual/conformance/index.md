# Conformance

The repository separates fast development checks from finite, reproducible
conformance claims. Passing a corpus proves only the declared formats,
operations, rounding modes, targets and fixture revisions. This page states what the library claims and how far those claims are checked: the published claims, the conformance checklist, the choices that the standards leave to the implementation and the known gaps. How the repository verifies itself (the gates, CI, incremental verification, triage and the release gate) is described in the [verification guide of the `floating-tools` module](../floating-tools/verification.md).

## Published claims

- **GDA.** All 64,986 legal executable scalar rows of the 144-file `official`
  corpus pass, and all 16,124 legal rows of `official0`. The 141 `#`
  placeholder or non-scalar rows are diagnostic exclusions, not unsupported
  legal behaviour.
- **Binary.** The TestFloat level-1 matrix (seed 1) has 254,280,504 vectors in
  534 tasks over binary16/32/64/128: 7,461,360 for add, subtract, multiply,
  divide and square root, 52,632 for the format conversions (each of the four
  formats to each of the other three, 66 tasks), and 246,766,512 for the IEEE
  operations mulAdd (245,329,920 of them), rem, roundToInt, the conversions to
  32- and 64-bit signed and unsigned integers, and the comparisons eq, le, lt,
  eq_signaling, le_quiet and lt_quiet. It runs five rounding directions
  where the operation uses one, both tininess modes for the arithmetic
  operations, mulAdd and the narrowing format conversions, and both exact and inexact variants for roundToInt and
  the integer conversions. Invalid integer conversions are compared by flags only,
  because SoftFloat returns platform-specific sentinel values where the API
  returns `None`. The gate judges the operation, not the operation followed by a rounding
  of the harness: the result is packed into the bit fields of its format by the
  front end itself and a result that is not a number of the format fails the
  vector; the flags compared are the operation's own. The MPFR part adds the 1,055 executable rows of the pinned
  square-root data, 1,740 hash-pinned witnesses covering 29 elementary
  operations at binary32/64/128 precision under the five `BinaryRoundingMode`
  values, 3,040 additional logarithm witnesses at precisions from 320 to
  1,152 bits, and the decimal character conversions of IEEE 754-2019 5.12:
  3,699 `mpfr_strtofr` witnesses (decimal text to binary at 11 to 200 bits,
  including exact halfway points and the exponent limits) and 2,688
  `mpfr_get_str` witnesses (fixed digit counts, exact ties and the shortest
  round-trip digit count).
- **IEEE decimal.** Committed decimal32/64/128 DPD and BID fixtures cover
  encoding, special values, flags, core arithmetic and all 1,024 DPD declets on
  native, Wasm, Wasm-GC and JavaScript; LLVM is outside this gate. A committed
  elementary oracle adds 3,060 rows computed from 768-bit MPFR enclosures under
  the five IEEE decimal rounding-direction attributes.
- **Interval.** The strict ITF1788 phases pass 6,632/6,632 selected cases:
  sets, relations, numeric observations, cancellation, arithmetic,
  elementary-core, exponentials and logarithms, general power, trigonometric,
  hyperbolic, inverse trigonometric, `atan2`, FMA, integer power, extrema, the
  integer functions, reverse multiplication and the algebraic and
  trigonometric reverse functions, `powRev1` and `powRev2`. `atan2Rev1` and `atan2Rev2` have no ITF1788 cases; the gate runs 16,260 generated cases of ours (`testdata/interval/generated`, written and validated by `tools/itl_atan2_reverse_oracle.py`) as the separate `atan2-reverse` phase.

The committed smoke fixtures that `just pr` runs are subsets of these: the
binary smoke, for example, has 8,514 rows (288 TestFloat vectors, 3
square-root witnesses, 96 integer-power witnesses, 1,740 elementary witnesses,
3,699 `strtofr` witnesses and 2,688 decimal output witnesses). These counts
are read from the manifests (`testdata/binary/corpora.json` and
`testdata/binary/smoke/manifest.json`) by `tools/check_manual_counts.py`,
which runs with the unit tests of `just pr` and fails when a page and a
manifest disagree.

These are finite claims. They do not imply every IEEE 754 or IEEE 1788
operation, arbitrary resource sizes, every NaN payload policy, or future
corpus revisions. The per-package [binary](./binary.md),
[IEEE decimal](./decimal.md), [GDA](./decimal_gda.md)
and [interval](./interval.md) conformance pages state the exact
matrix and its exclusions.

## Conformance checklist

One line per row of the clause traceability tables of the conformance pages
([binary](./binary.md#clause-traceability),
[IEEE decimal](./decimal.md#clause-traceability),
[GDA](./decimal_gda.md#clause-traceability),
[interval](./interval.md#clause-traceability)). A checked box is
a `conforming` row; an unchecked box names its state (`partial`,
`not implemented`, `not applicable`) and carries the clause level in brackets:
`required` (the standard says "shall"), `recommended` ("should") or `optional`.
The counts separate gaps in required clauses from gaps in recommended or
optional ones. The block is generated by
`tools/conformance_checklist.py` and `just docs` fails when it is stale.

<!-- conformance-checklist-start -->
| Standard | Rows | Conforming | Partial | Not implemented | Not applicable | Required gaps | Recommended or optional gaps |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| IEEE 754-2019: binary | 28 | 22 | 1 | 5 | 0 | 0 | 6 |
| IEEE 754-2019: decimal | 32 | 28 | 0 | 3 | 1 | 0 | 3 |
| General Decimal Arithmetic 1.70: decimal_gda | 20 | 20 | 0 | 0 | 0 | 0 | 0 |
| IEEE 1788-2015: interval | 18 | 14 | 1 | 3 | 0 | 1 | 3 |

**IEEE 754-2019: binary**

- [x] 3.3 to 3.6 binary16/32/64/128 interchange formats [required]
- [x] 3.7 extendable precisions [recommended]
- [x] 4.3 rounding-direction attributes [required]
- [x] 5.3.1 addition, subtraction, multiplication, division, squareRoot [required]
- [x] 5.3.1 fusedMultiplyAdd [required]
- [x] 5.3.1 remainder [required]
- [x] 5.3.1, 5.9 roundToIntegral (five directions, exact) [required]
- [x] 5.3.1 nextUp, nextDown [required]
- [x] 5.3.1 scaleB, logB [required]
- [x] 5.4.1 convertFromInt [required]
- [x] 5.4.1, 5.8 convertToInteger (exact and inexact) [required]
- [x] 5.4.2 convertFormat [required]
- [x] 5.5 copy, negate, abs, copySign [required]
- [x] 5.6, 5.11 comparison predicates, quiet and signaling [required]
- [x] 5.7 class and sign predicates [required]
- [x] 5.10 totalOrder, totalOrderMag [required]
- [x] 5.12 decimal character conversion, both directions [required]
- [x] 5.12 hexadecimal character conversion [required]
- [x] 6.1 to 6.3 infinities, NaNs, sign bit [required]
- [x] 7.2 to 7.6 exceptions and default handling [required]
- [x] 7.5 tininess detection [required]
- [ ] 8 alternate exception handling [recommended] (not implemented)
- [x] 9.2 recommended mathematical functions [recommended]
- [ ] 9.3 dynamic mode operations [recommended] (not implemented)
- [ ] 9.4 reduction operations [recommended] (not implemented)
- [ ] 9.5 augmented arithmetic [recommended] (not implemented)
- [ ] 9.6 minimum, maximum and magnitude variants [recommended] (not implemented)
- [ ] 9.7 NaN payload operations [recommended] (partial)

**IEEE 754-2019: decimal**

- [x] 3.5 decimal32/64/128 interchange, DPD and BID [required]
- [x] 3.7 extendable precisions [recommended]
- [x] 4.3 rounding-direction attributes [required]
- [x] 5.2 preferred exponents [required]
- [x] 5.3.1 addition, subtraction, multiplication, division, squareRoot [required]
- [x] 5.3.1 fusedMultiplyAdd [required]
- [x] 5.3.1 remainder [required]
- [x] 5.3.1 roundToIntegral (all five, exact) [required]
- [x] 5.3.1 nextUp, nextDown [required]
- [x] 5.3.1 scaleB, logB [required]
- [x] 5.3.2 quantize [required]
- [x] 5.3.2 quantum [recommended]
- [x] 5.7.3 sameQuantum [required]
- [x] 5.4.1 convertFromInt [required]
- [x] 5.4.1, 5.8 convertToInteger (exact and inexact) [required]
- [x] 5.4.2 convertFormat [required]
- [x] 5.5 copy, negate, abs, copySign [required]
- [x] 5.6, 5.11 comparison, quiet and signaling [required]
- [x] 5.7 class, isCanonical, radix [required]
- [x] 5.10 totalOrder, totalOrderMag [required]
- [x] 5.12 decimal character conversion (decimal to decimal) [required]
- [x] 6.1 to 6.3 infinities, NaNs, sign bit [required]
- [x] 7.2 to 7.4, 7.6 invalid operation, division by zero, overflow, inexact [required]
- [x] 7.5 underflow and tininess [required]
- [ ] 8 alternate exception handling [recommended] (not implemented)
- [x] 9.2 recommended mathematical functions [recommended]
- [x] 9.2.2 preferred exponents of pow and pown [recommended]
- [ ] 9.3 dynamic mode operations [recommended] (not implemented)
- [ ] 9.4 reduction operations [recommended] (not implemented)
- [ ] 9.5 augmented arithmetic [recommended] (not applicable)
- [x] 9.6 minimum and maximum, eight variants [recommended]
- [x] 9.7 NaN payload operations [recommended]

**General Decimal Arithmetic 1.70: decimal_gda**

- [x] abs, minus, plus [required]
- [x] add, subtract, multiply [required]
- [x] divide, divide-integer, remainder, remainder-near [required]
- [x] fused-multiply-add [required]
- [x] square-root [required]
- [x] power [required]
- [x] exp, ln, log10 [required]
- [x] compare, compare-signal, compare-total, compare-total-mag [required]
- [x] max, max-magnitude, min, min-magnitude [required]
- [x] next-minus, next-plus, next-toward [required]
- [x] quantize, rescale, same-quantum, reduce, trim [required]
- [x] round-to-integral-exact, round-to-integral-value [required]
- [x] scaleb, logb, rotate, shift [required]
- [x] and, or, xor, invert [required]
- [x] class, copy, copy-abs, copy-negate, copy-sign [required]
- [x] to-number, to-scientific-string, to-engineering-string [required]
- [x] canonical [required]
- [x] context: precision, rounding, clamp, exponent limits [required]
- [x] status flags and traps (Appendix and Exceptional conditions) [required]
- [x] subset arithmetic (Appendix A) [required]

**IEEE 1788-2015: interval**

- [x] 4.2 set-based interval arithmetic flavor [required]
- [ ] 4.2.2 compressed decorated interval arithmetic [optional] (not implemented)
- [x] 9.1, 10.5.3 forward-mode arithmetic and elementary functions [required]
- [x] 10.5.4 reverse-mode elementary functions [required]
- [x] 10.5.5, 12.12.3 two-output division [required]
- [x] 9.2, 10.5.6 cancellative addition and subtraction [required]
- [x] 9.3, 10.5.7 set operations [required]
- [x] 9.8, 10.5.8 constructors [required]
- [x] 9.4, 10.5.9 numeric functions of intervals [required]
- [x] 9.5, 10.5.10 boolean functions of intervals [required]
- [ ] 10.6.2 slope functions [recommended] (not implemented)
- [ ] 10.6.4 extended interval comparisons [recommended] (partial)
- [x] 9.6, 11 decoration system [required]
- [x] 9.7, 12.11, 12.12.7, 13.2 interval and number literals, text input [required]
- [x] 13.3 interval text output (`intervalToText`) [required]
- [x] 13.4 exact text (`intervalToExact`, `exactToInterval`) [required]
- [x] 12.10 accuracy of operations [required]
- [ ] 12.6 754-conformance of the interval types [required] (not implemented)
<!-- conformance-checklist-end -->

## Implementation-defined choices

IEEE 754-2019 and IEEE 1788-2015 leave these points to the implementation, and
IEEE 754 asks for them to be documented. Each entry names the clause that
leaves it open and the choice made. The clause tables of the
[binary](./binary.md#clause-traceability),
[IEEE decimal](./decimal.md#clause-traceability),
[GDA](./decimal_gda.md#clause-traceability) and
[interval](./interval.md#clause-traceability) conformance pages
cite them.

| Clause | Choice left open | Choice made |
| --- | --- | --- |
| IEEE 754 7.5 | Tininess detection for binary formats | `BinaryContext` defaults to after rounding; before rounding is selectable and the TestFloat gate runs both. For decimal the standard requires before rounding and `decimal` always detects tininess before rounding; `DecimalContext` has no tininess option. |
| IEEE 754 6.2 | Which NaN payload a NaN result carries | `binary`: the sign of the selected NaN operand is kept, its payload keeps the low `p - 2` bits under a context, and a signaling NaN is quieted. `decimal`: the first NaN operand's sign and payload, cut to its low `p - 1` digits (the width of the interchange payload field; a `DecimalContext` is always clamped). |
| IEEE 754 9.7 | Admissible payloads of `setPayload` | `decimal`: non-negative integers of at most `precision - 1` digits of the receiver; anything else gives `+0`. `binary` has no setPayload. |
| IEEE 754 3.7 | Exponent range and precision of an extendable format | `binary`: the exponent $e$ in `[2 - 2^30, 2^30 - 1]` (`e_min = 1 - e_max`), precision at most `2^28` bits. `decimal`: `e_min` and `e_max` within ±999,999,999, precision within `1..999,999,999`. |
| IEEE 754 4.3 | Rounding directions beyond the five required | none in `binary` and `decimal` (the GDA modes `HalfDown`, `Up`, `ZeroFiveUp` are in `decimal_gda`). |
| IEEE 754 4.1, 9.3 | How attributes are specified | Static: a context value passed to each operation; there are no dynamic modes and no global state. |
| IEEE 754 7 | How flags are exposed | Returned per operation (`BinaryFlags`, `DecimalFlags`) and combined by the caller; no sticky ambient flags in the IEEE packages. |
| IEEE 754 9.2 | Accuracy of recommended functions | Correctly rounded in every rounding direction (certified enclosures refined until the rounding is unique). When the refinement limit is exhausted `try_*_ctx` returns `Err` and the plain form returns NaN; for decimal contexts with a precision above the elementary precision limit (999,999 by default) the functions return NaN with `not_computed` (the exponent range is not a limit in `decimal`; `decimal_gda` keeps the decNumber range limit). A certified loop also stops after the last working precision of at most 268,435,456 bits (2^28, `binary_precision_max`): `try_*_ctx` returns `Err` (`RefinementBudgetExhausted`, stage `EnclosurePropagation`) and the plain form returns NaN with `not_computed`; in `decimal_gda` the plain form returns a positive NaN with Invalid operation (GDA 1.70, page 52, Insufficient storage). |
| IEEE 754 9.2.2 | Preferred exponent when undefined (infinite or NaN `y` in `pow`) | `decimal`: `pow(+1, y)` is the plain `1`. |
| IEEE 754 5.12 | Character sequences accepted and produced (`binary`) | Decimal: `[+-]digits[.digits][e[+-]digits]`, `inf`, `infinity`, `nan`, `snan` (case-insensitive); output `d.ddde±x`, shortest form formatted like ECMAScript `Number#toString` with `-0` kept. Hexadecimal: `0x<hex>p<exp>`. |
| IEEE 754 6.3 | Sign of a zero `remainder` result (`decimal`) | The sign of the dividend. |
| IEEE 1788 7, 4.2 | Flavor | Set-based. |
| IEEE 1788 12.10 | Accuracy of the elementary functions | Documented per operation in the [interval accuracy table](./interval.md#accuracy-of-operations): basic arithmetic, `abs`, `minimum`, `maximum` and `pown` are tightest; certified trigonometric, arctangent and power endpoints are tightest; the other elementary functions are valid and were tightest on every ITF1788 case. When range reduction cannot be certified, `sin` and `cos` return `[-1, 1]` and `tan` returns Entire. |
| IEEE 1788 12.5 | Interval types | Inf-sup intervals with `Binary` bounds of any precision (binary32 and binary64 named formats); no mid-rad type. |
| General Decimal Arithmetic | Exponent limit | ±999,999,999 and precision up to 999,999,999, the limits of decNumber; the specification itself only requires a limit above `5 × mlength`. |

## Known gaps and deviations

A gap is listed here when the standard asks for something the package does
not provide or provides differently. Each item links the issue that tracks it
or the page that documents the decision.

| Standard | Gap | Tracking |
| --- | --- | --- |
| IEEE 754-2019 8 | No alternate exception handling | by design (flags are values) |
| IEEE 754-2019 9.3 | No dynamic mode operations in the core packages (contexts are explicit values) | by design; optional wrapper package: [#247](https://github.com/Luna-Flow/floating/issues/247) |
| IEEE 754-2019 9.4, 9.6 | No reduction operations; `binary` has no minimum/maximum family | [#237](https://github.com/Luna-Flow/floating/issues/237), [#238](https://github.com/Luna-Flow/floating/issues/238), [#240](https://github.com/Luna-Flow/floating/issues/240) |
| IEEE 754-2019 9.5 | No augmented arithmetic for `binary` | [#239](https://github.com/Luna-Flow/floating/issues/239) |
| IEEE 754-2019 5.3.2 | decNumber folds a zero `quantize` result above `e_max - p + 1` down; `decimal` does too (every result is a member of the format) | [#234](https://github.com/Luna-Flow/floating/issues/234) |
| IEEE 754-2019 3.7 | The implementation exponent range is one binade above MPFR's at both ends | documented in `testdata/binary/README.md` |
| IEEE 1788-2015 10.6.2 | No slope functions | [#242](https://github.com/Luna-Flow/floating/issues/242) |
| Public API | The clause to API mapping may change when the public API is narrowed | issue [#22](https://github.com/Luna-Flow/floating/issues/22); the whole roadmap is [#245](https://github.com/Luna-Flow/floating/issues/245) |
