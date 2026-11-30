# frontend/itl_expr design

## Design goal

The ITF1788 project publishes interval test cases for IEEE 1788-2015[^ieee1788]
in a small language, ITL. This package executes those cases against
`interval`, so that the interval claims in the
[interval conformance page](../../../conformance/interval.md) rest on an
external, pinned corpus. Like the other frontends it is pure: text in,
results out, no IO.

[^ieee1788]: IEEE Std 1788-2015, *IEEE Standard for Interval Arithmetic*. The
    set-based flavor, decorations (clause 8) and the overlap relation (clause
    10.6.4) are the parts exercised here.

## Mathematical background

### Intervals and tightest results

In the set-based model an interval is a closed connected subset of
$\mathbb{R}$: the empty set, the whole line, or $[a, b]$ with
$-\infty \le a \le b \le +\infty$ (infinite ends are open). For an operation
$f$ and intervals $X_1, \dots, X_n$, the *range* is
$f(X_1, \dots, X_n) = \{ f(x_1, \dots, x_n) : x_i \in X_i \}$ over the points
where $f$ is defined. In a number format $\mathbb{F}$ (here binary64) the
*tightest* result is the smallest $\mathbb{F}$-interval containing the hull of
the range:

$$
\operatorname{tight}_{\mathbb{F}}(f, X) =
\Bigl[\, \max\{ a \in \mathbb{F} : a \le \inf f(X) \},\;
         \min\{ b \in \mathbb{F} : b \ge \sup f(X) \} \,\Bigr].
$$

ITF1788 cases list this tightest interval as the expected value for the
operations IEEE 1788 requires to be tightest. A test that compares bounds for
equality therefore checks two things at once: *containment* (the result
encloses the range) and *tightness* (no bound is one or more ulps too wide).

### Decorations

A decorated interval is a pair $(X, d)$ with $d$ in the chain
$\mathsf{com} > \mathsf{dac} > \mathsf{def} > \mathsf{trv} > \mathsf{ill}$,
recording what is known about the evaluation that produced $X$ (for example,
$\mathsf{com}$: defined and continuous on a bounded box with a bounded
result). NaI ("not an interval") is the decorated empty set with
$\mathsf{ill}$. Operations propagate decorations by taking the minimum of the
inputs' decorations and the decoration of the operation on that box.

### Overlap states

The overlap relation of two intervals has sixteen values: the thirteen
relations of Allen's interval algebra for two nonempty intervals (`before`,
`meets`, `overlaps`, `starts`, `containedBy`, `finishes`, `equals` and their
converses) and three values for empty arguments. The package also maps a
NaI argument to `undefined`.

### The pass rule

For an interval-valued case with actual result $(A, d_A)$ and expected
$(E, d_E)$, the case passes when

$$
\bigl(A = \text{NaI} \wedge E = \text{NaI}\bigr) \;\vee\;
\Bigl( \operatorname{sets}(A, E) \wedge
\bigl(\text{no `\_` in the expected text} \vee d_A = d_E\bigr) \Bigr),
$$

where $\operatorname{sets}(A, E)$ holds when both are empty or both are
nonempty with $\inf A = \inf E$ and $\sup A = \sup E$, comparing bounds
numerically (`Binary::compare == 0`, so $-0 = +0$, as in IEEE 1788 where
intervals are sets of reals). A number-valued case passes when the actual
number compares equal to the expected bound; a boolean case when the booleans
are equal; an overlap case when the state names are equal. An interval-valued
case also requires that the bounds of the actual interval carry the labels the
representation requires: a bound has the precision of the interval exactly when
it is a number of that format.

## Design decisions

### Execute against the public `interval` API

Each ITL operation maps to one public method of
`@interval.DecoratedInterval` or, for the numeric functions, of `Interval` (for example `add` to `+`, `sqrt` to
`sqrt`, `pown` to `pown`, `overlap` to `overlap`), and
interval results (except those of `intersection`, `convexHull`, `pow` and `atan2`) are rounded with `IntervalContext::new(precision=p, e_max=1023)`, the format
the bounds were read in (binary64 for the default $p = 53$). Testing through the
public API means the corpus checks exactly what users call, including the
decoration logic.

### Reading bounds

Hexadecimal bounds `0x…p…` (the significand may have a point and a sign) are parsed exactly as a
significand and a binary exponent, then rounded to the working precision. Decimal bounds are
read by `Binary::from_string_ctx`, which rounds the exact decimal value once to
nearest-even at $p$ bits, whatever the number of digits. Rounding to nearest rather than outward is the
ITF1788 convention, not an IEEE 1788 interval literal: the ITF1788 generator emits `[l,u]` as the inf-sup
constructor of the target type applied to two floating constants of that type,
so a decimal bound denotes the nearest number of the format. The corpus relies
on this (`isSingleton [17.1, 17.1] = true`, and the `cancelPlus` cases with
bound `5.1` expect the bounds computed from the nearest binary64 number).
Reading such bounds outward, as `textToInterval` would, fails strict cases in
the cancellation, power, atan2 and integer-power phases.

### Decorations only when the case states one

ITL writes undecorated expectations (`[4.0,6.0]`) for the set-based tests and
decorated ones (`[4.0,6.0]_com`) for the decoration tests. The executor parses
an undecorated literal as $\mathsf{com}$ but compares decorations only when the
expected text contains `_`, so set-based cases are not failed by the decoration
the implementation attaches.

### Three dispositions and a strict summary

`Unsupported` marks cases this package does not execute (unknown operations
such as `rsqrt`, or, in the binary dispatch, an
expectation with a `signal` annotation). `Diagnostic` marks cases whose data
cannot be read. Support is decided from the operation name before any operand
is read, so an unknown operation is `Unsupported` whatever its operands
(`nums2interval 1.0 2.0`, `rootn [1.0,8.0] 3`). For a known operation the
classification is made by the dispatch path: a `signal` annotation on a unary,
ternary, numeric or integer-power case makes its expected value unreadable and
therefore a `Diagnostic`.
`RunSummary::success` fails on any failed case *and* on any diagnostic,
because unreadable data in a pinned corpus is a defect of the parser or the
corpus, not an excluded feature. Unsupported cases do not fail `success`; the
CLI's `--strict-supported` turns them into a failing exit code for the phases
that claim full support.

## Correctness and invariants

**Counter identities.** Every result has exactly one disposition, so
$\text{total} = \text{executable} + \text{unsupported} + \text{diagnostic}$
and $\text{executable} = \text{passed} + \text{failed}$.

**Soundness of a pass.** If an interval-valued case passes, the actual bounds
equal the expected bounds. When the expected value is the tightest
binary64 enclosure, the actual result is then both an enclosure of the range
and tightest; when the corpus only promises an enclosure (accurate rather
than tightest operations), a pass shows that the implementation reached the
same bounds.

**Determinism.** Parsing and execution depend only on the text and
`precision`; results do not depend on the order in which cases are executed,
so a caller may filter or reorder cases freely.

**Totality.** Every completed statement becomes a case or a parse diagnostic,
and `execute_case` reports every unreadable input through a disposition, an
interval literal that is not an interval (a lower bound above the upper bound,
a `nan` bound, a lower bound of `+inf` or an upper bound of `-inf`) included;
it aborts on a `precision` argument outside 1 to 268435456. Statement boundaries come from a line ending
in `;` once its `//` comment is removed, so a trailing `// …` after `;` does
not merge the statement with the next one.

## Alternatives rejected

- **Containment-only checking** ($E \subseteq A$). It would accept results that
  are many ulps too wide and hide accuracy regressions.
- **Always comparing decorations.** It would fail set-based cases on the
  default decoration, although those cases make no decoration claim.
- **Treating signals as passes.** IEEE 1788 signals (for example
  `UndefinedOperation`) are not observable through the current API, so such
  cases are reported as not executed rather than silently passed.

## Boundaries

- String conversions and exception signals are not executed.
- Decimal bounds are rounded to nearest, as ITF1788 floating constants; an
  `[l,u]` in ITL is not an IEEE 1788 interval literal.
- The result format for `precision = p` has the binary64 exponent range for
  every $p$, so `precision = 24` is not binary32.
- `/*` opens a block comment only at the start of a line.
- No file IO and no operation filtering; both are in
  [`cli/itl_expr_cli`](../cli/itl_expr_cli.md).
