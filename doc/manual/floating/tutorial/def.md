# def tutorial

In this tutorial you will write one summary function for every scalar number
type in `floating`, round values through the shared `Floating` trait, read an
IEEE comparison as `PartialOrder`, and handle a checked error. The `def` package provides
the shared vocabulary and re-exports arithmetic types. The `def` package does
no arithmetic; the concrete packages ([`binary`](binary.md),
[`decimal`](decimal.md), [`decimal_gda`](decimal_gda.md)) perform arithmetic.
Intervals ([`interval`](interval.md)) are not `Floating`. The [design
page](../design/def.md) gives the trait laws.

| I want to | Use |
| --- | --- |
| ask any value for its class, sign or precision | [`Floating`](#write-one-function-for-every-representation) |
| test for NaN, infinity or zero generically | [`is_nan`, `is_infinite`, `is_finite`, `is_zero`](#quick-start) |
| round a value to fewer digits of its own radix | [`Floating::with_precision`](#change-precision-generically) |
| read the result of an IEEE comparison | [`PartialOrder`](#read-an-ieee-comparison) |
| compare decimal cohorts by their printed form | [`Floating::normalized`](#normalize-before-comparing-representations) |
| handle checked errors without importing `arithmetic` | [`ArithmeticError`](#use-the-re-exported-arithmetic-types) |

## Quick start

Add the module and import `def` next to the representation you use:

```bash
moon add Luna-Flow/floating@0.12.0
```

```moonbit nocheck
import {
  "Luna-Flow/floating/def",
  "Luna-Flow/floating/binary",
}
```

The smallest useful program asks a value what it is:

```moonbit
///|
test "quick start: observe a value" {
  let x = @binary.Binary::from_double(-2.5)
  inspect(@def.is_finite(x), content="true")
  inspect(@def.Floating::signum(x) == @def.Sign::Negative, content="true")
  inspect(@def.Floating::precision(x), content="53")
}
```

## Everyday tasks

### Write one function for every representation

A function bounded by `F : @def.Floating` accepts binary, IEEE decimal and GDA
decimal values. Call trait methods in their qualified form, such as
`@def.Floating::classify(x)`, when the receiver has a type parameter.

```moonbit
///|
fn[F : @def.Floating] summary(x : F) -> String {
  if @def.is_nan(x) {
    return "nan"
  }
  let sign = match @def.Floating::signum(x) {
    Negative => "negative"
    Zero => "zero"
    Positive => "positive"
  }
  let kind = if @def.is_infinite(x) { "infinite" } else { "finite" }
  "\{kind} \{sign} at precision \{@def.Floating::precision(x)}"
}

///|
test "one summary for four representations" {
  inspect(
    summary(@binary.Binary::from_int(7)),
    content="finite positive at precision 53",
  )
  inspect(
    summary(@decimal.Decimal::from_string("-0.00").unwrap()),
    content="finite zero at precision 34",
  )
  inspect(
    summary(@decimal_gda.Decimal::from_string("-Infinity").unwrap()),
    content="infinite negative at precision 34",
  )
}
```

### Change precision generically

`with_precision` rounds to the requested number of significant digits in the
value's radix: bits for binary and digits for decimal. It rounds to the nearest
value, with ties to even. The trait method has no rounding-direction argument,
so use the concrete type's `with_precision` method when you need a different
direction:

```moonbit
///|
fn[F : @def.Floating] three_digits(x : F) -> F {
  @def.Floating::with_precision(x, 3)
}

///|
test "round to three significant digits of the radix" {
  let d = three_digits(@decimal.Decimal::from_string("3.14159").unwrap())
  inspect(d.to_string(), content="3.14")
  let b = three_digits(@binary.Binary::from_int(11))
  inspect(b.to_string(), content="3p2")
}
```

Eleven is `1011` in binary; three significant bits round it to `1100`, which
`to_string` prints as $3 \cdot 2^2$.

### Read an IEEE comparison

An IEEE 754 comparison returns a `PartialOrder`. Its fourth value, `Unordered`,
reports that at least one operand is NaN:

```moonbit
///|
fn relation(a : @binary.Binary, b : @binary.Binary) -> String {
  match a.compare_quiet(b).0 {
    Less => "less"
    Equal => "equal"
    Greater => "greater"
    Unordered => "unordered"
  }
}

///|
test "four-way comparison" {
  let one = @binary.Binary::from_int(1)
  let two = @binary.Binary::from_int(2)
  inspect(relation(one, two), content="less")
  inspect(relation(@binary.Binary::nan(), @binary.Binary::nan()), content="unordered")
  inspect(
    relation(@binary.Binary::from_double(-0.0), @binary.Binary::zero()),
    content="equal",
  )
}
```

### Normalize before comparing representations

Decimal values with the same value can have different stored exponents
(`1.5` and `1.500` belong to one *cohort*). `normalized` returns the canonical
member of the cohort, so their printed forms agree:

```moonbit
///|
test "normalize a decimal cohort" {
  let a = @decimal.Decimal::from_string("1.500").unwrap()
  let b = @decimal.Decimal::from_string("1.5").unwrap()
  inspect(a.to_string(), content="1.500")
  inspect(
    @def.Floating::normalized(a).to_string() ==
    @def.Floating::normalized(b).to_string(),
    content="true",
  )
}
```

## Going further

### Use the re-exported arithmetic types

`@def.ArithmeticContext`, `@def.ArithmeticError`, `@def.RoundingMode` and the
other aliases are the types of [Luna-Flow/arithmetic](https://lunaflow.cn/en/arithmetic/).
Code that only needs the vocabulary can import `def` instead of `arithmetic`:

```moonbit
///|
fn describe_error(e : @def.ArithmeticError) -> String {
  if e.is_division_by_zero() {
    "division by zero: " + e.message
  } else if e.is_domain_error() {
    "domain error: " + e.message
  } else {
    "other: " + e.message
  }
}

///|
test "handle a checked result through def" {
  let result = @lf_arith.DivChecked::div_checked(
    @binary.Binary::from_int(1),
    @binary.Binary::zero(),
    @lf_arith.ArithmeticContext::new(53),
  )
  match result {
    Ok(_) => fail("expected an error")
    Err(e) => inspect(describe_error(e), content="division by zero: division by zero")
  }
}
```

## Common pitfalls

- `Sign::Zero` does not mean "the value is zero". It is also returned for NaN
  by the scalar types. Test `@def.is_nan` first. `Interval` is not
  `Floating`: ask an interval `is_empty`, `is_common_interval` or `is_member`.
- `Sign` cannot tell $-0$ from $+0$. Use the concrete package
  (`Binary::is_negative_zero`, `Decimal::is_sign_minus`) when the sign bit
  matters.
- `PartialOrder` is not an ordering you can sort with: `Unordered` breaks
  trichotomy. Use the total orders of the concrete packages
  (`Binary::total_order_compare`, `Decimal::total_order_compare`) for sorting.
- `with_precision` reports no flags and ignores context exponent limits. A
  `Binary` still overflows at its implementation range of about
  $2^{\pm 2^{30}}$. When rounding must be observed, use the `*_ctx` operations
  of the concrete package.
- `with_precision(x, 0)` is an error for `Binary` and `@decimal.Decimal`: they
  abort. Only `@decimal_gda.Decimal` clamps the precision to 1.

## Next steps

- [`def` design](../design/def.md): the trait laws and the order theory of
  `PartialOrder`.
- [`def` API](../api/def.md): every item with its signature.
- [`semantic` tutorial](../../floating-tools/tutorial/semantic.md): compare values of different
  representations exactly.
- [Numeric semantics guide](../../numeric_semantics.md) for the shared vocabulary
  of the repository.
