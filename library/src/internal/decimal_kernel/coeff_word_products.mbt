///|
/// The native backend has a 64-by-64 multiply with both halves.
/// The other backends keep the base-10^9 column kernels.
#cfg(target="native")
const DEC_COEFF_WIDE_PRODUCTS = true

///|
#cfg(not(target="native"))
const DEC_COEFF_WIDE_PRODUCTS = false

///|
/// Return floor(X / W) for W = 10^18 and X = hi * 2^64 + lo < 2 W^2.
/// With t = floor(X / 2^58) < 2^63 and M = floor(2^122 / W),
/// X/W - t M/2^64 < 2^58/W + 1/2 < 1. The trial quotient is exact
/// or one short. The trial remainder is below 2 W, so even after
/// word wraparound the low word gives the entire remainder.
#inline
fn dec_coeff_word_carry(hi : UInt64, lo : UInt64) -> UInt64 {
  let t = (hi << 6) | (lo >> 58)
  let q = t.mul_hi(5316911983139663491UL)
  if lo - q * dec_coeff_small_limit >= dec_coeff_small_limit {
    q + 1UL
  } else {
    q
  }
}

///|
#cfg(target="native")
fn dec_coeff_round_small_product(
  x : UInt64,
  y : UInt64,
  precision : Int32,
  negative : Bool,
  mode : DecCoeffRounding,
) -> DecCoeffRounded {
  dec_coeff_round_binary_words(x.mul_hi(y), x * y, precision, negative, mode)
}

///|
/// Width of a positive two-word magnitude below 10^36.
#inline
fn dec_coeff_binary_product_digits(high : UInt64, low : UInt64) -> Int32 {
  let w = dec_coeff_small_limit
  if high == 0UL {
    dec_coeff_small_digits(low)
  } else {
    // 2^64 <= X < 10^36. Compare to the estimated power of ten
    // as a two-word binary product 10^18 * 10^(estimate-18).
    let estimate = ((128 - high.clz()) * 1233) >> 12
    let factor = dec_coeff_word_powers10[estimate - 18]
    let top = factor.mul_hi(w)
    if high > top || (high == top && low >= factor * w) {
      estimate + 1
    } else {
      estimate
    }
  }
}

///|
/// A compact product or an aligned compact sum has magnitude below
/// (10^18)^2. Keep the two binary words until rounding to at most
/// 18 digits. A cut beyond 19 places needs decimal words instead.
#cfg(target="native")
fn dec_coeff_round_binary_words(
  high : UInt64,
  low : UInt64,
  precision : Int32,
  negative : Bool,
  mode : DecCoeffRounding,
) -> DecCoeffRounded {
  let w = dec_coeff_small_limit
  let digits = dec_coeff_binary_product_digits(high, low)
  let drop = digits - precision
  if drop <= 0 {
    return { magnitude: Small(low), digits, inexact: false, }
  }
  if drop > 19 {
    let upper = dec_coeff_word_carry(high, low)
    return dec_coeff_round_words(
      upper,
      low - upper * w,
      precision,
      negative,
      mode,
    )
  }
  let divisor = dec_coeff_word_powers10[drop]
  let quotient = dec_coeff_binary_quotient(high, low, drop)
  dec_coeff_round_word_remainder(
    quotient,
    low - quotient * divisor,
    divisor,
    false,
    digits,
    negative,
    mode,
  )
}

///|
/// Divide X = high * 2^64 + low by d = 10^k with 1 <= k <= 19
/// and X/d < W = 10^18. For s = floor(log2(d)) - 1, the table
/// holds M = ceil(2^(65+s)/d). Then (M-1) >> 1 = floor(2^(64+s)/d).
/// Truncating X/2^s and this reciprocal loses less than
/// 1/2 + 4W/2^64 < 3/4 in the quotient. Hence the trial remainder
/// is below 7d/4 < 2^64, and one comparison is enough.
#inline
pub fn dec_coeff_binary_quotient(
  high : UInt64,
  low : UInt64,
  k : Int32,
) -> UInt64 {
  guard k >= 1 && k <= 19 else {
    abort("dec_coeff_binary_quotient expects a cut in 1..=19")
  }
  let d = dec_coeff_word_powers10.unsafe_get(k)
  let s = dec_coeff_power10_log2(k) - 1
  let m = dec_coeff_word_reciprocal.unsafe_get(k)
  if high == 0UL {
    // Halving the numerator and the even divisor preserves the
    // quotient. Rounding upward adds less than 1/(d/2).
    return (low >> 1).mul_hi(m) >> s
  }
  let t = (high << (64 - s)) | (low >> s)
  let q = t.mul_hi((m - 1UL) >> 1)
  if low - q * d >= d {
    q + 1UL
  } else {
    q
  }
}

///|
#inline
fn dec_coeff_pair_low(units : ArrayView[UInt32]) -> UInt64 {
  units[0].to_uint64() + units[1].to_uint64() * dec_coeff_wide_base
}

///|
#inline
fn dec_coeff_pair_high(units : ArrayView[UInt32]) -> UInt64 {
  let top = if units.length() == 4 { units[3].to_uint64() } else { 0UL }
  units[2].to_uint64() + top * dec_coeff_wide_base
}

///|
/// Combine 19 to 36 digits and round, including a carry to 10^precision.
/// The exact digit count in DecCoeffRounded stays independent of that carry.
#inline
fn dec_coeff_finish_pair(
  high : UInt64,
  low : UInt64,
  precision : Int32,
  increment : Bool,
) -> DecCoeff {
  let low = low + (if increment { 1UL } else { 0UL })
  if low == dec_coeff_small_limit {
    let high = high + 1UL
    if high == dec_coeff_word_powers10[precision - 18] {
      return dec_coeff_power10_repr(precision)
    }
    return Pair(high, 0UL)
  }
  Pair(high, low)
}

///|
/// Both inputs have 19 to 36 digits. The caller bounds the discarded
/// count to [18,36]. In base W = 10^18 the exact product has four
/// columns z3 z2 z1 z0 (z3 may be zero). Only the middle column has
/// two products, and 2(W-1)^2 + W-1 < 2 W^2.
fn dec_coeff_product_pair(
  a : UInt64,
  b : UInt64,
  c : UInt64,
  d : UInt64,
  precision : Int32,
  negative : Bool,
  mode : DecCoeffRounding,
) -> DecCoeffRounded {
  let w = dec_coeff_small_limit
  let first = a * c
  let carry0 = dec_coeff_word_carry(a.mul_hi(c), first)
  let z0 = first - carry0 * w
  let cross = a * d
  let pair = cross + b * c
  let middle = pair + carry0
  let upper = a.mul_hi(d) +
    b.mul_hi(c) +
    (if pair < cross { 1UL } else { 0UL }) +
    (if middle < pair { 1UL } else { 0UL })
  let carry1 = dec_coeff_word_carry(upper, middle)
  let z1 = middle - carry1 * w
  let last = b * d
  let end = last + carry1
  let z3 = dec_coeff_word_carry(
    b.mul_hi(d) + (if end < last { 1UL } else { 0UL }),
    end,
  )
  let z2 = end - z3 * w
  let digits = if z3 > 0UL {
    54 + dec_coeff_small_digits(z3)
  } else {
    36 + dec_coeff_small_digits(z2)
  }
  dec_coeff_round_pair(
    z3,
    z2,
    z1,
    z0,
    digits,
    digits - precision - 18,
    precision,
    negative,
    mode,
  )
}

///|
/// Shift the top three words by 0 to 18 places, then round to the
/// two retained words. The fourth word lies entirely below the cut.
#inline
fn dec_coeff_round_pair(
  z3 : UInt64,
  z2 : UInt64,
  z1 : UInt64,
  z0 : UInt64,
  digits : Int32,
  cut : Int32,
  precision : Int32,
  negative : Bool,
  mode : DecCoeffRounding,
) -> DecCoeffRounded {
  let w = dec_coeff_small_limit
  let divisor = dec_coeff_word_powers10[cut]
  let scale = dec_coeff_word_powers10[18 - cut]
  let q2 = dec_coeff_div_word_pow10(z2, cut)
  let q1 = dec_coeff_div_word_pow10(z1, cut)
  let high = z3 * scale + q2
  let low = (z2 - q2 * divisor) * scale + q1
  let residue = if cut == 0 { z0 } else { z1 - q1 * divisor }
  let half = (if cut == 0 { w } else { divisor }) >> 1
  let sticky = cut != 0 && z0 != 0UL
  let inexact = residue != 0UL || sticky
  let increment = inexact &&
    dec_coeff_word_increment(low, residue, half, sticky, negative, mode)
  let magnitude = dec_coeff_finish_pair(high, low, precision, increment)
  { magnitude, digits, inexact, }
}

///|
/// The product has either dx+dy or dx+dy-1 digits.
#inline
fn dec_coeff_product_pair_fits(
  x : UInt64,
  y : UInt64,
  precision : Int32,
) -> Bool {
  let total = 36 + dec_coeff_small_digits(x) + dec_coeff_small_digits(y)
  total >= precision + 19 && total <= precision + 36
}
