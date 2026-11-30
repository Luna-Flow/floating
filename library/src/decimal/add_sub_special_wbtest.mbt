///|
// oracle: A
// source: CPython decimal (libmpdec, Context(prec=7, Emin=-95, Emax=96)): sNaN + 1 is NaN with InvalidOperation; inf + 1 is Infinity; 1 - inf is -Infinity; inf - inf is NaN with InvalidOperation; -inf + inf is NaN with InvalidOperation. The sign of the NaN operand is read from the standard (a quiet NaN keeps the sign of the first NaN operand, 6.2)
// shares: Decimal::from_string, DecimalContext::new, add_ctx, sub_ctx (the code under test) build the inputs and read the result
test "add and subtract: the NaN and infinity classes" {
  let ctx = DecimalContext::new(precision=7)
  let d = fn(s : String) { Decimal::from_string(s).unwrap() }
  let (v, f) = d("sNaN").add_ctx(d("1"), ctx)
  assert_true(v.is_nan() && !v.is_signaling_nan() && f.invalid_operation())
  let (v, f) = d("1").sub_ctx(d("sNaN"), ctx)
  assert_true(v.is_nan() && !v.is_signaling_nan() && f.invalid_operation())
  let (v, f) = d("NaN").sub_ctx(d("1"), ctx)
  assert_true(v.is_nan() && !f.invalid_operation())
  let (v, f) = d("Infinity").add_ctx(d("1"), ctx)
  assert_eq(v.to_string(), "inf")
  assert_true(!f.inexact() && !f.invalid_operation())
  let (v, _) = d("1").sub_ctx(d("Infinity"), ctx)
  assert_eq(v.to_string(), "-inf")
  let (v, f) = d("Infinity").sub_ctx(d("Infinity"), ctx)
  assert_true(v.is_nan() && f.invalid_operation())
  let (v, f) = d("-Infinity").add_ctx(d("Infinity"), ctx)
  assert_true(v.is_nan() && f.invalid_operation())
  let (v, f) = d("Infinity").add_ctx(d("Infinity"), ctx)
  assert_eq(v.to_string(), "inf")
  assert_true(!f.invalid_operation())
}

///|
// oracle: A
// source: CPython decimal (libmpdec, Context(prec=100, Emin=-1000000, Emax=1000000), an exact sum for these operands): -0E+3 + 0E-2 is 0.00 (both zero, preferred exponent -2, the zero keeps the sign only if both are negative); 1E+30 + 1E-40 is the exact 41-digit sum. Precision 0 (unlimited) is not available in CPython; the exact sums are the unlimited-precision results
// shares: DecimalContext::raw, Decimal::from_string_ctx, to_string, add_ctx (the code under test) build the inputs and read the result
test "add: unlimited precision, two zeros and an exact sum" {
  let wide = DecimalContext::raw(
    4000, decimal_value_e_tiny, decimal_value_e_max,
  )
  let p0 = DecimalContext::raw(0, -1000000, 1000000)
  let d = fn(s : String) { Decimal::from_string_ctx(s, wide).0 }
  assert_eq(d("-0E+3").add_ctx(d("0E-2"), p0).0.to_string(), "0.00")
  assert_eq(
    d("1E+30").add_ctx(d("1E-40"), p0).0.to_string(),
    "1000000000000000000000000000000.0000000000000000000000000000000000000001",
  )
}

///|
// oracle: S
// source: the documented limit of issue 446 (plain_add_exponent_gap_issue446_wbtest.mbt): an exact sum that needs more than 2,000,000,000 padding digits is a NaN with `not_computed`; precision 0 is the only context that reaches it, and CPython has no precision 0, so the block states the limit and declares no independent value
// shares: DecimalContext::raw, Decimal::from_string_ctx and add_ctx (the code under test)
test "add: unlimited precision with an exponent gap above 2e9 is not computed" {
  let wide = DecimalContext::raw(
    4000, decimal_value_e_tiny, decimal_value_e_max,
  )
  let p0 = DecimalContext::raw(0, -2147483645, 2147483646)
  let a = Decimal::from_string_ctx("6456E36", wide).0
  let b = Decimal::from_string_ctx("99E-2099999962", wide).0
  let (v, f) = a.add_ctx(b, p0)
  assert_true(v.is_nan() && f.not_computed())
}

///|
// oracle: S
// source: pins the existing behaviour of a documented deviation, and a later fix may change it: GDA 1.70 add and the cohort rule of IEEE 754-2019 give an exact sum the smaller of the two exponents as its preferred exponent, so `0E-5 + 123` would be `123.00000`; the one-zero arm at unlimited precision (internal contexts only, public contexts have `p >= 1`) has always returned the nonzero operand as it is: the nonzero operand is the sum with its own exponent (`0E-5 + 123` is `123`, where CPython at a large precision gives `123.00000`; the question whether it should move to the preferred exponent is open and not decided by this block); no independent value is declared
// shares: DecimalContext::raw, Decimal::from_string_ctx, to_string and add_ctx, sub_ctx (the code under test)
test "add: unlimited precision, one zero operand returns the other operand as it is" {
  let wide = DecimalContext::raw(
    4000, decimal_value_e_tiny, decimal_value_e_max,
  )
  let p0 = DecimalContext::raw(0, -1000000, 1000000)
  let d = fn(s : String) { Decimal::from_string_ctx(s, wide).0 }
  assert_eq(d("0E-5").add_ctx(d("123"), p0).0.to_string(), "123")
  assert_eq(d("123").add_ctx(d("0E-5"), p0).0.to_string(), "123")
  assert_eq(d("0E+3").add_ctx(d("-1.5E+2"), p0).0.to_string(), "-1.5E+2")
  assert_eq(d("0E-5").sub_ctx(d("123"), p0).0.to_string(), "-123")
}
