# interval API

## Purpose

`interval` is interval arithmetic over `Binary` bounds. An `Interval`
is a closed real interval $[\underline{x}, \overline{x}]$, possibly unbounded,
or the empty set; every operation returns an interval that contains all exact
results of the operation on points of its operands (the *inclusion property*).
`DecoratedInterval` adds the decorations of IEEE 1788-2015, `IntervalContext`
rounds results into a target binary format and reports `IntervalFlags`.

Despite the name, the stored representation is the bound pair, not a
midpoint and a radius: `Interval::from_midpoint_radius(center, radius)` builds an interval from
the midpoint–radius view, and `midpoint()` and `radius()` read it back as
IEEE 1788-2015 12.12.8 defines them. The
[tutorial](../tutorial/interval.md) shows typical use; the
[design page](../design/interval.md) derives the formulas and proves the
inclusion property. The fallible pipeline wrapper is
[`interval_checked`](interval_checked.md).

Conventions used on this page:

- $\operatorname{RD}_p$ and $\operatorname{RU}_p$ round toward $-\infty$ and
  $+\infty$ to $p$ significant bits. "Rounded outward" means the lower bound
  is rounded with $\operatorname{RD}_p$ and the upper with
  $\operatorname{RU}_p$.
- The *precision* of an interval is a tag in bits. Operations round their
  result outward to the larger precision of their operands; elementary
  functions use the precision of their argument.
- The exponent range of `Binary` bounds is the implementation range of
  `binary`: exponents up to $e_{\max} = 2^{30} - 1$, and
  nonzero magnitudes down to $2^{e_{\min} - p + 1}$ with
  $e_{\min} = 1 - e_{\max} = -(2^{30} - 2)$. Use an `IntervalContext` to impose a narrower range.
- The *precision* of an interval is between 1 and `binary_precision_max`
  (268,435,456) bits, the limits of a `BinaryContext`. A constructor that
  returns a value aborts on a precision outside them and names the limits; the
  `try_` constructors and the checked tier return an error. A precision is
  never replaced silently (before 0.12 a precision below 1 became 1).
- *Empty* is the empty set, *Entire* is $(-\infty, +\infty)$. An unbounded
  interval stores $-\infty$ and/or $+\infty$ as bounds; these mean that the
  set is unbounded on that side, never that it contains an infinite value.
- The few inputs for which the code currently loses part of the input set,
  widens without need, or rounds or flags a context result incorrectly are
  noted where they occur, with their tracking issue, and collected under
  [Known limitations](../design/interval.md#known-limitations) on the
  design page.

## Importing

Add the package and the binary package to your `moon.pkg`:

```moonbit nocheck
import {
  "Luna-Flow/floating/binary",
  "Luna-Flow/floating/interval",
  "Luna-Flow/arithmetic" @lf_arith,
}
```

The examples refer to the packages as `@interval.`, `@binary.` and
`@lf_arith.` (for `Luna-Flow/arithmetic`, which defines `ArithmeticError`,
`RoundingMode` and the enclosure traits). They use two helpers: `iv(lo, hi)`
builds the 53-bit interval with integer bounds, and `fmt(x)` prints the
bounds as six-digit decimals, the lower one rounded down and the upper one
rounded up, so the text still encloses the stored set.

```moonbit
///|
fn iv(lo : Int, hi : Int) -> @interval.Interval {
  @interval.Interval::from_bounds(
    @binary.Binary::from_int(lo, precision=53),
    @binary.Binary::from_int(hi, precision=53),
  )
}

///|
fn fmt(x : @interval.Interval) -> String {
  if x.is_empty() {
    return "[empty]"
  }
  let down = @binary.BinaryContext::new(
    precision=53,
    rounding=@binary.BinaryRoundingMode::RoundTowardNegative,
  )
  let up = @binary.BinaryContext::new(
    precision=53,
    rounding=@binary.BinaryRoundingMode::RoundTowardPositive,
  )
  "[" +
  x.lower_bound().to_decimal_string_ctx(6, down).0 +
  ", " +
  x.upper_bound().to_decimal_string_ctx(6, up).0 +
  "]"
}
```

## Types

### `Interval`

`Interval` is a closed interval with `Binary` bounds and the precision of the value.

```mbti
type Interval
pub impl @debug.Debug for Interval
```

A non-empty value satisfies $\underline{x} \le \overline{x}$, has no NaN
bound, never has $\underline{x} = +\infty$ or $\overline{x} = -\infty$, and
has precision $\ge 1$. The empty set is a separate state. The fields are
private; construct values with the functions in
[Construction](#construction). `==` is the `equal` of IEEE 1788-2015 Table 10.3: it compares the sets, not
the representation; see
[`Interval::equal`](#intervalsubset-intervalinterior-intervalequal-intervaldisjoint)
and [`Interval::identical`](#intervalidentical).

### `DecoratedInterval`

`DecoratedInterval` is an `Interval` paired with an IEEE 1788
[`Decoration`](#decoration), or the special value NaI (not an interval).

```mbti
type DecoratedInterval
```

The decoration is kept canonical: an empty interval always carries `Trv`, an
unbounded interval never carries `Com`, and only `DecoratedInterval::nai`
carries `Ill`.

### `Decoration`

`Decoration` is the IEEE 1788 decoration of a decorated interval, ordered
`Ill < Trv < Def < Dac < Com`.

```mbti
#derive(Compare, Eq, @debug.Debug)
pub(all) enum Decoration {
  Ill
  Trv
  Def
  Dac
  Com
}
```

For a decorated result $(\boldsymbol{y}, d)$ of a function $f$ evaluated on
a box $\boldsymbol{x}$:

| Constructor | Meaning |
| --- | --- |
| `Com` | $\boldsymbol{x}$ is non-empty and bounded, $f$ is defined and continuous on $\boldsymbol{x}$, and $\boldsymbol{y}$ is bounded |
| `Dac` | $\boldsymbol{x}$ is non-empty, $f$ is defined on $\boldsymbol{x}$ and its restriction to $\boldsymbol{x}$ is continuous |
| `Def` | $\boldsymbol{x}$ is non-empty and $f$ is defined on $\boldsymbol{x}$ |
| `Trv` | nothing is known |
| `Ill` | the value is NaI |

Each property implies the ones below it, which is why the decorations are
totally ordered; `Decoration` derives `Compare` in that order, so `<`, `<=`,
`>` and `>=` are the comparisons of decorations of IEEE 1788-2015 11.5.3. `Show` prints the lower-case IEEE 1788 names `com`, `dac`,
`def`, `trv`, `ill`.

### `OverlapState`

`OverlapState` is the result of `overlap`: the IEEE 1788 classification
of the relative position of two intervals.

```mbti
#derive(Eq, @debug.Debug)
pub(all) enum OverlapState {
  BothEmpty
  FirstEmpty
  SecondEmpty
  Before
  Meets
  Overlaps
  Starts
  ContainedBy
  Finishes
  Equals
  After
  MetBy
  OverlappedBy
  StartedBy
  Contains
  FinishedBy
}
```

The constructors are the 16 states of IEEE 1788-2015 Table 10.7 (10.6.4),
with the standard's names in upper camel case: `BothEmpty`, `FirstEmpty`, `SecondEmpty`, `Before`,
`Meets`, `Overlaps`, `Starts`, `ContainedBy`, `Finishes`, `Equals`, `After`,
`MetBy`, `OverlappedBy`, `StartedBy`, `Contains` and `FinishedBy`. There is no
17th state: the decorated `overlap` has no value for NaI (11.7.2) and returns
`None`.

### `IntervalContext`

`IntervalContext` describes a target binary format of IEEE 754-2019 3.3: a
precision in bits and the exponent range $[1 - e_{\max}, e_{\max}]$ (`e_min`
is derived, not a parameter).

```mbti
type IntervalContext
```

$e_{\min}$ and $e_{\max}$ follow IEEE 754-2019 3.3: a finite nonzero value $v$ with
$2^{e} \le |v| < 2^{e+1}$ is in range when $e \le e_{\max}$, and it is normal
when $e \ge e_{\min}$. See [Contexts and flags](#contexts-and-flags).

### `IntervalFlags`

`IntervalFlags` records the conditions raised while rounding an interval into an
`IntervalContext`.

```mbti
#derive(Eq)
type IntervalFlags
```

`inexact` is set when a bound (or, for `midpoint_ctx`, the midpoint)
changed; `overflow` when it was beyond $e_{\max}$; `underflow` when it is tiny
and inexact, as IEEE 754 defines it (see
[`Interval::apply_ctx`](#intervalapply_ctx)). The fields are private; each flag is read with the accessor method of the same name, listed under
[`IntervalFlags::new`](#intervalflagsnew-intervalflagscombine-intervalflagsinexact-intervalflagsoverflow-intervalflagsunderflow).

## Construction

### `Interval::from_midpoint_radius`

`Interval::from_midpoint_radius` builds the hull in the format of $p$ bits of the interval
$[c - r, c + r]$ from a center and a radius (IEEE 1788-2015 12.12.7). `Interval::try_from_midpoint_radius` returns the
same interval, or an `ArithmeticError` where `from_midpoint_radius` aborts.

```mbti
pub fn Interval::from_midpoint_radius(@binary.Binary, @binary.Binary, precision? : Int32) -> Self
pub fn Interval::try_from_midpoint_radius(@binary.Binary, @binary.Binary, precision? : Int32) -> Result[Self, @arithmetic.ArithmeticError]
```

The default precision is the larger of the precisions of `center` and
`radius`. With $p$ that precision, the stored interval is

$$
[\operatorname{RD}_p(c - r),\; \operatorname{RU}_p(c + r)],
$$

the exact $c - r$ rounded down and the exact $c + r$ rounded up, once each, in the exponent
range of the library: both ends are numbers of the format and the interval is the tightest one of
the format that contains $[c - r, c + r]$ (see the
[design page](../design/interval.md#from-midpointradius-to-bounds)). `from_midpoint_radius`
aborts, and `try_from_midpoint_radius` returns a domain error, when `center` or `radius` is not
finite or when `radius` is negative, and when `precision` is outside `1..=binary_precision_max`.

When $c$ already has at most $p$ bits and $r = 0$, the result is the singleton $\{c\}$.

### `Interval::from_string` and `DecoratedInterval::from_string`

IEEE 1788-2015 `textToInterval` (10.5.8, 12.12.7, 13.2): the interval literal `s`, as the hull of its
value at `precision` bits.

```mbti
pub let interval_literal_max_length : Int32
pub fn Interval::from_string(String, precision? : Int32) -> Result[Self, @arithmetic.ArithmeticError]
pub fn DecoratedInterval::from_string(String, precision? : Int32) -> Result[Self, @arithmetic.ArithmeticError]
```

The portable literals of 12.11 are accepted, with the case ignored and no whitespace except the spaces and tabs
the grammar allows inside the brackets:

| Form | Examples |
| --- | --- |
| number literals | `3.56`, `1.e-3`, `-0x1.3p-1`, `2/3`, `inf`, `-Infinity` |
| inf-sup | `[1.5, 2.5]`, `[-Inf, 2/3]`, `[0x1.3p-1,]` (the omitted bound is infinite), `[,]` (Entire) |
| point | `[3.56]` |
| uncertain `m?rve` | `3.56?1` ($[3.55, 3.57]$), `3.56?1e2` ($[355, 357]$), `3.560?2u`, `-10?` (half an ulp), `-10??u` ($[-10, +\infty]$), `-10??` (Entire) |
| special | `[]`, `[empty]`, `[entire]` |
| decorated | `[1,2]_com`, `3.56?1_def`, `[nai]` |

The bounds are parsed exactly (the decimal, hexadecimal and rational value, the ulp of the last place of an uncertain
form) and rounded outward: the lower bound down and the upper bound up. The comparison $l \le u$ is decided from
the exact values, so a literal is never rejected or emptied by rounding; a decimal exponent or a binary exponent beyond
the range is decided from the exponent and the digits without forming the value (a lower bound above the range is the
largest finite float and an upper bound is $+\infty$; below the smallest stored value they are 0 and the smallest
positive stored value). Only two finite bounds of different radices that agree to 64 bits and have an
exponent beyond 65,536 cannot be ordered; then (12.12.7 case (b), `PossiblyUndefinedOperation`) the result contains
both bounds.

`Err` is the failed call of the standard (the result Empty for a bare literal, NaI for a decorated one, and the
exception `UndefinedOperation`). It is an `ArithmeticError` of the parse kind whose message names the rule that was
broken (for example "the lower bound is greater than the upper bound (l <= u is required)", "rational literal: the
denominator must be a positive natural number", "the decoration com needs a bounded interval (11.4)"). A decoration
or `[nai]` in a bare literal is such a failure for `Interval::from_string`. `DecoratedInterval::from_string` accepts
a bare literal (decorated by `newDec`, so `com` for a bounded interval and `dac` otherwise), `bare_dec`, and `[nai]`,
which is `Ok(NaI)`; a decoration not permitted for the value (11.4: only `trv` for Empty, `com` only for a bounded
interval) is an `Err`, and `com` becomes `dac` if the rounding of a bounded literal overflowed. A string longer than
`interval_literal_max_length` (65,536 characters) is not parsed: 12.11.5 allows an implementation to leave some input
strings unsupported (it names too long strings and strings with a rational number literal) and requires that the
constructor always return a Level 2 interval, possibly Entire, that contains the Level 1 interval,
so the result is Entire (decorated: `dac`, or the `trv` or `def` the string ends with).

```moonbit
///|
test "from_string" {
  // 3.56?1 is [3.55, 3.57]: each bound is rounded outward
  let u = @interval.Interval::from_string("3.56?1").unwrap()
  assert_true(u.lower_bound().compare(@binary.Binary::from_double(3.55)) <= 0)
  // [0x1.3p-1,] is [19/32, +inf), exact
  let r = @interval.Interval::from_string("[0x1.3p-1,]").unwrap()
  assert_true(r.lower_bound().compare(@binary.Binary::from_double(19.0 / 32.0)) == 0)
  // the failed call is an Err that names the rule
  assert_true(@interval.Interval::from_string("[2,1]") is Err(_))
  // [nai] is NaI for the decorated form
  assert_true(@interval.DecoratedInterval::from_string("[nai]").unwrap().is_nai())
}
```

### `Interval::from_bounds` and `Interval::try_from_bounds`

`Interval::from_bounds` builds the interval $[\underline{x}, \overline{x}]$
from its bounds, rounded outward to the requested precision.

```mbti
pub fn Interval::from_bounds(@binary.Binary, @binary.Binary, precision? : Int32) -> Self
pub fn Interval::try_from_bounds(@binary.Binary, @binary.Binary, precision? : Int32) -> Result[Self, @arithmetic.ArithmeticError]
```

The default precision is the larger of the bound precisions. Infinite
bounds build unbounded intervals: `from_bounds(-inf, +inf)` is Entire. The
inputs are invalid when a bound is NaN, the lower bound is $+\infty$,
the upper bound is $-\infty$, or $\underline{x} > \overline{x}$;
`from_bounds` aborts and `try_from_bounds` returns a domain error. There is no
way to build Empty from bounds; use `Interval::empty`.

```moonbit
///|
test "from_bounds" {
  let two = @binary.Binary::from_int(2, precision=53)
  let three = @binary.Binary::from_int(3, precision=53)
  inspect(fmt(@interval.Interval::from_bounds(two, three)), content="[2.00000e+0, 3.00000e+0]")
  inspect(@interval.Interval::try_from_bounds(three, two) is Err(_), content="true")
}
```

### `Interval::exact` and `Interval::try_exact`

`Interval::exact` builds the singleton $\{x\}$ of a finite `Binary`.

```mbti
pub fn Interval::exact(@binary.Binary, precision? : Int32) -> Self
pub fn Interval::try_exact(@binary.Binary, precision? : Int32) -> Result[Self, @arithmetic.ArithmeticError]
```

The default precision is that of `x`. When `x` has more significant bits than
the requested precision, the singleton is rounded outward to the two-point
interval $[\operatorname{RD}_p(x), \operatorname{RU}_p(x)]$. A non-finite `x`
aborts `exact` and makes `try_exact` return a domain error.

### `Interval::from_int` and `Interval::from_coefficient`

`Interval::from_int` and `Interval::from_coefficient` build an enclosure of
an integer.

```mbti
pub fn Interval::from_int(Int32, precision~ : Int32) -> Self
pub fn Interval::from_coefficient(@binary.BinCoeff, precision? : Int32, negative? : Bool) -> Self
```

The precision of `from_int` is required and counts bits (it was 53 by default). `from_coefficient` takes a non-negative
`BinCoeff` magnitude and a separate sign. The integer is converted to a
`Binary` exactly and then passed to `exact`, so the result is the singleton
$\{n\}$ when $n$ fits in $p$ bits and the two-point interval
$[\operatorname{RD}_p(n), \operatorname{RU}_p(n)]$ otherwise. Either way it
contains $n$. Pass a precision at least as large as the bit length of the
integer to get a singleton.

### `Interval::from_double`, `Interval::try_from_double`, `Interval::from_float` and `Interval::try_from_float`

These functions build the singleton of the exact binary value of a `Double`
or `Float`.

```mbti
pub fn Interval::from_double(Double, precision? : Int32) -> Self
pub fn Interval::try_from_double(Double, precision? : Int32) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::from_float(Float, precision? : Int32) -> Self
pub fn Interval::try_from_float(Float, precision? : Int32) -> Result[Self, @arithmetic.ArithmeticError]
```

Default precisions are 53 and 24. The conversion to `Binary` is exact; a
smaller requested precision rounds the singleton outward. NaN and infinities
abort the plain forms and are domain errors for the `try_` forms. The result
encloses the binary value, not the decimal literal it was written as:
`from_double(0.1)` does not contain $1/10$.

### `Interval::entire` and `Interval::empty`

`Interval::entire` returns Entire and `Interval::empty` returns Empty.

```mbti
pub fn Interval::entire(precision? : Int32) -> Self
pub fn Interval::empty(precision? : Int32) -> Self
```

The default precision is 53.

## Observers

### `Interval::lower_bound` and `Interval::upper_bound`

`lower_bound` and `upper_bound` are `inf` and `sup` of IEEE 1788-2015 12.12.8: they return
the bounds.

```mbti
pub fn Interval::lower_bound(Self) -> @binary.Binary
pub fn Interval::upper_bound(Self) -> @binary.Binary
```

For an unbounded side the bound is an infinity. For Empty they return
$+\infty$ and $-\infty$ respectively, so test `is_empty` first.

The sign of a zero follows 12.12.8: in a format with a signed zero a Level 1 value of 0
is returned as $-0$ by `lower_bound` and as $+0$ by every other function of the subclause
(`upper_bound`, `midpoint`, `radius`, `width`, `magnitude`, `mignitude` and their contextual
forms). So the lower bound of `[0, 1]` is $-0$ and the upper bound of `[-1, 0]` is $+0$,
whatever sign of zero the interval was built from; `[0, 0]` has the representative
$(-0, +0)$. An interval is a set: the sign of a stored zero is not part of it. `Binary`'s `==`
agrees with `compare` (`-0 == +0`); `identical` tells the two zeros apart.

Every bound is a number of the format of $p$ bits (at most $p$ significant bits, on the grid of
$p$ bits, the band below the range floor included) or an infinity, and its label,
`endpoint.precision()`, is the precision $p$ of the interval. `Binary`'s `==`
agrees with `compare` and ignores the label (`Binary::identical` compares it), so
`x.lower_bound() == y` holds for a value `y` of the same number; `Interval`'s own
`==` and `identical` compare the bounds by value and never read a label.
The sign of a stored zero is not part of the interval: the accessors decide it, as the paragraph above says.

### `Interval::midpoint` and `Interval::radius`

`midpoint` is `mid` and `radius` is `rad` of IEEE 1788-2015 12.12.8 (the names
`mid`, `rad`, `wid`, `inf`, `sup`, `mag` and `mig` are spelled out here; the
standard's short names would sit next to `Binary::inf`, so the long names are
a documented exception).

```mbti
pub fn Interval::midpoint(Self) -> @binary.Binary
pub fn Interval::radius(Self) -> @binary.Binary
```

Both are total; none aborts. `midpoint` returns NaN for Empty, 0 for Entire,
the largest finite number of the format (the interval's precision, the widest
exponent range of `Binary`) with the sign of the unbounded side for a
half-bounded interval, and otherwise the exact midpoint rounded to nearest
(ties to even) at the interval's precision. `midpoint_ctx` is the same
observer for a given `IntervalContext` as the result format. `radius` returns NaN
for Empty, $+\infty$ for every unbounded interval, and otherwise the smallest
number $r$ of the precision with $\boldsymbol{x} \subseteq [m - r, m + r]$, where
$m$ is the value `midpoint` returns: the larger of $m - \underline{x}$ and
$\overline{x} - m$, rounded up. This is measured from the rounded midpoint, not
from the exact center, so `[midpoint - radius, midpoint + radius]` always
contains the interval (before 0.12 the radius was the half-width and could miss
a bound by up to half an ulp). For $[1, 1 + 3 \cdot 2^{-52}]$ at 53 bits the
midpoint is $1 + 2^{-51}$ and the radius $2^{-51}$.

### `Interval::width`

`width` returns $\operatorname{RU}_p(\overline{x} - \underline{x})$, an upper bound
of the exact width. It is NaN for Empty and $+\infty$ for unbounded
intervals.

### `Interval::magnitude` and `Interval::mignitude`

`magnitude` returns $\sup\{|\xi| : \xi \in \boldsymbol{x}\}$ and `mignitude`
returns $\inf\{|\xi| : \xi \in \boldsymbol{x}\}$.

```mbti
pub fn Interval::magnitude(Self) -> @binary.Binary
pub fn Interval::mignitude(Self) -> @binary.Binary
```

For a non-empty interval,

$$
\operatorname{mag}\boldsymbol{x} = \max(|\underline{x}|, |\overline{x}|),
\qquad
\operatorname{mig}\boldsymbol{x} =
\begin{cases}
0 & 0 \in \boldsymbol{x}, \\
\min(|\underline{x}|, |\overline{x}|) & \text{otherwise,}
\end{cases}
$$

because $|\xi|$ is convex, so its maximum over an interval is at a bound,
and it is monotone on each side of 0. Both are exact. Empty gives NaN for both
(12.12.8); `magnitude` of an unbounded interval is $+\infty$.

```moonbit
///|
test "observers" {
  let x = iv(-3, 5)
  inspect(x.midpoint().to_string(), content="1p0")
  inspect(x.radius().to_string(), content="1p2")
  inspect(x.width().to_string(), content="1p3")
  inspect(x.magnitude().to_string(), content="5p0")
  inspect(x.mignitude().to_string(), content="0")
  inspect(iv(2, 7).mignitude().to_string(), content="1p1")
}
```

### `Interval::precision`

`precision` returns the precision of the value.

```mbti
pub fn Interval::precision(Self) -> Int32
```

### `Interval::is_empty`, `Interval::is_entire`, `Interval::is_common_interval`, `Interval::is_singleton`

These predicates test the shape of the set.

```mbti
pub fn Interval::is_empty(Self) -> Bool
pub fn Interval::is_entire(Self) -> Bool
pub fn Interval::is_common_interval(Self) -> Bool
pub fn Interval::is_singleton(Self) -> Bool
```

`is_common_interval` holds when the interval is non-empty with two finite
bounds (IEEE 1788-2015 10.6.3). `is_singleton` holds when
$\underline{x} = \overline{x}$. To ask whether an interval contains 0, use
`is_member` with a zero.

## Precision

### `Interval::with_precision`

`with_precision` re-rounds an interval to a new precision without shrinking
it.

```mbti
pub fn Interval::with_precision(Self, Int32) -> Self
```

The bounds are rounded outward: the lower bound toward $-\infty$ and the
upper bound toward $+\infty$, because outward rounding is the only direction
that keeps the result an enclosure; there is no rounding direction argument. Empty
stays Empty with the new precision.

> [!NOTE]
> The result is the tightest representable enclosure of the input, so widening
> the precision is exact and re-rounding at an unchanged precision is an
> identity. The center–radius rebuild this function used to perform is not an
> identity: if the exact center $(\underline{x} + \overline{x})/2$ needs more
> than $p$ bits, both bounds move outward by the rounding error of the
> center, so at 53 bits $[1, 1 + 2^{-52}]$ became $[1 - 2^{-52}, 1 + 2^{-52}]$.
> `normalized`, `convex_hull` with an Empty operand, the checked capabilities
> (`div_checked`, `pow_nat_checked`, `pow_int_checked`) and the
> `pown` method of `interval_checked` round bounds the same
> way and do not widen a representable interval either.

```moonbit
///|
test "with_precision keeps the endpoints" {
  let one = @binary.Binary::one(precision=53)
  let next = @binary.Binary::make(
    @binary.BinCoeff::from_uint64((1UL << 52) + 1UL),
    -52,
    53,
  )
  let x = @interval.Interval::from_bounds(one, next)
  let y = x.with_precision(53)
  inspect(y.lower_bound().to_string(), content="1p0")
  inspect(y.upper_bound().to_string(), content="4503599627370497p-52")
  inspect(y.equal(x), content="true")
  // `normalized` keeps the endpoints too.
  inspect(x.normalized().equal(x), content="true")
}
```

### `Interval::normalized`

`normalized` returns the two bounds with trailing zero bits removed (`Binary::normalized` removes
trailing zero bits) and stores them at the interval's precision.

```mbti
pub fn Interval::normalized(Self) -> Self
```

The stored bounds are already representable at that precision, so the
result is the same set as the input: `normalized` of $[1, 1 + 2^{-52}]$ at
53 bits is $[1, 1 + 2^{-52}]$. Empty stays Empty.

## Set operations

### `Interval::intersection` and `Interval::convex_hull`

`intersection` returns $\boldsymbol{x} \cap \boldsymbol{y}$ and `convex_hull`
returns the smallest interval containing $\boldsymbol{x} \cup \boldsymbol{y}$.

```mbti
pub fn Interval::intersection(Self, Self) -> Self
pub fn Interval::convex_hull(Self, Self) -> Self
```

For non-empty operands both are computed by bound `max`/`min`
($[\max(\underline{x}, \underline{y}), \min(\overline{x}, \overline{y})]$ and
$[\min(\underline{x}, \underline{y}), \max(\overline{x}, \overline{y})]$),
exact apart from the final outward rounding to the larger precision. Disjoint
intervals intersect to Empty, and an Empty operand makes the intersection
Empty. When one operand of `convex_hull` is Empty, the result is the other
operand at the larger of the two precisions, which is exact (see the note under
[`Interval::with_precision`](#intervalwith_precision)).

### `Interval::cancel_plus` and `Interval::cancel_minus`

`cancel_minus(x, y)` is the IEEE 1788 cancellative subtraction: in exact
arithmetic it returns the interval $\boldsymbol{z}$ with
$\boldsymbol{y} + \boldsymbol{z} = \boldsymbol{x}$, which undoes a previous
sum; `cancel_plus(x, y)` is `cancel_minus(x, -y)`.

```mbti
pub fn Interval::cancel_plus(Self, Self) -> Self
pub fn Interval::cancel_minus(Self, Self) -> Self
```

For bounded operands `cancel_minus` is
$[\operatorname{RD}(\underline{x} - \underline{y}), \operatorname{RU}(\overline{x} - \overline{y})]$.
Indeed $\boldsymbol{y} + \boldsymbol{z} = [\underline{y} + \underline{z},
\overline{y} + \overline{z}]$, so $\boldsymbol{y} + \boldsymbol{z} = \boldsymbol{x}$
forces $\underline{z} = \underline{x} - \underline{y}$ and
$\overline{z} = \overline{x} - \overline{y}$, and this is an interval exactly
when $w(\boldsymbol{x}) \ge w(\boldsymbol{y})$. Because of the outward
rounding, the computed $\boldsymbol{z}$ satisfies
$\boldsymbol{y} + \boldsymbol{z} \supseteq \boldsymbol{x}$. When
$w(\boldsymbol{y}) > w(\boldsymbol{x})$, when an operand is unbounded, or when
only $\boldsymbol{y}$ is empty, the result is Entire. Empty $\boldsymbol{x}$
with bounded or empty $\boldsymbol{y}$ gives Empty.

```moonbit
///|
test "set operations" {
  inspect(fmt(iv(0, 4).intersection(iv(2, 9))), content="[2.00000e+0, 4.00000e+0]")
  inspect(iv(0, 1).intersection(iv(2, 3)).is_empty(), content="true")
  inspect(fmt(iv(0, 1).convex_hull(iv(5, 6))), content="[-0.00000e+0, 6.00000e+0]")
  // (x + y) - y widens, cancel_minus recovers x.
  let x = iv(1, 2)
  let y = iv(10, 20)
  inspect(fmt(x + y - y), content="[-9.00000e+0, 1.20000e+1]")
  inspect(fmt((x + y).cancel_minus(y)), content="[1.00000e+0, 2.00000e+0]")
}
```

## Relations

All relations are set relations of IEEE 1788; none of them is a total order.
They never abort.

### `Interval::is_member`

`is_member` tests whether a point belongs to the interval.

```mbti
pub fn Interval::is_member(Self, @binary.Binary) -> Bool
```

It returns false for Empty and for a non-finite point (an unbounded interval
contains all sufficiently large reals, but not $\pm\infty$ or NaN). The trait
method `@lf_arith.Contains::contains` instead takes two intervals and tests
inclusion; see
[Enclosure relations](#arithmeticcontains-arithmeticoverlaps-arithmeticdefinitelylt-arithmeticdefinitelyle-arithmeticmaybeeq).

### `Interval::subset`, `Interval::interior`, `Interval::equal`, `Interval::disjoint`

These test inclusion, inclusion in the interior, equality and disjointness of
sets.

```mbti
pub fn Interval::subset(Self, Self) -> Bool
pub fn Interval::interior(Self, Self) -> Bool
pub fn Interval::equal(Self, Self) -> Bool
pub fn Interval::disjoint(Self, Self) -> Bool
```

`x.subset(y)` is $\boldsymbol{x} \subseteq \boldsymbol{y}$, that is
$\underline{y} \le \underline{x}$ and $\overline{x} \le \overline{y}$.
`x.interior(y)` is $\boldsymbol{x} \subseteq \operatorname{int}
\boldsymbol{y}$: each endpoint comparison is strict, except that two equal
infinite bounds count as interior (the interior of $[a, +\infty)$ is
$(a, +\infty)$, so Entire is interior to itself). Empty is a subset of,
interior to and disjoint from every interval. `equal` is the method of the
`Eq` implementation, so `x == y` is `x.equal(y)`: the two intervals are the
same set (two empty intervals are equal), whatever their the precision of the values and the
representation of their bounds (IEEE 1788-2015 12.3 and 12.12.9).

### `Interval::identical`

`identical` compares the datum, not only the set (12.3): the same set and the
same the precision of the value.

```mbti
pub fn Interval::identical(Self, Self) -> Bool
```

The same interval at 24 and at 113 bits is `==` and not `identical`; use
`identical` where the precision matters, for example to check that a result
has the precision that was asked for. Two empty intervals are identical when
their precisions are equal.

The same holds for any other part of the format of an interval that a later release
adds (the optional exponent range of the 754-conforming types, issue 232): the format is not
part of `==` or of `compare`; only `identical` may look at it.

### `Interval::less`, `Interval::strict_less`, `Interval::precedes`, `Interval::strict_precedes`

These are the order relations of IEEE 1788.

```mbti
pub fn Interval::less(Self, Self) -> Bool
pub fn Interval::strict_less(Self, Self) -> Bool
pub fn Interval::precedes(Self, Self) -> Bool
pub fn Interval::strict_precedes(Self, Self) -> Bool
```

For non-empty operands:

| Relation | Set definition | Condition |
| --- | --- | --- |
| `less` | $\forall\xi\,\exists\eta: \xi \le \eta$ and $\forall\eta\,\exists\xi: \xi \le \eta$ | $\underline{x} \le \underline{y}$ and $\overline{x} \le \overline{y}$ |
| `strict_less` | the same with $<$ | $\underline{x} < \underline{y}$ (or both $-\infty$) and $\overline{x} < \overline{y}$ (or both $+\infty$) |
| `precedes` | $\forall\xi\,\forall\eta: \xi \le \eta$ | $\overline{x} \le \underline{y}$ |
| `strict_precedes` | $\forall\xi\,\forall\eta: \xi < \eta$ | $\overline{x} < \underline{y}$ |

With Empty: `less` and `strict_less` hold only when both are Empty;
`precedes` and `strict_precedes` hold when either is Empty.

### `Interval::overlap`

`overlap` classifies the relative position of two intervals.

```mbti
pub fn Interval::overlap(Self, Self) -> OverlapState
```

The result is one of the sixteen states of [`OverlapState`](#overlapstate); it
is computed from the comparisons of the four
bounds, testing equal bounds first, so a singleton that coincides with
a bound of the other interval gives `Starts`, `Finishes`, `StartedBy` or
`FinishedBy` rather than `Meets` or `MetBy`, as IEEE 1788 requires.

```moonbit
///|
test "relations" {
  let a = iv(1, 3)
  let b = iv(3, 6)
  inspect(a.precedes(b), content="true")
  inspect(a.strict_precedes(b), content="false")
  inspect(@lf_arith.DefinitelyLe::definitely_le(a, b), content="true")
  inspect(@lf_arith.MaybeEq::maybe_eq(a, b), content="true")
  inspect(iv(2, 3).interior(iv(1, 6)), content="true")
  inspect(iv(1, 3).interior(iv(1, 6)), content="false")
  debug_inspect(a.overlap(b), content="Meets")
  debug_inspect(iv(1, 6).overlap(iv(2, 3)), content="Contains")
}
```

## Arithmetic

### `Interval::add`, `Interval::sub`, `Interval::mul`, `Interval::div`

The four basic operations return the outward-rounded hull of
$\{\xi \circ \eta : \xi \in \boldsymbol{x}, \eta \in \boldsymbol{y}\}$; they
are also available as the operators `+`, `-`, `*`, `/`.

```mbti
pub fn Interval::add(Self, Self) -> Self
pub fn Interval::sub(Self, Self) -> Self
pub fn Interval::mul(Self, Self) -> Self
pub fn Interval::div(Self, Self) -> Self
```

The result precision is the larger operand precision; an Empty operand gives
Empty. Endpoint formulas:

$$
\begin{aligned}
\boldsymbol{x} + \boldsymbol{y} &= [\operatorname{RD}(\underline{x} + \underline{y}),\ \operatorname{RU}(\overline{x} + \overline{y})] \\
\boldsymbol{x} - \boldsymbol{y} &= [\operatorname{RD}(\underline{x} - \overline{y}),\ \operatorname{RU}(\overline{x} - \underline{y})] \\
\boldsymbol{x} \cdot \boldsymbol{y} &= [\operatorname{RD}\min S,\ \operatorname{RU}\max S],\quad S = \{\underline{x}\underline{y}, \underline{x}\overline{y}, \overline{x}\underline{y}, \overline{x}\overline{y}\}
\end{aligned}
$$

with $0 \cdot \infty$ taken as 0 in $S$ (a zero bound times an unbounded
side contributes 0). The sums and products are formed exactly and rounded
once. For bounded operands the signs select the products that can be
extremal: two when at most one operand has 0 in its interior, four (the minimum of
$\underline{x}\,\overline{y}$ and $\overline{x}\,\underline{y}$, the maximum
of $\underline{x}\,\underline{y}$ and $\overline{x}\,\overline{y}$) when both
operands have 0 in their interior. The design page proves the
[sign-case table](../design/interval.md#bound-formulas).

Division follows IEEE 1788-2015 10.5.3: $\boldsymbol{x} / \boldsymbol{y}$ is the hull of
$\{\xi/\eta : \xi \in \boldsymbol{x}, \eta \in \boldsymbol{y}, \eta \ne 0\}$.

| Divisor $\boldsymbol{y}$ | Result |
| --- | --- |
| $0 \notin \boldsymbol{y}$ | $[\operatorname{RD}\min Q, \operatorname{RU}\max Q]$ over the bound quotients $Q$ |
| $\{0\}$ | Empty |
| $\underline{y} < 0 < \overline{y}$ | Entire, unless $\boldsymbol{x} = \{0\}$ |
| $[0, \overline{y}]$ or $[\underline{y}, 0]$ | half-unbounded (see below), or Entire when $\underline{x} < 0 < \overline{x}$ |

When the divisor touches 0 at one end, the quotient is unbounded on one side:
for example $[1, 2]/[0, 4] = [1/4, +\infty)$ and $[-2, -1]/[0, 4] =
(-\infty, -1/4]$. A dividend equal to $\{0\}$ gives $\{0\}$ for any divisor
other than $\{0\}$. Each selected quotient is computed by one directed
division at the result precision.

```moonbit
///|
test "basic arithmetic" {
  let x = iv(1, 2)
  let y = iv(-3, 5)
  inspect(fmt(x + y), content="[-2.00000e+0, 7.00000e+0]")
  inspect(fmt(x - y), content="[-4.00000e+0, 5.00000e+0]")
  inspect(fmt(x * y), content="[-6.00000e+0, 1.00000e+1]")
  inspect((x / y).is_entire(), content="true")
  inspect(fmt(x / iv(0, 4)), content="[2.50000e-1, inf]")
  inspect((x / iv(0, 0)).is_empty(), content="true")
}
```

### `Interval::neg` and `Interval::abs`

`neg` returns $[-\overline{x}, -\underline{x}]$ and `abs` returns
$\{|\xi| : \xi \in \boldsymbol{x}\}$.

```mbti
pub fn Interval::neg(Self) -> Self
pub fn Interval::abs(Self) -> Self
```

`abs` is $\boldsymbol{x}$ when $\underline{x} \ge 0$, $-\boldsymbol{x}$ when
$\overline{x} \le 0$, and $[0, \operatorname{mag}\boldsymbol{x}]$ otherwise.
Both are exact. `neg` is also the unary operator `-`.

### `Interval::recip`

`recip` returns $1/\boldsymbol{x}$ with the division rules above.

```mbti
pub fn Interval::recip(Self) -> Self
```

### `Interval::sqr` and `Interval::pown`

`sqr` returns $\{\xi^2\}$ and `pown` returns $\{\xi^n\}$ for an integer
exponent $n$.

```mbti
pub fn Interval::sqr(Self) -> Self
pub fn Interval::pown(Self, Int32) -> Self
```

Unlike `x * x`, these use the same point twice, so `[-1, 2].sqr()` is
$[0, 4]$ (while `x * x` is $[-2, 4]$): `sqr` is
$[\operatorname{mig}(\boldsymbol{x})^2, \operatorname{mag}(\boldsymbol{x})^2]$.
`pown` evaluates the monotone pieces of $\xi^n$ at the bounds with directed
rounding: odd positive powers are increasing; even positive powers decrease
then increase, with minimum 0 when $0 \in \boldsymbol{x}$; negative powers
have a pole at 0. `pown(x, 0)` is $\{1\}$ for every non-empty `x`; Empty stays
Empty. `pown(x, n)` with $n < 0$ returns Empty for $\boldsymbol{x} = \{0\}$, a
half-unbounded interval when 0 is a bound, and for 0 in the interior
Entire (odd $n$) or $[\min(\underline{x}^n, \overline{x}^n), +\infty)$ (even
$n$). As a shortcut, $n < -4096$ with 0 in the interior returns Entire even
for even $n$; this is a valid but not tightest enclosure.

```moonbit
///|
test "powers" {
  let x = iv(-1, 2)
  inspect(fmt(x.sqr()), content="[-0.00000e+0, 4.00000e+0]")
  inspect(fmt(x.pown(3)), content="[-1.00000e+0, 8.00000e+0]")
  inspect(fmt(x.pown(-2)), content="[2.50000e-1, inf]")
  inspect(x.pown(-1).is_entire(), content="true")
  inspect(fmt(iv(0, 2).pown(-1)), content="[5.00000e-1, inf]")
}
```

### `Interval::fma`

`fma(x, y, z)` returns an enclosure of $\{\xi\eta + \zeta\}$ with a single
outward rounding.

```mbti
pub fn Interval::fma(Self, Self, Self) -> Self
```

The exact product bounds are computed as for `mul` and added to the bounds
of $\boldsymbol{z}$ before the final rounding, so the result is never wider
than `x * y + z`.

### `Interval::min` and `Interval::max`

`min` and `max` return $\{\min(\xi, \eta)\}$ and
$\{\max(\xi, \eta)\}$.

```mbti
pub fn Interval::min(Self, Self) -> Self
pub fn Interval::max(Self, Self) -> Self
```

`min` is $[\min(\underline{x}, \underline{y}), \min(\overline{x},
\overline{y})]$ and `max` is the analogue with `max`: $\min$ is
increasing in each argument. An Empty operand gives Empty.

### `Interval::sign`, `Interval::ceil`, `Interval::floor`, `Interval::trunc`, `Interval::round_ties_to_even`, `Interval::round_ties_to_away`

The integer functions of IEEE 1788-2015 Table 9.1. `sign` is $-1$, $0$ or $1$
by the sign of the point; `ceil` and `floor` give the smallest integer not
less and the largest integer not greater than the point; `trunc` the nearest
integer toward zero; `round_ties_to_even` and `round_ties_to_away` the nearest
integer, a tie going to the even integer or away from zero (the names are the
754 `roundTiesToEven` and `roundTiesToAway`).

```mbti
pub fn Interval::sign(Self) -> Self
pub fn Interval::ceil(Self) -> Self
pub fn Interval::floor(Self) -> Self
pub fn Interval::trunc(Self) -> Self
pub fn Interval::round_ties_to_even(Self) -> Self
pub fn Interval::round_ties_to_away(Self) -> Self
```

Each function $f$ is nondecreasing, so the result is
$[f(\underline{x}), f(\overline{x})]$. The values are integers (or $-1$, $0$,
$1$), so the result is exact: nothing is rounded, the precision of the value is kept,
and a zero bound is stored as $+0$. The function of $\pm\infty$ is
$\pm\infty$ (for `sign`, $\pm 1$). An Empty operand gives Empty. There is no
`try_` form: no input fails.

```moonbit
///|
test "integer functions" {
  let x = @interval.Interval::from_bounds(
    @binary.Binary::from_double(1.1),
    @binary.Binary::from_double(2.0),
  )
  assert_true(x.ceil() == iv(2, 2))
  assert_true(x.floor() == iv(1, 2))
  let d = @interval.DecoratedInterval::new(x)
  assert_eq(d.ceil().decoration(), @interval.Decoration::Dac)
  assert_eq(d.floor().decoration(), @interval.Decoration::Def)
}
```

### `Interval::sqr_rev`, `Interval::abs_rev`, `Interval::pown_rev` and `Interval::cosh_rev`

IEEE 1788-2015 10.5.4 and Table 10.1. Each is the natural reverse extension:
the hull of $\{\, x \in \boldsymbol{x} \mid \varphi(x) \in \boldsymbol{c} \,\}$,
where $\boldsymbol{c}$ is the receiver and the prior $\boldsymbol{x}$ is the
optional last argument (default Entire). The hull is taken after meeting the
preimage with $\boldsymbol{x}$, not before: for $\boldsymbol{c} = [1, 4]$,
`sqr_rev` is $[-2, 2]$ and with the prior $[0, 1.2]$ it is $[1, 1.2]$, while
$[-2, 2] \cap [0, 1.2] = [0, 1.2]$.

```mbti
pub fn Interval::sqr_rev(Self, x? : Self) -> Self
pub fn Interval::abs_rev(Self, x? : Self) -> Self
pub fn Interval::pown_rev(Self, Int32, x? : Self) -> Self
pub fn Interval::cosh_rev(Self, x? : Self) -> Self
```

`pown_rev(c, p, x?)` is the standard's `pownRev(c, x, p)`: the power comes
before the optional prior. The functions:

| Function | Preimage of $\boldsymbol{c}$ |
| --- | --- |
| `sqr_rev` | $\pm\sqrt{\boldsymbol{c} \cap [0, +\infty)}$, the bounds of the roots rounded outward |
| `abs_rev` | $\pm(\boldsymbol{c} \cap [0, +\infty))$, exact |
| `cosh_rev` | $\pm\operatorname{acosh}(\boldsymbol{c} \cap [1, +\infty))$ |
| `pown_rev`, $p = 0$ | $\mathbb{R}$ if $1 \in \boldsymbol{c}$, else empty ($x^0 = 1$ for every $x$) |
| `pown_rev`, $p$ even and positive | $\pm\sqrt[p]{\boldsymbol{c} \cap [0, +\infty)}$ |
| `pown_rev`, $p$ odd and positive | $\sqrt[p]{\boldsymbol{c}}$, one interval ($p = 1$: $\boldsymbol{c}$) |
| `pown_rev`, $p$ even and negative | $x \ne 0$ with $x^p \in \boldsymbol{c} \cap (0, +\infty)$: $\pm$ the $\lvert p\rvert$-th root of $1/\boldsymbol{c}$, the upper bound of $\boldsymbol{c}$ bounding $\lvert x\rvert$ from below and the lower bound from above |
| `pown_rev`, $p$ odd and negative | the positive part of $\boldsymbol{c}$ gives positive $x$ and the negative part gives negative $x$, each by $\sqrt[p]{\cdot}$ with the pole 0 excluded |

An Empty $\boldsymbol{c}$, or a $\boldsymbol{c}$ outside the range of the function
(negative for `sqr_rev`, below 1 for `cosh_rev`), gives Empty. The inverse
bounds use the largest precision of the operands, including the prior.
When the prior only touches a strictly rounded bound, that piece contributes
nothing. For example, at three bits $5/4 < \sqrt{2} < 3/2$, so the prior
$[0,5/4]$ gives Empty for `sqr_rev([2,2])`. Certified bounds give the
tightest result in the type. If a bound cannot be certified, the result
may widen within the prior. For a negative power the value $x = 0$ is not in the
domain, so the component that ends at 0 (when $\boldsymbol{c}$ is unbounded above
for an even $p$, or reaches the pole) is open there: with $\boldsymbol{c} =
[1, +\infty)$ and $p = -2$ the set is $[-1, 0) \cup (0, 1]$ and the prior
$[0, 0]$ gives Empty.

```moonbit
///|
test "sqr_rev and pown_rev" {
  let c = iv(1, 4)
  inspect(c.sqr_rev().lower_bound().to_string() + " " + c.sqr_rev().upper_bound().to_string(), content="-1p1 1p1")
  assert_true(c.sqr_rev(x=iv(0, 1)) == iv(1, 1))
  assert_true(iv(16, 81).pown_rev(4, x=iv(0, 5)) == iv(2, 3))
  assert_true(iv(1, 4).pown_rev(0) == @interval.Interval::entire())
  let two = @interval.Interval::from_int(2, precision=3)
  let prior = @interval.Interval::from_bounds(
    @binary.Binary::zero(precision=3),
    @binary.Binary::from_double(1.25, precision=3),
  )
  assert_true(two.sqr_rev(x=prior).is_empty())
  assert_true(two.pown_rev(3, x=prior).is_empty())
}
```

### `Interval::sin_rev`, `Interval::cos_rev` and `Interval::tan_rev`

IEEE 1788-2015 10.5.4 and Table 10.1. Each operation encloses the hull of
$\{\, x \in \boldsymbol{x} \mid \varphi(x) \in \boldsymbol{c} \,\}$ for the receiver
$\boldsymbol{c}$ and the optional prior $\boldsymbol{x}$ (default Entire).

```mbti
pub fn Interval::sin_rev(Self, x? : Self) -> Self
pub fn Interval::cos_rev(Self, x? : Self) -> Self
pub fn Interval::tan_rev(Self, x? : Self) -> Self
```

The preimage is a periodic union of intervals. For nonempty $\boldsymbol{c}' =
\boldsymbol{c} \cap [-1, 1]$, let $A = \arcsin \underline{c'}$ and $B = \arcsin
\overline{c'}$. The preimage for `sin_rev` is $\bigcup_k ([A + 2\pi k, B + 2\pi k]
\cup [\pi - B + 2\pi k, \pi - A + 2\pi k])$. The construction for `cos_rev` is analogous.

For `tan_rev` and a nonempty bounded target the preimage is
$\bigcup_k [\arctan \underline{c} + \pi k, \arctan \overline{c} + \pi k]$.
For each infinite target bound, replace the corresponding end by the pole
$\pm\pi/2 + \pi k$ and leave that end open. Finite target bounds give closed ends.
For example, the preimage of $[0,0]$ consists of the points $k\pi$.

With the default prior the result is Entire for every $\boldsymbol{c}$ that meets the
range of the function. For `sin_rev` and `cos_rev`, a target $\boldsymbol{c}$ outside
$[-1, 1]$ gives Empty, and $\boldsymbol{c} \supseteq [-1, 1]$ returns the prior itself.
For `tan_rev` the corresponding full target is $\boldsymbol{c} = $ Entire.
With a bounded prior only the first and the last piece that
meet it matter, so the cost does not depend on how many periods the prior spans.

When all comparisons and roundings are certified, the result is the tightest hull
in the type. Each contributing piece end is rounded towards the outside
(`RD` for a lower bound, `RU` for an upper bound).
If refinement reaches its iteration or precision limit, the algorithm retains
a possible intersection and rounds the last enclosure outwards. The result can
then be wider.

For example `sin_rev([0, 0], x = [RU(pi), 7])` is
$[RD(2\pi), RU(2\pi)]$ and `sin_rev([0, 0], x = [RU(pi), 6])` is Empty. How the ends are
decided is on the [design page](../design/interval.md#reverse-sine-cosine-and-tangent).
For the prior $[0,0]$, the result is $[0,0]$ if $\boldsymbol{c}$ contains the
value at zero ($0$ for sine and tangent, $1$ for cosine) and Empty otherwise.
This test is exact at every supported precision.
For other priors, an end whose reduction needs more than 8,000,000 working bits
is kept as it is. The cost estimate is $\max(0, k) + p + 96$ for the adjusted
exponent $k$ of the end and $p + 96$ for a zero end. When every finite end
exceeds the limit, the result is the prior itself. For
a prior end of magnitude $2^e$ inside the limit the cost grows with $e$ like the cost of the
forward functions of the
[trigonometric functions section](#intervalsin-intervalcos-intervaltan-intervaltry_sin-intervaltry_cos-intervaltry_tan),
the working precision following $e$.

```moonbit
///|
test "sin_rev with a prior" {
  let rd_pi = @binary.Binary::from_double(3.141592653589793)
  let ru_pi = @binary.Binary::from_double(3.1415926535897936)
  let c = iv(0, 0)
  // the multiples of pi in [3, 4]: only pi, which is not a float
  let r = c.sin_rev(x=iv(3, 4))
  assert_true(r.lower_bound().compare(rd_pi) == 0)
  assert_true(r.upper_bound().compare(ru_pi) == 0)
  // the prior starts above pi and ends before 2 pi: nothing
  let six = @binary.Binary::from_int(6)
  let beyond = @interval.Interval::from_bounds(ru_pi, six)
  assert_true(c.sin_rev(x=beyond).is_empty())
  // the default prior
  assert_true(c.sin_rev().is_entire())
}
```

### `Interval::pow_rev1`

IEEE 1788-2015 Table 10.1. `b.pow_rev1(c, x?)` is the hull of
$\{\, x \in \boldsymbol{x} \mid \exists\, \beta \in \boldsymbol{b} : x^\beta \text{ is defined and in } \boldsymbol{c} \,\}$
for the optional prior $\boldsymbol{x}$ (default Entire); the receiver is the exponent interval
$\boldsymbol{b}$. $x^\beta$ is defined for $x > 0$ and for $x = 0$ with $\beta > 0$ (value 0).

```mbti
pub fn Interval::pow_rev1(Self, Self, x? : Self) -> Self
```

For $x > 0$, $x^\beta \in \boldsymbol{c}$ means $\beta \ln x \in \ln(\boldsymbol{c} \cap (0, +\infty))$, so
the set is $\exp(L /_{\text{set}} \boldsymbol{b})$ with $L = \ln(\boldsymbol{c} \cap (0, +\infty))$,
the set division of [`mul_rev`](#intervalmul_rev_to_pair-and-intervalmul_rev) in logarithm
coordinates, plus the point 0 when $0 \in \boldsymbol{c}$ and $\boldsymbol{b}$ has a positive point.
Every end of a piece is $c_\text{end}^{1/\beta_\text{end}}$, 0, 1 or infinite. The ends that are not
attained are open: 0 (from $\ln x \to -\infty$, unless the zero part closes it) and 1 (the limit of a
quotient by an unbounded $\boldsymbol{b}$); a prior that only touches such an end does not meet the
set. For example `pow_rev1([1, +inf), [2, +inf))` is $(1, +\infty)$, so with the prior $[0, 1]$ the
result is Empty, and `pow_rev1([-1, 1], [0.5, 2])` is $(0, +\infty)$, so with the prior $[0, 0]$
it is Empty.

With certified comparisons and roundings the result is the tightest hull
in the type. If refinement reaches its limit or needs a working precision
above `binary_precision_max`, an unresolved comparison keeps the prior end.
The base remains nonnegative. The exact value of
$c^{1/\beta}$ is classified from the structure of $c$ and $\beta$ (no squaring): it is a float
candidate (dyadic), a rational that is not a float (for example $9^{1/(-2)} = 1/3$), or irrational,
and the last is decided by a loop that raises the working precision as `sin_rev` does. The
[design page](../design/interval.md#reverse-power-with-an-interval-exponent) has the classes,
the budgets and their cost. An end of the set above the largest finite float is written as $+\infty$ when it is an upper bound
and as the largest finite float of the result precision when it is a lower bound; an end below the
smallest positive stored value is written as 0 when it is a lower bound and as the smallest positive stored value
when it is an upper bound; in between, including the subnormal range, the end is the usual directed rounding.
An exponent of magnitude $2^{10^9}$ is decided at once because the sign of $\ln(c)/\beta$ is exact.

```moonbit
///|
test "pow_rev1" {
  // x^2 in [4, 4] with x > 0: x = 2
  assert_true(iv(2, 2).pow_rev1(iv(4, 4)) == iv(2, 2))
  // x^beta in [1, 1] for beta in [-4, -2] with the prior x = [1, 1]: x = 1
  let r = iv(-4, -2).pow_rev1(iv(1, 1), x=iv(1, 1))
  assert_true(r == iv(1, 1))
  // 0^beta = 0 for beta > 0
  assert_true(iv(1, 2).pow_rev1(iv(0, 0)) == iv(0, 0))
}
```

### `Interval::pow_rev2`

IEEE 1788-2015 Table 10.1. `a.pow_rev2(c, x?)` is the hull of
$\{\, \beta \in \boldsymbol{x} \mid \exists\, a_0 \in \boldsymbol{a} : a_0^\beta \text{ is defined and in } \boldsymbol{c} \,\}$
for the optional prior $\boldsymbol{x}$ (default Entire); the receiver is the base interval
$\boldsymbol{a}$ and the unknown is the exponent. $a_0^\beta$ is defined for $a_0 > 0$ and for
$a_0 = 0$ with $\beta > 0$ (value 0).

```mbti
pub fn Interval::pow_rev2(Self, Self, x? : Self) -> Self
```

For $a_0 > 0$, $a_0^\beta \in \boldsymbol{c}$ means $\beta \ln a_0 \in \ln(\boldsymbol{c} \cap (0, +\infty))$, so the
set is $L /_{\text{set}} M$ with $L = \ln(\boldsymbol{c} \cap (0, +\infty))$ and
$M = \ln(\boldsymbol{a} \cap (0, +\infty))$, the set division of
[`mul_rev`](#intervalmul_rev_to_pair-and-intervalmul_rev) in logarithm coordinates, plus
$(0, +\infty)$ when $0 \in \boldsymbol{a}$ and $0 \in \boldsymbol{c}$ (the base 0). The base 1 is the
branch "$0$ in the divisor": if $1 \in \boldsymbol{a}$ and $1 \in \boldsymbol{c}$ every exponent qualifies,
and if $\boldsymbol{a} = [1, 1]$ and $1 \notin \boldsymbol{c}$ there is none. Every end of a piece is
$\ln(c_\text{end}) / \ln(a_\text{end})$, 0 or infinite. The ends that are not attained are open: the
infinities, and 0 when it is the limit of a quotient by an unbounded $M$ (and $0 \notin L$); a prior that
only touches such an end does not meet the set. For example `pow_rev2([2, +inf), [2, 4])` is
$(0, 2]$, so with the prior $[-3, 0]$ the result is Empty, while with $\boldsymbol{c} = [1, 4]$ the
end 0 is attained and the result is $[0, 0]$.

With certified comparisons and roundings the result is the tightest hull
in the type. The same refinement limits and fallback as for `pow_rev1`
apply. A prior of $[0,0]$ gives $[0,0]$ exactly when the base interval
has a positive point and the target contains 1. The value
$r = \ln(C)/\ln(A)$ of an end is classified from the structure of $A$ and $C$: it is rational iff $A$
and $C$ are multiplicatively dependent, decided by the multiplicative Euclidean algorithm on the odd
parts (an inexact division proves independence). A rational is a float iff its reduced denominator is
a power of two, and otherwise it is a rational that is not a float (for example
$\ln 3 / \ln 27 = 1/3$); every other end is irrational and is decided by a loop that raises the
working precision as `sin_rev` does. The
[design page](../design/interval.md#reverse-power-with-an-interval-base) has the classes, the
budgets and their cost. A base one unit from 1 gives a huge quotient, and the first working precision
follows its magnitude.

```moonbit
///|
test "pow_rev2" {
  // 2^beta in [8, 8] gives beta = 3
  assert_true(iv(2, 2).pow_rev2(iv(8, 8)) == iv(3, 3))
  // 2^beta in [1, 1] gives beta = 0
  assert_true(iv(2, 2).pow_rev2(iv(1, 1)) == iv(0, 0))
  // a prior restricts the result: 2^beta = 4 has the only solution beta = 2
  assert_true(iv(2, 2).pow_rev2(iv(4, 4), x=iv(0, 5)) == iv(2, 2))
}
```

### `Interval::atan2_rev1` and `Interval::atan2_rev2`

IEEE 1788-2015 Table 10.1, equations (6) and (7) of 10.5.4. `b.atan2_rev1(c, x?)` is the hull of
$\{\, y \in \boldsymbol{x} \mid \exists\, b_0 \in \boldsymbol{b} : \operatorname{atan2}(y, b_0) \text{ is defined and in } \boldsymbol{c} \,\}$:
the receiver is the abscissa interval $\boldsymbol{b}$ and the unknown is the ordinate $y$.
`a.atan2_rev2(c, x?)` is the hull of
$\{\, x_0 \in \boldsymbol{x} \mid \exists\, a_0 \in \boldsymbol{a} : \operatorname{atan2}(a_0, x_0) \text{ is defined and in } \boldsymbol{c} \,\}$:
the receiver is the ordinate interval $\boldsymbol{a}$ and the unknown is the abscissa $x_0$. The optional prior
$\boldsymbol{x}$ defaults to Entire.

```mbti
pub fn Interval::atan2_rev1(Self, Self, x? : Self) -> Self
pub fn Interval::atan2_rev2(Self, Self, x? : Self) -> Self
```

$\operatorname{atan2}(y, x)$ is defined on the plane minus the origin, with the range $(-\pi, \pi]$ (Table 9.1,
footnote f): the angle $\pi$ is attained on the half-line $y = 0$, $x < 0$, and $-\pi$ is never attained. With
$\Theta = \boldsymbol{c} \cap (-\pi, \pi]$ the set is the projection of the sector
$\{\, r(\cos t, \sin t) : r > 0,\ t \in \Theta \,\}$ on the axis of the unknown, cut by the strip of the
given operand. The [design page](../design/interval.md#reverse-arctangent-of-two-arguments) has the case
table by angle region and by the sign of the operand, the open ends, the branch cut and the origin. The set is
empty when $\boldsymbol{c}$ has no point in $(-\pi, \pi]$ (for example $[4, 5]$), when an operand or the prior is
Empty, and for the abscissa $\{0\}$ (Rev1) or the ordinate $\{0\}$ (Rev2) when $\boldsymbol{c}$ misses the
angles $\pm\pi/2$ (Rev1) or $0$ and $\pi$ (Rev2); the origin is never part of the set.

With certified comparisons and roundings the result is the tightest hull
in the type. The same refinement limits and fallback as for `pow_rev1`
apply to tangent and cotangent products. A prior of $[0,0]$ requires
only the axis angles, so it is decided exactly even at maximum precision.
The exact ends are 0 and the infinities. Every other end
is $b_\text{end} \tan(c_\text{end})$ (Rev1) or $a_\text{end} / \tan(c_\text{end})$ (Rev2) of nonzero floats,
which is irrational (the tangent of a nonzero algebraic number is transcendental), so it differs from every float
and a loop that raises the working precision decides it, as in `sin_rev`. Whether an end of $\boldsymbol{c}$ is
below or above a multiple of $\pi/2$ is decided exactly ($\pi$ is irrational, so a float is never equal to such a
multiple).

```moonbit
///|
test "atan2_rev1 and atan2_rev2" {
  // the angle 0 with a positive abscissa: the ordinate is 0
  assert_true(iv(1, 1).atan2_rev1(iv(0, 0)) == iv(0, 0))
  // c = [4, 5] has no point in (-pi, pi]: Empty; so has the origin
  assert_true(iv(1, 1).atan2_rev1(iv(4, 5)).is_empty())
  assert_true(iv(0, 0).atan2_rev1(iv(0, 0)).is_empty())
  // the angle 0 with the ordinate {0} and a prior x0 in [1, 2]: the abscissa interval of the prior
  assert_true(iv(0, 0).atan2_rev2(iv(0, 0), x=iv(1, 2)) == iv(1, 2))
}
```

### `Interval::mul_rev_to_pair` and `Interval::mul_rev`

IEEE 1788-2015 10.5.5 and Table 10.1. For intervals $\boldsymbol{b}$ and
$\boldsymbol{c}$ the set

$$
\boldsymbol{c} \mathbin{/_{\text{set}}} \boldsymbol{b} = \{\, x \in \mathbb{R} \mid \exists\, y \in \boldsymbol{b} : x y \in \boldsymbol{c} \,\}
$$

has zero, one or two connected components, and is not always closed
($[1, 1] /_{\text{set}} [1, +\infty) = (0, 1]$). `mul_rev_to_pair` returns the
closures of the components, ordered, as a pair; `mul_rev` returns the hull of
the part of the set that lies in the prior interval `x`.

```mbti
pub fn Interval::mul_rev_to_pair(Self, Self) -> (Self, Self)
pub fn Interval::mul_rev(Self, Self, x? : Self) -> Self
```

`mul_rev_to_pair(b, c)` is `(Empty, Empty)` when there is no component,
`(u, Empty)` for one, and `(u, v)` with $u < v$ for two. The two closures can
share a bound: $[1, 1] /_{\text{set}} \text{Entire} = (-\infty, 0) \cup
(0, +\infty)$ gives `([-inf, 0], [0, +inf])`. An Empty operand gives
`(Empty, Empty)`. The receiver is $\boldsymbol{b}$ and the argument is
$\boldsymbol{c}$, as in the standard's `mulRevToPair(b, c)`.

`mul_rev(b, c, x?)` is $\operatorname{hull}\{x \in \boldsymbol{x} \mid
\exists y \in \boldsymbol{b} : x y \in \boldsymbol{c}\}$ with the default
$\boldsymbol{x} = $ Entire. The hull is of the set and not of its closure,
and not the intersection of `x` with the hull of the set: with
$\boldsymbol{b} = [-1, 1]$, $\boldsymbol{c} = [1, 1]$ and $\boldsymbol{x} =
[0, 0.5]$ the result is Empty, whereas the hull of the set is Entire. A
bound 0 that is the unattained limit of a quotient by an unbounded
$\boldsymbol{b}$ counts as open, so `mul_rev([1, +inf), [1, 1], x=[-1, 0])` is
Empty (the set is $(0, 1]$) and with $\boldsymbol{x} = [0, 0.5]$ it is
$[0, 0.5]$. Each quotient rounds outward at the largest precision of the
operands, including the prior. A prior that only touches a strictly rounded
quotient gives no solution on that component. For example, $3(5/16) < 1$,
so at three bits `mul_rev([3,3], [1,1], x=[0,5/16])` is Empty even though
$5/16$ is the lower bound of the enclosure of $1/3$.

```moonbit
///|
test "mul_rev_to_pair and mul_rev" {
  let b = @interval.Interval::from_bounds(
    @binary.Binary::from_int(-1),
    @binary.Binary::from_int(1),
  )
  let (u, v) = b.mul_rev_to_pair(iv(1, 1))
  // (-inf, -1] and [1, +inf)
  inspect(u.upper_bound().to_string() + " " + v.lower_bound().to_string(), content="-1p0 1p0")
  assert_true(b.mul_rev(iv(1, 1), x=iv(0, 0)).is_empty())
}
```

## Elementary functions

Each function $f$ returns an interval containing
$f(\boldsymbol{x} \cap D_f)$, where $D_f$ is the domain of $f$; points of
$\boldsymbol{x}$ outside $D_f$ are ignored and the result is Empty when
$\boldsymbol{x} \cap D_f$ is empty. The result precision is the argument's
precision.

Functions come in two forms, and there is one kernel. The `try_` form
(`try_exp`, …) evaluates each bound with the corresponding
`binary` `try_*_ctx` function rounded toward $-\infty$ or $+\infty$, and
returns `Err(ArithmeticError)` with a certification-failure detail naming the
operation, stage and reason when that evaluation runs out of its work budget.
The total form (`exp`, `sin`, …) is the `try_` form with a
fallback: it returns the same interval whenever the `try_` form succeeds, and
otherwise the range of the function over its domain (the fallbacks are listed
below), which is a valid but wide enclosure. A total form never aborts, at any
precision the type accepts; a domain error is not a failure (the result is
Empty), so an argument outside the domain and a certification failure give
different results. Nothing is computed twice: the total form calls the `try_`
form once.

### `Interval::sqrt`

`sqrt` returns $\sqrt{\boldsymbol{x} \cap [0, +\infty)}$.

```mbti
pub fn Interval::sqrt(Self) -> Self
```

The bounds are the downward and upward square roots at the interval's
precision. Empty when $\overline{x} < 0$. There is no `try_` form: square
root never fails.

### `Interval::exp`, `Interval::exp2`, `Interval::exp10`, `Interval::expm1`, `Interval::try_exp`, `Interval::try_exp2`, `Interval::try_exp10`, `Interval::try_expm1`

These return enclosures of $e^{\xi}$, $2^{\xi}$, $10^{\xi}$ and
$e^{\xi} - 1$.

```mbti
pub fn Interval::exp(Self) -> Self
pub fn Interval::exp2(Self) -> Self
pub fn Interval::exp10(Self) -> Self
pub fn Interval::expm1(Self) -> Self
pub fn Interval::try_exp(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_exp2(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_exp10(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_expm1(Self) -> Result[Self, @arithmetic.ArithmeticError]
```

All four are increasing, so the result is
$[\operatorname{RD} f(\underline{x}), \operatorname{RU} f(\overline{x})]$.
For $\xi \ge 2^{30}$ the enclosure of all four is
$[\text{largest finite}, +\infty)$; for $\xi \le -2^{30}$ that of `exp` and
`exp10` is $[0, \text{smallest positive}]$, and that of `expm1` is
$[-1, -(1 - 2^{-p})]$, as $e^{\xi} - 1$ lies just above $-1$. The first is valid
because $e^{2^{30}}$ exceeds $2^{e_{\max}+1}$, and the second because
$e^{-2^{30}}$ is below the smallest positive `Binary` at every precision. `exp2` and `exp10` return exact powers
for integer bounds whose power is representable at the interval's precision
(`exp2` of $\{10\}$ is $\{1024\}$, `exp10` of $\{3\}$ is
$\{1000\}$). For `exp2` this includes the subnormal numbers: the result at an
integer bound $n$ is the exact power $\{2^n\}$ down to
$n = e_{\min} - p + 1$, the exponent of the smallest positive number of
precision $p$, and $[0, \text{smallest positive}]$ only below that. An integer
bound whose power is below the smallest positive number or above the largest
finite number keeps the outward-rounded enclosure, so at $p = 53$ `exp2` of
$\{-1073742000\}$ is $[0, \text{smallest positive}]$ and of $\{2^{30}\}$ is
$[\text{largest finite}, +\infty)$. The fallback of the total forms is
$[0, +\infty)$ for `exp`, `exp2` and `exp10` and $[-1, +\infty)$ for
`expm1`.

### `Interval::ln`, `Interval::log2`, `Interval::log10`, `Interval::log1p`, `Interval::try_ln`, `Interval::try_log2`, `Interval::try_log10`, `Interval::try_log1p`

These return enclosures of $\ln \xi$, $\log_2 \xi$, $\log_{10} \xi$ and
$\ln(1 + \xi)$ over their domains $(0, \infty)$ and $(-1, \infty)$.

```mbti
pub fn Interval::ln(Self) -> Self
pub fn Interval::log2(Self) -> Self
pub fn Interval::log10(Self) -> Self
pub fn Interval::log1p(Self) -> Self
pub fn Interval::try_ln(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_log2(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_log10(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_log1p(Self) -> Result[Self, @arithmetic.ArithmeticError]
```

When the interval reaches the domain boundary ($\underline{x} \le 0$, or
$\underline{x} \le -1$ for `log1p`) the lower bound is $-\infty$; when it
lies entirely outside the domain ($\overline{x} \le 0$, or
$\overline{x} \le -1$ for `log1p`) the result is Empty. `log10`
returns exact integers at bounds $10^k$ that are numbers of the precision ($k \le 22$ at 53 bits). The fallback of
the total forms is Entire (a bound at or below the domain boundary is
decided before the kernel runs and is not a failure).

```moonbit
///|
test "exponentials and logarithms" {
  inspect(fmt(iv(0, 1).exp()), content="[1.00000e+0, 2.71829e+0]")
  inspect(fmt(iv(-1, 10).exp2()), content="[5.00000e-1, 1.02400e+3]")
  inspect(fmt(iv(0, 4).ln()), content="[-inf, 1.38630e+0]")
  inspect(fmt(iv(1, 1000).log10()), content="[-0.00000e+0, 3.00000e+0]")
  inspect(iv(-2, -1).ln().is_empty(), content="true")
  // Integer endpoints outside the exponent range keep the outward-rounded enclosure.
  let below = @interval.Interval::from_int(-1073742000, precision=53).exp2()
  inspect(below.lower_bound().to_string(), content="-0")
  inspect(below.upper_bound().to_string(), content="1p-1073741874")
  let above = @interval.Interval::from_int(1 << 30, precision=53).exp2()
  inspect(above.lower_bound().to_string(), content="9007199254740991p1073741771")
  inspect(above.upper_bound().to_string(), content="inf")
}
```

### `Interval::pow` and `Interval::try_pow`

`pow(x, y)` returns an enclosure of
$\{\xi^{\eta} : \xi \in \boldsymbol{x}, \eta \in \boldsymbol{y}\}$ over the
IEEE 1788 domain of `pow`: $\xi > 0$, or $\xi = 0$ and $\eta > 0$.

```mbti
pub fn Interval::pow(Self, Self) -> Self
pub fn Interval::try_pow(Self, Self) -> Result[Self, @arithmetic.ArithmeticError]
```

Negative parts of the base are ignored (use `pown` or `rootn` for negative
bases). Since $\xi^\eta = e^{\eta \ln \xi}$ and $\eta \ln \xi$ is bilinear in
$(\ln \xi, \eta)$, the extrema over a box with $\underline{x} > 0$ are at the
four corners. When the base reaches 0, $\xi^\eta \to 0$ for $\eta > 0$ and
$\to +\infty$ for $\eta < 0$, so the result is extended by 0 or $+\infty$
accordingly. The code also adds the value 1 when the base interval contains
1 or the exponent interval contains 0; it already lies between the corner
values, so this changes nothing but is harmless. $0^{\eta}$ for $\eta \le 0$
is excluded, so `pow([0, 0], y)` is Empty when $\overline{y} \le 0$.
The result precision is the larger operand precision. A corner whose power is
representable at the result precision, such as $16^{3/4} = 8$, gives that
power exactly. The total
form falls back to $[0, +\infty)$.

### `Interval::rootn` and `Interval::try_rootn`

`rootn(x, n)` encloses the real $n$-th roots of the points in the domain.
For $n > 0$, even degrees take only $\xi \ge 0$ and odd degrees take all real
points. For $n < 0$, the function takes the reciprocal of the root of
degree $|n|$, excluding zero.

```mbti
pub fn Interval::rootn(Self, Int32) -> Self
pub fn Interval::try_rootn(Self, Int32) -> Result[Self, @arithmetic.ArithmeticError]
```

`rootn(x, 0)` is Empty and `try_rootn(x, 0)` returns a domain error.
`rootn(x, 1)` is `x` and `rootn(x, 2)` is `sqrt`. If certification fails,
`try_rootn` returns the error and `rootn` falls back to $[0, +\infty)$ for an
even degree or Entire for an odd degree.

For negative degrees, the following table gives the result on intervals
containing zero, with $a < 0 < b$ and $f(t) = t^{1/n}$. At an infinite end
the limiting value is zero.

| Argument | Odd $n < 0$ | Even $n < 0$ |
| --- | --- | --- |
| $[0,0]$ | Empty | Empty |
| $[a,0]$ | $(-\infty,\operatorname{RU}_p(f(a))]$ | Empty |
| $[0,b]$ | $[\operatorname{RD}_p(f(b)),+\infty)$ | $[\operatorname{RD}_p(f(b)),+\infty)$ |
| $[a,b]$ | Entire | $[\operatorname{RD}_p(f(b)),+\infty)$ |

The decoration is `trv` in all four cases because the argument includes zero.

```moonbit
///|
test "exact powers and roots" {
  let three_quarters = @interval.Interval::exact(
    @binary.Binary::make(@binary.BinCoeff::from_uint64(3UL), -2, 53),
  )
  let p = iv(16, 16).pow(three_quarters)
  inspect(p.lower_bound().to_string() + " " + p.upper_bound().to_string(), content="1p3 1p3")
  let r = iv(8, 8).try_rootn(-3).unwrap()
  inspect(r.lower_bound().to_string() + " " + r.upper_bound().to_string(), content="1p-1 1p-1")
  inspect(fmt(iv(-8, 0).rootn(-3)), content="[-inf, -5.00000e-1]")
  inspect(fmt(iv(0, 8).rootn(-3)), content="[5.00000e-1, inf]")
  assert_true(iv(0, 0).try_rootn(-3).unwrap().is_empty())
  assert_true(iv(-8, 8).rootn(-3).is_entire())
}
```

### `Interval::hypot` and `Interval::try_hypot`

`hypot` returns an enclosure of $\{\sqrt{\xi^2 + \eta^2}\}$.

```mbti
pub fn Interval::hypot(Self, Self) -> Self
pub fn Interval::try_hypot(Self, Self) -> Result[Self, @arithmetic.ArithmeticError]
```

The function is increasing in $|\xi|$ and $|\eta|$, so the result is
$[\operatorname{RD}\operatorname{hypot}(\operatorname{mig}\boldsymbol{x}, \operatorname{mig}\boldsymbol{y}),
\operatorname{RU}\operatorname{hypot}(\operatorname{mag}\boldsymbol{x}, \operatorname{mag}\boldsymbol{y})]$,
evaluated on the bounds of `abs(x)` and `abs(y)`. The total form falls back
to `sqrt(sqr(x) + sqr(y))`.

### `Interval::sin`, `Interval::cos`, `Interval::tan`, `Interval::try_sin`, `Interval::try_cos`, `Interval::try_tan`

These return enclosures of $\sin$, $\cos$ and $\tan$ over the interval (in
radians).

```mbti
pub fn Interval::sin(Self) -> Self
pub fn Interval::cos(Self) -> Self
pub fn Interval::tan(Self) -> Self
pub fn Interval::try_sin(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_cos(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_tan(Self) -> Result[Self, @arithmetic.ArithmeticError]
```

Both forms evaluate the `binary` functions at the bounds (a point
interval) or at the bounds and the critical points. A critical point $k\pi/2$ inside the
interval contributes the extremum $\pm 1$ of `sin`/`cos` (`sin` reaches $+1$
at $k \equiv 1$ and $-1$ at $k \equiv 3 \pmod 4$, `cos` reaches $+1$ at
$k \equiv 0$ and $-1$ at $k \equiv 2$); for `tan` an odd multiple of $\pi/2$
inside the interval (a pole) makes the result Entire. For each bound $t$
with $|t| < 1$, its sign determines the index bound exactly. Other bounds
use an enclosure of $\pi$, which can only enlarge the set of candidate
indices. Unbounded arguments give $[-1, 1]$ (Entire for `tan`).
At $[0,0]$, both forms give $[0,0]$ for `sin` and `tan` and $[1,1]$ for `cos`
at every supported precision. For other bounded nonempty arguments, when
$\max(0, k) + p + 96$ exceeds 8,000,000, with $k$ the adjusted exponent of the larger bound magnitude, the `try_` forms return a resource-limit error
without evaluating; the total forms return $[-1, 1]$ (Entire for `tan`), the
same fallback they use when the certification budget (12 work precisions) is
exhausted.

### `Interval::sinpi`, `Interval::cospi`, `Interval::tanpi`, `Interval::try_sinpi`, `Interval::try_cospi`, `Interval::try_tanpi`

These return enclosures of $\sin \pi\xi$, $\cos \pi\xi$ and $\tan \pi\xi$.

```mbti
pub fn Interval::sinpi(Self) -> Self
pub fn Interval::cospi(Self) -> Self
pub fn Interval::tanpi(Self) -> Self
pub fn Interval::try_sinpi(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_cospi(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_tanpi(Self) -> Result[Self, @arithmetic.ArithmeticError]
```

Here the critical points are the exact half-integers $k/2$, located from the
dyadic bounds without approximating $\pi$. `tanpi` returns a
half-unbounded interval when a pole is exactly a bound and no other pole
lies in the interval (for example $[1/2, 1]$ gives $(-\infty, 0]$, whose upper
bound is 0, read as $+0$ by `upper_bound` (IEEE 1788-2015 12.12.8); $\tan \pi$ is
$-0$ in IEEE 754-2019 9.2, but the sign of a stored zero is not part of the
interval), Empty for
the singleton of a pole, and Entire when a pole lies inside. Unbounded
arguments and fallbacks give $[-1, 1]$ (Entire for `tanpi`).

```moonbit
///|
test "trigonometric functions" {
  inspect(fmt(iv(0, 4).sin()), content="[-7.56803e-1, 1.00000e+0]")
  inspect(fmt(iv(0, 4).cos()), content="[-1.00000e+0, 1.00000e+0]")
  inspect(iv(1, 2).tan().is_entire(), content="true")
  let half = @binary.Binary::make(@binary.BinCoeff::one(), -1, 53)
  let x = @interval.Interval::from_bounds(half, @binary.Binary::one(precision=53))
  inspect(fmt(x.sinpi()), content="[-0.00000e+0, 1.00000e+0]")
  inspect(fmt(x.tanpi()), content="[-inf, 0.00000e+0]")
}
```

### `Interval::asin`, `Interval::acos`, `Interval::atan`, `Interval::try_asin`, `Interval::try_acos`, `Interval::try_atan`

These return enclosures of $\arcsin$, $\arccos$ (over $[-1, 1]$) and
$\arctan$.

```mbti
pub fn Interval::asin(Self) -> Self
pub fn Interval::acos(Self) -> Self
pub fn Interval::atan(Self) -> Self
pub fn Interval::try_asin(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_acos(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_atan(Self) -> Result[Self, @arithmetic.ArithmeticError]
```

`asin` and `atan` are increasing and `acos` is decreasing, so only bounds
are evaluated. `atan` of an infinite bound is $\pm\pi/2$. The fallback of
the total forms is $[-\pi/2, \pi/2]$ for `atan` and `asin` and $[0, \pi]$ for
`acos`, with $\pi$ taken from a constant of at most 64 bits and rounded
outward to the interval's precision, so the fallback itself cannot fail.

### `Interval::atan2` and `Interval::try_atan2`

`y.atan2(x)` returns an enclosure of the angles
$\operatorname{atan2}(\eta, \xi) \in (-\pi, \pi]$ of the points
$(\xi, \eta) \ne (0, 0)$ of the box $\boldsymbol{x} \times \boldsymbol{y}$.

```mbti
pub fn Interval::atan2(Self, Self) -> Self
pub fn Interval::try_atan2(Self, Self) -> Result[Self, @arithmetic.ArithmeticError]
```

The receiver is the ordinate. The result is the hull of the angles at the
four corners and at the points where the box meets the axes. When the box
crosses the branch cut ($\underline{x} < 0$ and
$\underline{y} < 0 \le \overline{y}$) the result is $[-\pi, \pi]$. The box
$\{(0, 0)\}$ gives Empty. The total form falls back to $[-\pi, \pi]$.

### `Interval::sinh`, `Interval::cosh`, `Interval::tanh`, `Interval::asinh`, `Interval::acosh`, `Interval::atanh`, `Interval::try_sinh`, `Interval::try_cosh`, `Interval::try_tanh`, `Interval::try_asinh`, `Interval::try_acosh`, `Interval::try_atanh`

These return enclosures of the hyperbolic functions and their inverses over
their domains ($[1, \infty)$ for `acosh`, $(-1, 1)$ for `atanh`).

```mbti
pub fn Interval::sinh(Self) -> Self
pub fn Interval::cosh(Self) -> Self
pub fn Interval::tanh(Self) -> Self
pub fn Interval::asinh(Self) -> Self
pub fn Interval::acosh(Self) -> Self
pub fn Interval::atanh(Self) -> Self
pub fn Interval::try_sinh(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_cosh(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_tanh(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_asinh(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_acosh(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_atanh(Self) -> Result[Self, @arithmetic.ArithmeticError]
```

`cosh` has its minimum 1 at 0; the others are monotone. `atanh` of an
interval reaching $\pm 1$ is unbounded on that side, and an interval whose
only point in the domain's closure is $1$ or $-1$ gives Empty. The fallback of
the total forms is Entire for `sinh`, `asinh` and `atanh`, $[-1, 1]$ for
`tanh`, $[1, +\infty)$ for `cosh` and $[0, +\infty)$ for `acosh`.

The total forms keep their relative accuracy for a tiny argument, since they
are the `binary` kernels: at 53 bits `sinh` of $\{2^{-300}\}$ is
the two-ulp interval $[2^{-300}, (1 + 2^{-52})\,2^{-300}]$.

```moonbit
///|
test "inverse and hyperbolic functions" {
  let unit = iv(-1, 1)
  inspect(fmt(unit.asin()), content="[-1.57080e+0, 1.57080e+0]")
  inspect(fmt(iv(-2, 2).acos()), content="[-0.00000e+0, 3.14160e+0]")
  inspect(fmt(iv(1, 1).atan2(iv(1, 1))), content="[7.85398e-1, 7.85399e-1]")
  inspect(fmt(unit.cosh()), content="[1.00000e+0, 1.54309e+0]")
  inspect(fmt(unit.atanh()), content="[-inf, inf]")
}
```

## Contexts and flags

### `IntervalContext::new` and `IntervalContext::try_new`

`IntervalContext::new` builds a context from a precision and the largest exponent
`e_max`; `e_min` is `1 - e_max` (IEEE 754-2019 3.3).

```mbti
pub fn IntervalContext::new(precision? : Int32, e_max? : Int32) -> Self
pub fn IntervalContext::try_new(precision? : Int32, e_max? : Int32) -> Result[Self, @arithmetic.ArithmeticError]
```

The defaults are precision 53 and, for `e_max`, the implementation limit
`binary_value_e_max` of `binary`, the same as
`BinaryContext::new` given a precision alone (so `IntervalContext::new()` is not
binary64: use `binary64()` for that). The legality of the pair is decided by
`BinaryContext::try_new`, so `binary` and `interval` have one definition
of a format: the precision is between 1 and `binary_precision_max` and
`e_max` is at least 1. An illegal pair aborts `new`, naming the parameter, and
is a domain error for `try_new`. Before 0.12 `e_min` was a parameter, any pair
with `e_min <= e_max` was accepted, and the precision had no upper limit.

### `IntervalContext::with_precision` and `IntervalContext::with_e_max`

These return the same format with another precision, or another largest
exponent (and `e_min = 1 - e_max`); they abort when the result is not legal.

```mbti
pub fn IntervalContext::with_precision(Self, Int32) -> Self
pub fn IntervalContext::with_e_max(Self, Int32) -> Self
```

### `IntervalContext::binary16`, `IntervalContext::binary32`, `IntervalContext::binary64`, `IntervalContext::binary128`

These return the contexts of the IEEE 754 interchange formats: binary16
($p = 11$, $[-14, 15]$), binary32 ($p = 24$, $[-126, 127]$), binary64
($p = 53$, $[-1022, 1023]$) and binary128 ($p = 113$, $[-16382, 16383]$).

```mbti
pub fn IntervalContext::binary16() -> Self
pub fn IntervalContext::binary32() -> Self
pub fn IntervalContext::binary64() -> Self
pub fn IntervalContext::binary128() -> Self
```

### `IntervalContext::precision`, `IntervalContext::e_min`, `IntervalContext::e_max`

These return the parameters of a context.

```mbti
pub fn IntervalContext::precision(Self) -> Int32
pub fn IntervalContext::e_min(Self) -> Int32
pub fn IntervalContext::e_max(Self) -> Int32
```

### `IntervalFlags::new`, `IntervalFlags::combine`, `IntervalFlags::inexact`, `IntervalFlags::overflow`, `IntervalFlags::underflow`

`IntervalFlags::new` returns the flags with nothing raised; `combine` is their
union; the accessors read the fields.

```mbti
pub fn IntervalFlags::new() -> Self
pub fn IntervalFlags::combine(Self, Self) -> Self
pub fn IntervalFlags::inexact(Self) -> Bool
pub fn IntervalFlags::overflow(Self) -> Bool
pub fn IntervalFlags::underflow(Self) -> Bool
```

### `Interval::apply_ctx`

`apply_ctx` rounds an interval outward into a context and reports the flags.

```mbti
pub fn Interval::apply_ctx(Self, IntervalContext) -> (Self, IntervalFlags)
```

Each finite nonzero bound is rounded outward to the context precision.
A bound whose rounded exponent exceeds $e_{\max}$ overflows: it becomes
$\mp\infty$ if it is a negative lower or a positive upper bound, and the
largest finite value of the right sign otherwise (a positive lower bound
becomes the largest finite value, which is still below it). A bound below
the normal range is then rounded outward on the subnormal grid
$2^{e_{\min} - p + 1}\mathbb{Z}$, so a tiny positive upper bound becomes the
smallest subnormal rather than 0. Rounding twice in the same direction equals
rounding once onto the coarser grid, so the bounds are the directed
roundings of the stored ones. Zeros and infinities are kept. Empty gives
Empty with no flags. The result has the context precision.

`underflow` follows IEEE 754-2019 7.5, with tininess detected after rounding: it is
raised when a bound is inexact and its rounding to $p$ bits with an
unbounded exponent range lies below $2^{e_{\min}}$, whichever of the two steps
lost the bits. With $p = 4$ and $e_{\min} = -2$, the lower bound
$2^{-3}(1 + 2^{-10})$ becomes $2^{-3}$, which is already on the subnormal grid,
and raises both `inexact` and `underflow`. An exact tiny bound raises
nothing.

There is no `add_ctx` or `exp_ctx`: the operation and the context are composed,
`(x + y).apply_ctx(ctx)`. When the operands' precision is at least the context
precision, the double rounding gives the same bounds as a single outward
rounding into the context (see the
[design page](../design/interval.md#contexts-and-double-rounding)).

### `Interval::midpoint_ctx`

`midpoint_ctx` is the IEEE 1788 `mid` operation with the context as the result
format.

```mbti
pub fn Interval::midpoint_ctx(Self, IntervalContext) -> (@binary.Binary, IntervalFlags)
```

Following IEEE 1788-2015 12.12.8, Empty gives NaN, Entire gives $+0$, an
interval unbounded only above gives the largest finite value of the context,
$(2 - 2^{1-p})\,2^{e_{\max}}$, and one unbounded only below gives its
negative; none of these raises a flag. A bounded interval gives its exact
center correctly rounded to nearest (ties to even) onto the context's grid,
including the subnormal grid $2^{e_{\min} - p + 1}\mathbb{Z}$, so with
$p = 4$, $e_{\min} = -2$ the center $2^{-6} + 2^{-20}$ gives $2^{-5}$. A zero
center gives $+0$. `inexact` is set when the result differs from the center
and `underflow` when it is also tiny, as for `apply_ctx`. A center that rounds
beyond $e_{\max}$ overflows to an infinity of its sign with `overflow` and
`inexact`: rounding to nearest maps it to $\pm\infty$ in IEEE 754, and
IEEE 1788 uses that rounding for the bounded case. Only an interval whose
bounds are themselves outside the context's range can do this.

```moonbit
///|
test "contexts" {
  let ctx = @interval.IntervalContext::new(precision=8, e_max=10)
  let (third, flags) = (iv(1, 1) / iv(3, 3)).apply_ctx(ctx)
  inspect(third.lower_bound().to_string(), content="85p-8")
  inspect(third.upper_bound().to_string(), content="171p-9")
  inspect(flags.inexact(), content="true")
  let (big, big_flags) = iv(5000, 5000).apply_ctx(ctx)
  inspect(fmt(big), content="[2.04000e+3, inf]")
  inspect(big_flags.overflow(), content="true")
  let merged = flags.combine(big_flags)
  inspect(merged.overflow() && merged.inexact(), content="true")
}
```

## Decorated intervals

A decorated operation computes the bare result and the decoration
$d = \min(d_1, \dots, d_k, d_f)$, where $d_i$ are the operand decorations and
$d_f$ is the decoration of the operation on these operands (`Com` when the
function is defined and continuous on the whole input box, `Trv` when the
input leaves the domain, as listed below). The minimum is then made canonical
(Empty → `Trv`, unbounded with `Com` → `Dac`). Any NaI operand gives NaI.

### `DecoratedInterval::new`

`DecoratedInterval::new` decorates a bare interval.

```mbti
pub fn DecoratedInterval::new(Interval, decoration? : Decoration) -> Self
```

The default decoration is `Com`. `new` is `setDec` of IEEE 1788-2015 11.5.2:
the decoration `Ill` gives NaI for any interval, empty or not (at the
precision of the interval, so the result equals `DecoratedInterval::nai`);
otherwise the decoration is made canonical, so `new(entire())` is decorated
`Dac` and `new(empty())` is decorated `Trv`, as in IEEE 1788 `newDec`.

### `DecoratedInterval::nai` and `DecoratedInterval::is_nai`

`nai` returns NaI, the result of an invalid decorated construction; `is_nai`
tests for it.

```mbti
pub fn DecoratedInterval::nai(precision? : Int32) -> Self
pub fn DecoratedInterval::is_nai(Self) -> Bool
```

NaI has decoration `Ill` and an Empty interval (default precision 53), but it
is not Empty: `is_empty` is false for NaI.

For reverse operations the library records the largest precision of all
interval operands, including the optional prior, even when the result is NaI.
Use `interval().precision()` to read this metadata. Two NaI values are
`identical` at any precisions. An explicit `apply_ctx` sets the precision
to that of the context.

```moonbit
///|
test "NaI precision in reverse operations" {
  let c = @interval.DecoratedInterval::new(@interval.Interval::from_int(1, precision=3))
  let x = @interval.DecoratedInterval::nai(precision=37)
  let r = c.pown_rev(3, x~)
  assert_true(r.is_nai())
  assert_eq(r.interval().precision(), 37)
  let (converted, _) = r.apply_ctx(@interval.IntervalContext::binary16())
  assert_eq(converted.interval().precision(), 11)
  assert_true(converted.identical(r))
}
```

### `DecoratedInterval::interval` and `DecoratedInterval::decoration`

These return the bare interval and the decoration.

```mbti
pub fn DecoratedInterval::interval(Self) -> Interval
pub fn DecoratedInterval::decoration(Self) -> Decoration
```

### `DecoratedInterval::is_empty`, `DecoratedInterval::is_entire`, `DecoratedInterval::is_common_interval`, `DecoratedInterval::is_singleton`, `DecoratedInterval::is_member`

These predicates apply the bare predicate to the interval and return false for
NaI.

```mbti
pub fn DecoratedInterval::is_empty(Self) -> Bool
pub fn DecoratedInterval::is_entire(Self) -> Bool
pub fn DecoratedInterval::is_common_interval(Self) -> Bool
pub fn DecoratedInterval::is_singleton(Self) -> Bool
pub fn DecoratedInterval::is_member(Self, @binary.Binary) -> Bool
```

### `DecoratedInterval::equal`, `DecoratedInterval::identical`, `DecoratedInterval::subset`, `DecoratedInterval::interior`, `DecoratedInterval::disjoint`, `DecoratedInterval::less`, `DecoratedInterval::strict_less`, `DecoratedInterval::precedes`, `DecoratedInterval::strict_precedes`, `DecoratedInterval::overlap`

These relations apply the bare relation to the intervals and return false
when an operand is NaI, except `identical`, which is the equality of datums
(IEEE 1788-2015 12.3): it is true for two NaI and false for NaI against any
other value.

```mbti
pub fn DecoratedInterval::equal(Self, Self) -> Bool
pub fn DecoratedInterval::identical(Self, Self) -> Bool
pub fn DecoratedInterval::subset(Self, Self) -> Bool
pub fn DecoratedInterval::interior(Self, Self) -> Bool
pub fn DecoratedInterval::disjoint(Self, Self) -> Bool
pub fn DecoratedInterval::less(Self, Self) -> Bool
pub fn DecoratedInterval::strict_less(Self, Self) -> Bool
pub fn DecoratedInterval::precedes(Self, Self) -> Bool
pub fn DecoratedInterval::strict_precedes(Self, Self) -> Bool
pub fn DecoratedInterval::overlap(Self, Self) -> OverlapState?
```

`overlap` returns `None` when an operand is NaI, which has no value for a
non-interval-valued operation (IEEE 1788-2015 11.7.2), and `Some(state)`
otherwise.

### `DecoratedInterval::intersection`, `DecoratedInterval::convex_hull`, `DecoratedInterval::cancel_plus`, `DecoratedInterval::cancel_minus`

These apply the bare operation and always lower the decoration to `Trv`
(set operations are not point functions, so no property of a function can be
claimed for their results).

```mbti
pub fn DecoratedInterval::intersection(Self, Self) -> Self
pub fn DecoratedInterval::convex_hull(Self, Self) -> Self
pub fn DecoratedInterval::cancel_plus(Self, Self) -> Self
pub fn DecoratedInterval::cancel_minus(Self, Self) -> Self
```

### `DecoratedInterval::add`, `DecoratedInterval::sub`, `DecoratedInterval::mul`, `DecoratedInterval::div`, `DecoratedInterval::pos`, `DecoratedInterval::neg`, `DecoratedInterval::abs`, `DecoratedInterval::recip`, `DecoratedInterval::sqr`, `DecoratedInterval::pown`, `DecoratedInterval::fma`, `DecoratedInterval::min`, `DecoratedInterval::max`

The arithmetic operations apply the bare operation; their operation
decoration is `Com` except where the table says otherwise.

```mbti
pub fn DecoratedInterval::add(Self, Self) -> Self
pub fn DecoratedInterval::sub(Self, Self) -> Self
pub fn DecoratedInterval::mul(Self, Self) -> Self
pub fn DecoratedInterval::div(Self, Self) -> Self
pub fn DecoratedInterval::pos(Self) -> Self
pub fn DecoratedInterval::neg(Self) -> Self
pub fn DecoratedInterval::abs(Self) -> Self
pub fn DecoratedInterval::recip(Self) -> Self
pub fn DecoratedInterval::sqr(Self) -> Self
pub fn DecoratedInterval::pown(Self, Int32) -> Self
pub fn DecoratedInterval::fma(Self, Self, Self) -> Self
pub fn DecoratedInterval::min(Self, Self) -> Self
pub fn DecoratedInterval::max(Self, Self) -> Self
```

| Operation | Operation decoration |
| --- | --- |
| `div`, `recip` | `Trv` when the divisor contains 0 |
| `pown(x, n)` | `Trv` when $n < 0$ and $0 \in \boldsymbol{x}$ |
| `pos` | identity (IEEE 1788 `pos`) |
| others | `Com` |

### `DecoratedInterval::sqrt`, `DecoratedInterval::exp`, `DecoratedInterval::exp2`, `DecoratedInterval::exp10`, `DecoratedInterval::expm1`, `DecoratedInterval::ln`, `DecoratedInterval::log2`, `DecoratedInterval::log10`, `DecoratedInterval::log1p`, `DecoratedInterval::pow`, `DecoratedInterval::rootn`, `DecoratedInterval::hypot`

The decorated elementary functions apply the bare total form (there are no
decorated `try_` forms) and lower the decoration when the input leaves the
domain of the function, as listed in the table at the end of this group.

These are the decorated square root, exponentials, logarithms, powers and
`hypot`.

```mbti
pub fn DecoratedInterval::sqrt(Self) -> Self
pub fn DecoratedInterval::exp(Self) -> Self
pub fn DecoratedInterval::exp2(Self) -> Self
pub fn DecoratedInterval::exp10(Self) -> Self
pub fn DecoratedInterval::expm1(Self) -> Self
pub fn DecoratedInterval::ln(Self) -> Self
pub fn DecoratedInterval::log2(Self) -> Self
pub fn DecoratedInterval::log10(Self) -> Self
pub fn DecoratedInterval::log1p(Self) -> Self
pub fn DecoratedInterval::pow(Self, Self) -> Self
pub fn DecoratedInterval::rootn(Self, Int32) -> Self
pub fn DecoratedInterval::hypot(Self, Self) -> Self
```

### `DecoratedInterval::sign`, `DecoratedInterval::ceil`, `DecoratedInterval::floor`, `DecoratedInterval::trunc`, `DecoratedInterval::round_ties_to_even`, `DecoratedInterval::round_ties_to_away`

The interval part is the bare result. The operation decoration is the
strongest decoration of 11.2 for the function over the input box, and the
result is the minimum of it and the input decoration (11.6, equation 18):

| Input box $\boldsymbol{x}$ | Operation decoration |
| --- | --- |
| Empty | `Trv` |
| the function is not constant on $\boldsymbol{x}$ | `Def` |
| constant, and $\boldsymbol{x}$ unbounded | `Dac` |
| constant, bounded, and $\boldsymbol{x}$ contains a point of discontinuity of the function on the real line | `Dac` |
| constant, bounded, and no such point in $\boldsymbol{x}$ | `Com` |

The functions take integer values, so their restriction to $\boldsymbol{x}$ is
continuous exactly when it is constant (`dac` asks for continuity of the
restriction, `com` for continuity at each point of $\boldsymbol{x}$). The points
of discontinuity are the integers for `ceil` and `floor`, the nonzero integers
for `trunc`, $0$ for `sign`, and the half-integers for the two roundings. For
example `ceil` of the box $[1.1, 2.0]$ is $[2, 2]$ with `Dac`: the restriction
is constant, but $2$ is a point of discontinuity of `ceil`. `floor` of the same
box is $[1, 2]$ with `Def`. NaI gives NaI.

```mbti
pub fn DecoratedInterval::sign(Self) -> Self
pub fn DecoratedInterval::ceil(Self) -> Self
pub fn DecoratedInterval::floor(Self) -> Self
pub fn DecoratedInterval::trunc(Self) -> Self
pub fn DecoratedInterval::round_ties_to_even(Self) -> Self
pub fn DecoratedInterval::round_ties_to_away(Self) -> Self
```

### `DecoratedInterval::sqr_rev`, `DecoratedInterval::abs_rev`, `DecoratedInterval::pown_rev` and `DecoratedInterval::cosh_rev`

Reverse-mode operations have the trivial decorated version of 11.7.1: NaI if any
input (the interval or the prior) is NaI, else the bare result decorated `Trv`.

```mbti
pub fn DecoratedInterval::sqr_rev(Self, x? : Self) -> Self
pub fn DecoratedInterval::abs_rev(Self, x? : Self) -> Self
pub fn DecoratedInterval::pown_rev(Self, Int32, x? : Self) -> Self
pub fn DecoratedInterval::cosh_rev(Self, x? : Self) -> Self
```

### `DecoratedInterval::sin_rev`, `DecoratedInterval::cos_rev` and `DecoratedInterval::tan_rev`

The trivial decorated version of 11.7.1: NaI if any input (the interval or the prior) is
NaI, else the bare result decorated `Trv`.

```mbti
pub fn DecoratedInterval::sin_rev(Self, x? : Self) -> Self
pub fn DecoratedInterval::cos_rev(Self, x? : Self) -> Self
pub fn DecoratedInterval::tan_rev(Self, x? : Self) -> Self
```

### `DecoratedInterval::pow_rev1`

The trivial decorated version of 11.7.1: NaI if any input is NaI, else the bare result decorated `Trv`.

```mbti
pub fn DecoratedInterval::pow_rev1(Self, Self, x? : Self) -> Self
```

### `DecoratedInterval::mul_rev_to_pair` and `DecoratedInterval::mul_rev`

`mul_rev_to_pair` follows 12.12.3. If either input is NaI both outputs are NaI.
Otherwise, when both are nonempty and $0 \notin \boldsymbol{b}$, the first
output is the decorated quotient $\boldsymbol{c} / \boldsymbol{b}$ (the same
decoration as `/`) and the second is Empty with `Trv`. Every other output,
empty or not, is decorated `Trv`. `mul_rev` is a reverse-mode operation and has
the trivial decorated version of 11.7.1: NaI if any input is NaI, else the bare
result decorated `Trv`.

```mbti
pub fn DecoratedInterval::mul_rev_to_pair(Self, Self) -> (Self, Self)
pub fn DecoratedInterval::mul_rev(Self, Self, x? : Self) -> Self
```

### `DecoratedInterval::sin`, `DecoratedInterval::cos`, `DecoratedInterval::tan`, `DecoratedInterval::sinpi`, `DecoratedInterval::cospi`, `DecoratedInterval::tanpi`, `DecoratedInterval::asin`, `DecoratedInterval::acos`, `DecoratedInterval::atan`, `DecoratedInterval::atan2`

These are the decorated trigonometric functions and their inverses.

```mbti
pub fn DecoratedInterval::sin(Self) -> Self
pub fn DecoratedInterval::cos(Self) -> Self
pub fn DecoratedInterval::tan(Self) -> Self
pub fn DecoratedInterval::sinpi(Self) -> Self
pub fn DecoratedInterval::cospi(Self) -> Self
pub fn DecoratedInterval::tanpi(Self) -> Self
pub fn DecoratedInterval::asin(Self) -> Self
pub fn DecoratedInterval::acos(Self) -> Self
pub fn DecoratedInterval::atan(Self) -> Self
pub fn DecoratedInterval::atan2(Self, Self) -> Self
```

### `DecoratedInterval::sinh`, `DecoratedInterval::cosh`, `DecoratedInterval::tanh`, `DecoratedInterval::asinh`, `DecoratedInterval::acosh`, `DecoratedInterval::atanh`

These are the decorated hyperbolic functions and their inverses.

```mbti
pub fn DecoratedInterval::sinh(Self) -> Self
pub fn DecoratedInterval::cosh(Self) -> Self
pub fn DecoratedInterval::tanh(Self) -> Self
pub fn DecoratedInterval::asinh(Self) -> Self
pub fn DecoratedInterval::acosh(Self) -> Self
pub fn DecoratedInterval::atanh(Self) -> Self
```

| Function | Operation decoration `Trv` when |
| --- | --- |
| `sqrt` | $\underline{x} < 0$ (or the input is Empty) |
| `ln`, `log2`, `log10` | $\underline{x} \le 0$ |
| `log1p` | $\underline{x} \le -1$ |
| `asin`, `acos` | $\boldsymbol{x} \not\subseteq [-1, 1]$ |
| `acosh` | $\underline{x} < 1$ |
| `atanh` | $\underline{x} \le -1$ or $\overline{x} \ge 1$ |
| `rootn(x, n)` | $n = 0$, or $n$ even and $\underline{x} < 0$, or $n < 0$ and $0 \in \boldsymbol{x}$ |
| `pow(x, y)` | $\underline{x} < 0$, or $0 \in \boldsymbol{x}$ and $\underline{y} \le 0$, or the result is Empty |
| `tan` | the result is Entire (a pole may lie inside) |
| `tanpi` | the result is unbounded (a pole lies in the argument, possibly at a bound) |
| `atan2` | both operands contain 0 |

All other functions have operation decoration `Com`. For `y.atan2(x)`
the decoration is `Def` when the box crosses the branch cut
($\underline{x} < 0$, $\underline{y} < 0 \le \overline{y}$: the restriction
jumps from $-\pi$ to $\pi$) and `Dac` when it touches the cut from above
($\overline{x} < 0$, $\underline{y} = 0$: the restriction is continuous, but
`atan2` itself is not continuous at those points).

### `DecoratedInterval::apply_ctx`

`apply_ctx` applies `Interval::apply_ctx` to the interval and keeps the
decoration (made canonical again, so an overflowed `Com` becomes `Dac`).

```mbti
pub fn DecoratedInterval::apply_ctx(Self, IntervalContext) -> (Self, IntervalFlags)
```

NaI stays NaI, with the context precision.

```moonbit
///|
test "decorated intervals" {
  let x = @interval.DecoratedInterval::new(iv(-1, 4))
  inspect(x.sqrt().decoration(), content="trv")
  inspect(x.exp().decoration(), content="com")
  inspect((x / x).decoration(), content="trv")
  inspect(@interval.DecoratedInterval::new(iv(0, 4)).rootn(-2).decoration(), content="trv")
  let half = @binary.Binary::make(@binary.BinCoeff::one(), -1, 53)
  let pole = @interval.DecoratedInterval::new(
    @interval.Interval::from_bounds(half, @binary.Binary::one(precision=53)),
  )
  inspect(pole.tanpi().decoration(), content="trv")
  let unbounded = @interval.DecoratedInterval::new(@interval.Interval::entire())
  inspect(unbounded.decoration(), content="dac")
  let nai = @interval.DecoratedInterval::nai()
  inspect((x + nai).to_string(), content="[nai]")
  debug_inspect(nai.overlap(x), content="None")
}
```

## Trait implementations

### `Add`, `Sub`, `Mul`, `Div` and `Neg` for `Interval` and `DecoratedInterval`

`Interval` implements `Add`, `Sub`, `Mul`, `Div` and `Neg`;
`DecoratedInterval` implements `Add`, `Sub`, `Mul` and `Div`. The operators
call the methods of the same name.

```mbti
pub impl Add for Interval
pub impl Sub for Interval
pub impl Mul for Interval
pub impl Div for Interval
pub impl Neg for Interval
pub impl Add for DecoratedInterval
pub impl Sub for DecoratedInterval
pub impl Mul for DecoratedInterval
pub impl Div for DecoratedInterval
```

### `Interval::to_string`, `Interval::output`, `DecoratedInterval::to_string`, `DecoratedInterval::output`, `Decoration::to_string`, `Decoration::output`

`Show` writes an interval as the portable inf-sup literal of IEEE 1788-2015
13.3 (`intervalToText`): the text `from_string` reads.

```mbti
pub impl Show for Interval
pub fn Interval::to_string(Self) -> String
pub fn Interval::output(Self, &Logger) -> Unit
pub impl Show for DecoratedInterval
pub fn DecoratedInterval::to_string(Self) -> String
pub fn DecoratedInterval::output(Self, &Logger) -> Unit
pub impl Show for Decoration
pub fn Decoration::to_string(Self) -> String
pub fn Decoration::output(Self, &Logger) -> Unit
```

A nonempty bounded or half-bounded interval prints as `[l, u]`, Empty as
`[empty]`, Entire as `[entire]`; a decorated interval appends `_` and the
decoration, and NaI prints as `[nai]`. Each bound is a decimal number rounded
outward (the lower bound down, the upper bound up), so the text is a literal of
an interval that contains the value (13.3). The digits are the fewest that keep
the bound within one unit in the last place of the stored bound at the
precision of the interval, so `from_string(text, precision=x.precision())`
contains `x` and is wider by at most one unit in the last place at each end. A
bound with a binary exponent beyond 4096 in magnitude is written in
hexadecimal (`0x3p1073741000`) because its decimal expansion needs a power of
ten of that size; a hexadecimal bound is exact and is a valid literal. A zero bound is written `0`, without a sign, whatever sign it has: the literal of $[0, 0]$ does not carry the signs that `lower_bound` and `upper_bound` return ($-0$ and $+0$, 12.12.8), and 13.3 does not ask for them.

```moonbit
///|
test "show" {
  inspect(iv(1, 2).to_string(), content="[1, 2]")
  inspect(@interval.Interval::entire().to_string(), content="[entire]")
  inspect(@interval.DecoratedInterval::new(iv(1, 2)).to_string(), content="[1, 2]_com")
}
```

### `Interval::to_exact_string`, `Interval::from_exact_string`, `DecoratedInterval::to_exact_string`, `DecoratedInterval::from_exact_string`

IEEE 1788-2015 13.4 `intervalToExact` and `exactToInterval`: a text that names
the interval itself.

```mbti
pub fn Interval::to_exact_string(Self) -> String
pub fn Interval::from_exact_string(String, precision? : Int32) -> Result[Self, @arithmetic.ArithmeticError]
pub fn DecoratedInterval::to_exact_string(Self) -> String
pub fn DecoratedInterval::from_exact_string(String, precision? : Int32) -> Result[Self, @arithmetic.ArithmeticError]
```

The text is `[empty]`, `[entire]` or `[l, u]` with the bounds written as
hexadecimal numbers (`0x1fffffp-3`; `inf` and `-inf` for an infinite bound), and
for a decorated interval `_` and the decoration (`[nai]` for NaI). The bounds
are the stored bounds, so `from_exact_string(x.to_exact_string(),
precision=x.precision())` is `identical` to `x` (no signed zero is written, 13.4).
`from_exact_string` reads the text exactly and never widens it. The bounds of the text must be
numbers of the format of `precision` bits, as every stored bound is: a bound with more than `precision`
significant bits (`0x1.00000000000001p0` has 57 bits, with any number of trailing zero digits, and is read at
`precision=57` and refused at 53), a bound beyond the exponent range of the library, or finer than the grid
of `precision` bits below the range floor is refused with a parse error that names the reason, and so is
a decimal or malformed bound and a lower bound above the upper bound. Which bounds are representable at
all is decided by the converter of IEEE 754-2019 5.12.3 (`Binary::from_hex_ctx` reports `inexact`),
not by counting digits of the text, so a fractional mantissa (`0x1.8p0`, `0x.8p1`), leading and trailing
zero digits and upper case are read. Before 0.12 a wider bound was accepted and kept with the label of its
own bit count, because the type could hold such ends; it cannot any more.

```moonbit
///|
test "exact text" {
  let x = iv(1, 2)
  inspect(x.to_exact_string(), content="[0x1p0, 0x1p1]")
  let back = @interval.Interval::from_exact_string(x.to_exact_string()).unwrap()
  assert_true(x.identical(back))
}
```

### `Interval::to_midpoint_radius_string`, `DecoratedInterval::to_midpoint_radius_string`

The midpoint-radius view, `midpoint +/- radius`: the two functions of IEEE 1788-2015
12.12.8 ([`Interval::midpoint` and `Interval::radius`](#intervalmidpoint-and-intervalradius)),
numbers of the format of the interval, written in the `Binary` notation (`3p-1` is
$3 \cdot 2^{-1}$). The radius is taken about the midpoint and covers both bounds, so the
printed pair encloses the interval. Before 0.12 `Show` printed the view; since then it is for
reading, not a literal (`from_string` does not read it), and its cost does not depend on the
exponent range: an interval whose bounds have exponents a billion apart is written with
numbers of $p$ bits. An interval with an infinite bound prints as `[l, u]` of binary numbers,
Empty as `[empty]`; a decorated interval appends `_` and the decoration. Before the change of
0.12 the text printed the exact center and half-width, and a number of about 65,000 bits for
bounds more than 65,536 places apart.

```mbti
pub fn Interval::to_midpoint_radius_string(Self) -> String
pub fn DecoratedInterval::to_midpoint_radius_string(Self) -> String
```

### `Interval::equal`, `Interval::not_equal`, `Interval::to_repr`, `DecoratedInterval::equal`, `DecoratedInterval::not_equal`, `IntervalFlags::equal`, `IntervalFlags::not_equal`

These are the `Eq` and `Debug` methods of the structures.

```mbti
pub fn Interval::equal(Self, Self) -> Bool
pub fn Interval::not_equal(Self, Self) -> Bool
pub fn Interval::to_repr(Self) -> @debug.Repr
pub fn DecoratedInterval::equal(Self, Self) -> Bool
pub fn DecoratedInterval::not_equal(Self, Self) -> Bool
pub fn IntervalFlags::equal(Self, Self) -> Bool
pub fn IntervalFlags::not_equal(Self, Self) -> Bool
```

### `Decoration::equal`, `Decoration::not_equal`, `Decoration::to_repr`, `OverlapState::equal`, `OverlapState::not_equal`, `OverlapState::to_repr`

These are the derived `Eq` and `Debug` methods of the enums.

```mbti
pub fn Decoration::equal(Self, Self) -> Bool
pub fn Decoration::not_equal(Self, Self) -> Bool
pub fn Decoration::to_repr(Self) -> @debug.Repr
pub fn OverlapState::equal(Self, Self) -> Bool
pub fn OverlapState::not_equal(Self, Self) -> Bool
pub fn OverlapState::to_repr(Self) -> @debug.Repr
```

The `Eq` implementations of `Interval` and `DecoratedInterval` are the
`equal` relation of IEEE 1788-2015 (12.12.9), not equality of representation:
`==` compares sets, ignoring the precision of the values, and on decorated intervals it is
false whenever one operand is NaI, so NaI is not equal to itself (as NaN is
not), and decorations are ignored. `identical` is the equality of the datum.
`to_repr` gives the structural `Debug` form. The `Eq` of `Decoration` and
`OverlapState` is the equality of the variants.

### `@arithmetic.Contains`, `@arithmetic.Overlaps`, `@arithmetic.DefinitelyLt`, `@arithmetic.DefinitelyLe`, `@arithmetic.MaybeEq`

`Interval` implements the enclosure relation traits of `Luna-Flow/arithmetic`.

```mbti
pub impl @arithmetic.Contains for Interval
pub impl @arithmetic.Overlaps for Interval
pub impl @arithmetic.DefinitelyLt for Interval
pub impl @arithmetic.DefinitelyLe for Interval
pub impl @arithmetic.MaybeEq for Interval
```

`Contains::contains(x, y)` is `y.subset(x)` (set inclusion, not the
point-taking method). `Overlaps::overlaps(x, y)` is
$\underline{x} \le \overline{y} \wedge \underline{y} \le \overline{x}$, that is
$\boldsymbol{x} \cap \boldsymbol{y} \ne \emptyset$, and `MaybeEq::maybe_eq` is
the same relation read as "the two unknown points may be equal".
`DefinitelyLt::definitely_lt(x, y)` is $\overline{x} < \underline{y}$ and
`DefinitelyLe::definitely_le(x, y)` is $\overline{x} \le \underline{y}$: they hold
when the order holds for every pair of points. All four are false when an
operand is Empty. This differs from `disjoint`, `precedes` and
`strict_precedes`, which are true for an Empty operand (IEEE 1788-2015
Table 10.4): `overlaps` is false where `disjoint` is true, and
`definitely_lt` is false where `strict_precedes` is true, so a `true` answer
of the traits is always backed by at least one pair of points. These are the
generic interface of `Luna-Flow/arithmetic`; the interval package spells the
standard relations `disjoint`, `precedes` and `strict_precedes`.

### `Interval::div_checked`, `Interval::pow_nat_checked`, `Interval::pow_int_checked`

`Interval` implements `DivChecked`, `PowNatChecked` and `PowIntChecked`; their
methods are promoted.

```mbti
pub impl @arithmetic.DivChecked for Interval
pub impl @arithmetic.PowNatChecked for Interval
pub impl @arithmetic.PowIntChecked for Interval
pub fn Interval::div_checked(Self, Self, @arithmetic.ArithmeticContext) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::pow_nat_checked(Self, UInt32, @arithmetic.ArithmeticContext) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::pow_int_checked(Self, Int32, @arithmetic.ArithmeticContext) -> Result[Self, @arithmetic.ArithmeticError]
```

Only `ctx.precision` is used: the operands are re-rounded to it with
`with_precision`, the operation is applied, and the result is re-rounded
outward (see [`Interval::with_precision`](#intervalwith_precision)). At the
operands' own precision the result is that of the plain operation; at a lower
precision it can be wider. They
always return `Ok`. `div_checked` follows the division rules above (a divisor
containing 0 gives an unbounded result, not an error). `pow_int_checked` uses
`pown`. `pow_nat_checked` uses binary powering by repeated interval
multiplication, which treats the factors as independent and rounds each product
outward again. Its result is wider than `pown` for an argument containing 0 (an
even exponent gives `[-1, 1]` for `[-1, 1]`, where `pown` gives `[0, 1]`) and also
for a sign-definite base once the exponent is large enough: at `p = 53`
`[1.1, 1.3]` from the exponent 4, at `p = 24` `[3, 3]` and `[-3, -2]` from the
exponent 17. It is valid, not tightest (IEEE 1788-2015 12.10.1); 12.10.2 requires valid for it.
An Empty base gives Empty for
every exponent, including 0, as `pown` does.

```moonbit
///|
test "checked capabilities" {
  let ctx = @lf_arith.ArithmeticContext::new(53)
  let x = iv(-1, 2)
  inspect(fmt(x.pow_int_checked(2, ctx).unwrap()), content="[-0.00000e+0, 4.00000e+0]")
  inspect(fmt(x.pow_nat_checked(2U, ctx).unwrap()), content="[-2.00000e+0, 4.00000e+0]")
  inspect(x.div_checked(iv(-1, 1), ctx).unwrap().is_entire(), content="true")
  inspect(@lf_arith.Contains::contains(iv(0, 9), iv(1, 2)), content="true")
}
```

## Complete public interface

This snapshot is the generated `pkg.generated.mbti` of the package. It is the
authority when prose and interface disagree.

<!-- generated-api-start -->
```mbti
// Generated file, DON'T EDIT IT
package "Luna-Flow/floating/interval"

import {
  "Luna-Flow/arithmetic",
  "Luna-Flow/floating/binary",
  "moonbitlang/core/debug",
}

// Values
pub let interval_literal_max_length : Int32

// Errors

// Types and methods
type DecoratedInterval
pub fn DecoratedInterval::abs(Self) -> Self
pub fn DecoratedInterval::abs_rev(Self, x? : Self) -> Self
pub fn DecoratedInterval::acos(Self) -> Self
pub fn DecoratedInterval::acosh(Self) -> Self
pub fn DecoratedInterval::add(Self, Self) -> Self
pub fn DecoratedInterval::apply_ctx(Self, IntervalContext) -> (Self, IntervalFlags)
pub fn DecoratedInterval::asin(Self) -> Self
pub fn DecoratedInterval::asinh(Self) -> Self
pub fn DecoratedInterval::atan(Self) -> Self
pub fn DecoratedInterval::atan2(Self, Self) -> Self
pub fn DecoratedInterval::atan2_rev1(Self, Self, x? : Self) -> Self
pub fn DecoratedInterval::atan2_rev2(Self, Self, x? : Self) -> Self
pub fn DecoratedInterval::atanh(Self) -> Self
pub fn DecoratedInterval::cancel_minus(Self, Self) -> Self
pub fn DecoratedInterval::cancel_plus(Self, Self) -> Self
pub fn DecoratedInterval::ceil(Self) -> Self
pub fn DecoratedInterval::convex_hull(Self, Self) -> Self
pub fn DecoratedInterval::cos(Self) -> Self
pub fn DecoratedInterval::cos_rev(Self, x? : Self) -> Self
pub fn DecoratedInterval::cosh(Self) -> Self
pub fn DecoratedInterval::cosh_rev(Self, x? : Self) -> Self
pub fn DecoratedInterval::cospi(Self) -> Self
pub fn DecoratedInterval::decoration(Self) -> Decoration
pub fn DecoratedInterval::disjoint(Self, Self) -> Bool
pub fn DecoratedInterval::div(Self, Self) -> Self
pub fn DecoratedInterval::equal(Self, Self) -> Bool
pub fn DecoratedInterval::exp(Self) -> Self
pub fn DecoratedInterval::exp10(Self) -> Self
pub fn DecoratedInterval::exp2(Self) -> Self
pub fn DecoratedInterval::expm1(Self) -> Self
pub fn DecoratedInterval::floor(Self) -> Self
pub fn DecoratedInterval::fma(Self, Self, Self) -> Self
pub fn DecoratedInterval::from_exact_string(String, precision? : Int32) -> Result[Self, @arithmetic.ArithmeticError]
pub fn DecoratedInterval::from_string(String, precision? : Int32) -> Result[Self, @arithmetic.ArithmeticError]
pub fn DecoratedInterval::hypot(Self, Self) -> Self
pub fn DecoratedInterval::identical(Self, Self) -> Bool
pub fn DecoratedInterval::interior(Self, Self) -> Bool
pub fn DecoratedInterval::intersection(Self, Self) -> Self
pub fn DecoratedInterval::interval(Self) -> Interval
pub fn DecoratedInterval::is_common_interval(Self) -> Bool
pub fn DecoratedInterval::is_empty(Self) -> Bool
pub fn DecoratedInterval::is_entire(Self) -> Bool
pub fn DecoratedInterval::is_member(Self, @binary.Binary) -> Bool
pub fn DecoratedInterval::is_nai(Self) -> Bool
pub fn DecoratedInterval::is_singleton(Self) -> Bool
pub fn DecoratedInterval::less(Self, Self) -> Bool
pub fn DecoratedInterval::ln(Self) -> Self
pub fn DecoratedInterval::log10(Self) -> Self
pub fn DecoratedInterval::log1p(Self) -> Self
pub fn DecoratedInterval::log2(Self) -> Self
pub fn DecoratedInterval::max(Self, Self) -> Self
pub fn DecoratedInterval::min(Self, Self) -> Self
pub fn DecoratedInterval::mul(Self, Self) -> Self
pub fn DecoratedInterval::mul_rev(Self, Self, x? : Self) -> Self
pub fn DecoratedInterval::mul_rev_to_pair(Self, Self) -> (Self, Self)
pub fn DecoratedInterval::nai(precision? : Int32) -> Self
pub fn DecoratedInterval::neg(Self) -> Self
pub fn DecoratedInterval::new(Interval, decoration? : Decoration) -> Self
pub fn DecoratedInterval::not_equal(Self, Self) -> Bool
pub fn DecoratedInterval::output(Self, &Logger) -> Unit
pub fn DecoratedInterval::overlap(Self, Self) -> OverlapState?
pub fn DecoratedInterval::pos(Self) -> Self
pub fn DecoratedInterval::pow(Self, Self) -> Self
pub fn DecoratedInterval::pow_rev1(Self, Self, x? : Self) -> Self
pub fn DecoratedInterval::pow_rev2(Self, Self, x? : Self) -> Self
pub fn DecoratedInterval::pown(Self, Int32) -> Self
pub fn DecoratedInterval::pown_rev(Self, Int32, x? : Self) -> Self
pub fn DecoratedInterval::precedes(Self, Self) -> Bool
pub fn DecoratedInterval::recip(Self) -> Self
pub fn DecoratedInterval::rootn(Self, Int32) -> Self
pub fn DecoratedInterval::round_ties_to_away(Self) -> Self
pub fn DecoratedInterval::round_ties_to_even(Self) -> Self
pub fn DecoratedInterval::sign(Self) -> Self
pub fn DecoratedInterval::sin(Self) -> Self
pub fn DecoratedInterval::sin_rev(Self, x? : Self) -> Self
pub fn DecoratedInterval::sinh(Self) -> Self
pub fn DecoratedInterval::sinpi(Self) -> Self
pub fn DecoratedInterval::sqr(Self) -> Self
pub fn DecoratedInterval::sqr_rev(Self, x? : Self) -> Self
pub fn DecoratedInterval::sqrt(Self) -> Self
pub fn DecoratedInterval::strict_less(Self, Self) -> Bool
pub fn DecoratedInterval::strict_precedes(Self, Self) -> Bool
pub fn DecoratedInterval::sub(Self, Self) -> Self
pub fn DecoratedInterval::subset(Self, Self) -> Bool
pub fn DecoratedInterval::tan(Self) -> Self
pub fn DecoratedInterval::tan_rev(Self, x? : Self) -> Self
pub fn DecoratedInterval::tanh(Self) -> Self
pub fn DecoratedInterval::tanpi(Self) -> Self
pub fn DecoratedInterval::to_exact_string(Self) -> String
pub fn DecoratedInterval::to_midpoint_radius_string(Self) -> String
pub fn DecoratedInterval::to_string(Self) -> String
pub fn DecoratedInterval::trunc(Self) -> Self
pub impl Add for DecoratedInterval
pub impl Div for DecoratedInterval
pub impl Eq for DecoratedInterval
pub impl Mul for DecoratedInterval
pub impl Show for DecoratedInterval
pub impl Sub for DecoratedInterval

#derive(Compare, Eq, @debug.Debug)
pub(all) enum Decoration {
  Ill
  Trv
  Def
  Dac
  Com
}
pub fn Decoration::equal(Self, Self) -> Bool
pub fn Decoration::not_equal(Self, Self) -> Bool
pub fn Decoration::output(Self, &Logger) -> Unit
pub fn Decoration::to_repr(Self) -> @debug.Repr
pub fn Decoration::to_string(Self) -> String
pub impl Show for Decoration

type Interval
pub fn Interval::abs(Self) -> Self
pub fn Interval::abs_rev(Self, x? : Self) -> Self
pub fn Interval::acos(Self) -> Self
pub fn Interval::acosh(Self) -> Self
pub fn Interval::add(Self, Self) -> Self
pub fn Interval::apply_ctx(Self, IntervalContext) -> (Self, IntervalFlags)
pub fn Interval::asin(Self) -> Self
pub fn Interval::asinh(Self) -> Self
pub fn Interval::atan(Self) -> Self
pub fn Interval::atan2(Self, Self) -> Self
pub fn Interval::atan2_rev1(Self, Self, x? : Self) -> Self
pub fn Interval::atan2_rev2(Self, Self, x? : Self) -> Self
pub fn Interval::atanh(Self) -> Self
pub fn Interval::cancel_minus(Self, Self) -> Self
pub fn Interval::cancel_plus(Self, Self) -> Self
pub fn Interval::ceil(Self) -> Self
pub fn Interval::convex_hull(Self, Self) -> Self
pub fn Interval::cos(Self) -> Self
pub fn Interval::cos_rev(Self, x? : Self) -> Self
pub fn Interval::cosh(Self) -> Self
pub fn Interval::cosh_rev(Self, x? : Self) -> Self
pub fn Interval::cospi(Self) -> Self
pub fn Interval::disjoint(Self, Self) -> Bool
pub fn Interval::div(Self, Self) -> Self
pub fn Interval::div_checked(Self, Self, @arithmetic.ArithmeticContext) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::empty(precision? : Int32) -> Self
pub fn Interval::entire(precision? : Int32) -> Self
pub fn Interval::equal(Self, Self) -> Bool
pub fn Interval::exact(@binary.Binary, precision? : Int32) -> Self
pub fn Interval::exp(Self) -> Self
pub fn Interval::exp10(Self) -> Self
pub fn Interval::exp2(Self) -> Self
pub fn Interval::expm1(Self) -> Self
pub fn Interval::floor(Self) -> Self
pub fn Interval::fma(Self, Self, Self) -> Self
pub fn Interval::from_bounds(@binary.Binary, @binary.Binary, precision? : Int32) -> Self
pub fn Interval::from_coefficient(@binary.BinCoeff, precision? : Int32, negative? : Bool) -> Self
pub fn Interval::from_double(Double, precision? : Int32) -> Self
pub fn Interval::from_exact_string(String, precision? : Int32) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::from_float(Float, precision? : Int32) -> Self
pub fn Interval::from_int(Int32, precision~ : Int32) -> Self
pub fn Interval::from_midpoint_radius(@binary.Binary, @binary.Binary, precision? : Int32) -> Self
pub fn Interval::from_string(String, precision? : Int32) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::hypot(Self, Self) -> Self
pub fn Interval::identical(Self, Self) -> Bool
pub fn Interval::interior(Self, Self) -> Bool
pub fn Interval::intersection(Self, Self) -> Self
pub fn Interval::is_common_interval(Self) -> Bool
pub fn Interval::is_empty(Self) -> Bool
pub fn Interval::is_entire(Self) -> Bool
pub fn Interval::is_member(Self, @binary.Binary) -> Bool
pub fn Interval::is_singleton(Self) -> Bool
pub fn Interval::less(Self, Self) -> Bool
pub fn Interval::ln(Self) -> Self
pub fn Interval::log10(Self) -> Self
pub fn Interval::log1p(Self) -> Self
pub fn Interval::log2(Self) -> Self
pub fn Interval::lower_bound(Self) -> @binary.Binary
pub fn Interval::magnitude(Self) -> @binary.Binary
pub fn Interval::max(Self, Self) -> Self
pub fn Interval::midpoint(Self) -> @binary.Binary
pub fn Interval::midpoint_ctx(Self, IntervalContext) -> (@binary.Binary, IntervalFlags)
pub fn Interval::mignitude(Self) -> @binary.Binary
pub fn Interval::min(Self, Self) -> Self
pub fn Interval::mul(Self, Self) -> Self
pub fn Interval::mul_rev(Self, Self, x? : Self) -> Self
pub fn Interval::mul_rev_to_pair(Self, Self) -> (Self, Self)
pub fn Interval::neg(Self) -> Self
pub fn Interval::normalized(Self) -> Self
pub fn Interval::not_equal(Self, Self) -> Bool
pub fn Interval::output(Self, &Logger) -> Unit
pub fn Interval::overlap(Self, Self) -> OverlapState
pub fn Interval::pow(Self, Self) -> Self
pub fn Interval::pow_int_checked(Self, Int32, @arithmetic.ArithmeticContext) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::pow_nat_checked(Self, UInt32, @arithmetic.ArithmeticContext) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::pow_rev1(Self, Self, x? : Self) -> Self
pub fn Interval::pow_rev2(Self, Self, x? : Self) -> Self
pub fn Interval::pown(Self, Int32) -> Self
pub fn Interval::pown_rev(Self, Int32, x? : Self) -> Self
pub fn Interval::precedes(Self, Self) -> Bool
pub fn Interval::precision(Self) -> Int32
pub fn Interval::radius(Self) -> @binary.Binary
pub fn Interval::recip(Self) -> Self
pub fn Interval::rootn(Self, Int32) -> Self
pub fn Interval::round_ties_to_away(Self) -> Self
pub fn Interval::round_ties_to_even(Self) -> Self
pub fn Interval::sign(Self) -> Self
pub fn Interval::sin(Self) -> Self
pub fn Interval::sin_rev(Self, x? : Self) -> Self
pub fn Interval::sinh(Self) -> Self
pub fn Interval::sinpi(Self) -> Self
pub fn Interval::sqr(Self) -> Self
pub fn Interval::sqr_rev(Self, x? : Self) -> Self
pub fn Interval::sqrt(Self) -> Self
pub fn Interval::strict_less(Self, Self) -> Bool
pub fn Interval::strict_precedes(Self, Self) -> Bool
pub fn Interval::sub(Self, Self) -> Self
pub fn Interval::subset(Self, Self) -> Bool
pub fn Interval::tan(Self) -> Self
pub fn Interval::tan_rev(Self, x? : Self) -> Self
pub fn Interval::tanh(Self) -> Self
pub fn Interval::tanpi(Self) -> Self
pub fn Interval::to_exact_string(Self) -> String
pub fn Interval::to_midpoint_radius_string(Self) -> String
pub fn Interval::to_repr(Self) -> @debug.Repr
pub fn Interval::to_string(Self) -> String
pub fn Interval::trunc(Self) -> Self
pub fn Interval::try_acos(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_acosh(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_asin(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_asinh(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_atan(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_atan2(Self, Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_atanh(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_cos(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_cosh(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_cospi(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_exact(@binary.Binary, precision? : Int32) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_exp(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_exp10(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_exp2(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_expm1(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_from_bounds(@binary.Binary, @binary.Binary, precision? : Int32) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_from_double(Double, precision? : Int32) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_from_float(Float, precision? : Int32) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_from_midpoint_radius(@binary.Binary, @binary.Binary, precision? : Int32) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_hypot(Self, Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_ln(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_log10(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_log1p(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_log2(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_pow(Self, Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_rootn(Self, Int32) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_sin(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_sinh(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_sinpi(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_tan(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_tanh(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::try_tanpi(Self) -> Result[Self, @arithmetic.ArithmeticError]
pub fn Interval::upper_bound(Self) -> @binary.Binary
pub fn Interval::width(Self) -> @binary.Binary
pub fn Interval::with_precision(Self, Int32) -> Self
pub impl @arithmetic.Contains for Interval
pub impl @arithmetic.DefinitelyLe for Interval
pub impl @arithmetic.DefinitelyLt for Interval
pub impl @arithmetic.DivChecked for Interval
pub impl @arithmetic.MaybeEq for Interval
pub impl @arithmetic.Overlaps for Interval
pub impl @arithmetic.PowIntChecked for Interval
pub impl @arithmetic.PowNatChecked for Interval
pub impl Add for Interval
pub impl Div for Interval
pub impl Eq for Interval
pub impl Mul for Interval
pub impl Neg for Interval
pub impl Show for Interval
pub impl Sub for Interval
pub impl @debug.Debug for Interval

type IntervalContext
pub fn IntervalContext::binary128() -> Self
pub fn IntervalContext::binary16() -> Self
pub fn IntervalContext::binary32() -> Self
pub fn IntervalContext::binary64() -> Self
pub fn IntervalContext::e_max(Self) -> Int32
pub fn IntervalContext::e_min(Self) -> Int32
pub fn IntervalContext::new(precision? : Int32, e_max? : Int32) -> Self
pub fn IntervalContext::precision(Self) -> Int32
pub fn IntervalContext::try_new(precision? : Int32, e_max? : Int32) -> Result[Self, @arithmetic.ArithmeticError]
pub fn IntervalContext::with_e_max(Self, Int32) -> Self
pub fn IntervalContext::with_precision(Self, Int32) -> Self

#derive(Eq)
type IntervalFlags
pub fn IntervalFlags::combine(Self, Self) -> Self
pub fn IntervalFlags::equal(Self, Self) -> Bool
pub fn IntervalFlags::inexact(Self) -> Bool
pub fn IntervalFlags::new() -> Self
pub fn IntervalFlags::not_equal(Self, Self) -> Bool
pub fn IntervalFlags::overflow(Self) -> Bool
pub fn IntervalFlags::underflow(Self) -> Bool

#derive(Eq, @debug.Debug)
pub(all) enum OverlapState {
  BothEmpty
  FirstEmpty
  SecondEmpty
  Before
  Meets
  Overlaps
  Starts
  ContainedBy
  Finishes
  Equals
  After
  MetBy
  OverlappedBy
  StartedBy
  Contains
  FinishedBy
}
pub fn OverlapState::equal(Self, Self) -> Bool
pub fn OverlapState::not_equal(Self, Self) -> Bool
pub fn OverlapState::to_repr(Self) -> @debug.Repr

// Type aliases

// Traits
```
<!-- generated-api-end -->
