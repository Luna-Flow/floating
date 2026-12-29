///|
/// This mirrors the original derived debug format, including the array.
#derive(Debug)
priv enum CoeffArrayDebug {
  Small(UInt64)
  Pair(UInt64, UInt64)
  Limbs(Array[UInt32], Int32)
}

///|
// oracle: A
// source: the old derived enum and the five base-10^9 digits of
//   10^36 + 10^27 + 2*10^18 + 3*10^9 + 4. The outer sentinels are
//   deliberately not part of the coefficient.
// shares: Debug on primitive fields and rendering of Repr.
test "fixed limbs preserve the original debug format and own their copies" {
  let storage : FixedArray[UInt32] = [9U, 4U, 3U, 2U, 1U, 1U, 8U]
  let wide = dec_coeff_stored_units(storage[1:6], 37)
  storage[1] = 8U
  let old : Array[(DecCoeff, CoeffArrayDebug)] = [
    (DecCoeff::Small(7UL), CoeffArrayDebug::Small(7UL)),
    (DecCoeff::Pair(1UL, 9UL), CoeffArrayDebug::Pair(1UL, 9UL)),
    (wide, CoeffArrayDebug::Limbs([4U, 3U, 2U, 1U, 1U], 37)),
  ]
  let copy = dec_coeff_copy_limbs(wide)
  copy[0] = 0U
  copy[4] = 7U
  copy.push(3U)
  assert_eq(wide.to_bigint(), 1000000001000000002000000003000000004N)
  for entry in old {
    let (value, expected) = entry
    assert_eq(
      @debug.Debug::to_repr(value).to_string(),
      @debug.Debug::to_repr(expected).to_string(),
    )
  }
}

///|
// oracle: B
// source: exact differences (x + d) - x = d. A zero retains one
//   digit. The boundaries at 10^18 and 10^36 select the two larger
//   coefficient classes, including trimmed prefixes of the output.
// shares: dec_coeff_from_bigint_repr and to_bigint for input and output.
// primitives: core BigInt arithmetic.
test "subtraction publishes only the normalized prefix of the sum buffer" {
  let x = aligned_sum_power10(99)
  let base = dec_coeff_from_bigint_repr(x)
  for digits in [0, 1, 18, 19, 36, 37, 45, 99] {
    let d = if digits == 0 { 0N } else { aligned_sum_power10(digits) - 1N }
    let high = dec_coeff_from_bigint_repr(x + d)
    let sum = dec_coeff_sum_rounded(high, false, base, true, 0, 100, HalfEven)
    assert_eq(sum.magnitude.to_bigint(), d)
    assert_eq(sum.digits, Int32::max(1, digits))
    assert_false(sum.inexact)
    match sum.magnitude {
      DecCoeff::Small(_) => assert_true(digits <= 18)
      DecCoeff::Pair(_, _) => assert_true(digits > 18 && digits <= 36)
      DecCoeff::Limbs(units, n) => {
        assert_true(digits > 36)
        assert_eq(n, digits)
        assert_eq(units.length(), (digits + 8) / 9)
      }
    }
    assert_eq(base.to_bigint(), x)
    assert_eq(high.to_bigint(), x + d)
  }
}

///|
// oracle: B
// source: (2*10^p-2)/10 has floor 2*10^(p-1)-1. Upward rounding
//   carries through every lower limb, both for full and partial tops.
//   The final case discards a half exactly.
// shares: dec_coeff_from_bigint_repr and to_bigint for input and output.
// primitives: BigInt arithmetic and decimal rendering in check_aligned_sum.
test "carry from the discarded digit stays inside the fixed width" {
  for p in [37, 45, 100, 108] {
    let limit = aligned_sum_power10(p)
    check_aligned_sum(limit - 1N, limit - 1N, 0, p)
    check_aligned_sum(limit - 1N, limit - 4N, 0, p)
  }
}

///|
// oracle: A
// source: (10^45 - 1) / 10^9 is just below 10^36. Rounding it to
//   nearest carries through all four retained limbs. Neither sentinel
//   belongs to the five-limb scratch window.
// shares: to_bigint converts the result for comparison.
test "an in-place shift carries through the retained scratch prefix" {
  let storage = FixedArray::make(7, 999999999U)
  storage[0] = 1U
  storage[6] = 2U
  let rounded = dec_coeff_round_nontrivial_owned(
    storage.mut_view(start=1, end=6),
    45,
    9,
    false,
    HalfEven,
  )
  assert_eq(
    rounded.magnitude.to_bigint(),
    1000000000000000000000000000000000000N,
  )
  assert_eq(rounded.digits, 45)
  assert_true(rounded.inexact)
  assert_eq(storage[0], 1U)
  assert_eq(storage[6], 2U)
}

///|
// oracle: B
// source: exact decimal multiplication by 10^shift for all partial
//   limb shifts and top widths. The lower units span zero, an interior
//   value and the largest possible digit. Test exact representation
//   transitions, including a shifted power at each boundary.
// shares: dec_coeff_from_bigint_repr and to_bigint for conversion only.
// primitives: core BigInt arithmetic and decimal rendering.
test "left shifts publish precisely the live limbs at each radix boundary" {
  for
    width in [
      1, 9, 17, 18, 19, 27, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 100,
    ] {
    let power = aligned_sum_power10(width)
    for original in [power / 10N, power / 3N, power - 1N] {
      let value = dec_coeff_from_bigint_repr(original)
      for shift in 0..<20 {
        let expected = original * aligned_sum_power10(shift)
        let shifted = dec_coeff_shift_power10_repr(value, shift)
        let digits = expected.to_string().length()
        assert_eq(shifted.to_bigint(), expected)
        assert_eq(shifted.digits10(), digits)
        match shifted {
          DecCoeff::Small(_) => assert_true(digits <= 18)
          DecCoeff::Pair(_, _) => assert_true(digits > 18 && digits <= 36)
          DecCoeff::Limbs(units, n) => {
            assert_true(digits > 36)
            assert_eq(n, digits)
            assert_eq(units.length(), (digits + 8) / 9)
          }
        }
      }
      assert_eq(value.to_bigint(), original)
    }
  }
}

///|
// oracle: B
// source: n = q*d+r with 0 <= r < d. Both outputs hit either side
//   of the one- and two-word boundaries. The leading digit of d
//   exercises normalized and unnormalized divisor tops.
// shares: dec_coeff_from_bigint_repr and to_bigint for conversion only.
// primitives: core BigInt arithmetic and decimal rendering.
test "Knuth outputs expose no leading zero limbs" {
  for d in [aligned_sum_power10(95) + 7N, aligned_sum_power10(99) - 1N] {
    for width in [1, 18, 19, 36, 37, 45, 46, 90, 100] {
      let q = aligned_sum_power10(width) - 1N
      for r in [0N, 1N, aligned_sum_power10(36), d - 1N] {
        let n = q * d + r
        let (a, b) = dec_coeff_div_rem_knuth_repr(
          dec_coeff_from_bigint_repr(n),
          dec_coeff_from_bigint_repr(d),
        )
        for item in [(a, q), (b, r)] {
          let (got, expected) = item
          let digits = expected.to_string().length()
          assert_eq(got.to_bigint(), expected)
          assert_eq(got.digits10(), digits)
          match got {
            DecCoeff::Small(_) => assert_true(digits <= 18)
            DecCoeff::Pair(_, _) => assert_true(digits > 18 && digits <= 36)
            DecCoeff::Limbs(units, count) => {
              assert_true(digits > 36)
              assert_eq(count, digits)
              assert_eq(units.length(), (digits + 8) / 9)
            }
          }
        }
      }
    }
  }
}
