///|
/// Knuth's algorithm D on 64-bit digits (issue #19, stage 3): quotient and
/// remainder of two coefficients whose divisor has at least one 64-bit limb.
/// The digit estimate divides 128 by 64 bits and the correction compares
/// 128-bit products, so it needs the high half of a 64 by 64 bit product
/// (`bin_coeff_mul_high`) and `binary_fast_div_wide`.
fn bin_coeff_div_rem_knuth_words(
  numerator : Coeff,
  denominator : Coeff,
) -> (Coeff, Coeff) {
  let numerator_len = bin_coeff_word_len(numerator)
  let denominator_len = bin_coeff_word_len(denominator)
  let normalization_shift = 64 -
    bin_coeff_u64_bits(bin_coeff_word(denominator, denominator_len - 1))
  // a divisor of one limb: one 128 by 64 bit division per limb of the dividend
  if denominator_len == 1 {
    let divisor = bin_coeff_word(denominator, 0)
    let quotient = FixedArray::make(numerator_len, 0UL)
    let mut remainder = 0UL
    let mut index = numerator_len - 1
    while index >= 0 {
      let limb = bin_coeff_word(numerator, index)
      let digit = binary_fast_div_wide(remainder, limb, divisor)
      quotient.unsafe_set(index, digit)
      remainder = limb - digit * divisor
      index -= 1
    }
    return (
      bin_coeff_from_words(quotient, numerator_len),
      Coeff::from_uint64(remainder),
    )
  }
  let divisor = FixedArray::make(denominator_len, 0UL)
  let dividend = FixedArray::make(numerator_len + 1, 0UL)
  if normalization_shift == 0 {
    for index in 0..<denominator_len {
      divisor.unsafe_set(index, bin_coeff_word(denominator, index))
    }
    for index in 0..<numerator_len {
      dividend.unsafe_set(index, bin_coeff_word(numerator, index))
    }
  } else {
    let back = 64 - normalization_shift
    let mut carry = 0UL
    for index in 0..<denominator_len {
      let word = bin_coeff_word(denominator, index)
      divisor.unsafe_set(index, (word << normalization_shift) | carry)
      carry = word >> back
    }
    carry = 0UL
    for index in 0..<numerator_len {
      let word = bin_coeff_word(numerator, index)
      dividend.unsafe_set(index, (word << normalization_shift) | carry)
      carry = word >> back
    }
    dividend.unsafe_set(numerator_len, carry)
  }
  let quotient_len = numerator_len - denominator_len + 1
  let quotient = FixedArray::make(quotient_len, 0UL)
  bin_coeff_knuth_words_core(
    dividend, divisor, denominator_len, quotient, quotient_len,
  )
  let remainder = FixedArray::make(denominator_len, 0UL)
  if normalization_shift == 0 {
    for index in 0..<denominator_len {
      remainder.unsafe_set(index, dividend.unsafe_get(index))
    }
  } else {
    let back = 64 - normalization_shift
    for index in 0..<denominator_len {
      // the word above the divisor is zero after the division
      let word = (dividend.unsafe_get(index) >> normalization_shift) |
        (dividend.unsafe_get(index + 1) << back)
      remainder.unsafe_set(index, word)
    }
  }
  (
    bin_coeff_from_words(quotient, quotient_len),
    bin_coeff_from_words(remainder, denominator_len),
  )
}

///|
/// The reciprocal of the two-word divisor `<d1, d0>` (`d1 >= 2^63`) for
/// `bin_knuth_digit_3by2`: `v = floor((B^3 - 1) / <d1, d0>) - B`, `B = 2^64`.
/// Adapted from Möller and Granlund, "Improved division by invariant
/// integers", IEEE Transactions on Computers 60(2), 2011, Algorithm 6.
/// Include d0 in the initial wide division. With D = d1 B + d0,
///
///   M = B + v = floor((B²-1-d0)/d1),  M D = (M d1 + d0) B + v d0.
///
/// The high dividend word B-1-d1 is below d1. By construction
/// B <= M < 2B, and B²-d1 <= M d1 + d0 < B². Increasing M by
/// one would therefore reach B³ even before the last product.
/// Adding v d0 crosses B³ exactly when its high half carries out
/// of p, the low word of M d1 + d0. The excess is then < B² <= 2D,
/// so one or two decrements give the exact reciprocal.
fn bin_knuth_reciprocal_3by2(d1 : UInt64, d0 : UInt64) -> UInt64 {
  let mut v = binary_fast_div_wide(d1.lnot(), d0.lnot(), d1)
  let mut p = d1 * v + d0
  let t_low = v * d0
  let t_high = bin_coeff_mul_high(v, d0)
  p += t_high
  if p < t_high {
    v -= 1UL
    if p > d1 || (p == d1 && t_low >= d0) {
      v -= 1UL
    }
  }
  v
}

///|
/// `floor(<u2, u1, u0> / <d1, d0>)` for `d1 >= 2^63` and `<u2, u1> <
/// <d1, d0>` (the quotient fits one word), with the reciprocal `v =
/// bin_knuth_reciprocal_3by2(d1, d0)`. Möller and Granlund, "Improved division
/// by invariant integers", IEEE Transactions on Computers 60(2), 2011,
/// Algorithm 5 (DIV3BY2), Theorem 3: with `<q1, q0> = (B + v) u2 + u1`, the candidate `q1 + 1` has
/// the remainder `re = U - (q1 + 1) D` in `c - B^2 <= re < c` for `c = max(B^2 -
/// D, q0 B)`, so `re` is determined by its value modulo `B^2` and the
/// comparison of its high word with `q0`: if `r1 >= q0` the candidate is one
/// too large (`re` is negative, modulo `B^2` it is above `c`), and if `re >= D`
/// (rarely) it is one too small. The two adjustments are written without
/// branches on the unpredictable one.
/// Place the two words of the remainder in the dividend. The caller can
/// subtract the other divisor words without repeating either product.
#inline
fn bin_knuth_digit_3by2(
  words : FixedArray[UInt64],
  start : Int32,
  u2 : UInt64,
  u1 : UInt64,
  u0 : UInt64,
  d1 : UInt64,
  d0 : UInt64,
  v : UInt64,
) -> UInt64 {
  // line 1 and 2: <q1, q0> = v * u2 + <u2, u1>
  let q_low_product = v * u2
  let q_low = q_low_product + u1
  let q_high = bin_coeff_mul_high(v, u2) +
    u2 +
    (if q_low < q_low_product { 1UL } else { 0UL })
  // lines 3 to 5: <r1, r0> = (<u1 - q1 d1, u0> - q1 d0 - <d1, d0>) mod B^2
  let t_low = d0 * q_high
  let t_high = bin_coeff_mul_high(d0, q_high)
  let r1_start = u1 - q_high * d1
  let r0_first = u0 - t_low
  let r1_first = r1_start - t_high - (if u0 < t_low { 1UL } else { 0UL })
  let mut r0 = r0_first - d0
  let mut r1 = r1_first - d1 - (if r0_first < d0 { 1UL } else { 0UL })
  let mut q = q_high + 1UL
  // lines 7 to 9: undo the increment when `r1 >= q0`
  let mask = 0UL - (if r1 >= q_low { 1UL } else { 0UL })
  q += mask
  let r0_sum = r0 + (d0 & mask)
  r1 = r1 + (d1 & mask) + (if r0_sum < r0 { 1UL } else { 0UL })
  r0 = r0_sum
  // lines 10 to 12: the unlikely second adjustment
  if r1 > d1 || (r1 == d1 && r0 >= d0) {
    q += 1UL
    r1 = r1 - d1 - (if r0 < d0 { 1UL } else { 0UL })
    r0 -= d0
  }
  words.unsafe_set(start, r0)
  words.unsafe_set(start + 1, r1)
  q
}

///|
/// Restore a negative residual by adding back precisely the words used
/// in the trial. The high carry cancels the borrow out of this window.
fn bin_knuth_add_back(
  dividend : FixedArray[UInt64],
  offset : Int32,
  divisor : FixedArray[UInt64],
  skip : Int32,
  n : Int32,
) -> Unit {
  let mut carry = 0UL
  for i in skip..<n {
    let v = dividend.unsafe_get(offset + i)
    let sum = v + divisor.unsafe_get(i)
    let total = sum + carry
    carry = if sum < v || total < sum { 1UL } else { 0UL }
    dividend.unsafe_set(offset + i, total)
  }
}

///|
fn bin_knuth_complement(
  w : FixedArray[UInt64],
  first : Int32,
  limit : Int32,
) -> Unit {
  for i in first..<limit {
    w.unsafe_set(i, w.unsafe_get(i).lnot())
  }
}

///|
/// A full step uses n words. A short step uses only the leading
/// min(n, k+1) words, with two for the last digit. The top two have
/// already been subtracted by DIV3BY2. If f is the carry plus borrow
/// from the remaining row, the two-word residual becomes r - f.
/// Underflow is possible only when its high word was zero.
///
/// Complement active words below the initial high pair once. On a
/// row of m words, (B^m-1-W)+qD is the complement of W-qD modulo B^m,
/// and its carry is precisely the outgoing subtraction borrow. Each
/// following high pair is stored in ordinary form by DIV3BY2. Short
/// rows begin at or above n-1 and only the last trial touches n-2.
/// The root kernel can already supply all words below the initial
/// leading pair complemented when it halves the previous remainder.
#inline
fn bin_knuth_digits(
  w : FixedArray[UInt64],
  d : FixedArray[UInt64],
  n : Int32,
  quotient : FixedArray[UInt64],
  count : Int32,
  reciprocal : UInt64,
  short : Bool,
  complemented : Bool,
) -> Bool {
  let d1 = d.unsafe_get(n - 1)
  let d0 = d.unsafe_get(n - 2)
  if !complemented {
    bin_knuth_complement(w, if short { n - 2 } else { 0 }, n + count - 2)
  }
  for k = count - 1; k >= 0; k = k - 1 {
    let top = k + n
    let start = top - 2
    let u2 = w.unsafe_get(top)
    let u1 = w.unsafe_get(top - 1)
    let u0 = w.unsafe_get(start).lnot()
    if u2 == 0UL && u1 < d1 {
      w.unsafe_set(start, u0)
      quotient.unsafe_set(k, 0UL)
      continue
    }
    if u2 > d1 || (u2 == d1 && u1 >= d0) {
      if short {
        return false
      }
      // The previous full remainder is below D. Hence the top pair
      // must equal the leading pair of D. In this case W >= B*T,
      // D-T < B^(n-2), and B*(D-T) < D, so floor(W/D) = B-1.
      let digit = 0xffff_ffff_ffff_ffffUL
      w.unsafe_set(top - 1, u1.lnot())
      ignore(bin_limbs_addmul_1(w, k, d, 0, n, digit))
      bin_knuth_complement(w, start, top)
      quotient.unsafe_set(k, digit)
      continue
    }
    let mut digit = bin_knuth_digit_3by2(
      w, start, u2, u1, u0, d1, d0, reciprocal,
    )
    let skip = if short { Int32::max(0, n - 1 - k) } else { 0 }
    if skip < n - 2 {
      let folded = bin_limbs_addmul_1(w, k + skip, d, skip, n - 2 - skip, digit)
      let low = w.unsafe_get(start)
      w.unsafe_set(start, low - folded)
      if low < folded {
        let high = w.unsafe_get(start + 1)
        w.unsafe_set(start + 1, high - 1UL)
        if high == 0UL {
          digit -= 1UL
          bin_knuth_complement(w, k + skip, start)
          bin_knuth_add_back(w, k, d, skip, n)
          bin_knuth_complement(w, k + skip, start)
        }
      }
    }
    quotient.unsafe_set(k, digit)
  }
  if !short {
    bin_knuth_complement(w, 0, n - 2)
  }
  true
}

///|
/// The quotient loop of Knuth's algorithm D on 64-bit digits. `divisor` has
/// `denominator_len >= 2` limbs with the top bit set; `dividend` has
/// `quotient_len + denominator_len` limbs (normalised by the same shift, the top
/// limb holding the bits shifted out). The quotient limbs go to `quotient`
/// (first `quotient_len` limbs). The remainder is left in
/// `dividend[0 ..< denominator_len]`.
fn bin_coeff_knuth_words_core(
  dividend : FixedArray[UInt64],
  divisor : FixedArray[UInt64],
  denominator_len : Int32,
  quotient : FixedArray[UInt64],
  quotient_len : Int32,
) -> Unit {
  let reciprocal = bin_knuth_divisor_reciprocal(divisor, denominator_len)
  bin_knuth_with_reciprocal(
    dividend, divisor, denominator_len, quotient, quotient_len, reciprocal,
  )
}

///|
fn bin_knuth_divisor_reciprocal(
  divisor : FixedArray[UInt64],
  n : Int32,
) -> UInt64 {
  bin_knuth_reciprocal_3by2(
    divisor.unsafe_get(n - 1),
    divisor.unsafe_get(n - 2),
  )
}

///|
fn bin_knuth_with_reciprocal(
  dividend : FixedArray[UInt64],
  divisor : FixedArray[UInt64],
  denominator_len : Int32,
  quotient : FixedArray[UInt64],
  quotient_len : Int32,
  reciprocal : UInt64,
) -> Unit {
  ignore(
    bin_knuth_digits(
      dividend, divisor, denominator_len, quotient, quotient_len, reciprocal, false,
      false,
    ),
  )
  // The fused rows leave the consumed high words as scratch. Right
  // shifting the remainder reads exactly one word above its end.
  if quotient_len > 0 {
    dividend.unsafe_set(denominator_len, 0UL)
  }
}

///|
/// Longest divisor, in limbs, that the exact packed Knuth division
/// (`bin_coeff_div_scaled_quotient`) handles, exclusive. It was the threshold of
/// the Burnikel-Ziegler division (96 limbs) and is kept at that value on its
/// own: the packed quotient `2q + s` has only ever run below it. Raising it
/// needs a measurement against what those operands take otherwise and a
/// differential test over the new range.
let bin_coeff_div_scaled_max_words : Int32 = 96

///|
/// Whether `bin_coeff_div_scaled_quotient` handles `dividend * 2^scale` over
/// `divisor`: a divisor of 2 to 95 limbs (Knuth's algorithm; a one-limb divisor
/// or the Burnikel-Ziegler range goes to the general division) and a numerator
/// of at least the divisor's width.
pub fn bin_coeff_div_scaled_ok(
  dividend : Coeff,
  scale : Int32,
  divisor : Coeff,
) -> Bool {
  let denominator_len = bin_coeff_word_len(divisor)
  denominator_len >= 2 &&
  denominator_len < bin_coeff_div_scaled_max_words &&
  scale >= 0 &&
  !dividend.is_zero() &&
  dividend.bit_length() + scale >= divisor.bit_length()
}

///|
/// Return 2q + s in a fresh array. For N = dividend * 2^scale and
/// D = divisor, q = floor(N/D) and s records a nonzero remainder.
/// Requires `bin_coeff_div_scaled_ok`. The top limbs may be zero.
///
/// Divide 2N directly. Its quotient is 2q plus a bit that is set when
/// the original remainder is at least D/2. OR that bit with the new
/// remainder flag to get s, even when the original remainder was D/2.
///
/// With `deferred` additional whole words of scaling, D must be odd.
/// An exact result stays at the initial scale. Otherwise continue from
/// the remainder at scale + 64 * deferred. Powers of two cannot cancel
/// a nonzero remainder modulo odd D, so the low bit identifies the scale.
pub fn bin_words_div_scaled_quotient(
  dividend : Coeff,
  scale : Int32,
  divisor : Coeff,
  deferred~ : Int32 = 0,
) -> FixedArray[UInt64] {
  let denominator_len = bin_coeff_word_len(divisor)
  let numerator_bits = dividend.bit_length() + scale
  // One extra numerator bit can use the spare top quotient limb.
  let numerator_len = numerator_bits / 64 + 1
  let normalization_shift = 64 -
    bin_coeff_u64_bits(bin_coeff_word(divisor, denominator_len - 1))
  let work = bin_coeff_words_shifted(
    dividend,
    scale + 1 + normalization_shift,
    numerator_len + 1,
  )
  let normalized = bin_knuth_normalized_divisor(divisor, normalization_shift)
  let quotient_len = numerator_len - denominator_len + 1
  let capacity = (numerator_bits + 63) / 64 - denominator_len + 2
  let quotient = FixedArray::make(capacity, 0UL)
  // Both passes need the same leading limbs and reciprocal.
  let reciprocal = bin_knuth_divisor_reciprocal(normalized, denominator_len)
  bin_knuth_with_reciprocal(
    work, normalized, denominator_len, quotient, quotient_len, reciprocal,
  )
  let mut index = 0
  while index < denominator_len && work.unsafe_get(index) == 0UL {
    index += 1
  }
  if index == denominator_len {
    return quotient
  }
  if deferred == 0 {
    quotient.unsafe_set(0, quotient.unsafe_get(0) | 1UL)
    return quotient
  }
  // Write B = 2^64. The normalized remainder R is below the normalized
  // divisor, so floor(R * B^deferred / D) fits the low deferred words.
  // The prefix above them is final and is never divided a second time.
  let remainder = FixedArray::make(deferred + denominator_len, 0UL)
  FixedArray::unsafe_blit(remainder, deferred, work, 0, denominator_len)
  let extended = FixedArray::make(deferred + capacity, 0UL)
  FixedArray::unsafe_blit(extended, deferred, quotient, 0, capacity)
  bin_knuth_with_reciprocal(
    remainder, normalized, denominator_len, extended, deferred, reciprocal,
  )
  extended.unsafe_set(0, extended.unsafe_get(0) | 1UL)
  extended
}

///|
/// `bin_words_div_scaled_quotient` as a coefficient, with the same ownership.
pub fn bin_coeff_div_scaled_quotient(
  dividend : Coeff,
  scale : Int32,
  divisor : Coeff,
) -> Coeff {
  let words = bin_words_div_scaled_quotient(dividend, scale, divisor)
  bin_coeff_from_words(words, words.length())
}

///|
/// Longest divisor, in limbs, that the short division handles; longer ones
/// are left to the exact division (Burnikel-Ziegler from 96 limbs).
let bin_coeff_short_division_max_words : Int32 = 256

///|
/// Extra bits that the caller adds to the scale of a short division, so that
/// the approximate quotient carries guard bits under the rounding position
/// (the error bound of `bin_coeff_div_short_quotient` is a few hundred units).
pub let bin_coeff_short_division_guard_bits : Int32 = 32

///|
/// Whether `bin_coeff_div_short_quotient` handles `dividend * 2^scale` over
/// `divisor`: a divisor of 2 to 256 limbs and a numerator at least as wide as
/// the divisor.
pub fn bin_coeff_div_short_ok(
  dividend : Coeff,
  scale : Int32,
  divisor : Coeff,
) -> Bool {
  let denominator_len = bin_coeff_word_len(divisor)
  denominator_len >= 2 &&
  denominator_len <= bin_coeff_short_division_max_words &&
  scale >= 0 &&
  !dividend.is_zero() &&
  dividend.bit_length() + scale >= divisor.bit_length()
}

///|
/// The quotient loop of Knuth's algorithm D with a truncated divisor (the
/// base case of Harvey and Zimmermann's ShortDiv). Let B = 2^64. D has n
/// normalized words. T retains the leading two words of D and clears the
/// others. At digit k >= 1, D_k clears the lowest max(0, n - 1 - k) words.
///
/// For each window W require W < B*T so the trial floor(W/T) fits in a word.
/// Since T <= D_k < T + B^(n-2), this trial is at most one above floor(W/D_k).
/// Subtract its row and add back D_k if necessary. The remainder is below
/// D_k, so sliding the window cannot drop a nonzero high word.
///
/// At k = 0 take the trial q directly. The conceptual divisor is D_0 = T,
/// so R = W - q*T is in [0,T). No further digit needs the remainder.
/// The returned Q therefore satisfies N = Q*D + R - S, where S is the
/// sum of q_k*(D - D_k)*B^k. Only k < n - 1 can contribute, each term
/// is below B^n, and 0 <= S < (n - 1)*B^n.
fn bin_coeff_knuth_short_core(
  dividend : FixedArray[UInt64],
  divisor : FixedArray[UInt64],
  denominator_len : Int32,
  quotient : FixedArray[UInt64],
  quotient_len : Int32,
) -> Bool {
  let reciprocal = bin_knuth_divisor_reciprocal(divisor, denominator_len)
  bin_knuth_digits(
    dividend, divisor, denominator_len, quotient, quotient_len, reciprocal, true,
    false,
  )
}

///|
/// One limb of a complemented row. With digit, factor, carry and
/// input word below B, the sum is at most (B-1)^2 + 2(B-1) = B²-1.
#inline
fn bin_knuth_fold_word(
  w : FixedArray[UInt64],
  i : Int32,
  factor : UInt64,
  digit : UInt64,
  carry : UInt64,
) -> UInt64 {
  let low = factor * digit
  let high = bin_coeff_mul_high(factor, digit)
  let sum = low + w.unsafe_get(i)
  let total = sum + carry
  w.unsafe_set(i, total)
  high +
  (if sum < low { 1UL } else { 0UL }) +
  (if total < sum { 1UL } else { 0UL })
}

///|
/// Write T = d1 B + d0, M = B + v, R = B³ - M T, so 1 <= R <= T.
/// The middle word of M T, complemented, is r = floor((R-1)/B).
/// Then e = floor(r M/B) fits a word because r B < T. Moreover
///
///   0 <= B R/T - e = B (R-r B)/T + r R/(B T) + frac(r M/B) < 4.
fn bin_knuth_next_inverse(d1 : UInt64, d0 : UInt64, v : UInt64) -> UInt64 {
  let r = (v * d1 + d0 + bin_coeff_mul_high(v, d0)).lnot()
  r + bin_coeff_mul_high(r, v)
}

///|
/// For U = u2 B² + u1 B + u0 and x = U/T < B, expand
/// B x = (u2 + u1/B + u0/B²) (M + R/T). The integer
///
///   A = u2 M + u1 + high(u1 v) + high(u2 e)
///
/// is low by less than 9. The two floors each lose < 1, using e
/// loses < 4, and the terms from u1 R/(B T) and u0 B/T are < 1
/// and < 2 respectively. Hence the high word is the exact digit,
/// except possibly when adding 8 would carry. Use DIV3BY2 there.
#inline
fn bin_knuth_short_digit(
  w : FixedArray[UInt64],
  offset : Int32,
  u2 : UInt64,
  u1 : UInt64,
  u0 : UInt64,
  d1 : UInt64,
  d0 : UInt64,
  v : UInt64,
  e : UInt64,
) -> UInt64 {
  let a = v * u2
  let b = bin_coeff_mul_high(v, u1)
  let c = bin_coeff_mul_high(e, u2)
  let x = a + u1
  let y = b + c
  let low = x + y
  if low > 0xffff_ffff_ffff_fff7UL {
    return bin_knuth_digit_3by2(w, offset, u2, u1, u0, d1, d0, v)
  }
  let q = u2 +
    bin_coeff_mul_high(v, u2) +
    (if x < a { 1UL } else { 0UL }) +
    (if y < b { 1UL } else { 0UL }) +
    (if low < x { 1UL } else { 0UL })
  let t = q * d0
  let high = u1 -
    q * d1 -
    bin_coeff_mul_high(q, d0) -
    (if u0 < t { 1UL } else { 0UL })
  w.unsafe_set(offset, u0 - t)
  w.unsafe_set(offset + 1, high)
  q
}

///|
/// Add rows of lengths n, n+1, n+2 to the same n-word input
/// starting at r[1]. Their carry words extend that input. This
/// implementation also selects the assembly rows on Apple arm64.
fn bin_knuth_three_rows(
  r : FixedArray[UInt64],
  a : FixedArray[UInt64],
  skip : Int32,
  n : Int32,
  q0 : UInt64,
  q1 : UInt64,
  q2 : UInt64,
) -> Unit {
  let c0 = bin_limbs_addmul_1(r, 1, a, skip + 2, n, q0)
  r.unsafe_set(n + 1, c0)
  let c1 = bin_limbs_addmul_1(r, 1, a, skip + 1, n + 1, q1)
  r.unsafe_set(n + 2, c1)
  let c2 = bin_limbs_addmul_1(r, 1, a, skip, n + 2, q2)
  r.unsafe_set(n + 3, c2)
}

///|
/// The input w is the complement of the count+2 active numerator
/// words, formed during normalization. A successful return replaces
/// it by an ordinary quotient and two zero scratch words.
/// In the short loop all active rows start at or above n-1. Only
/// DIV3BY2 reads word n-2. Remove these n-2 unused low words from
/// the work array and carry the leading pair separately. At digit k
/// the last input to DIV3BY2 is w[k]. The remaining row ends just
/// before k, so that slot is free for the quotient as soon as the
/// digit is computed. Two high scratch words hold the trial remainder.
/// Check the leading pair against t = d1 B + d0 once. DIV3BY2
/// returns a remainder below t. The folded product only reduces it,
/// and we decline on underflow, so all later trials fit as well.
///
/// In the long triangular part, group three consecutive digits.
/// First subtract their rows using just four leading divisor words.
/// This makes a provisional remainder below the four-word prefix.
/// The rest of all three rows starts at w[1]. Subtract that part
/// together, declining on a negative result. A nonnegative result
/// is still below the prefix. Every digit then contributes exactly
/// its original D_k product, so the bound on the omitted sum S
/// holds without requiring the same digits at intermediate steps.
///
/// The last trial is floor((u2 B² + x) / t) with 0 <= x < B².
/// Since B+v = floor((B³-1)/t), u2 (B+v)/B is low by at most
/// u2/B + x/t < 3. Rounding down and adding 3 overestimates the
/// trial by at most 3. For n >= 3 the omitted term at k=0 costs
/// less than B^(n-1), so S/D + 3 < 2(n-2+1/B) + 3 < 2n.
/// For n=2 keep the exact last trial, as no terms are omitted.
fn bin_knuth_short_in_place(
  w : FixedArray[UInt64],
  count : Int32,
  d : FixedArray[UInt64],
  n : Int32,
  reciprocal : UInt64,
) -> Bool {
  if n >= 64 && count >= 25 {
    return bin_knuth_short_groups(w, count, d, n, reciprocal)
  }
  let d1 = d.unsafe_get(n - 1)
  let d0 = d.unsafe_get(n - 2)
  let mut u2 = w.unsafe_get(count + 1).lnot()
  let mut u1 = w.unsafe_get(count).lnot()
  guard u2 < d1 || (u2 == d1 && u1 < d0) else { return false }
  for k = count - 1; k > 0; k = k - 1 {
    let u0 = w.unsafe_get(k).lnot()
    let digit = bin_knuth_digit_3by2(w, count, u2, u1, u0, d1, d0, reciprocal)
    u2 = w.unsafe_get(count + 1)
    u1 = w.unsafe_get(count)
    let len = Int32::min(k - 1, n - 2)
    if len > 0 {
      let folded = bin_knuth_short_fold(w, k, d, n, len, digit)
      let borrow = if u1 < folded { 1UL } else { 0UL }
      guard u2 >= borrow else { return false }
      u2 -= borrow
      u1 -= folded
    }
    w.unsafe_set(k, digit)
  }
  bin_knuth_short_last(w, count, n, u2, u1, d1, d0, reciprocal)
}

///|
/// The extended reciprocal is only useful with the long grouped
/// loop. The shorter path keeps its original DIV3BY2 trial.
fn bin_knuth_short_groups(
  w : FixedArray[UInt64],
  count : Int32,
  d : FixedArray[UInt64],
  n : Int32,
  reciprocal : UInt64,
) -> Bool {
  let d1 = d.unsafe_get(n - 1)
  let d0 = d.unsafe_get(n - 2)
  let mut u2 = w.unsafe_get(count + 1).lnot()
  let mut u1 = w.unsafe_get(count).lnot()
  guard u2 < d1 || (u2 == d1 && u1 < d0) else { return false }
  let extension = bin_knuth_next_inverse(d1, d0, reciprocal)
  let mut group = 0
  for k = count - 1; k > 0; k = k - 1 {
    let u0 = w.unsafe_get(k).lnot()
    let digit = bin_knuth_short_digit(
      w, count, u2, u1, u0, d1, d0, reciprocal, extension,
    )
    u2 = w.unsafe_get(count + 1)
    u1 = w.unsafe_get(count)
    if k >= 24 && k < n && group == 0 {
      group = 3
    }
    let len = if group > 0 { 2 } else { Int32::min(k - 1, n - 2) }
    if len > 0 {
      let folded = bin_knuth_short_fold(w, k, d, n, len, digit)
      let borrow = if u1 < folded { 1UL } else { 0UL }
      guard u2 >= borrow else { return false }
      u2 -= borrow
      u1 -= folded
    }
    if group > 0 {
      group -= 1
      if group == 0 {
        // At the last digit k the three pending rows have lengths
        // k-3, k-2, k-1. Save the prefix's two low words before
        // receiving the three carry words in w[k-2..=k].
        let a = w.unsafe_get(k - 2)
        let b = w.unsafe_get(k - 1)
        bin_limbs_short_three(
          w,
          d,
          n - k - 3,
          k - 3,
          digit,
          w.unsafe_get(k + 1),
          w.unsafe_get(k + 2),
        )
        let low = a + w.unsafe_get(k - 2)
        let sum = b + w.unsafe_get(k - 1)
        let high = sum + (if low < a { 1UL } else { 0UL })
        w.unsafe_set(k - 2, low)
        w.unsafe_set(k - 1, high)
        let carry = (if sum < b { 1UL } else { 0UL }) +
          (if high < sum { 1UL } else { 0UL })
        // Subtract separately. The carry plus the third word can be B.
        let rest = u1 - w.unsafe_get(k)
        let borrow = (if rest > u1 { 1UL } else { 0UL }) +
          (if rest < carry { 1UL } else { 0UL })
        guard u2 >= borrow else { return false }
        u2 -= borrow
        u1 = rest - carry
      }
    }
    w.unsafe_set(k, digit)
  }
  bin_knuth_short_last(w, count, n, u2, u1, d1, d0, reciprocal)
}

///|
#inline
fn bin_knuth_short_fold(
  w : FixedArray[UInt64],
  k : Int32,
  d : FixedArray[UInt64],
  n : Int32,
  len : Int32,
  digit : UInt64,
) -> UInt64 {
  if len <= 3 {
    // The last three short rows each end just below the trial
    // pair. Their offsets are fixed relative to k and n.
    let mut carry = 0UL
    if len == 3 {
      carry = bin_knuth_fold_word(w, k - 3, d.unsafe_get(n - 5), digit, 0UL)
    }
    if len >= 2 {
      carry = bin_knuth_fold_word(w, k - 2, d.unsafe_get(n - 4), digit, carry)
    }
    bin_knuth_fold_word(w, k - 1, d.unsafe_get(n - 3), digit, carry)
  } else {
    bin_limbs_addmul_1(w, k - len, d, n - 2 - len, len, digit)
  }
}

///|
#inline
fn bin_knuth_short_last(
  w : FixedArray[UInt64],
  count : Int32,
  n : Int32,
  u2 : UInt64,
  u1 : UInt64,
  d1 : UInt64,
  d0 : UInt64,
  reciprocal : UInt64,
) -> Bool {
  let lower = u2 + bin_coeff_mul_high(u2, reciprocal)
  let last = if n > 2 && lower <= 0xffff_ffff_ffff_fffcUL {
    lower + 3UL
  } else {
    bin_knuth_digit_3by2(
      w,
      count,
      u2,
      u1,
      w.unsafe_get(0).lnot(),
      d1,
      d0,
      reciprocal,
    )
  }
  w.unsafe_set(0, last)
  w.unsafe_set(count, 0UL)
  w.unsafe_set(count + 1, 0UL)
  true
}

///|
/// Return a fresh array holding an approximate quotient Q for
/// N = dividend * 2^scale and D = divisor. The top words may be zero.
/// Requires `bin_coeff_div_short_ok`. For nonpositive precision or an
/// inconclusive rounding test return the shared empty
/// `bin_decline_words` array so the caller can divide exactly.
///
/// Normalize N and D by the same power of two. The short loop gives
/// N = (Q-e)*D + R - S with 0 <= R < T <= D and 0 <= e+S/D < 2n
/// even with the last-digit estimate of bin_knuth_short_in_place.
/// Consequently Q - 2n < N/D < Q + 1.
///
/// Let m = bit_length(Q) - precision - 1. Representable values and
/// midpoints in this binade lie on the grid of multiples of 2^m.
/// If Q mod 2^m exceeds 2n, the exact quotient stays above the previous
/// grid point. The next grid point is an integer at least Q + 1. Neither
/// value reaches it. The grid includes the powers of two at both ends of
/// the binade, so the bit length, all rounding decisions and the inexact
/// flag agree. No test on the upper side is needed.
pub fn bin_words_div_short_quotient(
  dividend : Coeff,
  scale : Int32,
  divisor : Coeff,
  precision : Int32,
) -> FixedArray[UInt64] {
  let denominator_len = bin_coeff_word_len(divisor)
  let gap = dividend.bit_length() + scale - divisor.bit_length()
  guard gap >= 0 && precision > 0 else { return bin_decline_words }
  let normalization_shift = 64 -
    bin_coeff_u64_bits(bin_coeff_word(divisor, denominator_len - 1))
  // The normalized numerator has 64n+gap bits. Taking c=floor(gap/64)+1
  // gives N < B^(n+c)/2 <= D B^c, so a higher trial would be zero.
  // The triangular product can deliver the same short quotient bound
  // directly for a normalized equal-width pair with one extra output word.
  if denominator_len >= 4 &&
    denominator_len <= bin_compact_quotient_max &&
    gap / 64 == denominator_len {
    let margin = gap - precision - 1
    if margin >= bin_coeff_short_division_guard_bits && margin < 64 {
      let w = bin_guarded_quotient(
        dividend, divisor, normalization_shift, scale,
      )
      if w.length() != 0 &&
        (w.unsafe_get(0) & ((1UL << margin) - 1UL)) >
        (2 * denominator_len).to_uint64() {
        return w
      }
    }
  }
  let quotient_len = gap / 64 + 1
  let normalized = bin_knuth_normalized_divisor(divisor, normalization_shift)
  let compact_shift = scale + normalization_shift - 64 * (denominator_len - 2)
  let quotient = if compact_shift >= 0 {
    let work = bin_coeff_shifted_xor(
      dividend,
      compact_shift,
      quotient_len + 2,
      0xffff_ffff_ffff_ffffUL,
    )
    let reciprocal = bin_knuth_divisor_reciprocal(normalized, denominator_len)
    guard bin_knuth_short_in_place(
      work, quotient_len, normalized, denominator_len, reciprocal,
    ) else {
      return bin_decline_words
    }
    work
  } else {
    let work = bin_coeff_words_shifted(
      dividend,
      scale + normalization_shift,
      denominator_len + quotient_len,
    )
    let q = FixedArray::make(quotient_len, 0UL)
    guard bin_coeff_knuth_short_core(
      work, normalized, denominator_len, q, quotient_len,
    ) else {
      return bin_decline_words
    }
    q
  }
  // N/D > 2^(gap-1) and Q > N/D - 1, so bit_length(Q) >= gap.
  // A certificate on the finer grid covers both possible binades.
  let margin = gap - precision - 1
  if margin >= bin_coeff_short_division_guard_bits &&
    margin < 64 &&
    (quotient.unsafe_get(0) & ((1UL << margin) - 1UL)) >
    (2 * denominator_len).to_uint64() {
    return quotient
  }
  // the quotient limbs, trimmed
  let mut used = quotient_len
  while used > 0 && quotient.unsafe_get(used - 1) == 0UL {
    used -= 1
  }
  if used == 0 {
    return bin_decline_words
  }
  let bits = (used - 1) * 64 + bin_coeff_u64_bits(quotient.unsafe_get(used - 1))
  let spacing_bits = bits - precision - 1
  if spacing_bits < bin_coeff_short_division_guard_bits {
    return bin_decline_words
  }
  // A successful final estimate gives Q - 2n < N / D < Q + 1.
  // The next grid point is an integer, so only check the distance
  // above the lower grid point. Its low word has to exceed 2n or
  // a higher word within the spacing bits must be nonzero.
  let mut bound = (2 * denominator_len).to_uint64()
  let full = spacing_bits / 64
  for index in 0..<full {
    if quotient.unsafe_get(index) > bound {
      return quotient
    }
    bound = 0UL
  }
  // bits > spacing_bits, so word full exists even for a zero mask.
  let mask = (1UL << (spacing_bits % 64)) - 1UL
  if (quotient.unsafe_get(full) & mask) > bound {
    quotient
  } else {
    bin_decline_words
  }
}

///|
/// `bin_words_div_short_quotient` as a coefficient (`Coeff::zero()` when it
/// declines), with the same ownership.
pub fn bin_coeff_div_short_quotient(
  dividend : Coeff,
  scale : Int32,
  divisor : Coeff,
  precision : Int32,
) -> Coeff {
  let words = bin_words_div_short_quotient(dividend, scale, divisor, precision)
  if words.length() == 0 {
    Coeff::zero()
  } else {
    bin_coeff_from_words(words, words.length())
  }
}

///|
/// The divisor is only read. When it already has its top bit set,
/// borrow the significant prefix. The digit loops stop at divisor.used.
fn bin_knuth_normalized_divisor(
  divisor : Coeff,
  shift : Int32,
) -> FixedArray[UInt64] {
  if shift == 0 {
    divisor.words
  } else {
    bin_coeff_words_shifted(divisor, shift, divisor.used)
  }
}
