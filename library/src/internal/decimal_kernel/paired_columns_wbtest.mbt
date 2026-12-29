///|
// oracle: B
// source: form two base-10^18 operands and add a carry or subtract
//   a borrow. Divide the normalized result by 10^9 for both digits.
//   In particular 0 - 1 has low partial -1 and high partial zero.
//   Both stored limbs must equal 999999999 and the borrow must persist.
// shares: only the two-column store under test.
// primitives: signed Int64 arithmetic, quotient and remainder.
test "signed decimal columns propagate a borrow through a zero partial" {
  let digits = [0, 1, 2, 499999999, 500000000, 999999998, 999999999]
  let b = 1000000000L
  let w = b * b
  let units : FixedArray[UInt32] = [41U, 0U, 0U, 43U]
  for a in digits {
    for c in digits {
      let u = a.to_int64() + b * c.to_int64()
      let high : FixedArray[UInt32] = [
        17U,
        a.reinterpret_as_uint(),
        c.reinterpret_as_uint(),
        19U,
      ]
      for x in digits {
        for y in digits {
          let v = x.to_int64() + b * y.to_int64()
          for subtract in [false, true] {
            for bit in [0L, 1L] {
              let exact = if subtract { u - v - bit } else { u + v + bit }
              let stored = if exact < 0L { exact + w } else { exact % w }
              let negative = if subtract { exact < 0L } else { exact < w }
              let mask = if subtract { -bit } else { bit - 1L }
              let next = dec_coeff_store_shifted_columns(
                high, units, 1, x, y, subtract, mask,
              )
              assert_eq(next, if negative { -1L } else { 0L })
              assert_eq(units[1].to_int64(), stored % b)
              assert_eq(units[2].to_int64(), stored / b)
            }
          }
        }
      }
      assert_eq(high[1].reinterpret_as_int(), a)
      assert_eq(high[2].reinterpret_as_int(), c)
    }
  }
  assert_eq(units[0], 41U)
  assert_eq(units[3], 43U)
}

///|
// oracle: B
// source: with U = 10^(p-1), q = 2U/f and 0 <= r < f, addition
//   gives 4U-1+r/f or 4U+5+r/f and subtraction gives 4U-r/f.
//   The rounding bit or borrow can cross every lower limb. Both even
//   and odd limb counts occur, with one- and nine-digit leading limbs.
// shares: input and output conversions in check_aligned_sum only.
// primitives: core BigInt arithmetic and decimal rendering.
test "short shifts carry the rounding bit through pairs and scalar tails" {
  for p in [37, 46, 99, 100, 108] {
    let u = aligned_sum_power10(p - 1)
    for d in 1..<=8 {
      let f = aligned_sum_power10(d)
      let q = 2N * u / f
      let half = f / 2N
      for r in [0N, 1N, half - 1N, half, half + 1N, f - 1N] {
        let low = 2N * u + r
        check_aligned_sum(4N * u - q - 1N, low, d, p)
        check_aligned_sum(4N * u - q + 5N, low, d, p)
        check_aligned_sum(4N * u + q, low, d, p)
      }
    }
  }
}

///|
// oracle: B
// source: the aligned upper sum is 10U-1/2, the lower difference
//   is U-1/2. Either boundary needs the exact route. Moving inward
//   one second-limb unit makes both possible carries safe. Finally
//   10U - (10U-1) leaves a single unit at the lower exponent.
// shares: coefficient conversion and limb views provide the inputs.
//   check_aligned_sum uses no library arithmetic for its expectations.
// primitives: core BigInt arithmetic and decimal rendering.
test "paired shifts respect both width bounds before rounding" {
  for p in [37, 46, 99, 100, 108] {
    let u = aligned_sum_power10(p - 1)
    let step = aligned_sum_power10(((p - 1) / 9 - 1) * 9)
    for d in [1, 8] {
      let f = aligned_sum_power10(d)
      let q = 2N * u / f
      let low = 2N * u + f / 2N
      let l = dec_coeff_limb_view(dec_coeff_from_bigint_repr(low))
      for subtract in [false, true] {
        let edge = if subtract { u + q } else { 10N * u - q - 1N }
        let inside = if subtract { edge + step } else { edge - step }
        let h = dec_coeff_limb_view(dec_coeff_from_bigint_repr(edge))
        let k = dec_coeff_limb_view(dec_coeff_from_bigint_repr(inside))
        assert_false(dec_coeff_alignment_keeps_width(l, h, d, p, subtract))
        assert_true(dec_coeff_alignment_keeps_width(l, k, d, p, subtract))
        check_aligned_sum(edge, low, d, p)
        check_aligned_sum(inside, low, d, p)
      }
    }
    check_aligned_sum(u, 10N * u - 1N, 1, p)
  }
}
