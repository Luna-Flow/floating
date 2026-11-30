///|
fn binary_split_shift_legacy_for_test(
  magnitude : Coeff,
  shift : Int32,
) -> (Coeff, Bool, Bool) {
  if shift <= 0 {
    return (magnitude, false, false)
  }
  let quotient = magnitude.shift_right(shift)
  let remainder = magnitude.sub_checked(quotient.shift_left(shift)).unwrap()
  if remainder.is_zero() {
    (quotient, false, false)
  } else {
    let round_bit = magnitude.test_bit(shift - 1)
    let sticky = if round_bit { remainder.ctz() != shift - 1 } else { true }
    (quotient, round_bit, sticky)
  }
}

///|
fn binary_round_dyadic_legacy_for_test(
  negative : Bool,
  magnitude : Coeff,
  exponent2 : Int32,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  if magnitude.is_zero() {
    return (
      finite_from_parts(negative, Coeff::zero(), 0, context.precision()),
      BinaryFlags::new(),
    )
  }
  let bits = magnitude.bit_length()
  let precision_shift = Int32::max(0, bits - context.precision())
  let (precision_retained, precision_guard, precision_sticky) = binary_split_shift_legacy_for_test(
    magnitude, precision_shift,
  )
  let precision_rounded = binary_apply_round_bits(
    precision_retained,
    precision_guard,
    precision_sticky,
    negative,
    context.rounding(),
  )
  let unbounded_rounded_top = binary_exact_top(
    precision_rounded,
    binary_add_sat(exponent2, precision_shift),
  )
  let range_shift = Int32::max(
    0,
    binary_sub_sat(
      binary_sub_sat(context.e_min(), context.precision() - 1),
      exponent2,
    ),
  )
  let shift = Int32::max(precision_shift, range_shift)
  let (retained, round_bit, sticky) = binary_split_shift_legacy_for_test(
    magnitude, shift,
  )
  binary_round_pack(
    negative,
    retained,
    round_bit,
    sticky,
    binary_add_sat(exponent2, shift),
    binary_exact_top(magnitude, exponent2),
    unbounded_rounded_top,
    context,
  )
}

///|
fn binary_round_rational_legacy_for_test(
  negative : Bool,
  numerator : Coeff,
  denominator : Coeff,
  exponent2 : Int32,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  let exact_top = binary_add_sat(
    binary_floor_log2_ratio(numerator, denominator),
    exponent2,
  )
  let target_exponent = binary_target_exponent(exact_top, context)
  let scale = binary_sub_sat(exponent2, target_exponent)
  let (retained, round_bit, sticky) = binary_split_scaled_quotient(
    numerator, denominator, scale,
  )
  let unbounded_target = binary_sub_sat(exact_top, context.precision() - 1)
  let unbounded_scale = binary_sub_sat(exponent2, unbounded_target)
  let (unbounded_retained, unbounded_guard, unbounded_sticky) = binary_split_scaled_quotient(
    numerator, denominator, unbounded_scale,
  )
  let unbounded_rounded = binary_apply_round_bits(
    unbounded_retained,
    unbounded_guard,
    unbounded_sticky,
    negative,
    context.rounding(),
  )
  binary_round_pack(
    negative,
    retained,
    round_bit,
    sticky,
    target_exponent,
    exact_top,
    binary_exact_top(unbounded_rounded, unbounded_target),
    context,
  )
}

///|
fn binary_add_aligned_legacy_for_test(
  left : Binary,
  right : Binary,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  let target = Int32::min(left.exponent2(), right.exponent2())
  let left_coefficient = left
    .coefficient_()
    .shift_left(left.exponent2() - target)
  let right_coefficient = right
    .coefficient_()
    .shift_left(right.exponent2() - target)
  if left.is_sign_minus() == right.is_sign_minus() {
    let (sum, normalization_shift) = bin_coeff_add_normalized_odd(
      left_coefficient, right_coefficient,
    )
    return binary_round_dyadic(
      left.is_sign_minus(),
      sum,
      binary_add_sat(target, normalization_shift),
      context,
    )
  }
  let comparison = left_coefficient.compare(right_coefficient)
  if comparison == 0 {
    return (
      finite_from_parts(
        binary_exact_sum_zero_sign(left, right, context.rounding()),
        Coeff::zero(),
        0,
        context.precision(),
      ),
      BinaryFlags::new(),
    )
  }
  if comparison > 0 {
    let (difference, normalization_shift) = bin_coeff_sub_normalized_odd(
      left_coefficient, right_coefficient,
    )
    return binary_round_dyadic(
      left.is_sign_minus(),
      difference,
      binary_add_sat(target, normalization_shift),
      context,
    )
  }
  let (difference, normalization_shift) = bin_coeff_sub_normalized_odd(
    right_coefficient, left_coefficient,
  )
  binary_round_dyadic(
    right.is_sign_minus(),
    difference,
    binary_add_sat(target, normalization_shift),
    context,
  )
}

///|
// oracle: B
// source: binary_split_shift_legacy_for_test: the shifted quotient, the remainder by subtraction and the round and sticky bits from test_bit and ctz of the remainder (a different algorithm from the one-pass split)
// shares: binary_split_shift (the code under test), Coeff::from_uint64, shift_left, add
// primitives: Coeff::shift_right, shift_left, sub_checked, test_bit, ctz and is_zero (level A: coeff_regression_wbtest.mbt digests from CPython integers, which mix ctz and test_bit of the operands; operand sizes here are up to 1,025 bits, inside the 131,073-bit reach of that file)
test "optimized binary split shift matches remainder oracle" {
  for raw_value in 0..<1024 {
    let value = Coeff::from_uint64(raw_value.to_uint64())
    for shift in -1..<16 {
      let actual = binary_split_shift(value, shift)
      let expected = binary_split_shift_legacy_for_test(value, shift)
      assert_true(actual.0 == expected.0)
      assert_true(actual.1 == expected.1)
      assert_true(actual.2 == expected.2)
    }
  }
  let wide = Coeff::one()
    .shift_left(257)
    .add(Coeff::one().shift_left(128))
    .add(Coeff::one().shift_left(63))
    .add(Coeff::one())
  for
    value in [
      Coeff::zero(),
      wide,
      wide.shift_left(193),
      Coeff::one().shift_left(1024),
    ] {
    for shift in [1, 31, 32, 63, 64, 65, 127, 128, 129, 257, 511, 1024, 2048] {
      let actual = binary_split_shift(value, shift)
      let expected = binary_split_shift_legacy_for_test(value, shift)
      assert_true(actual.0 == expected.0)
      assert_true(actual.1 == expected.1)
      assert_true(actual.2 == expected.2)
    }
  }
}

///|
// oracle: S
// source: binary_add_aligned_legacy_for_test, the earlier add path kept in this file, run on the same operands (exact alignment of the two coefficients and one rounding); the claim is agreement of two code paths, not correctness against an external value
// shares: binary_round_dyadic and Coeff arithmetic (both paths); Binary::add_ctx is the code under test
test "far exponent addition matches exact alignment around cutoff" {
  let modes = [
    BinaryRoundingMode::RoundTiesToEven,
    BinaryRoundingMode::RoundTiesToAway,
    BinaryRoundingMode::RoundTowardZero,
    BinaryRoundingMode::RoundTowardPositive,
    BinaryRoundingMode::RoundTowardNegative,
  ]
  let gaps = [1, 4, 6, 7, 8, 10, 14, 15, 31]
  let coefficient_pairs = [
    (1UL, 1UL),
    (3UL, 5UL),
    (7UL, 3UL),
    (1UL, 0x100001UL),
  ]
  for mode in modes {
    let contexts = [
      BinaryContext::new(precision=3, rounding=mode),
      BinaryContext::new(precision=7, rounding=mode),
      BinaryContext::binary16(rounding=mode),
      BinaryContext::binary16(
        rounding=mode,
        tininess=TininessDetection::BeforeRounding,
      ),
    ]
    for context in contexts {
      for gap in gaps {
        for pair in coefficient_pairs {
          for left_negative in [false, true] {
            for right_negative in [false, true] {
              let left = Binary::make_coeff(
                Coeff::from_uint64(pair.0),
                0,
                64,
                negative=left_negative,
              )
              let right = Binary::make_coeff(
                Coeff::from_uint64(pair.1),
                -gap,
                64,
                negative=right_negative,
              )
              let actual = left.add_ctx(right, context)
              let expected = binary_add_aligned_legacy_for_test(
                left, right, context,
              )
              assert_true(actual.0.identical(expected.0))
              assert_true(actual.1 == expected.1)
            }
          }
        }
      }
    }
  }
}

///|
// oracle: A
// source: written out: 1 + 2^-1000000 at precision 3 rounds to 1 (inexact) in nearest and to 5/4 (coefficient 5, exponent -2) toward positive infinity, and compare orders 1 above 2^-1000000 (IEEE Std 754-2019 4.3, 7.6)
// shares: Binary::one and make_coeff build the operands; add_ctx and compare are the code under test; coefficient_ and exponent2 read the result
test "wide exponent gaps stay on bounded coefficient paths" {
  let precision = 3
  let one = Binary::one(precision=53)
  let tiny = Binary::make_coeff(Coeff::one(), -1000000, 53)
  assert_true(one.compare(tiny) > 0)
  assert_true(tiny.compare(one) < 0)
  let nearest = one.add_ctx(tiny, BinaryContext::new(precision~))
  assert_identical(nearest.0, Binary::one(precision~))
  assert_true(nearest.1.inexact())
  let upward = one.add_ctx(
    tiny,
    BinaryContext::new(
      precision~,
      rounding=BinaryRoundingMode::RoundTowardPositive,
    ),
  )
  assert_eq(upward.0.coefficient_(), Coeff::from_uint64(5UL))
  assert_eq(upward.0.exponent2(), -2)
  assert_true(upward.1.inexact())
}

///|
// oracle: S
// source: binary_round_dyadic_legacy_for_test, the earlier control flow kept in this file, run on the same magnitudes, exponents and contexts; agreement of two code paths
// shares: BinaryContext and the rounding modes; the previous code path and the current one both build on Coeff arithmetic
test "optimized dyadic rounding matches legacy control flow" {
  let wide = Coeff::one()
    .shift_left(257)
    .add(Coeff::one().shift_left(129))
    .add(Coeff::from_uint64(37UL))
  let magnitudes = [
    Coeff::zero(),
    Coeff::one(),
    Coeff::from_uint64(3UL),
    Coeff::from_uint64(0x7ffUL),
    Coeff::one().shift_left(64).sub_checked(Coeff::one()).unwrap(),
    wide,
  ]
  let modes = [
    BinaryRoundingMode::RoundTiesToEven,
    BinaryRoundingMode::RoundTiesToAway,
    BinaryRoundingMode::RoundTowardZero,
    BinaryRoundingMode::RoundTowardPositive,
    BinaryRoundingMode::RoundTowardNegative,
  ]
  for mode in modes {
    let contexts = [
      BinaryContext::new(precision=3, rounding=mode),
      BinaryContext::new(precision=53, rounding=mode),
      BinaryContext::binary16(rounding=mode),
      BinaryContext::binary16(
        rounding=mode,
        tininess=TininessDetection::BeforeRounding,
      ),
    ]
    for context in contexts {
      for negative in [false, true] {
        for magnitude in magnitudes {
          for exponent2 in [-300, -20, -1, 0, 17, 300] {
            let actual = binary_round_dyadic(
              negative, magnitude, exponent2, context,
            )
            let expected = binary_round_dyadic_legacy_for_test(
              negative, magnitude, exponent2, context,
            )
            assert_true(actual.0.identical(expected.0))
            assert_true(actual.1 == expected.1)
          }
        }
      }
    }
  }
}

///|
// oracle: S
// source: binary_round_rational_legacy_for_test, the earlier control flow kept in this file, run on the same numerators, denominators and contexts; agreement of two code paths
// shares: BinaryContext and the rounding modes; the previous code path and the current one both build on Coeff arithmetic
test "optimized rational rounding reuses equivalent target split" {
  let wide_numerator = Coeff::one()
    .shift_left(257)
    .add(Coeff::one().shift_left(113))
    .add(Coeff::from_uint64(37UL))
  let wide_denominator = Coeff::one()
    .shift_left(193)
    .add(Coeff::one().shift_left(61))
    .add(Coeff::from_uint64(3UL))
  let numerators = [
    Coeff::one(),
    Coeff::from_uint64(3UL),
    Coeff::from_uint64(0xffffUL),
    wide_numerator,
  ]
  let denominators = [
    Coeff::one(),
    Coeff::from_uint64(3UL),
    Coeff::from_uint64(0x101UL),
    wide_denominator,
  ]
  let modes = [
    BinaryRoundingMode::RoundTiesToEven,
    BinaryRoundingMode::RoundTiesToAway,
    BinaryRoundingMode::RoundTowardZero,
    BinaryRoundingMode::RoundTowardPositive,
    BinaryRoundingMode::RoundTowardNegative,
  ]
  for mode in modes {
    let contexts = [
      BinaryContext::new(precision=7, rounding=mode),
      BinaryContext::new(precision=53, rounding=mode),
      BinaryContext::binary16(rounding=mode),
    ]
    for context in contexts {
      for negative in [false, true] {
        for numerator in numerators {
          for denominator in denominators {
            for exponent2 in [-300, -20, 0, 17, 300] {
              let actual = binary_round_rational(
                negative, numerator, denominator, exponent2, context,
              )
              let expected = binary_round_rational_legacy_for_test(
                negative, numerator, denominator, exponent2, context,
              )
              assert_true(actual.0.identical(expected.0))
              assert_true(actual.1 == expected.1)
            }
          }
        }
      }
    }
  }
}

///|
// oracle: B
// source: binary_pow_exact_magnitude: the exact power of the coefficient, rounded once (a different algorithm from the leading-bit chain under test), on four coefficients up to 130 bits, exponents -15 to 15, all five directions, binary16 with both tininess rules
// shares: binary_exponent_magnitude reads the exponent; the pow under test and the reference both end in the rounding functions
// primitives: Coeff::pow_nat, binary_round_dyadic (level A through round_rows_wbtest.mbt), binary_round_rational (level A through arith_rows_wbtest.mbt, division)
test "single-track pow matches exact oracle across rounding modes" {
  let coefficients = [
    Coeff::from_uint64(3UL),
    Coeff::from_uint64(5UL),
    Coeff::from_uint64(0x7ffUL),
    Coeff::one()
    .shift_left(129)
    .add(Coeff::one().shift_left(65))
    .add(Coeff::one()),
  ]
  let modes = [
    BinaryRoundingMode::RoundTiesToEven,
    BinaryRoundingMode::RoundTiesToAway,
    BinaryRoundingMode::RoundTowardZero,
    BinaryRoundingMode::RoundTowardPositive,
    BinaryRoundingMode::RoundTowardNegative,
  ]
  let exponents = [-15, -9, -7, -3, -2, -1, 1, 2, 3, 5, 7, 9, 15]
  for mode in modes {
    let contexts = [
      BinaryContext::new(precision=7, rounding=mode),
      BinaryContext::new(precision=53, rounding=mode),
      BinaryContext::binary16(rounding=mode),
      BinaryContext::binary16(
        rounding=mode,
        tininess=TininessDetection::BeforeRounding,
      ),
    ]
    for context in contexts {
      for coefficient in coefficients {
        for exponent2 in [-40, -1, 0, 17] {
          for negative in [false, true] {
            let base = finite_from_parts(
              negative,
              coefficient,
              exponent2,
              coefficient.bit_length(),
            )
            for exponent in exponents {
              let magnitude = binary_exponent_magnitude(exponent)
              let reciprocal = exponent < 0
              let actual = binary_pow_finite(
                base, magnitude, reciprocal, context,
              )
              let expected = binary_pow_exact_magnitude(
                base, magnitude, reciprocal, context,
              )
              assert_true(actual.0.identical(expected.0))
              assert_true(actual.1 == expected.1)
            }
          }
        }
      }
    }
  }
}

///|
// oracle: B
// source: binary_pow_exact_magnitude: the exact power of the coefficient, rounded once (a different algorithm from the leading-bit chain under test), on one 1025-bit operand; the operation counters this test used to bound (BinaryPowStats) were removed with the stats
// shares: the pow under test and the reference both end in the rounding functions
// primitives: Coeff::pow_nat, binary_round_dyadic (level A through round_rows_wbtest.mbt)
test "single-track pow uses leading-bit chain without ordinary fallback" {
  let base = finite_from_parts(
    false,
    Coeff::one()
    .shift_left(1024)
    .add(Coeff::one().shift_left(511))
    .add(Coeff::one()),
    -1024,
    1025,
  )
  let context = BinaryContext::new(precision=1024)
  let actual = binary_pow_finite(base, 7U, false, context)
  let expected = binary_pow_exact_magnitude(base, 7U, false, context)
  assert_true(actual.0.identical(expected.0))
  assert_true(actual.1 == expected.1)
}

///|
// oracle: A
// source: the lengths of the shortest addition chains for 3 to 16 (2, 2, 3, 3, 4, 3, 4, 4, 5, 4, 5, 5, 5, 4), written by hand; each step must add two earlier entries and the last entry is the exponent; this replaces the operation-count bound the removed BinaryPowStats gave
// shares: nothing
test "small addition chains are valid and of minimal length" {
  let minimal = [2, 2, 3, 3, 4, 3, 4, 4, 5, 4, 5, 5, 5, 4]
  for n in 3..<17 {
    let steps = match binary_pow_small_chain_steps(n.reinterpret_as_uint()) {
      Some(steps) => steps
      None => fail("no chain for \{n}")
    }
    assert_eq(steps.length(), minimal[n - 3])
    let known : Array[Int32] = [1]
    for step in steps {
      assert_true(known.contains(step.1))
      assert_true(known.contains(step.2))
      assert_eq(step.0, step.1 + step.2)
      known.push(step.0)
    }
    assert_eq(known[known.length() - 1], n)
  }
  assert_true(binary_pow_small_chain_steps(17U) is None)
  assert_true(binary_pow_small_chain_steps(2U) is None)
}

///|
// oracle: B
// source: binary_pow_exact_magnitude: the exact power of the coefficient, rounded once (a different algorithm from the leading-bit chain under test), on 256 operands from a fixed linear congruential sequence
// shares: binary_exponent_magnitude reads the exponent; the pow under test and the reference both end in the rounding functions
// primitives: Coeff::pow_nat, binary_round_dyadic (level A through round_rows_wbtest.mbt), binary_round_rational (level A through arith_rows_wbtest.mbt, division)
test "single-track pow fixed-seed differential" {
  let modes = [
    BinaryRoundingMode::RoundTiesToEven,
    BinaryRoundingMode::RoundTiesToAway,
    BinaryRoundingMode::RoundTowardZero,
    BinaryRoundingMode::RoundTowardPositive,
    BinaryRoundingMode::RoundTowardNegative,
  ]
  let exponents = [-31, -17, -11, -5, -3, -1, 1, 3, 5, 7, 11, 17, 31]
  let mut state = 0x6a09_e667_f3bc_c909UL
  for index in 0..<256 {
    state = state * 6364136223846793005UL + 1442695040888963407UL
    let coefficient = Coeff::from_uint64((state >> 1) | 1UL)
    let base = finite_from_parts(
      (state & 1UL) != 0UL,
      coefficient,
      index % 81 - 40,
      coefficient.bit_length(),
    )
    let mode = modes[index % modes.length()]
    let context = if (index & 1) == 0 {
      BinaryContext::new(precision=index % 61 + 3, rounding=mode)
    } else {
      BinaryContext::binary16(
        rounding=mode,
        tininess=if (index & 2) == 0 {
          TininessDetection::AfterRounding
        } else {
          TininessDetection::BeforeRounding
        },
      )
    }
    let exponent = exponents[index % exponents.length()]
    let magnitude = binary_exponent_magnitude(exponent)
    let reciprocal = exponent < 0
    let actual = binary_pow_finite(base, magnitude, reciprocal, context)
    let expected = binary_pow_exact_magnitude(
      base, magnitude, reciprocal, context,
    )
    assert_true(actual.0.identical(expected.0))
    assert_true(actual.1 == expected.1)
  }
}
