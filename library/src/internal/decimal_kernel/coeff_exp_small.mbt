///|
/// A nonnegative center in units of 10^-28. With B = 10^14,
/// (high * B + low) / B^2 is its value and 0 <= low < B.
#valtype
priv struct DecExpFixed {
  high : UInt64
  low : UInt64
}

///|
const DEC_EXP_BASE = 100000000000000UL

///|
/// floor(log(10) * 10^28). The integer enclosure in coeff_exp_small_wbtest
/// uses log(10) = 6 atanh(1/3) + 2 atanh(1/9).
let dec_exp_ln10 : DecExpFixed = {
  high: 230258509299404UL,
  low: 56840179914546UL,
}

///|
/// Split floor(x*y/B^2) to within one unit from below. Leave out the
/// product of the two low words, which contributes less than one unit.
/// Truncating the cross terms loses less than one further unit. Inputs
/// are at most 10, so the two quotients by B are both below 10^18.
fn DecExpFixed::mul_down(x : DecExpFixed, y : DecExpFixed) -> DecExpFixed {
  let first = x.high * y.low
  let cross = first + x.low * y.high
  let upper = x.high.mul_hi(y.low) +
    x.low.mul_hi(y.high) +
    (if cross < first { 1UL } else { 0UL })
  let carry = dec_coeff_binary_quotient(upper, cross, 14)
  let main = x.high * y.high
  let total = main + carry
  let top = x.high.mul_hi(y.high) + (if total < main { 1UL } else { 0UL })
  let high = dec_coeff_binary_quotient(top, total, 14)
  { high, low: total - high * DEC_EXP_BASE, }
}

///|
/// Divide by n <= 256. The remainder times B plus low is below 256 B.
#inline
fn DecExpFixed::div_small(x : DecExpFixed, n : UInt64) -> DecExpFixed {
  let high = x.high / n
  { high, low: ((x.high - high * n) * DEC_EXP_BASE + x.low) / n, }
}

///|
/// 0 <= r <= log(10), t = r/16 < 3/20. Evaluate terms through degree
/// 16 as P = 1 + P*t/k. Every exact partial value is below exp(t) < 6/5.
/// An incoming error E in units of 10^-28 grows to at most E/6 + 6/5 + 2
/// after the division and product, hence stays below 4. The Taylor tail is
/// at most (6/5)*(3/20)^17/17! < 10^-28. Before each squaring the exact
/// value is below 4, so the new error is below 8E+2, ending below 21651.
fn DecExpFixed::exp_reduced(r : DecExpFixed) -> DecExpFixed {
  let mut p : DecExpFixed = { high: DEC_EXP_BASE, low: 0UL, }
  for i in 0..<16 {
    let term = p.mul_down(r.div_small((16 - i).to_uint64() * 16UL))
    p = { high: DEC_EXP_BASE + term.high, low: term.low, }
  }
  for _ in 0..<4 {
    p = p.mul_down(p)
  }
  p
}

///|
/// Form the exact input times 10^28 for 0 < x < 10^4. For negative
/// shifts, split before scaling. For positive shifts, prove high < 10^18
/// before multiplying the coefficient by a power of ten.
fn dec_exp_fixed_input(x : UInt64, exponent : Int32) -> DecExpFixed? {
  // Check the compact range even for directly constructed Small words.
  // At exponent -15 a full UInt64 could otherwise exceed 10^4.
  guard x != 0UL &&
    x < dec_coeff_small_limit &&
    exponent >= -28 &&
    exponent <= 3 else {
    return None
  }
  if exponent >= -14 {
    guard x < dec_coeff_word_powers10[4 - exponent] else { return None }
    return Some({ high: x * dec_coeff_word_powers10[14 + exponent], low: 0UL, })
  }
  let divisor = dec_coeff_word_powers10[-14 - exponent]
  let high = x / divisor
  Some({
    high,
    low: (x - high * divisor) * dec_coeff_word_powers10[28 + exponent],
  })
}

///|
/// Subtract y from x, with x >= y.
#inline
fn DecExpFixed::sub(x : DecExpFixed, y : DecExpFixed) -> DecExpFixed {
  let borrow = if x.low < y.low { 1UL } else { 0UL }
  {
    high: x.high - y.high - borrow,
    low: x.low + borrow * DEC_EXP_BASE - y.low,
  }
}

///|
/// For a nonzero finite operand, certify exp(x) at 1..18 digits only
/// if the whole enclosure stays in one normal rounding cell. The callers
/// handle context restrictions and special inputs before this attempt.
/// A declined attempt leaves the original refinement loop untouched.
pub fn dec_coeff_exp_compact(
  coefficient : DecCoeff,
  exponent : Int32,
  negative : Bool,
  precision : Int32,
  mode : DecCoeffRounding,
  e_min : Int32,
  e_max : Int32,
) -> (DecCoeff, Int32)? {
  guard DEC_COEFF_WIDE_PRODUCTS &&
    precision > 0 &&
    precision <= 18 &&
    coefficient is Small(word) &&
    dec_exp_fixed_input(word, exponent) is Some(x) else {
    return None
  }
  let b = DEC_EXP_BASE
  let l = dec_exp_ln10
  // The trial ignores the low digit of log(10). As k < 5000 and the
  // ignored product is below 5000 B, one decrement always suffices.
  let mut k = x.high / l.high
  let low = k * l.low
  let mut product : DecExpFixed = { high: k * l.high + low / b, low: low % b, }
  if product.high > x.high || (product.high == x.high && product.low > x.low) {
    k -= 1UL
    product = product.sub(l)
  }
  let rem = x.sub(product)
  let r = if negative { l.sub(rem) } else { rem }
  let mut decade = if negative { -k.to_int() - 1 } else { k.to_int() }
  guard decade >= e_min && decade < e_max else { return None }
  let y = r.exp_reduced()
  // Replacing log(10) by its lower bound perturbs the residual by
  // less than 5001 units. The exponential derivative is below 11
  // throughout this interval. 21651 + 11*5001 < 100000.
  let radius = 100000UL
  // All decimal rounding boundaries for p <= 18, including decade
  // boundaries, are either at a limb boundary or a multiple of 10^11/2.
  // Keep the interval strictly within one high word first.
  guard y.high >= b && y.high < 10UL * b && y.low > radius && y.low + radius < b else {
    return None
  }
  let mut kept = 0UL
  let mut above_half = false
  if precision < 15 {
    // The retained and halfway boundaries involve only high. The
    // positive low word makes equality there strictly above halfway.
    let divisor = dec_coeff_word_powers10[15 - precision]
    kept = y.high / divisor
    above_half = y.high % divisor >= divisor / 2UL
  } else {
    let divisor = dec_coeff_word_powers10[29 - precision]
    let residue = y.low % divisor
    let half = divisor >> 1
    guard residue > radius &&
      residue + radius < divisor &&
      (residue + radius < half || residue > half + radius) else {
      return None
    }
    kept = y.high * dec_coeff_word_powers10[precision - 15] + y.low / divisor
    above_half = residue > half
  }
  if dec_coeff_pow10_round_increment(
      (kept % 10UL).to_uint(),
      if above_half {
        1
      } else {
        -1
      },
      false,
      mode,
    ) {
    kept += 1UL
    if kept == dec_coeff_word_powers10[precision] {
      kept /= 10UL
      decade += 1
    }
  }
  Some((Small(kept), decade - precision + 1))
}
