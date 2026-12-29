///|
/// The flags of an inexact quotient come from rounding the quotient itself,
/// not from looking at the delivered value: a tiny quotient that rounds up to
/// 10^e_min is no longer subnormal, but it was tiny and underflows (IEEE
/// 754-2019 7.5), and a quotient that rounds to zero below Etiny is clamped.
/// Expected values from Python `decimal` where it applies.
// oracle: A
// source: Python decimal (CPython, libmpdec) on the four quotients with the contexts of the test (decimal32; precision 1 emax 24 rounding down; precision 3 emax 6): values 1.000000E-95, 0E-23, 0E-101, 0E-7 with Inexact and Underflow, re-run for this declaration; the tininess before rounding of IEEE 754-2019 7.5 agrees for these rows
// shares: Decimal::from_string, div_ctx and DecimalFlags (the code under test)
test "division reports the underflow flags of the quotient" {
  let d = fn(s : String) { Decimal::from_string(s).unwrap() }
  // Tiny under both rules: 9.99999899...E-96 rounds to 9.999999E-96 at p = 7.
  let (v1, f1) = d("9.999998E-96").div_ctx(
    d("0.9999999"),
    DecimalContext::decimal32(),
  )
  assert_eq(v1.to_string(), "1.000000E-95")
  assert_true(f1.underflow && f1.inexact)
  // Precision 1: the quotient 2.2E-42 rounds down to zero at Etiny = -23.
  let p1 = DecimalContext::new(precision=1, e_max=24).with_round(Down)
  let (v2, f2) = d("-2E-23").div_ctx(d("-9E+18"), p1)
  assert_eq(v2.to_string(), "0E-23")
  assert_true(f2.underflow && f2.inexact)
  // A subnormal quotient that rounds to zero is clamped, as in mul_ctx.
  let (v3, f3) = d("1E-101").div_ctx(d("3"), DecimalContext::decimal32())
  assert_eq(v3.to_string(), "0E-101")
  assert_true(f3.underflow && f3.inexact)
  let p3 = DecimalContext::new(precision=3, e_max=6)
  let (v4, f4) = d("4.39E-7").div_ctx(d("440"), p3)
  assert_eq(v4.to_string(), "0E-7")
  assert_true(f4.underflow)
}

///|
// oracle: B
// source: At precision 2, Emin=1-Emax and Etiny=-Emax. All input
//   encodings give a quotient of magnitude n/100 in units of 10^Etiny.
//   The least normal is 10 such units. The largest rounded coefficient
//   in the table is 12, so both sides of the normal boundary use the
//   same grid. Test tininess on n before rounding and the label on the
//   delivered result, including a carry to the least normal and zero.
// shares: Decimal::from_string and DecimalContext::new build the inputs.
//   No decimal division, normalization or classification supplies the
//   expected sign, coefficient, exponent, precision or flags.
// primitives: integer quotient and remainder by 100, parity, comparison
test "power of ten division rounds once and labels every result with the context precision" {
  let modes : Array[DecimalRoundingMode] = [
    RoundTiesToEven,
    RoundTiesToAway,
    RoundTowardZero,
    RoundTowardPositive,
    RoundTowardNegative,
  ]
  for (limit, unit) in [(6, -6), (999999999, -999999999)] {
    for
      n in [
        49, 50, 51, 99, 100, 101, 125, 149, 150, 151, 249, 250, 251, 899, 900, 949,
        950, 951, 999, 1000, 1001, 1049, 1050, 1051, 1150,
      ] {
      let lo = n / 100
      let r = n % 100
      let expected = {
        ..DecimalFlags::new(),
        inexact: r != 0,
        underflow: r != 0 && n < 1000,
      }
      for
        row in [
          ("1", unit - 2, false),
          ("-10", unit - 1, true),
          ("1E-2", unit - 4, false),
          ("-1.00", unit - 2, true),
        ] {
        let (denominator, e, flip) = row
        let b = Decimal::from_string(denominator).unwrap()
        for minus in [false, true] {
          let sign = if minus { "-" } else { "" }
          let a = Decimal::from_string(
            sign + n.to_string() + "E" + e.to_string(),
          ).unwrap()
          let negative = minus != flip
          for mode in modes {
            let ctx = DecimalContext::new(
              precision=2,
              e_max=limit,
              rounding=mode,
            )
            let step = match mode {
              RoundTiesToEven => r > 50 || (r == 50 && lo % 2 == 1)
              RoundTiesToAway => r >= 50
              RoundTowardZero => false
              RoundTowardPositive => r != 0 && !negative
              RoundTowardNegative => r != 0 && negative
            }
            let digit = lo + (if step { 1 } else { 0 })
            let (v, flags) = a.div_ctx(b, ctx)
            assert_true(v.is_finite() && v.is_sign_minus() == negative)
            assert_eq(v.coefficient().to_string(), digit.to_string())
            assert_eq(v.exponent10(), unit)
            assert_eq(v.precision(), 2)
            assert_eq(v.is_normal(ctx), digit >= 10)
            assert_true(flags == expected)
          }
        }
      }
    }
  }
}
