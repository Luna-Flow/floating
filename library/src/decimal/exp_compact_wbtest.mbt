///|
// oracle: A
// source: 2.718281828459045235 < e < 2.718281828459045236,
//   0.367879441171442321 < 1/e < 0.367879441171442322, from the
//   first 24 terms of the factorial series and a geometric tail.
//   Both next digits are 2. Of the five IEEE modes only positive
//   direction increments either result.
// shares: Decimal::from_int and to_bigint convert the inputs and outputs.
test "compact exponential applies the target direction and cohort" {
  for
    mode in [
      DecimalRoundingMode::RoundTiesToEven,
      RoundTiesToAway,
      RoundTowardPositive,
      RoundTowardNegative,
      RoundTowardZero,
    ] {
    let ctx = DecimalContext::new(precision=16, rounding=mode)
    for
      (input, q, exponent) in [
        (1, 2718281828459045N, -15),
        (-1, 3678794411714423N, -16),
      ] {
      let (value, flags) = Decimal::from_int(input).exp_ctx(ctx)
      let expected = if mode == RoundTowardPositive { q + 1N } else { q }
      assert_eq(value.coefficient_repr().to_bigint(), expected)
      assert_eq(value.exponent10(), exponent)
      assert_eq(value.precision(), 16)
      assert_false(value.is_sign_minus())
      assert_true(flags == { ..DecimalFlags::new(), inexact: true, })
    }
  }
}
