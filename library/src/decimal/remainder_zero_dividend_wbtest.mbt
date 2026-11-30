///|
/// The quotient of a zero dividend is zero whatever the exponents, so the
/// remainder is the zero dividend, not an invalid operation.

///|
// oracle: A
// source: written out from IEEE Std 754-2019 5.3.1: the quotient of a zero dividend is zero, so the remainder is the zero dividend with its sign, at the smaller of the two exponents (0E+10 rem 3 is 0, -0E+10 rem 3 is -0, 0E+10 rem -3E-5 is 0.00000, 0.000 rem 7E+20 is 0.000, 0E-10 rem 3 is 0E-10), no flag
// shares: Decimal::from_string reads the operands; remainder_ctx is the code under test; DecimalContext::decimal32 builds the context; to_string and the flags equality read the result
test "remainder accepts a zero dividend" {
  let context = DecimalContext::decimal32()
  let cases = [
    ("0E+10", "3", "0"),
    ("-0E+10", "3", "-0"),
    ("0E+10", "-3E-5", "0.00000"),
    ("0.000", "7E+20", "0.000"),
    ("0E-10", "3", "0E-10"),
  ]
  for entry in cases {
    let (left, right, remainder) = entry
    let x = Decimal::from_string(left).unwrap()
    let y = Decimal::from_string(right).unwrap()
    let (n, n_flags) = x.remainder_ctx(y, context)
    assert_eq(n.to_string(), remainder)
    assert_true(n_flags == DecimalFlags::new())
  }
}

///|
/// A finite dividend over an infinite divisor is the dividend itself (IEEE
/// 754-2019 5.3.1), at the exponent the format allows.

///|
// oracle: A
// source: written out from IEEE Std 754-2019 5.3.1: a finite dividend over an infinite divisor is the dividend itself (1, -1 by +-Inf), no flag
// shares: Decimal::from_string reads the operands; remainder_ctx is the code under test; DecimalContext::new builds the context; to_string and the flags equality read the result
test "remainder of a finite value by an infinity is the value" {
  let ctx = DecimalContext::new(precision=9, e_max=8)
  let cases = [
    ("1", "Inf", "1"),
    ("-1", "Inf", "-1"),
    ("1", "-Inf", "1"),
    ("-1", "-Inf", "-1"),
  ]
  for entry in cases {
    let (left, right, expected) = entry
    let x = Decimal::from_string(left).unwrap()
    let y = Decimal::from_string(right).unwrap()
    let (r, flags) = x.remainder_ctx(y, ctx)
    assert_eq(r.to_string(), expected)
    assert_true(flags == DecimalFlags::new())
  }
}

///|
/// A zero dividend gives the zero remainder at once, whatever the exponent of
/// the divisor: the result is built from the two exponents, not from a quotient
/// scaled by the exponent difference.

///|
// oracle: A
// source: written out from IEEE Std 754-2019 5.3.1 (remainder): r = x - y * n with n the integer nearest x / y, so for x = 0 the remainder is exactly 0 and, "if r = 0, its sign shall be that of x", with the preferred exponent min(Q(x), Q(y)) clamped into the exponent range of the format: decimal32 has p = 7 and emax = 96, so exponents from -101 to 90 (0 rem 1E+1999999998 is 0, 0E-5 rem it is 0.00000, 0E+95 rem it is 0E+90, 0E-200 rem it is 0E-101, -0 keeps its sign); the divisors of exponent 1999999998 and 999999999 exhaust memory when the quotient is scaled (issue 937), so the test cannot pass unless the zero dividend skips the general route
// shares: Decimal::from_string reads the operands; remainder_ctx is the code under test; DecimalContext::decimal32 builds the context; to_string and the flags equality read the result
test "remainder of a zero dividend by a divisor of huge exponent" {
  let context = DecimalContext::decimal32()
  let cases = [
    ("0", "1E+1999999998", "0"),
    ("0", "-1E+1999999998", "0"),
    ("-0", "1E+1999999998", "-0"),
    ("-0", "-12345E+999999999", "-0"),
    ("0E-5", "1E+1999999998", "0.00000"),
    ("0E+5", "7E+300000000", "0E+5"),
    ("0E+95", "1E+999999999", "0E+90"),
    ("0E-200", "1E+1999999998", "0E-101"),
    ("0", "7E-10", "0E-10"),
    ("0", "1E+90", "0"),
  ]
  for entry in cases {
    let (left, right, remainder) = entry
    let x = Decimal::from_string(left).unwrap()
    let y = Decimal::from_string(right).unwrap()
    let (r, flags) = x.remainder_ctx(y, context)
    assert_eq(r.to_string(), remainder)
    assert_true(flags == DecimalFlags::new())
  }
}

///|
/// The same under a narrow context: the exponent of the zero is clamped into
/// the exponent range of the context.

///|
// oracle: A
// source: written out from IEEE Std 754-2019 5.3.1 (the remainder of a zero is that zero with the sign of x and the preferred exponent min(Q(x), Q(y))) and 3.3 (a format with p digits and emax has exponents from emin - p + 1 to emax - p + 1): at p = 9 and emax = 1 (emin = 0) the exponents run from -8 to -7, so 0E+5 rem 1E+1999999998 is 0E-7 and -0 rem 1E-10 is -0E-8; at p = 1 and emax = 1 they run from 0 to 1
// shares: Decimal::from_string reads the operands; remainder_ctx is the code under test; DecimalContext::new builds the context; to_string and the flags equality read the result
test "remainder of a zero dividend clamps the exponent of the zero" {
  let wide = DecimalContext::new(precision=9, e_max=1)
  let cases = [
    ("0E+5", "1E+1999999998", "0E-7"),
    ("0", "1E+1999999998", "0E-7"),
    ("-0", "1E-10", "-0E-8"),
    ("-0E-3", "1E+999999999", "-0E-7"),
  ]
  for entry in cases {
    let (left, right, remainder) = entry
    let x = Decimal::from_string(left).unwrap()
    let y = Decimal::from_string(right).unwrap()
    let (r, flags) = x.remainder_ctx(y, wide)
    assert_eq(r.to_string(), remainder)
    assert_true(flags == DecimalFlags::new())
  }
  let one_digit = DecimalContext::new(precision=1, e_max=1)
  let (r, flags) = Decimal::from_string("0E-4")
    .unwrap()
    .remainder_ctx(Decimal::from_string("1E+1999999998").unwrap(), one_digit)
  assert_eq(r.to_string(), "0")
  assert_true(flags == DecimalFlags::new())
}

///|
/// NaN and infinite operands over a divisor of huge exponent are decided by
/// their own rules before any remainder is formed.

///|
// oracle: A
// source: written out from IEEE Std 754-2019 5.3.1 and 6.2 (a quiet NaN operand gives a quiet NaN without a flag, a signaling NaN gives a quiet NaN and invalid, an infinite dividend gives invalid, remainder(x, inf) is x for finite x): 0 rem Inf is 0, NaN rem 1E+1999999998 is NaN, sNaN rem it is NaN with invalid, Inf rem it is NaN with invalid
// shares: Decimal::from_string reads the operands; remainder_ctx is the code under test; DecimalContext::decimal32 builds the context; to_string and the flag reads show the result
test "remainder keeps the special value rules over a divisor of huge exponent" {
  let context = DecimalContext::decimal32()
  let huge = Decimal::from_string("1E+1999999998").unwrap()
  let (r, flags) = Decimal::from_string("NaN")
    .unwrap()
    .remainder_ctx(huge, context)
  assert_eq(r.to_string(), "nan")
  assert_false(flags.invalid_operation())
  let (r, flags) = Decimal::from_string("sNaN")
    .unwrap()
    .remainder_ctx(huge, context)
  assert_eq(r.to_string(), "nan")
  assert_true(flags.invalid_operation())
  let (r, flags) = Decimal::from_string("Inf")
    .unwrap()
    .remainder_ctx(huge, context)
  assert_eq(r.to_string(), "nan")
  assert_true(flags.invalid_operation())
  let (r, flags) = Decimal::from_string("0")
    .unwrap()
    .remainder_ctx(Decimal::from_string("Inf").unwrap(), context)
  assert_eq(r.to_string(), "0")
  assert_true(flags == DecimalFlags::new())
}
