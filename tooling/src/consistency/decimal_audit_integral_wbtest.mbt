///|
// oracle: A
// source: CPython decimal.Context(prec=3, Emax=2, Emin=-1, traps=[]),
//   to_integral_exact and to_integral_value. GDA 1.70 p.39 keeps integers
//   unchanged and rounds fractions at operand precision, including a carry.
//   Clamping has no effect on these rows at their working precision.
// shares: Decimal::from_string for operands, to_string for observations in each package
test "decimal integral rounding keeps integers beyond the context exponent range" {
  let ieee = @decimal.DecimalContext::new(precision=3, e_max=2)
  for
    row in [
      ("1E+3", "1E+3", false, false),
      ("-9E+2147483646", "-9E+2147483646", false, false),
      ("999.1", "999", true, true),
      ("-999.5", "-1000", true, true),
      ("12345.0", "12345", false, true),
      ("0.00000123", "0", true, true),
      ("-0.00000000", "-0", false, false),
    ] {
    let (text, expected, inexact, rounded) = row
    let x = @decimal.Decimal::from_string(text).unwrap()
    let (exact, flags) = x.to_integral_exact_ctx(ieee)
    let (quiet, quiet_flags) = x.to_integral_value_ctx(ieee)
    assert_eq(exact.to_string(), expected)
    assert_eq(flags.inexact(), inexact)
    assert_false(
      flags.invalid_operation() || flags.overflow() || flags.underflow(),
    )
    assert_eq(quiet.to_string(), expected)
    assert_true(quiet_flags == @decimal.DecimalFlags::new())
    let y = @decimal_gda.Decimal::from_string(text).unwrap()
    for clamp in [false, true] {
      let ctx = @decimal_gda.GdaContext::new(
        precision=3,
        e_max=2,
        e_min=-1,
        clamp~,
      )
      let exact = @decimal_gda.round_to_integral_exact(y, ctx)
      let quiet = @decimal_gda.round_to_integral_value(y, ctx)
      assert_eq(exact.value().to_string(), expected)
      let flags = exact.raised()
      assert_eq(flags.inexact(), inexact)
      assert_eq(flags.rounded(), rounded)
      assert_false(
        flags.invalid_operation() ||
        flags.overflow() ||
        flags.underflow() ||
        flags.clamped(),
      )
      assert_eq(quiet.value().to_string(), expected)
      assert_true(quiet.raised() == @decimal_gda.GdaFlags::new())
    }
  }
}

///|
// oracle: A
// source: GDA decTest ddintx074 requires a clamped representation of
//   1.23E+384 in decimal64. Etop = 384 - 16 + 1 = 369. The decimal32
//   analogue has Etop = 90. Both folds preserve the exact integer.
// shares: Decimal::from_string for inputs and to_string for observations in each package
test "decimal integral rounding still folds representable integers" {
  let x = @decimal.Decimal::from_string("1.23E+96").unwrap()
  let (value, flags) = x.to_integral_value_ctx(
    @decimal.DecimalContext::decimal32(),
  )
  assert_eq(value.to_string(), "1.230000E+96")
  assert_true(flags == @decimal.DecimalFlags::new())
  let y = @decimal_gda.Decimal::from_string("1.23E+384").unwrap()
  let ctx = @decimal_gda.GdaContext::decimal64()
  for
    result in [
      @decimal_gda.round_to_integral_exact(y, ctx),
      @decimal_gda.round_to_integral_value(y, ctx),
    ] {
    assert_eq(result.value().to_string(), "1.230000000000000E+384")
    assert_true(result.raised().clamped())
    assert_false(result.raised().rounded() || result.raised().inexact())
  }
}

///|
// oracle: A
// source: At p = 4 and Emax = 2 the exponent ceiling is -1. 999.1 rounds
//   to 999 and can be encoded as 999.0, with the GDA Clamped condition
//   as in ddintx074. A carry from 999.9 makes 1000 unrepresentable at
//   that exponent, so the GDA 1.70 p.39 integer result is retained.
// shares: Decimal::from_string for inputs and to_string for observations in each package
test "decimal integral rounding respects a negative exponent ceiling" {
  let ieee = @decimal.DecimalContext::new(precision=4, e_max=2)
  let gda = @decimal_gda.GdaContext::new(
    precision=4,
    e_min=-1,
    e_max=2,
    clamp=true,
  )
  for row in [("999.1", "999.0", true), ("999.9", "1000", false)] {
    let (text, expected, clamped) = row
    let x = @decimal.Decimal::from_string(text).unwrap()
    let (value, flags) = x.to_integral_value_ctx(ieee)
    assert_eq(value.to_string(), expected)
    assert_true(flags == @decimal.DecimalFlags::new())
    let y = @decimal_gda.Decimal::from_string(text).unwrap()
    let result = @decimal_gda.round_to_integral_value(y, gda)
    assert_eq(result.value().to_string(), expected)
    assert_eq(result.raised().clamped(), clamped)
    assert_false(result.raised().rounded() || result.raised().inexact())
  }
}
