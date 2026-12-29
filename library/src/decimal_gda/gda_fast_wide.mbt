///|
/// The fast path of `add` and `subtract` for coefficients of up to four limbs
/// (at most 36 digits) in an extended context of at most 36 digits, the size
/// between `gda_fast_sum` (one limb) and `gda_add_plain` (any size): the
/// operands are read into 128-bit binary words, aligned, summed and rounded
/// once there. The result fits one or two base-10^18 words.
/// Each function returns `None` outside its range (an
/// aligned sum of 2^128 or more, a shift above 19 places, more than 19 digits
/// discarded, an exact zero sum, a result whose exponent would be clamped,
/// subnormal or beyond the range, the modes and contexts that `gda_fast_sum`
/// excludes), and the next route answers, so the value, the conditions and the
/// next context are those of the general route.

///|
/// Only finite, nonzero one- and two-word coefficients with bounded exponents.
fn gda_fast_wide_operand(value : Decimal) -> Bool {
  if !value.is_finite() ||
    value.exponent10() > gda_fast_exponent_limit ||
    value.exponent10() < -gda_fast_exponent_limit {
    return false
  }
  match value.payload {
    Some(DecCoeff::Small(small)) => small != 0UL
    Some(DecCoeff::Pair(_, _)) => true
    _ => false
  }
}

///|
#valtype
priv struct GdaWideWords {
  high : UInt64
  low : UInt64
}

///|
/// Each half has at most two base-10^9 limbs. The entire coefficient
/// is below 10^36, so the carry from the low word fits the upper word.
#inline
fn gda_fast_wide_words(coeff : DecCoeff) -> GdaWideWords {
  match coeff {
    DecCoeff::Small(word) => { high: 0UL, low: word, }
    DecCoeff::Pair(top, bottom) => {
      let low = top * dec_coeff_small_limit + bottom
      let high = top.mul_hi(dec_coeff_small_limit) +
        (if low < bottom { 1UL } else { 0UL })
      { high, low, }
    }
    DecCoeff::Limbs(_, _) => abort("wide sum expects at most 36 digits")
  }
}

///|
/// `lhs + rhs`, or `lhs - rhs` when `subtract_rhs`.
fn gda_fast_wide_sum(
  lhs : Decimal,
  rhs : Decimal,
  ctx : GdaContext,
  subtract_rhs : Bool,
  subset~ : Bool = false,
  min_digits~ : Int32 = 0,
) -> GdaOutcome[Decimal]? {
  guard gda_fast_context_ok(ctx, 36, subset~) else { return None }
  guard gda_fast_wide_operand(lhs) && gda_fast_wide_operand(rhs) else {
    return None
  }
  let right_negative = rhs.is_signed() != subtract_rhs
  let target = Int32::min(lhs.exponent10(), rhs.exponent10())
  let left_shift = lhs.exponent10() - target
  let right_shift = rhs.exponent10() - target
  guard left_shift <= 19 && right_shift <= 19 else { return None }
  guard lhs.payload is Some(a) && rhs.payload is Some(b) else { return None }
  let left = gda_fast_wide_words(a)
  let right = gda_fast_wide_words(b)
  let mut left_high = left.high
  let mut left_low = left.low
  let mut right_high = right.high
  let mut right_low = right.low
  // Width 2, the alignment: the operand with the larger exponent is multiplied
  // by 10^shift (shift at most 19, so the power is one word), and the product
  // must stay below 2^128 = 3.40e38: `high.mul_hi(power) == 0` and
  // no carry out of `high * power + carry` say so before any other arithmetic.
  // What fits: a 36-digit operand (below 10^36) always fits at the exponent gap
  // 2 (below 10^38); at the gap 3 it fits only below 3.40e35 (10^35 times 10^3
  // is 10^38: taken; 36 nines times 10^3 is above 2^128: declined). The same
  // shape for a 34-digit operand: always at the gap 4, at the gap 5 only below
  // 3.40e33. Shorter operands fit larger gaps.
  // Everything else returns `None` here, with nothing computed on the sum.
  if left_shift > 0 {
    let power = gda_fast_pow10.unsafe_get(left_shift)
    guard left_high.mul_hi(power) == 0UL else { return None }
    let carry = left_low.mul_hi(power)
    let high = left_high * power + carry
    guard high >= carry else { return None }
    left_high = high
    left_low = left_low * power
  }
  if right_shift > 0 {
    let power = gda_fast_pow10.unsafe_get(right_shift)
    guard right_high.mul_hi(power) == 0UL else { return None }
    let carry = right_low.mul_hi(power)
    let high = right_high * power + carry
    guard high >= carry else { return None }
    right_high = high
    right_low = right_low * power
  }
  if lhs.is_signed() == right_negative {
    let low = left_low + right_low
    let carry = if low < left_low { 1UL } else { 0UL }
    let partial = left_high + right_high
    let high = partial + carry
    // Width 3, the sum: the aligned operand is below 2^128 and the other one
    // below 10^36, so the sum can still reach 2^128; a carry out of the high
    // word (either addition) declines. The difference of two words never wraps:
    // the smaller is subtracted from the larger by the branches below.
    guard partial >= left_high && high >= partial else { return None }
    gda_fast_wide_finish(lhs.is_signed(), high, low, target, ctx, min_digits~)
  } else if left_high > right_high ||
    (left_high == right_high && left_low > right_low) {
    let borrow = if left_low < right_low { 1UL } else { 0UL }
    gda_fast_wide_finish(
      lhs.is_signed(),
      left_high - right_high - borrow,
      left_low - right_low,
      target,
      ctx,
      min_digits~,
    )
  } else if left_high == right_high && left_low == right_low {
    None
  } else {
    let borrow = if right_low < left_low { 1UL } else { 0UL }
    gda_fast_wide_finish(
      right_negative,
      right_high - left_high - borrow,
      right_low - left_low,
      target,
      ctx,
      min_digits~,
    )
  }
}

///|
/// Rounds the positive `high * 2^64 + low` times `10^exponent` to the precision
/// of `ctx` and completes the operation, as `gda_fast_finish` does for a
/// value of up to 128 bits, with the rounded value of up to 36 digits as two
/// words and its limbs written once.
fn gda_fast_wide_finish(
  negative : Bool,
  high : UInt64,
  low : UInt64,
  exponent : Int32,
  ctx : GdaContext,
  min_digits~ : Int32 = 0,
) -> GdaOutcome[Decimal]? {
  let precision = ctx.precision()
  let digits = gda_fast_digits128(high, low)
  guard digits >= min_digits else { return None }
  let mut kept_high = high
  let mut kept_low = low
  let mut result_exponent = exponent
  let mut rounded = false
  let mut inexact = false
  if digits > precision {
    let drop = digits - precision
    guard drop <= 19 else { return None }
    let divisor = gda_fast_pow10.unsafe_get(drop)
    // Width 4, the division by 10^drop (a word, drop at most 19): the quotient
    // is two words, and `gda_fast_div_power(high, low, drop)` returns one
    // word for `high < divisor`. It is used within
    // that contract: the high quotient word is `high / divisor` and the
    // remainder of that division is below `divisor`, so it is the `high`
    // argument of the call that gives the low quotient word; the remainder of
    // the whole division is then `low - quotient_low * divisor` modulo 2^64
    // (it is below `divisor`, a word).
    let quotient_high = high / divisor
    let carry_in = high - quotient_high * divisor
    let quotient_low = gda_fast_div_power(carry_in, low, drop)
    let remainder = low - quotient_low * divisor
    rounded = true
    inexact = remainder != 0UL
    kept_high = quotient_high
    kept_low = quotient_low
    if gda_fast_increment(
        ctx.rounding(),
        negative,
        quotient_low,
        remainder,
        divisor >> 1,
        false,
      ) {
      kept_low += 1UL
      if kept_low == 0UL {
        kept_high += 1UL
      }
    }
    result_exponent += drop
    if kept_high == gda_fast_pow10_high.unsafe_get(precision) &&
      kept_low == gda_fast_pow10_low.unsafe_get(precision) {
      // the increment carried into 10^precision
      kept_high = gda_fast_pow10_high.unsafe_get(precision - 1)
      kept_low = gda_fast_pow10_low.unsafe_get(precision - 1)
      result_exponent += 1
    }
  }
  // tininess is judged before rounding: the unrounded value must be normal
  let result_digits = if rounded { precision } else { digits }
  let adjusted = result_exponent + result_digits - 1
  guard exponent + digits - 1 >= ctx.e_min() && adjusted <= ctx.e_max() else {
    return None
  }
  guard !ctx.clamp() || result_exponent <= ctx.e_max() - precision + 1 else {
    return None
  }
  let coefficient = if result_digits <= 18 {
    DecCoeff::Small(kept_low)
  } else {
    // A value below 10^36 has two base-10^18 words. The quotient
    // by 10^18 is itself below 10^18.
    let top = gda_fast_div_compact(kept_high, kept_low, 18)
    DecCoeff::Pair(top, kept_low - top * dec_coeff_small_limit)
  }
  let value = finite_with_exponent_repr(
    negative, coefficient, result_exponent, precision,
  )
  Some(gda_complete_plain(value, ctx, rounded, inexact))
}
