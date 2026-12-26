///|
// oracle: A
// source: Written out as x = q * 10^k + r. Truncation takes q and r.
//   Rounding q to nearest uses its parity at r = 10^k / 2, and the
//   sign of the remainder reverses when the quotient is incremented.
// shares: Decimal::from_string reads operands and to_string prints the results in each package
test "decimal division by powers of ten keeps the low digits and quotient parity" {
  let ieee = @decimal.DecimalContext::new(precision=64)
  let gda = @decimal_gda.GdaContext::new(precision=64, rounding=Up)
  for
    row in [
      (
        "1250000000000000000000", "1E+20", "12", "50000000000000000000", "50000000000000000000",
      ),
      (
        "1350000000000000000000", "1E+20", "13", "50000000000000000000", "-50000000000000000000",
      ),
      (
        "-1350000000000000000000", "-1.00E+20", "13", "-50000000000000000000", "50000000000000000000",
      ),
      (
        "1250000000000000000001", "-1E+20", "-12", "50000000000000000001", "-49999999999999999999",
      ),
      ("-1300000000000000000000", "1E+20", "-13", "-0", "-0"),
      (
        "1350000000000000000000000000000000000000", "1E+38", "13", "50000000000000000000000000000000000000",
        "-50000000000000000000000000000000000000",
      ),
    ] {
    let (x, y, q, r, near) = row
    let a = @decimal_gda.Decimal::from_string(x, precision=64).unwrap()
    let b = @decimal_gda.Decimal::from_string(y).unwrap()
    for
      pair in [
        (@decimal_gda.divide_integer(a, b, gda), q),
        (@decimal_gda.remainder(a, b, gda), r),
        (@decimal_gda.remainder_near(a, b, gda), near),
      ] {
      let (outcome, expected) = pair
      assert_eq(outcome.value().to_string(), expected)
      assert_true(outcome.raised() == @decimal_gda.GdaFlags::new())
    }
    let (result, flags) = @decimal.Decimal::from_string(x, precision=64)
      .unwrap()
      .remainder_ctx(@decimal.Decimal::from_string(y).unwrap(), ieee)
    assert_eq(result.to_string(), near)
    assert_true(flags == @decimal.DecimalFlags::new())
  }
}

///|
// oracle: A
// source: 999.5 has integer part 999 but ties to the even integer 1000.
//   At precision 3 the latter has too many digits for GDA remainder-near
//   (DivisionImpossible). The IEEE remainder is exactly -0.5.
// shares: Decimal::from_string reads operands and to_string prints the results in each package
test "a carry in the nearest quotient can exceed the GDA precision" {
  let gda = @decimal_gda.GdaContext::new(precision=3, rounding=Down)
  let x = @decimal_gda.Decimal::from_string("999.5").unwrap()
  let y = @decimal_gda.Decimal::one()
  assert_eq(@decimal_gda.divide_integer(x, y, gda).value().to_string(), "999")
  assert_eq(@decimal_gda.remainder(x, y, gda).value().to_string(), "0.5")
  let near = @decimal_gda.remainder_near(x, y, gda)
  assert_true(near.value().is_nan() && near.raised().division_impossible())
  let ieee = @decimal.DecimalContext::new(precision=3)
  let (value, flags) = @decimal.Decimal::from_string("999.5")
    .unwrap()
    .remainder_ctx(@decimal.Decimal::one(), ieee)
  assert_eq(value.to_string(), "-0.5")
  assert_true(flags == @decimal.DecimalFlags::new())
}
