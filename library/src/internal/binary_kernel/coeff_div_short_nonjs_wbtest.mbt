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
// source: B: the exact quotient and remainder from core BigInt / and %, rounded to nearest even to the precision by short_div_reference_round (written in the test: kept bits, round bit, a tie only when the division is exact), the truncation and the inexact flag of the directed modes; S: the fallback rate on the sampled operands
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
/// With `A = T * D`, the scaled quotient is the representable value
/// `T * 2^scale`. Adding `delta` to the dividend moves it by
/// `delta * 2^scale / D`. A nonzero integer numerator alone gives no
/// uniform separation from a rounding boundary as `D` grows. Exercise
/// both sides of these points with divisors that stress the trial digit.
// oracle: B, S
// source: B: the exact quotient and remainder from core BigInt / and %, rounded to nearest even to the precision by short_div_reference_round (written in the test: kept bits, round bit, a tie only when the division is exact), the truncation and the inexact flag of the directed modes; S: exact quotients all decline and some neighbours return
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
          // The product has at most `precision + extra` bits, so the
          // test also covers dividends wider than the output precision.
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
  // some neighbours pass both the trial digit and rounding checks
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

///|
// oracle: B
// source: The first truncated row subtracts one too much and adds back.
// A later three-by-two estimate can reach 2^64. Check any accepted result
// against independently rounded BigInt quotients on either side of the
// top-limb boundary, with and without a normalization shift.
// shares: short_div_check builds the operands and reads the approximation.
// primitives: core BigInt division, remainder and shifts.
test "short quotient does not lose a high limb before the last row" {
  let b = 1N << 64
  for limbs in [5, 6, 9] {
    for top in [(b >> 1) + 4N, 5N * (b >> 3), b - 1N] {
      let d = ((top + 1N) << ((limbs - 1) * 64)) - 1N
      let a = d - (1N << ((limbs - 4) * 64))
      for shift in [0, 1, 17, 63] {
        ignore(short_div_check(a >> shift, 192, d >> shift, 158))
      }
    }
  }
}

///|
// oracle: A, B
// source: A: for D equal to its two-word prefix followed by three zero
// words and N = q D + r, the short quotient is q. Even N/D = q + 1 - 1/D
// must round below the grid point for truncation. B: short_div_check
// compares the rounded result with independent BigInt division.
// shares: bin_coeff_test_from_bigint constructs the operands. bin_limbs_big
// reads back the words. short_div_check reads Coeff::to_string as BigInt.
// primitives: core BigInt division, remainder and shifts implement the
// reference rounding in short_div_reference_round.
test "a short quotient just below a grid point can be certified" {
  let b = 1N << 64
  let exact_prefix = (1N << 128) - 1N
  assert_true(short_div_check(exact_prefix - 2N, 163, exact_prefix, 129))
  assert_true(short_div_check(4N * exact_prefix - 1N, 161, exact_prefix, 129))
  for top in [b >> 1, (b >> 1) + 1N, b - 1N] {
    for low in [0N, 1N, b - 1N] {
      let d = (top * b + low) << 192
      let den = bin_coeff_test_from_bigint(d)
      for j in [1N, 2N, 3N, 4N, 5N] {
        let q = b - j
        for rem in [0N, d >> 1, d - 1N] {
          let a = bin_coeff_test_from_bigint(q * d + rem)
          let words = bin_words_div_short_quotient(a, 0, den, 31)
          assert_eq(bin_limbs_big(words, 0, words.length()), q)
          assert_true(short_div_check(q * d + rem, 0, d, 31))
        }
      }
    }
  }
}

///|
// oracle: A
// source: the normalized divisor is exactly its leading two words.
// The quotient is exact. A grid narrower than 32 bits must decline.
// For larger grids, a residue of 2n is
// insufficient, 2n+1 is sufficient, and a nonzero higher word in
// the residue suffices even with a zero low word.
// shares: core BigInt shifts and bin_coeff_test_from_bigint build inputs.
test "the lower margin spans partial and complete words" {
  let d = (1N << 127) + 1N
  let den = bin_coeff_test_from_bigint(d)
  for m in [31, 32, 33, 63, 64, 65, 127, 128, 129, 192, 193] {
    let base = 1N << (m + 31)
    let grid = 1N << m
    for rem in [0N, 4N, 5N, grid >> 1, grid - 1N, grid, grid + 4N] {
      let q = base + rem
      let a = bin_coeff_test_from_bigint(q * d)
      let words = bin_words_div_short_quotient(a, 0, den, 31)
      if m >= 32 && rem % grid > 4N {
        assert_eq(bin_limbs_big(words, 0, words.length()), q)
      } else {
        assert_eq(words.length(), 0)
      }
    }
  }
}

///|
// oracle: S
// source: nonpositive precision has no rounding grid and must decline
// without reading past the one-word quotient.
// shares: bin_coeff_test_from_bigint constructs a two-word divisor.
test "short division declines nonpositive precision" {
  let d = bin_coeff_test_from_bigint(1N << 64)
  assert_true(bin_coeff_div_short_ok(d, 0, d))
  assert_eq(bin_words_div_short_quotient(d, 0, d, -64).length(), 0)
  // With the precision check removed, the low bits of the quotient
  // would pass the lower margin for p = 0 or -1.
  let a = bin_coeff_test_from_bigint(((1N << 33) + 5N) << 64)
  assert_true(bin_coeff_div_short_ok(a, 0, d))
  for p in [-1, 0] {
    assert_eq(bin_words_div_short_quotient(a, 0, d, p).length(), 0)
  }
}

///|
// oracle: B
// source: The shortened dividend omits n-2 words. Each endpoint
// of the interval of possible full dividends obeys the original
// quotient bounds. The two scratch words must be zero on return.
// shares: words_test_array generates limbs, bin_limbs_big reads them.
// primitives: core BigInt multiplication and comparison.
test "in-place short quotient bounds cover all missing low words" {
  let random = { words_state: 0x5966_3128_909b_a40dUL, }
  for n in [2, 3, 4, 5, 6, 7, 8, 31, 32, 63, 129, 256, 64] {
    // Exercise the first grouped width, each scalar tail length and
    // the transition to a second group at the smallest divisor size.
    let counts = if n == 64 {
      [24, 25, 26, 27, 28, n - 1, n, n + 1, n + 2]
    } else {
      [1, 2, n - 1, n, n + 1, n + 2, 2 * n + 1]
    }
    for count in counts {
      for pattern in 0..<5 {
        let d = words_test_array(random, n, pattern)
        let w = words_test_array(random, count + 2, 0)
        w[count + 1] = w[count + 1] >> 1
        let prefix = bin_limbs_big(w, 0, count + 2)
        let den = bin_limbs_big(d, 0, n)
        for i in 0..<w.length() {
          w[i] = w[i].lnot()
        }
        let reciprocal = bin_knuth_divisor_reciprocal(d, n)
        let ok = bin_knuth_short_in_place(w, count, d, n, reciprocal)
        assert_eq(bin_limbs_big(d, 0, n), den)
        if ok {
          assert_eq(w[count], 0UL)
          assert_eq(w[count + 1], 0UL)
          let q = bin_limbs_big(w, 0, count)
          let unit = 1N << (64 * (n - 2))
          assert_true((q - BigInt::from_int(2 * n)) * den < prefix * unit)
          assert_true((prefix + 1N) * unit <= (q + 1N) * den)
        } else {
          assert_true(pattern != 0)
        }
      }
    }
  }
}

///|
// oracle: A
// source: At an initial pair equal to t, the quotient is B. With an
// initial numerator t B-1 the quotient is B-1. Dividing an exact copy
// of t by t leaves zero, so a nonzero folded product must underflow.
// shares: bin_knuth_divisor_reciprocal supplies the reciprocal under test.
// bin_knuth_complement encodes the active numerator words.
test "in-place division catches an oversized digit and a negative folded row" {
  for top in [1UL << 63, 0xffff_ffff_ffff_ffffUL] {
    let d : FixedArray[UInt64] = [1UL, 0UL, 7UL, top]
    let reciprocal = bin_knuth_divisor_reciprocal(d, 4)
    let large : FixedArray[UInt64] = [0UL, 7UL, top]
    bin_knuth_complement(large, 0, 3)
    assert_false(bin_knuth_short_in_place(large, 1, d, 4, reciprocal))
    let near : FixedArray[UInt64] = [0xffff_ffff_ffff_ffffUL, 6UL, top]
    bin_knuth_complement(near, 0, 3)
    assert_true(bin_knuth_short_in_place(near, 1, d, 4, reciprocal))
    assert_eq(near[0], 0xffff_ffff_ffff_ffffUL)
    let negative : FixedArray[UInt64] = [0UL, 0UL, 0UL, 7UL, top, 0UL]
    bin_knuth_complement(negative, 0, 6)
    assert_false(bin_knuth_short_in_place(negative, 4, d, 4, reciprocal))
  }
}

///|
// oracle: B, E
// source: B: the sum of three nested suffixes times independent
// digits and the initial n-word row, including all three carries.
// E: three consecutive addmul rows. Inputs are disjoint, including
// disjoint ranges of a single array, with sentinels on either side.
// shares: words_test_array and bin_limbs_big construct and read words.
// primitives: core BigInt multiplication and addition.
// underneath: the level B total checks the grouped and separate rows.
test "the three triangular rows accumulate every carry in the same window" {
  let random = { words_state: 0x08ac_d431_58bb_a7a3UL, }
  for n in [1, 2, 3, 7, 19, 20, 31, 63, 64, 127, 249] {
    for skip in [0, 1, 5, n + 4] {
      for pattern in 0..<5 {
        let buf = words_test_array(random, 2 * n + 12, pattern)
        let d = if skip == n + 4 {
          buf
        } else {
          words_test_array(random, skip + n + 3, pattern)
        }
        let before = buf.copy()
        let divisor = d.copy()
        let q = words_test_array(random, 3, pattern)
        let mut expected = bin_limbs_big(buf, 1, n)
        for i in 0..<3 {
          expected += bin_limbs_big(d, skip + 2 - i, n + i) *
            BigInt::from_uint64(q[i])
        }
        bin_limbs_short_three(buf, d, skip, n, q[0], q[1], q[2])
        assert_eq(bin_limbs_big(buf, 1, n + 3), expected)
        assert_eq(buf[0], before[0])
        for i in (n + 4)..<buf.length() {
          assert_eq(buf[i], before[i])
        }
        assert_eq(
          bin_limbs_big(d, skip, n + 2),
          bin_limbs_big(divisor, skip, n + 2),
        )
        bin_knuth_three_rows(before, divisor, skip, n, q[0], q[1], q[2])
        assert_eq(bin_limbs_big(before, 1, n + 3), expected)
      }
    }
  }
}

///|
// oracle: A
// source: the first trial sees exactly the four-word prefix, so
// it chooses one, leaving zero. The pending low product is positive
// and propagates a borrow through all of that zero prefix.
// shares: bin_knuth_divisor_reciprocal supplies the trial reciprocal.
test "a negative residual after grouped short rows requests exact division" {
  for n in [63, 64, 65, 66, 128, 256] {
    let d = FixedArray::make(n, 0UL)
    d[n - 1] = 1UL << 63
    d[0] = 1UL
    let w = FixedArray::make(n + 2, 0xffff_ffff_ffff_ffffUL)
    w[n] = d[n - 1].lnot()
    let inverse = bin_knuth_divisor_reciprocal(d, n)
    assert_false(bin_knuth_short_in_place(w, n, d, n, inverse))
  }
}

///|
// oracle: A
// source: Core BigInt signed-free long division and exact subtraction
//   determine every rounding boundary and the normalized output width.
// shares: bin_coeff_test_from_bigint constructs words, Coeff::to_string
//   recovers an integer, bin_coeff_sqrt_test_value generates inputs.
test "compact quotient preserves the exact division grid or leaves output alone" {
  for n = 4; n <= bin_compact_quotient_max; n = n + 1 {
    let mut hits = 0
    let width = 64 * n
    let max = (1N << width) - 1N
    let half = 1N << (width - 1)
    let overflow = half + (2N << (width - 128))
    let bad_d = (((1N << 128) - (1N << 64) + 1N) << (width - 128)) - 1N
    for q in 0..<64 {
      let p = width - q
      let x = bin_coeff_sqrt_test_value(p, (p * 29 + 7).to_uint64()) | 1N
      let y = bin_coeff_sqrt_test_value(p, (p * 37 + 19).to_uint64()) | 1N
      for
        (num, den) in [
          (x, y),
          (x, x),
          (max, y),
          (x, max),
          (overflow, half),
          (max, bad_d),
          (max - 1N, max),
        ] {
        let a = bin_coeff_test_from_bigint(num)
        let b = if num == den { a } else { bin_coeff_test_from_bigint(den) }
        let tentative = p + den.bit_length() - num.bit_length()
        let scale = if num << tentative >= den << p {
          tentative - 1
        } else {
          tentative
        }
        let scaled = num << scale
        let kept = scaled / den
        let rem = scaled - kept * den
        for mode in 0..<3 {
          let dst = FixedArray::make(n, 0xa5a5UL)
          let shift = bin_compact_quotient(dst, a.words, b.words, p, mode)
          if shift < 0 {
            for w in dst {
              assert_eq(w, 0xa5a5UL)
            }
            continue
          }
          hits += 1
          assert_true(rem != 0N && rem << 1 != den)
          let bump = mode == 2 || (mode == 1 && rem << 1 > den)
          let want = if bump { kept + 1N } else { kept }
          assert_true(dst[n - 1] != 0UL && (dst[0] & 1UL) == 1UL)
          let got = @string.parse_bigint(bin_coeff_view(dst, n).to_string())
          assert_true(got << scale == want << shift)
        }
      }
    }
    assert_true(hits > 0)
  }
}
