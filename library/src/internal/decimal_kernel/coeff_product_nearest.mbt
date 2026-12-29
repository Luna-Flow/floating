///|
/// A nonzero nearest-even product that still fits the requested
/// precision. A zero digit count declines unsupported inputs and
/// a rounding carry, leaving normalization to the general path.
#valtype
pub struct DecCoeffNearestProduct {
  coefficient : UInt64
  digits : Int32
  inexact : Bool
}

///|
/// For d = 10^k, B = 2^64 and P = 2^(floor(log2(d))-2), the
/// word table gives m = floor(ceil(4 B P / d)/4). With a = P/d
/// in (1/8, 1/4], the error B a - m is in (-1/4, 3/4].
/// For X < 10^18 d < B d / 16 and t = floor(X/P), this implies
///   -1/8 < X/d - t m/B < a + 3/(64 a) <= 1/2.
/// Thus for q = floor(t m/B), the signed trial remainder
/// r = X - q d lies in (-d/8, 3d/2). Only q and q + 1 can
/// be nearest. Exactness includes both 0 and d as remainders.
#inline
fn dec_coeff_product_cut(
  high : UInt64,
  low : UInt64,
  k : Int32,
  digits : Int32,
) -> DecCoeffNearestProduct {
  let s = dec_coeff_power10_log2(k) - 2
  let m = dec_coeff_word_reciprocal.unsafe_get(k) >> 2
  let d = dec_coeff_word_powers10.unsafe_get(k)
  let t = (high << (64 - s)) | (low >> s)
  let q = t.mul_hi(m)
  let r = low - q * d
  // The integer r + parity - d/2 - 1 lies in (-3d/4, d).
  // Its low word is below d exactly when it is nonnegative,
  // since 7d/4 < B even at k = 19.
  let up = r + (q & 1UL) - (d >> 1) - 1UL < d
  {
    coefficient: q + (if up { 1UL } else { 0UL }),
    digits,
    inexact: r != 0UL && r != d,
  }
}

///|
/// Round x*y at a positive precision of at most 18. The caller
/// handles the exponent and status. Wider cuts use decimal words.
pub fn dec_coeff_product_nearest(
  x : UInt64,
  y : UInt64,
  precision : Int32,
) -> DecCoeffNearestProduct {
  let declined : DecCoeffNearestProduct = {
    coefficient: 0UL,
    digits: 0,
    inexact: false,
  }
  guard x > 0UL &&
    x < dec_coeff_small_limit &&
    y > 0UL &&
    y < dec_coeff_small_limit &&
    precision >= 1 &&
    precision <= 18 else {
    return declined
  }
  let high = x.mul_hi(y)
  let low = x * y
  let digits = dec_coeff_binary_product_digits(high, low)
  let k = digits - precision
  if k <= 0 {
    return { coefficient: low, digits, inexact: false, }
  }
  guard k <= 19 else { return declined }
  let rounded = dec_coeff_product_cut(high, low, k, digits)
  if rounded.coefficient == dec_coeff_word_powers10.unsafe_get(precision) {
    declined
  } else {
    rounded
  }
}
