///|
/// Checks `bin_coeff_mul_short` on one pair: either it declines, or its value
/// rounds, to `precision` bits, as the exact product does (nearest even, and
/// the truncation and the inexact flag for the directed modes). Returns
/// whether it returned a value.
fn short_mul_check(
  left_big : BigInt,
  right_big : BigInt,
  precision : Int32,
) -> Bool raise {
  let left = bin_coeff_test_from_bigint(left_big)
  let right = bin_coeff_test_from_bigint(right_big)
  // the width conditions of `bin_coeff_mul_short_ok` without its limb range:
  // the algorithm is checked at every size, the production range is a choice
  if left.bit_length() + 64 <= precision ||
    right.bit_length() + 64 <= precision ||
    left.bit_length() > precision ||
    right.bit_length() > precision {
    return false
  }
  let approximate = bin_coeff_mul_short(left, right, precision)
  if approximate.is_zero() {
    return false
  }
  let product = left_big * right_big
  let product_bits = product.bit_length()
  let approximate_big = @string.parse_bigint(approximate.to_string())
  let approximate_bits = approximate_big.bit_length()
  // the value is `H * 2^(bits(a) + bits(b) - 64 m)`: the same top bits
  let limbs = bin_coeff_short_product_limbs(precision)
  assert_eq(
    product_bits,
    approximate_bits +
    left_big.bit_length() +
    right_big.bit_length() -
    64 * limbs,
  )
  let exact_shift = product_bits - precision
  let kept = product >> exact_shift
  let low = product - (kept << exact_shift)
  let approximate_shift = approximate_bits - precision
  let approximate_kept = approximate_big >> approximate_shift
  let approximate_low = approximate_big -
    (approximate_kept << approximate_shift)
  // directed modes: the truncation agrees and the product is inexact
  assert_true(kept == approximate_kept)
  assert_true(low != 0N)
  // nearest: halfway is the same side (a tie cannot occur in a returned value)
  let half = 1N << (exact_shift - 1)
  let approximate_half = 1N << (approximate_shift - 1)
  assert_true(approximate_low != approximate_half)
  assert_eq(low > half, approximate_low > approximate_half)
  true
}

///|
// oracle: B, S
// source: B: the exact product from core BigInt multiplication: the kept top bits and the sticky part decide the directed modes and the nearest rounding, the bit length relation product_bits = approximate_bits + bits(a) + bits(b) - 64 m; S: the counts (the declined and the returned cases are both common)
// shares: bin_coeff_test_from_bigint and bin_coeff_sqrt_test_value (the operands), Coeff::to_string read back with parse_bigint
// primitives: core BigInt (moonbitlang/core) multiplication and shifts are an implementation independent of the kernel; Coeff::to_string: see the text path in `radix conversion of powers of the radix and their neighbours at chunk edges` (coeff_radix_nonjs_wbtest.mbt)
test "short product rounds like the exact product on random operands" {
  let mut returned = 0
  let mut total = 0
  for limbs in [3, 4, 5, 8, 9, 16, 17, 31, 32, 33, 40, 63] {
    for variant in 0..<3 {
      for seed in 1..<60 {
        for precision_offset in [0, -1, -30, -63] {
          let precision = limbs * 64 + precision_offset
          let left_bits = precision - (if variant == 2 { seed % 40 } else { 0 })
          let right_bits = precision -
            (if variant == 1 { seed % 50 } else { 0 })
          let left_big = bin_coeff_sqrt_test_value(
              left_bits,
              (seed + limbs * 77).to_uint64(),
            ) |
            1N
          let right_big = bin_coeff_sqrt_test_value(
              right_bits,
              (seed * 5 + variant + limbs * 13).to_uint64(),
            ) |
            1N
          total += 1
          if short_mul_check(left_big, right_big, precision) {
            returned += 1
          }
        }
      }
    }
  }
  assert_true(returned * 100 > total * 90)
}

///|
// oracle: B
// source: short_mul_check compares the retained bits, inexactness and the side of halfway against an exact core BigInt product
// shares: bin_coeff_sqrt_test_value (input generation), bin_coeff_test_from_bigint and Coeff::to_string (conversion)
// primitives: core BigInt multiplication and shifts, Coeff::to_string checked in coeff_radix_nonjs_wbtest.mbt
test "short product aligns the retained diagonals across limb boundaries" {
  // At 2048 bits the guard alignments include 63, 64 and 65.
  // At 1985 bits trimming one operand can also remove an entire limb.
  for precision in [1985, 2048, 2049] {
    for (x, y) in [(0, 0), (0, 1), (0, 63), (1, 63), (63, 63)] {
      let left = bin_coeff_sqrt_test_value(precision - x, 271UL) | 1N
      let right = bin_coeff_sqrt_test_value(precision - y, 947UL) | 1N
      assert_true(short_mul_check(left, right, precision))
      assert_true(short_mul_check(right, left, precision))
    }
  }
}

///|
// oracle: A, B
// source: For B = 2^64, scale = 417, d = 6. The two large powers
// times either operand lie on the rounding grid. The small product
// (B^3 - 1)(B^4 - 1) lies entirely below diagonal 6. Its only term
// on diagonal 5 contributes floor((B-1)^2/B) = B-2 after repair.
// shares: bin_coeff_test_from_bigint constructs the two inputs.
// primitives: short_mul_check compares every rounding decision to core BigInt.
test "short product repairs a missing diagonal at a rounding grid point" {
  let x = (1N << 511) + (1N << 192) - 1N
  let y = (1N << 480) + (1N << 256) - 1N
  let a = bin_coeff_test_from_bigint(x)
  let b = bin_coeff_test_from_bigint(y)
  let raw = bin_short_diagonals(a, b, 512, 417)
  assert_eq(raw.length(), 10)
  assert_eq(raw[0], 0xffff_ffff_ffff_fffeUL)
  assert_true(short_mul_check(x, y, 512))
  assert_true(short_mul_check(y, x, 512))
}

///|
// oracle: A
// source: for B = 2^64, subtract the two dropped diagonals (B-1)^2 (1+2B) from (B^4-1)(B^3-1), then divide by B^2. The result is B^5-B^2-3B+3.
// shares: nothing
test "short product preserves the first carry when the two inputs share an array" {
  let ones = 0xFFFF_FFFF_FFFF_FFFFUL
  let input = FixedArray::make(5, ones)
  let result = FixedArray::make(5, 0UL)
  bin_limbs_short(result, input, 4, input, 3, 2)
  assert_eq(result[0], 3UL)
  assert_eq(result[1], ones - 2UL)
  assert_eq(result[2], ones - 1UL)
  assert_eq(result[3], ones)
  assert_eq(result[4], ones)
  for index in 0..<input.length() {
    assert_eq(input[index], ones)
  }
}

///|
/// Structured operands whose product sits next to a grid point: powers of two
/// plus or minus small numbers (`(2^k + 1) (2^k - 1) = 2^(2k) - 1`, squares of
/// `2^k + 1`), all ones, a top limb just above half, trailing patterns. Every
/// call must decline or round correctly.
// oracle: B, S
// source: B: the exact product from core BigInt multiplication: the kept top bits and the sticky part decide the directed modes and the nearest rounding, the bit length relation product_bits = approximate_bits + bits(a) + bits(b) - 64 m; S: the counts (the declined and the returned cases are both common)
// shares: bin_coeff_test_from_bigint and bin_coeff_sqrt_test_value (the operands), Coeff::to_string read back with parse_bigint
// primitives: core BigInt (moonbitlang/core) multiplication and shifts are an implementation independent of the kernel; Coeff::to_string: see the text path in `radix conversion of powers of the radix and their neighbours at chunk edges` (coeff_radix_nonjs_wbtest.mbt)
test "short product on products next to rounding boundaries" {
  let mut returned = 0
  let mut declined = 0
  for limbs in [3, 4, 5, 8, 9, 17, 32, 33, 63] {
    for precision_offset in [0, -1, -63] {
      let precision = limbs * 64 + precision_offset
      let power = 1N << (precision - 1)
      let ones = (1N << precision) - 1N
      let operands = [
        power + 1N,
        power - 1N + (1N << 0),
        ones,
        ones - 2N,
        power + (1N << 64) + 1N,
        power + (power >> 1) + 1N,
        (1N << (precision / 2)) + 1N,
        (((1N << (precision / 2)) - 1N) * ((1N << (precision / 2 - 3)) + 1N)) |
        1N,
        power | (1N << (precision - 64)) | 1N,
      ]
      for left_big in operands {
        for right_big in operands {
          if left_big.bit_length() > precision ||
            right_big.bit_length() > precision {
            continue
          }
          if left_big <= 0N || right_big <= 0N {
            continue
          }
          if short_mul_check(left_big, right_big, precision) {
            returned += 1
          } else {
            declined += 1
          }
        }
      }
    }
  }
  // structured products do reach the decline path, and some still return
  assert_true(declined > 20)
  assert_true(returned > 20)
}

///|
/// Exact product less the omitted low triangle. In row i the discarded
/// part of a is its residue modulo B^(drop-i), B = 2^64.
fn short_mul_retained(
  a : FixedArray[UInt64],
  an : Int32,
  b : FixedArray[UInt64],
  bn : Int32,
  drop : Int32,
) -> BigInt {
  let x = bin_limbs_big(a, 0, an)
  let mut kept = x * bin_limbs_big(b, 0, bn)
  for i in 0..<Int32::min(drop, bn) {
    let low = x & ((1N << (64 * (drop - i))) - 1N)
    kept = kept - ((low * BigInt::from_uint64(b[i])) << (64 * i))
  }
  kept >> (64 * drop)
}

///|
// oracle: B
// source: core BigInt full product minus the discarded terms, including
//   all carries from both corners. Check the unrounded integer itself.
// shares: bin_limbs_big converts the arrays. The multiplication cutoff
//   sets sizes only. The inputs may be two prefixes of one array.
// primitives: bin_limbs_big (level A in "bin_limbs_big reads the limbs least significant first")
test "split short products preserve every retained diagonal" {
  let n = 4 * bin_coeff_words_karatsuba_cutoff
  let mask = 0xffff_ffff_ffff_ffffUL
  let random = { words_state: 0xD1A6_0A12_1055_7E57UL, }
  for
    (an, bn, drop) in [
      (n - 2, n - 2, n - 4),
      (n, n - 1, n - 2),
      (n - 1, n, n - 3),
      (n, n, n - 2),
      (n, n, n - 3),
      (2 * n, 2 * n, 2 * n - 2),
    ] {
    let a = FixedArray::makei(n + an, _ => random.next())
    let b = FixedArray::makei(n + bn, _ => random.next())
    for same in [true, false] {
      let right = if same { a } else { b }
      let before = a.copy()
      let other = right.copy()
      let expected = short_mul_retained(a, an, right, bn, drop)
      let width = an + bn - drop
      let result = FixedArray::make(width + 1, mask)
      bin_limbs_short_split(result, a, an, right, bn, drop)
      bin_limbs_assert_row(result, 0, width, expected)
      assert_eq(result[width], mask)
      for i in 0..<a.length() {
        assert_eq(a[i], before[i])
      }
      for i in 0..<right.length() {
        assert_eq(right[i], other[i])
      }
    }
  }
}

///|
// oracle: B
// source: X = B^h. The central product (X-2)(X-B^8+1) has high part
//   X-B^8-1, with eight low all-one words. Its low part 2(B^8-1)
//   plus the first corner carries through all eight. Compare the complete
//   retained product against the independent core BigInt calculation.
// shares: the cutoff sets the operand lengths.
// primitives: short_mul_retained uses core multiplication and bin_limbs_big
//   (level A in "bin_limbs_big reads the limbs least significant first").
test "short corner carries through the high half of the central product" {
  let n = 4 * bin_coeff_words_karatsuba_cutoff
  let low = n / 2 - 1
  let a = FixedArray::make(n, 0xffff_ffff_ffff_ffffUL)
  let b = a.copy()
  a[low] = 0xffff_ffff_ffff_fffeUL
  b[low] = 1UL
  for i in 1..<8 {
    b[low + i] = 0UL
  }
  let expected = short_mul_retained(a, n, b, n, n - 2)
  let result = FixedArray::make(n + 2, 0UL)
  bin_limbs_short_split(result, a, n, b, n, n - 2)
  bin_limbs_assert_row(result, 0, n + 2, expected)
}

///|
// oracle: B, S
// source: core BigInt gives the exact truncation, sticky part and side
//   of halfway. At the grid the approximation must decline. The second
//   exact example has product 3*2^(2p-3) + 3*2^(p-2), a halfway case.
// shares: short_mul_check constructs the operands and reads the result.
// primitives: short_mul_check compares against core BigInt as above.
test "short product grid near the split threshold" {
  let n = 4 * bin_coeff_words_karatsuba_cutoff
  for words in [n - 3, n - 2, n - 1, n] {
    let p = 64 * words
    let top = 1N << (p - 1)
    assert_false(short_mul_check(top, top, p))
    assert_false(short_mul_check(top + 1N, top + (top >> 1), p))
    for delta in [0, 1, 63] {
      let x = bin_coeff_sqrt_test_value(p, 271UL) | 1N
      let y = bin_coeff_sqrt_test_value(p - delta, 947UL) | 1N
      assert_true(short_mul_check(x, y, p))
      assert_true(short_mul_check(y, x, p))
    }
  }
}

///|
// oracle: B
// source: the first eligible retained width is n. For p just past
// (n - 5) * 64, both input word counts can still differ by one.
// At the maximum precision, shortening both inputs by 63 bits
// gives the largest possible retained window.
// shares: short_mul_check constructs inputs and reads the result.
// primitives: core BigInt product, quotient by a power of two and remainder.
test "short product crosses a partial word and the widest retained window" {
  let n = 4 * bin_coeff_words_karatsuba_cutoff
  let edge = (n - 5) * 64
  let last = 64 * (bin_coeff_short_product_max_limbs - 1)
  for p in [edge, edge + 1, edge + 2, last - 1, last] {
    let x = bin_coeff_sqrt_test_value(p - 63, 395UL) | 1N
    let y = bin_coeff_sqrt_test_value(p - 63, 748UL) | 1N
    let z = bin_coeff_sqrt_test_value(p, 589UL) | 1N
    assert_true(short_mul_check(x, y, p))
    assert_true(short_mul_check(x, z, p))
    assert_true(short_mul_check(z, x, p))
  }
}

///|
// oracle: A
// source: the retained width is n + 2 for these full-word inputs.
// A three-word operand is too short to supply half of it. At exactly
// n/2 + 1 words it supplies the high part but leaves no low part.
// The latter product is away from a rounding boundary: dividing by
// 2^bits leaves a fractional part of 1/4 + 2^(-bits).
// shares: bin_coeff_test_from_bigint builds both inputs.
test "short product declines a split with a missing low part" {
  let n = 4 * bin_coeff_words_karatsuba_cutoff
  let p = 64 * n
  for bits in [192, 64 * (n / 2 + 1)] {
    let x = bin_coeff_test_from_bigint((1N << bits) - 1N)
    let y = bin_coeff_test_from_bigint((1N << p) - (1N << (bits - 2)) - 1N)
    assert_false(bin_coeff_mul_short_ok(x, y, p))
    let scale = bits + p - 64 * bin_coeff_short_product_limbs(p)
    assert_eq(bin_short_diagonals(x, y, p, scale).length(), 0)
    assert_eq(bin_short_diagonals(y, x, p, scale).length(), 0)
    assert_eq(bin_words_mul_short(x, y, p).length(), 0)
    assert_eq(bin_words_mul_short(y, x, p).length(), 0)
  }
}

///|
// oracle: A, S
// source: the first row must have positive length an - drop.
// shares: only the shared guard is called, never the invalid FFI operation.
test "panic short product rejects an empty first row" {
  bin_limbs_check_short([0UL], [1UL], 1, [1UL], 1, 1)
}

///|
// oracle: A, S
// source: a negative drop would start after the intended diagonal.
// shares: only the shared guard is called.
test "panic short product rejects a negative drop" {
  bin_limbs_check_short([0UL, 0UL, 0UL], [1UL], 1, [1UL], 1, -1)
}

///|
// oracle: A, S
// source: the multiplier must have at least one row.
// shares: only the shared guard is called.
test "panic short product rejects zero rows" {
  bin_limbs_check_short([0UL], [1UL], 1, [1UL], 0, 0)
}

///|
// oracle: A, S
// source: an - drop + bn = 2, so one result word omits the carry.
// shares: only the shared guard is called.
test "panic short corner rejects a missing carry word" {
  bin_limbs_check_short([0UL], [1UL, 2UL, 3UL], 3, [1UL], 1, 2)
}

///|
// oracle: A, S
// source: the two-word destination aliases the multiplier.
// shares: only the shared guard is called.
test "panic short corner rejects overlap with the multiplier" {
  let r : FixedArray[UInt64] = [0UL, 1UL]
  bin_limbs_check_short(r, [1UL, 2UL, 3UL], 3, r, 1, 2)
}

///|
// oracle: B
// source: Exact BigInt multiplication bounds the overlapping-square
//   result from above. Explicitly deleting every term below the desired
//   diagonal bounds it from below. After repair the residual must be
//   less than twice the number of terms on the missing diagonal.
// shares: The production split and repair are under test.
// primitives: bin_limbs_big has its own level A limb order test.
//   The products, masks and shifts use core BigInt.
test "overlapping short product keeps its lower bound through diagonal repair" {
  let cutoff = 4 * bin_coeff_words_karatsuba_cutoff
  let random = { words_state: 0x4711_f510_beef_1ac7UL, }
  let mask = 0xffff_ffff_ffff_ffffUL
  for w in [cutoff, cutoff + 1, cutoff + 2, cutoff + 5, cutoff + 35] {
    let k = 4 * ((4 * w + 12) / 25)
    let overlap = 2 * k - w
    for m in [0, 1, 2] {
      let an = w - 2
      let bn = w - 3
      let drop = an + bn - w
      let a = FixedArray::makei(an, _ => {
        if m == 0 {
          mask
        } else {
          random.next()
        }
      })
      let b = if m == 1 {
        a
      } else {
        FixedArray::makei(bn, _ => if m == 0 { mask } else { random.next() })
      }
      let triangle = short_mul_retained(a, an, b, bn, drop)
      let exact = bin_limbs_big(a, 0, an) * bin_limbs_big(b, 0, bn)
      let r = FixedArray::make(w + 1, mask)
      bin_limbs_short_split(r, a, an, b, bn, drop, overlap~)
      let got = bin_limbs_big(r, 0, w)
      assert_true(got >= triangle)
      assert_true(got << (64 * drop) <= exact)
      bin_short_restore_diagonal(r, a, b, drop, an - k, overlap)
      let repaired = bin_limbs_big(r, 0, w)
      assert_true(repaired >= got)
      let residual = exact - (repaired << (64 * drop))
      assert_true(
        residual >= 0N && residual < BigInt::from_int(2 * drop) << (64 * drop),
      )
      assert_eq(r[w], mask)
    }
  }
}

///|
// oracle: A
// source: Multiply with core BigInt. Compare both magnitude directions
//   and nearest at each cut, including all-ones, point products, source
//   aliasing and declines. Reconstruct the result from its odd integer
//   and total shift, without calling the floating-point finisher.
// shares: bin_coeff_test_from_bigint makes the input arrays and
//   Coeff::to_string converts the output integer for comparison.
test "compact short product agrees with full integers on all three magnitude modes" {
  for n = 4; n <= bin_compact_product_max; n = n + 1 {
    let mut hits = 0
    for q in 0..<64 {
      let p = 64 * n - q
      let point = 1N << (p - 1)
      let ones = (point << 1) - 1N
      let x = bin_coeff_sqrt_test_value(p, (p * 17 + 7).to_uint64()) | 1N
      let y = bin_coeff_sqrt_test_value(p, (p * 23 + 19).to_uint64()) | 1N
      for pair in [(x, y), (x, x), (ones, ones), (point, x), (point + 1N, ones)] {
        let a = bin_coeff_test_from_bigint(pair.0)
        let b = if pair.0 == pair.1 {
          a
        } else {
          bin_coeff_test_from_bigint(pair.1)
        }
        let exact = pair.0 * pair.1
        let cut = exact.bit_length() - p
        let kept = exact >> cut
        let tail = exact - (kept << cut)
        let half = 1N << (cut - 1)
        for mode in 0..<3 {
          let dst = FixedArray::make(n, 0xa5a5UL)
          let shift = bin_compact_product(dst, a.words, b.words, p, mode)
          if shift < 0 {
            for w in dst {
              assert_eq(w, 0xa5a5UL)
            }
            continue
          }
          hits += 1
          assert_true(tail != 0N && tail != half)
          let bump = mode == 2 || (mode == 1 && tail > half)
          let want = (if bump { kept + 1N } else { kept }) << cut
          assert_true(dst[n - 1] != 0UL && (dst[0] & 1UL) == 1UL)
          let got = @string.parse_bigint(bin_coeff_view(dst, n).to_string())
          assert_true(got << shift == want)
        }
      }
    }
    assert_true(hits > 0)
  }
}
