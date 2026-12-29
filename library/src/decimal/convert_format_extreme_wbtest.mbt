///|
fn check_extreme_binary_conversion(
  exponent : Int32,
  near : String,
  away : String,
  quantum : Int32,
  tiny : Bool,
) -> Unit raise {
  for negative in [false, true] {
    let x = @binary.Binary::make(
      @binary.BinCoeff::one(),
      exponent,
      53,
      negative~,
    )
    for
      rounding in [
        DecimalRoundingMode::RoundTiesToEven,
        RoundTiesToAway,
        RoundTowardZero,
        RoundTowardPositive,
        RoundTowardNegative,
      ] {
      let ctx = DecimalContext::new(precision=2, e_max=301_029_996, rounding~)
      let (value, flags) = Decimal::from_binary_ctx(x, ctx)
      let grows = match rounding {
        RoundTowardPositive => !negative
        RoundTowardNegative => negative
        _ => false
      }
      assert_true(value.is_finite())
      assert_eq(value.precision(), 2)
      assert_eq(value.is_sign_minus(), negative)
      assert_eq(
        value.coefficient().to_string(),
        if grows {
          away
        } else {
          near
        },
      )
      assert_eq(value.exponent10(), quantum)
      assert_true(flags.inexact() && !flags.overflow() && !flags.has_error())
      assert_eq(flags.underflow(), tiny)
    }
  }
}

///|
// oracle: A
// source: For z in (0,1), bound log((1+z)/(1-z)) by 16 terms of
//   2*atanh(z) and a tail below 2*z^33/(33*(1-z^2)). With z equal to
//   1/3, 1/9, 61/861 and 31/431 this gives 4.61 < u < 4.62 for
//   u = 2^1000000000 / 10^301029995, using log(10)=3*log(2)+log(5/4).
// shares: Binary::make builds the input. Decimal observers read the
//   coefficient, sign, exponent and precision without formatting the value.
test "binary to decimal retains the leading digits near a large e_max" {
  check_extreme_binary_conversion(1_000_000_000, "46", "47", 301_029_994, false)
}

///|
// oracle: A
// source: For u in (4.61,4.62) as bounded above,
//   2^(-1000000001) * 10^301029996 = 5/u lies in (1.08,1.09).
//   At precision 2 the least quantum is -301029996. The result is
//   inexact and tiny in either direction.
// shares: Binary::make builds the input. Decimal observers read the result.
test "binary to decimal rounds at the least quantum near a large negative exponent" {
  check_extreme_binary_conversion(-1_000_000_001, "1", "2", -301_029_996, true)
}
