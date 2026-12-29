///|
/// The guarded quotient must not be rounded with the target mode: when that
/// rounding manufactures an exact tie the final rounding applies the tie rule
/// to a case the exact quotient had already decided. 15/83294 = 0.000180085...,
/// so five digits round to 0.00018009, but a HalfEven intermediate produced
/// ...0805 and the final HalfEven then rounded down to 0.00018008.
// oracle: A
// source: the exact quotient 15/83294 = 0.000180085... computed with Python decimal (CPython, libmpdec) at 5 and at 30 digits: five digits give 0.00018009 (the digits after the fifth are 5 followed by more nonzero digits, not a tie)
// shares: Decimal::from_string, the operator / and div_ctx (the code under test)
test "decimal division rounds once near a manufactured midpoint" {
  let a = Decimal::from_string("15", precision=5).unwrap()
  let b = Decimal::from_string("83294", precision=5).unwrap()
  inspect(a / b, content="0.00018009")
  inspect(
    a.div_ctx(b, DecimalContext::new(precision=5)).0,
    content="0.00018009",
  )
}

///|
// oracle: S
// source: the operator / against div_ctx with a default-rounding context of the same precision, two entry points of one function; no expected value is written out. The block `decimal division rounds once near a manufactured midpoint` of this file pins the value 0.00018009 for the first pair at precision 5 (written out)
// shares: Decimal::from_string, Decimal::div and Decimal::div_ctx (the code under test on both sides)
test "decimal division keeps the context-free and contextual paths equal" {
  let cases = [
    ("15", "83294"),
    ("1", "2222"),
    ("1", "3"),
    ("2", "7"),
    ("10", "7"),
    ("1", "9801"),
    ("355", "113"),
    ("1", "17"),
  ]
  for pair in cases {
    let (left, right) = pair
    for precision in [1, 2, 5, 7, 16] {
      let a = Decimal::from_string(left, precision~).unwrap()
      let b = Decimal::from_string(right, precision~).unwrap()
      let operator = a / b
      let contextual = a.div_ctx(b, DecimalContext::new(precision~)).0
      assert_eq(operator, contextual)
    }
  }
}

///|
// oracle: B
// source: At p=2, Emax=6, Etiny=-6 the magnitude in grid units is
//   10^6 / b. The two neighbours of 4.5 satisfy
//   9 * 222222 = 1999998 < 2000000 < 2000007 = 9 * 222223.
//   Also 3 * 333333 = 999999 < 1000000 < 4 * 333333.
//   All three quotients are inexact and tiny before and after rounding.
// shares: Decimal::from_string and DecimalContext::new build inputs.
//   The five route checks only verify coverage. The expected coefficients,
//   exponents and flags are independent of div_ctx and of all five routes.
// primitives: integer comparisons and the sign rule for directed rounding
test "an inexact subnormal quotient keeps the side of a midpoint or grid point" {
  let nearest = DecimalContext::new(precision=2, e_max=6)
  let ceiling = nearest.with_rounding(DecimalRoundingMode::RoundTowardPositive)
  let floor = nearest.with_rounding(DecimalRoundingMode::RoundTowardNegative)
  let expected = { ..DecimalFlags::new(), inexact: true, underflow: true, }
  for
    row in [
      ("222222", nearest, "5", "5"),
      ("222223", nearest, "4", "4"),
      ("333333", ceiling, "4", "3"),
      ("333333", floor, "3", "4"),
    ] {
    let (denominator, ctx, positive, negative) = row
    let b = Decimal::from_string(denominator).unwrap()
    for minus in [false, true] {
      let a = Decimal::from_string(if minus { "-1" } else { "1" }).unwrap()
      assert_true(decimal_div_plain(a, b, ctx) is None)
      assert_true(division_beyond_exponent_range(a, b, ctx) is None)
      assert_true(exact_division_by_power_of_ten_result(a, b, ctx) is None)
      assert_true(exact_decimal_division_result(a, b, ctx) is None)
      assert_true(bounded_inexact_decimal_division_result(a, b, ctx) is None)
      let (v, flags) = a.div_ctx(b, ctx)
      assert_true(v.is_finite() && v.is_sign_minus() == minus)
      assert_eq(v.precision(), 2)
      assert_eq(v.exponent10(), -6)
      let digit = if minus { negative } else { positive }
      assert_eq(v.coefficient().to_string(), digit)
      assert_true(flags == expected)
    }
  }
}
