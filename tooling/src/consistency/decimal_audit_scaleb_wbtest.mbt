///|
// oracle: A
// source: Python decimal (libmpdec), Context(prec=73741825, Emax=999999999,
//   Emin=-999999998, clamp=1, traps=[]).scaleb, evaluated on the pairs below.
//   2 * (Emax + p) = 2147483648. The exponents add to 3 and -2, so no
//   padding or rounding is needed, even with this precision.
// shares: Decimal::from_string for operands, to_string for observations in each package
test "decimal scaleb accepts both signs at a count limit above Int32" {
  let ieee = @decimal.DecimalContext::new(
    precision=73_741_825,
    e_max=999_999_999,
  )
  let gda = @decimal_gda.GdaContext::new(
    precision=73_741_825,
    e_max=999_999_999,
    e_min=-999_999_998,
    clamp=true,
  )
  for
    row in [
      ("1E-2147483645", "2147483648", "1E+3"),
      ("1E+2147483646", "-2147483648", "0.01"),
    ] {
    let (x, n, expected) = row
    let (actual, flags) = @decimal.Decimal::from_string(x)
      .unwrap()
      .scaleb_ctx(@decimal.Decimal::from_string(n).unwrap(), ieee)
    assert_eq(actual.to_string(), expected)
    assert_true(flags == @decimal.DecimalFlags::new())
    let scaled = @decimal_gda.scaleb(
      @decimal_gda.Decimal::from_string(x).unwrap(),
      @decimal_gda.Decimal::from_string(n).unwrap(),
      gda,
    )
    assert_eq(scaled.value().to_string(), expected)
    assert_true(scaled.raised() == @decimal_gda.GdaFlags::new())
  }
  for n in ["2147483649", "-2147483649"] {
    let (actual, flags) = @decimal.Decimal::one().scaleb_ctx(
      @decimal.Decimal::from_string(n).unwrap(),
      ieee,
    )
    assert_true(actual.is_nan() && flags.invalid_operation())
    let scaled = @decimal_gda.scaleb(
      @decimal_gda.Decimal::one(),
      @decimal_gda.Decimal::from_string(n).unwrap(),
      gda,
    )
    assert_true(scaled.value().is_nan() && scaled.raised().invalid_operation())
  }
}

///|
// oracle: A
// source: Python decimal (libmpdec), Context(prec=3, Emax=2, Emin=-1,
//   clamp=1, traps=[]).scaleb. Invalid counts give NaN with InvalidOperation
//   on either infinity. An exponent-zero count of 10 is valid.
// shares: Decimal::from_string for operands, to_string for observations in each package
test "decimal scaleb validates the count even for infinity" {
  let ieee = @decimal.DecimalContext::new(precision=3, e_max=2)
  let gda = @decimal_gda.GdaContext::new(
    precision=3,
    e_min=-1,
    e_max=2,
    clamp=true,
  )
  for x in ["inf", "-inf"] {
    let a = @decimal.Decimal::from_string(x).unwrap()
    let b = @decimal_gda.Decimal::from_string(x).unwrap()
    for n in ["1.0", "11", "1E+1", "1.1", "10"] {
      let (actual, flags) = a.scaleb_ctx(
        @decimal.Decimal::from_string(n).unwrap(),
        ieee,
      )
      let scaled = @decimal_gda.scaleb(
        b,
        @decimal_gda.Decimal::from_string(n).unwrap(),
        gda,
      )
      if n == "10" {
        assert_eq(actual.to_string(), x)
        assert_true(flags == @decimal.DecimalFlags::new())
        assert_eq(scaled.value().to_string(), x)
        assert_true(scaled.raised() == @decimal_gda.GdaFlags::new())
      } else {
        assert_true(actual.is_nan() && flags.invalid_operation())
        assert_true(
          scaled.value().is_nan() && scaled.raised().invalid_operation(),
        )
      }
    }
  }
}
