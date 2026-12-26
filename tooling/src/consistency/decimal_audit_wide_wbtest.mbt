///|
// oracle: A
// source: Exact arithmetic. 1 / 2^64 = 5^64 * 10^-64, and 1.00 / 2
//   retains the dividend's exponent. The preferred exponent of a square
//   root is floor(q / 2), including q = -1 for 10E-1.
// shares: Decimal::from_string supplies the operands, to_string prints the results
test "wide decimal contexts keep compact exact quotients and roots" {
  let d = (s : String) => @decimal.Decimal::from_string(s).unwrap()
  let g = (s : String) => @decimal_gda.Decimal::from_string(s).unwrap()
  for p in [127, 128, 512, 10000] {
    let ieee = @decimal.DecimalContext::new(precision=p, e_max=999_999_999)
    let gda = @decimal_gda.GdaContext::new(precision=p)
    for
      row in [
        ("1", "4", "0.25"),
        ("1.00", "2", "0.50"),
        ("-10", "6.25", "-1.6"),
        (
          "1", "18446744073709551616", "5.42101086242752217003726400434970855712890625E-20",
        ),
      ] {
      let (x, y, expected) = row
      let (value, flags) = d(x).div_ctx(d(y), ieee)
      assert_eq(value.to_string(), expected)
      assert_true(flags == @decimal.DecimalFlags::new())
      let result = @decimal_gda.divide(g(x), g(y), gda)
      assert_eq(result.value().to_string(), expected)
      assert_true(result.raised() == @decimal_gda.GdaFlags::new())
    }
    for row in [("4", "2"), ("4.0000", "2.00"), ("10E-1", "1.0")] {
      let (x, expected) = row
      let result = @decimal_gda.sqrt(g(x), gda)
      assert_eq(result.value().to_string(), expected)
      assert_true(result.raised() == @decimal_gda.GdaFlags::new())
    }
  }
}

///|
// oracle: A
// source: The adjusted exponents of sqrt(2 * 10^2000000000) and
//   10^1000000001 / 3 are both 1000000000, above Emax = 999999999.
//   With Emin = -999999998 and p = 10000, Etiny = -1000009997.
//   The positive quotient 10^-1000010000 / 3 rounds to zero there.
// shares: Decimal::from_string reads the inputs, to_string prints the results
test "decimal division and square root decide distant exponents before scaling" {
  let d = (s : String) => @decimal.Decimal::from_string(s).unwrap()
  let g = (s : String) => @decimal_gda.Decimal::from_string(s).unwrap()
  let ieee = @decimal.DecimalContext::new(precision=10000, e_max=999_999_999)
  let gda = @decimal_gda.GdaContext::new(
    precision=10000,
    e_min=-999_999_998,
    e_max=999_999_999,
  )
  for
    result in [
      d("2E+2000000000").sqrt_ctx(ieee),
      d("1E+1000000001").div_ctx(d("3"), ieee),
    ] {
    assert_eq(result.0.to_string(), "inf")
    assert_true(result.1.overflow() && result.1.inexact())
  }
  for
    result in [
      @decimal_gda.sqrt(g("2E+2000000000"), gda),
      @decimal_gda.divide(g("1E+1000000001"), g("3"), gda),
    ] {
    assert_eq(result.value().to_string(), "inf")
    let flags = result.raised()
    assert_true(flags.overflow() && flags.inexact() && flags.rounded())
  }
  let (value, flags) = d("1E-1000010000").div_ctx(d("3"), ieee)
  assert_eq(value.to_string(), "0E-1000009997")
  assert_true(flags.inexact() && flags.underflow())
  let result = @decimal_gda.divide(g("1E-1000010000"), g("3"), gda)
  assert_eq(result.value().to_string(), "0E-1000009997")
  let flags = result.raised()
  assert_true(
    flags.inexact() &&
    flags.underflow() &&
    flags.rounded() &&
    flags.subnormal() &&
    flags.clamped(),
  )
}
