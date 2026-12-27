///|
/// Round-to-nearest-even of the real `numerator / divisor` to `precision` bits,
/// as (kept bits, bit length of the integer quotient); the reference of the
/// short division, computed with BigInt.
fn short_div_reference_round(
  numerator : BigInt,
  divisor : BigInt,
  precision : Int32,
) -> (BigInt, Int32) {
  let quotient = numerator / divisor
  let remainder = numerator % divisor
  let bits = quotient.bit_length()
  let shift = bits - precision
  let kept = quotient >> shift
  let low = quotient - (kept << shift)
  let half = 1N << (shift - 1)
  let up = if low > half {
    true
  } else if low == half {
    // a tie only when the division is exact; else above half
    if remainder != 0N {
      true
    } else {
      kept % 2N == 1N
    }
  } else {
    false
  }
  (if up { kept + 1N } else { kept }, bits)
}

///|
/// The same rounding of the returned approximate quotient: it is only ever
/// returned when no grid point is within its bound, so the low bits decide.
fn short_div_round_approximate(
  approximate : BigInt,
  precision : Int32,
) -> BigInt raise {
  let shift = approximate.bit_length() - precision
  let kept = approximate >> shift
  let low = approximate - (kept << shift)
  let half = 1N << (shift - 1)
  assert_true(low != half)
  if low > half {
    kept + 1N
  } else {
    kept
  }
}

///|
/// Checks `bin_coeff_div_short_quotient` on one input: either it declines, or
/// its value rounds, to `precision` bits, as the exact quotient does.
fn short_div_check(
  dividend_big : BigInt,
  scale : Int32,
  divisor_big : BigInt,
  precision : Int32,
) -> Bool raise {
  let dividend = bin_coeff_test_from_bigint(dividend_big)
  let divisor = bin_coeff_test_from_bigint(divisor_big)
  if !bin_coeff_div_short_ok(dividend, scale, divisor) {
    return false
  }
  let approximate = bin_coeff_div_short_quotient(
    dividend, scale, divisor, precision,
  )
  if approximate.is_zero() {
    return false
  }
  let numerator = dividend_big << scale
  let (expected, bits) = short_div_reference_round(
    numerator, divisor_big, precision,
  )
  let approximate_big = @string.parse_bigint(approximate.to_string())
  // the bit length of the exact quotient is that of the approximation
  assert_eq(approximate_big.bit_length(), bits)
  assert_true(
    short_div_round_approximate(approximate_big, precision) == expected,
  )
  // directed modes: the truncation to `precision` bits and the inexact flag
  // agree (toward zero keeps the truncation, away from zero adds one unit)
  let shift = bits - precision
  let exact_quotient = numerator / divisor_big
  assert_true(exact_quotient >> shift == approximate_big >> shift)
  let exact_low = exact_quotient - (exact_quotient >> shift << shift)
  assert_true(exact_low != 0N || numerator % divisor_big != 0N)
  true
}

///|
// oracle: B, S
// source: B: the exact quotient and remainder from core BigInt / and %, rounded to nearest even to the precision by short_div_reference_round (written in the test: kept bits, round bit, a tie only when the division is exact), the truncation and the inexact flag of the directed modes; S: the counts (the fallback is rare, the exact quotients all decline, the neighbours return)
// shares: bin_coeff_test_from_bigint and bin_coeff_sqrt_test_value (the operands), Coeff::to_string read back with parse_bigint (the approximate quotient is read through the decimal text)
// primitives: core BigInt (moonbitlang/core) division and shifts are an implementation independent of the kernel; Coeff::to_string: see the text path in `radix conversion of powers of the radix and their neighbours at chunk edges` (coeff_radix_nonjs_wbtest.mbt)
test "short quotient rounds like the exact quotient on random operands" {
  let mut returned = 0
  let mut total = 0
  for
    limbs in [
      2, 3, 4, 5, 8, 9, 16, 17, 31, 32, 33, 64, 65, 96, 128, 191, 192, 255, 256,
    ] {
    for variant in 0..<3 {
      let divisor_bits = limbs * 64 - variant * 23
      for seed in 1..<30 {
        let divisor_big = bin_coeff_sqrt_test_value(
            divisor_bits,
            (seed + limbs * 1000).to_uint64(),
          ) |
          1N
        for precision_offset in [0, 1, -1, -63, -70] {
          let precision = limbs * 64 + precision_offset
          if precision < 2 {
            continue
          }
          let dividend_bits = precision - seed % 3
          let dividend_big = bin_coeff_sqrt_test_value(
              dividend_bits,
              (seed * 31 + variant).to_uint64(),
            ) |
            1N
          let scale = Int32::max(
            0,
            precision +
            2 +
            32 +
            divisor_big.bit_length() -
            dividend_big.bit_length(),
          )
          total += 1
          if short_div_check(dividend_big, scale, divisor_big, precision) {
            returned += 1
          }
        }
      }
    }
  }
  // the fallback is rare on random operands
  assert_true(returned * 100 > total * 95)
}

///|
/// Operands next to a rounding boundary. For dividend and divisor of at most
/// `precision` bits the quotient is either exactly on the grid of halfway and
/// representable points or at least `2^(quotient_bits - precision)` away from
/// it (the numerator `A * 2^scale - T * B` of the distance is a nonzero
/// integer), which is far more than the bound of the short quotient. So the
/// adversarial inputs are the exact quotients (`A = T * B`, on the grid and
/// halfway when `T` has `precision` or `precision + 1` bits) and their
/// neighbours (`A = T * B +- delta`), for divisors that are hard for the digit
/// estimates (all ones, `2^k + 1`, a top limb just above half).
// oracle: B, S
// source: B: the exact quotient and remainder from core BigInt / and %, rounded to nearest even to the precision by short_div_reference_round (written in the test: kept bits, round bit, a tie only when the division is exact), the truncation and the inexact flag of the directed modes; S: the counts (the fallback is rare, the exact quotients all decline, the neighbours return)
// shares: bin_coeff_test_from_bigint and bin_coeff_sqrt_test_value (the operands), Coeff::to_string read back with parse_bigint (the approximate quotient is read through the decimal text)
// primitives: core BigInt (moonbitlang/core) division and shifts are an implementation independent of the kernel; Coeff::to_string: see the text path in `radix conversion of powers of the radix and their neighbours at chunk edges` (coeff_radix_nonjs_wbtest.mbt)
test "short quotient on exact quotients and their neighbours" {
  let mut exact_returned = 0
  let mut neighbours_returned = 0
  let mut neighbours_total = 0
  for limbs in [2, 3, 4, 8, 9, 17, 32, 33, 64, 128] {
    let hard = [
      (1N << (limbs * 64)) - 1N,
      (1N << (limbs * 64 - 1)) + 1N,
      (1N << (limbs * 64 - 1)) + (1N << 64) + 1N,
      bin_coeff_sqrt_test_value(limbs * 64, 5UL) | 1N,
      bin_coeff_sqrt_test_value(limbs * 64 - 17, 6UL) | 1N,
    ]
    for divisor_big in hard {
      let divisor_bits = divisor_big.bit_length()
      for precision in [limbs * 64, limbs * 64 + 1, limbs * 64 + 17] {
        for extra in [0, 1, 2, 5] {
          // T has `precision - divisor_bits - extra` or fewer bits: A = T * B
          // has at most `precision` bits
          let t_bits = precision - divisor_bits + extra
          if t_bits < 1 {
            continue
          }
          for seed in 1..<6 {
            let t = bin_coeff_sqrt_test_value(t_bits, seed.to_uint64()) | 1N
            let product = t * divisor_big
            for scale in [34, 40, 64, 70, 131, 200] {
              // exact quotient: must decline
              if short_div_check(product, scale, divisor_big, precision) {
                exact_returned += 1
              }
              for delta in [-3N, -1N, 1N, 2N] {
                let neighbour = product + delta
                if neighbour > 0N {
                  neighbours_total += 1
                  if short_div_check(neighbour, scale, divisor_big, precision) {
                    neighbours_returned += 1
                  }
                }
              }
            }
          }
        }
      }
    }
  }
  assert_eq(exact_returned, 0)
  // the neighbours are returned wherever the guard bits allow it
  assert_true(neighbours_returned > 0)
  assert_true(neighbours_total > 1000)
}

///|
// oracle: A
// source: N/D at the requested scale equals q+1/2, or that value plus/minus less than 1/2. The original quotient is q and the sticky bit is always set.
// shares: conversions from core BigInt.
test "a half remainder becomes an odd doubled quotient with zero remainder" {
  let b = (1N << 64) + 1N
  for scale in [0, 1, 62, 63, 64, 65, 127] {
    let d = bin_coeff_test_from_bigint(b << (scale + 1))
    for w in [62, 63, 64, 65, 126, 127, 128, 192, 504, 512] {
      let q = (1N << w) - 1N
      for delta in [0N, 1N, 2N] {
        let n = bin_coeff_test_from_bigint((2N * q + 1N) * b + delta - 1N)
        let out = bin_words_div_scaled_quotient(n, scale, d)
        assert_true(
          bin_coeff_from_words(out, out.length()) ==
          bin_coeff_test_from_bigint(2N * q + 1N),
        )
      }
    }
  }
}

///|
// oracle: A, S
// source: (D * Q)/D is exactly Q, so the packed coefficient is 2Q. The allocation size must be independent of the count of deferred words.
// shares: core BigInt constructs the operands, bin_coeff_test_from_bigint converts them.
test "an exact quotient needs no deferred words" {
  let d = (1N << 511) + 1N
  let q = (1N << 512) + 1N
  let n = bin_coeff_test_from_bigint(d * q)
  let divisor = bin_coeff_test_from_bigint(d)
  let packed = bin_words_div_scaled_quotient(n, 0, divisor, deferred=16384)
  assert_true(packed.length() <= 10)
  assert_true(
    bin_coeff_from_words(packed, packed.length()) ==
    bin_coeff_test_from_bigint(q << 1),
  )
}
