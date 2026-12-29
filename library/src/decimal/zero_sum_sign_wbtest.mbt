///|
/// IEEE 754-2019 6.3: an exact zero sum of operands with opposite signs is -0
/// under roundTowardNegative and +0 under every other direction.

///|
// oracle: A
// source: written out from IEEE Std 754-2019 6.3: an exact zero sum of operands with opposite signs is -0 under roundTowardNegative and +0 under every other direction, (-0) + (-0) is -0, abs of -0 is +0 and apply keeps -0, all without flag
// shares: Decimal::from_string reads the zeros; add_ctx, sub_ctx, abs_ctx and apply_ctx are the code under test; DecimalContext::new builds the contexts; to_string and the flags equality read the result
test "a zero sum follows the sign rule in every rounding direction" {
  let modes = [
    DecimalRoundingMode::RoundTiesToEven,
    DecimalRoundingMode::RoundTiesToAway,
    DecimalRoundingMode::RoundTowardZero,
    DecimalRoundingMode::RoundTowardPositive,
    DecimalRoundingMode::RoundTowardNegative,
  ]
  for mode in modes {
    let ctx = DecimalContext::new(precision=16, rounding=mode)
    let floor = mode == DecimalRoundingMode::RoundTowardNegative
    let zero = Decimal::from_string("0").unwrap()
    let negative_zero = Decimal::from_string("-0").unwrap()
    let (sum, sum_flags) = zero.add_ctx(negative_zero, ctx)
    assert_eq(sum.to_string(), if floor { "-0" } else { "0" })
    assert_true(sum_flags == DecimalFlags::new())
    let (difference, _) = zero.sub_ctx(zero, ctx)
    assert_eq(difference.to_string(), if floor { "-0" } else { "0" })
    let (same_sign, _) = negative_zero.add_ctx(negative_zero, ctx)
    assert_eq(same_sign.to_string(), "-0")
    // abs and apply keep or clear the sign without a flag
    let (magnitude, _) = negative_zero.abs_ctx(ctx)
    assert_eq(magnitude.to_string(), "0")
    let (applied, applied_flags) = negative_zero.apply_ctx(ctx)
    assert_eq(applied.to_string(), "-0")
    assert_true(applied_flags == DecimalFlags::new())
  }
}

///|
// oracle: A
// source: IEEE 754-2019 5.2 and 6.3. At exponent -2 the two nonzero
//   magnitudes 1.5 and 1.50 are both 150. Exact cancellation has
//   exponent -2, no flags and a minus sign only toward negative infinity.
// shares: Decimal::make and neg build the operands. The observers and
//   flag equality read the results of add_ctx and sub_ctx.
test "exact cancellation of nonzero decimals keeps the zero sign and quantum" {
  let x = Decimal::make(15N, -1, 16)
  let y = Decimal::make(150N, -2, 16)
  let modes = [
    (DecimalRoundingMode::RoundTowardNegative, true),
    (DecimalRoundingMode::RoundTowardPositive, false),
    (DecimalRoundingMode::RoundTowardZero, false),
    (DecimalRoundingMode::RoundTiesToEven, false),
    (DecimalRoundingMode::RoundTiesToAway, false),
  ]
  for (mode, negative) in modes {
    let ctx = DecimalContext::new(precision=16, rounding=mode)
    let results = [
      x.sub_ctx(y, ctx),
      y.sub_ctx(x, ctx),
      x.add_ctx(y.neg(), ctx),
      y.neg().add_ctx(x, ctx),
    ]
    for (value, flags) in results {
      assert_true(value.is_zero())
      assert_eq(value.is_sign_minus(), negative)
      assert_eq(value.exponent10(), -2)
      assert_eq(value.precision(), 16)
      assert_true(flags == DecimalFlags::new())
    }
  }
}
