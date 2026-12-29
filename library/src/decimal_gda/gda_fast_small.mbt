///|
/// Fast paths for `add`, `subtract`, `multiply` and `divide` on operands whose
/// coefficients are single-limb values (`DecCoeff::Small`, below 10^18) in an
/// extended context of at most 18 digits. The exact sum, product or scaled
/// quotient is computed on `UInt64` pairs, rounded once to
/// the precision with the context's rounding mode, and the result is built
/// directly, instead of going through the operand preparation, the
/// normalization chain, the finalizer and their flag records. Each function
/// returns `None` outside its range (a NaN, an infinity, a zero, a wide
/// coefficient or precision, a non-extended context, a result whose exponent
/// would be clamped, subnormal or beyond the exponent range, exponents far
/// apart or near the implementation limits, an exact zero sum, an exact
/// quotient, the `ZeroFiveUp` mode), and the general path then answers, so
/// the value, the flags and the next context are those of the general path.

///|
/// `10^0` to `10^19`.
let gda_fast_pow10 : FixedArray[UInt64] = [
  1UL, 10UL, 100UL, 1000UL, 10000UL, 100000UL, 1000000UL, 10000000UL, 100000000UL,
  1000000000UL, 10000000000UL, 100000000000UL, 1000000000000UL, 10000000000000UL,
  100000000000000UL, 1000000000000000UL, 10000000000000000UL, 100000000000000000UL,
  1000000000000000000UL, 10000000000000000000UL,
]

///|
/// High and low words of `10^0` to `10^38`.
let gda_fast_pow10_high : FixedArray[UInt64] = gda_fast_build_pow10(true)

///|
let gda_fast_pow10_low : FixedArray[UInt64] = gda_fast_build_pow10(false)

///|
fn gda_fast_build_pow10(high : Bool) -> FixedArray[UInt64] {
  let table = FixedArray::make(39, 0UL)
  let mut current_high = 0UL
  let mut current_low = 1UL
  for index in 0..<39 {
    table.unsafe_set(index, if high { current_high } else { current_low })
    let carry = current_low.mul_hi(10UL)
    current_high = current_high * 10UL + carry
    current_low = current_low * 10UL
  }
  table
}

///|
/// Operand exponents are limited to this magnitude, far inside the exponent
/// range of every context, so exponent sums never overflow.
let gda_fast_exponent_limit : Int32 = 536870912

///|
/// Number of decimal digits of the nonzero `high * 2^64 + low`.
fn gda_fast_digits128(high : UInt64, low : UInt64) -> Int32 {
  if high == 0UL {
    return dec_coeff_small_digits(low)
  }
  let estimate = ((128 - high.clz()) * 1233) >> 12
  let power_high = gda_fast_pow10_high.unsafe_get(estimate)
  if high > power_high ||
    (high == power_high && low >= gda_fast_pow10_low.unsafe_get(estimate)) {
    estimate + 1
  } else {
    estimate
  }
}

///|
/// `floor((high * 2^64 + low) / divisor)` for `high < divisor` (Hacker's
/// Delight, `divlu`): the quotient fits one word.
fn gda_fast_div_wide(high : UInt64, low : UInt64, divisor : UInt64) -> UInt64 {
  let mask = 0xffff_ffffUL
  let base = 0x1_0000_0000UL
  let shift = divisor.clz()
  let normalized = divisor << shift
  let high_part = if shift == 0 {
    high
  } else {
    (high << shift) | (low >> (64 - shift))
  }
  let low_part = low << shift
  let divisor_high = normalized >> 32
  let divisor_low = normalized & mask
  let digit_high = low_part >> 32
  let digit_low = low_part & mask
  let mut quotient_high = high_part / divisor_high
  let mut remainder = high_part - quotient_high * divisor_high
  while quotient_high >= base ||
        quotient_high * divisor_low > ((remainder << 32) | digit_high) {
    quotient_high -= 1UL
    remainder += divisor_high
    if remainder >= base {
      break
    }
  }
  let middle = (high_part << 32) + digit_high - quotient_high * normalized
  let mut quotient_low = middle / divisor_high
  remainder = middle - quotient_low * divisor_high
  while quotient_low >= base ||
        quotient_low * divisor_low > ((remainder << 32) | digit_low) {
    quotient_low -= 1UL
    remainder += divisor_high
    if remainder >= base {
      break
    }
  }
  (quotient_high << 32) + quotient_low
}

///|
/// For B = 2^64, store floor((B^2-1)/D) - B for each normalized
/// D = 10^k << clz(10^k). The dividend of div_wide has high word
/// B-1-D < D since D >= B/2.
#cfg(target="native")
let gda_power_reciprocals : FixedArray[UInt64] = FixedArray::makei(20, k => {
  let word = gda_fast_pow10.unsafe_get(k)
  let d = word << word.clz()
  let max = 0xffff_ffff_ffff_ffffUL
  gda_fast_div_wide(max - d, max, d)
})

///|
/// Divide the pair by 10^k, 1 <= k <= 19 and high < 10^k. This is
/// Möller and Granlund's Algorithm 4 for 2-by-1 division. The low word
/// of the reciprocal product distinguishes a negative trial remainder
/// from a positive one even when the trial quotient wraps to zero.
#cfg(target="native")
#inline
fn gda_fast_div_power(high : UInt64, low : UInt64, k : Int32) -> UInt64 {
  let divisor = gda_fast_pow10.unsafe_get(k)
  let shift = divisor.clz()
  let d = divisor << shift
  let h = if shift == 0 {
    high
  } else {
    (high << shift) | (low >> (64 - shift))
  }
  let l = low << shift
  let inverse = gda_power_reciprocals.unsafe_get(k)
  let fraction = h * inverse + l
  let mut q = h.mul_hi(inverse) +
    h +
    1UL +
    (if fraction < l { 1UL } else { 0UL })
  let mut r = l - q * d
  if r > fraction {
    q -= 1UL
    r += d
  }
  if r >= d {
    q + 1UL
  } else {
    q
  }
}

///|
#cfg(not(target="native"))
#inline
fn gda_fast_div_power(high : UInt64, low : UInt64, k : Int32) -> UInt64 {
  gda_fast_div_wide(high, low, gda_fast_pow10.unsafe_get(k))
}

///|
/// The compact result is below 10^18, so the same short reciprocal
/// as the decimal product kernel suffices.
#cfg(target="native")
#inline
fn gda_fast_div_compact(high : UInt64, low : UInt64, k : Int32) -> UInt64 {
  @decimal_kernel.dec_coeff_binary_quotient(high, low, k)
}

///|
#cfg(not(target="native"))
#inline
fn gda_fast_div_compact(high : UInt64, low : UInt64, k : Int32) -> UInt64 {
  if high == 0UL {
    low / gda_fast_pow10.unsafe_get(k)
  } else {
    gda_fast_div_power(high, low, k)
  }
}

///|
/// The coefficient of a finite, nonzero, single-limb operand whose exponent
/// is within the limit, or 0 for any other operand (a word, not an `Option`:
/// an `Option[UInt64]` is a heap object).
fn gda_fast_operand(value : Decimal) -> UInt64 {
  if !value.is_finite() ||
    value.exponent10() > gda_fast_exponent_limit ||
    value.exponent10() < -gda_fast_exponent_limit {
    return 0UL
  }
  match value.payload {
    Some(DecCoeff::Small(small)) => small
    _ => 0UL
  }
}

///|
/// Whether the context is inside the range of the fast paths: extended,
/// `1 <= precision <= limit`, and a rounding mode with a plain increment rule.
fn gda_fast_context_ok(
  ctx : GdaContext,
  limit : Int32,
  subset~ : Bool = false,
) -> Bool {
  (ctx.extended() || subset) &&
  ctx.precision() >= 1 &&
  ctx.precision() <= limit &&
  ctx.rounding() != GdaRoundingMode::ZeroFiveUp
}

///|
/// Whether the quotient `kept` (with the discarded part `remainder` of
/// `half * 2`, plus `sticky` for a nonzero part below it) is incremented.
fn gda_fast_increment(
  mode : GdaRoundingMode,
  negative : Bool,
  kept : UInt64,
  remainder : UInt64,
  half : UInt64,
  sticky : Bool,
) -> Bool {
  if remainder == 0UL && !sticky {
    return false
  }
  match mode {
    GdaRoundingMode::Down => false
    GdaRoundingMode::Up => true
    GdaRoundingMode::Ceiling => !negative
    GdaRoundingMode::Floor => negative
    GdaRoundingMode::HalfUp => remainder >= half
    GdaRoundingMode::HalfDown =>
      remainder > half || (remainder == half && sticky)
    GdaRoundingMode::HalfEven =>
      // The bias changes only equality. Every remainder is below 10^19.
      remainder + (if sticky { 1UL } else { kept & 1UL }) > half
    GdaRoundingMode::ZeroFiveUp => false
  }
}

///|
/// Finish a compact magnitude at the target exponent, applying the
/// possible rounding increment after testing tininess.
#inline
fn gda_fast_result(
  negative : Bool,
  kept : UInt64,
  exponent : Int32,
  digits : Int32,
  ctx : GdaContext,
  rounded~ : Bool,
  inexact~ : Bool,
  increment~ : Bool,
) -> GdaOutcome[Decimal]? {
  guard exponent + digits - 1 >= ctx.e_min() else { return None }
  let precision = ctx.precision()
  let mut coefficient = kept + (if increment { 1UL } else { 0UL })
  let mut result_exponent = exponent
  if coefficient == gda_fast_pow10.unsafe_get(precision) {
    coefficient = gda_fast_pow10.unsafe_get(precision - 1)
    result_exponent += 1
  }
  guard result_exponent + digits - 1 <= ctx.e_max() else { return None }
  guard !ctx.clamp() || result_exponent <= ctx.e_max() - precision + 1 else {
    return None
  }
  let value = finite_with_exponent_repr(
    negative,
    DecCoeff::Small(coefficient),
    result_exponent,
    precision,
  )
  Some(gda_complete_plain(value, ctx, rounded, inexact))
}

///|
/// Round the exact magnitude `high * 2^64 + low` of a compact sum
/// or product. Wider cuts and subset cancellations use the general path.
fn gda_fast_finish(
  negative : Bool,
  high : UInt64,
  low : UInt64,
  exponent : Int32,
  ctx : GdaContext,
  min_digits~ : Int32 = 0,
) -> GdaOutcome[Decimal]? {
  let precision = ctx.precision()
  // A single leading carry needs only a division by ten. For
  // L = 10^p, 10 L <= 10^19 < 2^64, so the modular difference
  // low - L is below 9 L exactly when L <= low < 10 L.
  if high == 0UL {
    let limit = gda_fast_pow10.unsafe_get(precision)
    if low - limit < 9UL * limit {
      guard precision + 1 >= min_digits else { return None }
      let kept = low / 10UL
      let remainder = low % 10UL
      let increment = gda_fast_increment(
        ctx.rounding(),
        negative,
        kept,
        remainder,
        5UL,
        false,
      )
      return gda_fast_result(
        negative,
        kept,
        exponent + 1,
        precision,
        ctx,
        rounded=true,
        inexact=remainder != 0UL,
        increment~,
      )
    }
  }
  let digits = gda_fast_digits128(high, low)
  guard digits >= min_digits else { return None }
  if digits <= precision {
    return gda_fast_result(
      negative,
      low,
      exponent,
      digits,
      ctx,
      rounded=false,
      inexact=false,
      increment=false,
    )
  }
  let drop = digits - precision
  guard drop <= 19 else { return None }
  let divisor = gda_fast_pow10.unsafe_get(drop)
  let kept = gda_fast_div_compact(high, low, drop)
  let remainder = low - kept * divisor
  let increment = gda_fast_increment(
    ctx.rounding(),
    negative,
    kept,
    remainder,
    divisor >> 1,
    false,
  )
  gda_fast_result(
    negative,
    kept,
    exponent + drop,
    precision,
    ctx,
    rounded=true,
    inexact=remainder != 0UL,
    increment~,
  )
}

///|
/// `lhs + rhs`, or `lhs - rhs` when `subtract_rhs`.
fn gda_fast_sum(
  lhs : Decimal,
  rhs : Decimal,
  ctx : GdaContext,
  subtract_rhs : Bool,
  subset~ : Bool = false,
  min_digits~ : Int32 = 0,
) -> GdaOutcome[Decimal]? {
  guard gda_fast_context_ok(ctx, 18, subset~) else { return None }
  let left = gda_fast_operand(lhs)
  let right = gda_fast_operand(rhs)
  guard left != 0UL && right != 0UL else { return None }
  let right_negative = rhs.is_signed() != subtract_rhs
  let left_exponent = lhs.exponent10()
  let right_exponent = rhs.exponent10()
  let target = Int32::min(left_exponent, right_exponent)
  let shift = Int32::max(left_exponent, right_exponent) - target
  guard shift <= 19 else { return None }
  // Only one operand needs scaling. The unscaled term fits a signed
  // word. Sign-extend it before adding it to the full 128-bit product.
  let left_above = left_exponent > right_exponent
  let x = if left_above { left } else { right }
  let y = if left_above { right } else { left }
  let mut negative = if left_above { lhs.is_signed() } else { right_negative }
  let power = gda_fast_pow10.unsafe_get(shift)
  let subtract = lhs.is_signed() != right_negative
  let term = if subtract { 0UL - y } else { y }
  let mut low = x * power + term
  let carry = if low < term { 1UL } else { 0UL }
  let mut high = x.mul_hi(power) + carry - (if subtract { 1UL } else { 0UL })
  // A negative difference is at least -y, so only the low word
  // contributes to its magnitude. A zero needs the context sign rule.
  if high == 0xffff_ffff_ffff_ffffUL {
    high = 0UL
    low = 0UL - low
    negative = !negative
  } else if high == 0UL && low == 0UL {
    return None
  }
  gda_fast_finish(negative, high, low, target, ctx, min_digits~)
}

///|
#cfg(target="native")
const GDA_WORD_PRODUCT = true

///|
#cfg(not(target="native"))
const GDA_WORD_PRODUCT = false

///|
fn gda_fast_product(
  lhs : Decimal,
  rhs : Decimal,
  ctx : GdaContext,
  subset~ : Bool = false,
) -> GdaOutcome[Decimal]? {
  guard gda_fast_context_ok(ctx, 18, subset~) else { return None }
  let left = gda_fast_operand(lhs)
  let right = gda_fast_operand(rhs)
  guard left != 0UL && right != 0UL else { return None }
  if GDA_WORD_PRODUCT && ctx.rounding() is HalfEven {
    let precision = ctx.precision()
    let product = @decimal_kernel.dec_coeff_product_nearest(
      left, right, precision,
    )
    if product.digits > 0 {
      let exponent = lhs.exponent10() + rhs.exponent10()
      let adjusted = exponent + product.digits - 1
      guard adjusted >= ctx.e_min() && adjusted <= ctx.e_max() else {
        return None
      }
      let drop = Int32::max(0, product.digits - precision)
      guard !ctx.clamp() || exponent + drop <= ctx.e_max() - precision + 1 else {
        return None
      }
      let value = finite_with_exponent_repr(
        lhs.is_signed() != rhs.is_signed(),
        DecCoeff::Small(product.coefficient),
        exponent + drop,
        precision,
      )
      return Some(gda_complete_plain(value, ctx, drop > 0, product.inexact))
    }
  }
  gda_fast_finish(
    lhs.is_signed() != rhs.is_signed(),
    left.mul_hi(right),
    left * right,
    lhs.exponent10() + rhs.exponent10(),
    ctx,
  )
}

///|
/// Scale to p or p+1 digits. For p <= 18 this quotient is below
/// 10^19 and therefore fits a binary word. A nonzero remainder
/// proves the result is inexact. Otherwise the general path settles
/// the preferred exponent.
fn gda_fast_quotient(
  lhs : Decimal,
  rhs : Decimal,
  ctx : GdaContext,
) -> GdaOutcome[Decimal]? {
  guard gda_fast_context_ok(ctx, 18) else { return None }
  let dividend = gda_fast_operand(lhs)
  let divisor = gda_fast_operand(rhs)
  guard dividend != 0UL && divisor != 0UL else { return None }
  let precision = ctx.precision()
  let scale = precision +
    dec_coeff_small_digits(divisor) -
    dec_coeff_small_digits(dividend)
  guard scale >= 0 && scale <= 19 else { return None }
  let power = gda_fast_pow10.unsafe_get(scale)
  let high = dividend.mul_hi(power)
  let low = dividend * power
  let quotient = gda_fast_div_wide(high, low, divisor)
  let remainder = low - quotient * divisor
  guard remainder != 0UL else { return None }
  // With a discarded digit, a 5 is strictly above half. Without
  // one, compare 2r directly with d to distinguish exact midpoints.
  let drop = quotient >= gda_fast_pow10.unsafe_get(precision)
  let kept = if drop { quotient / 10UL } else { quotient }
  let negative = lhs.is_signed() != rhs.is_signed()
  let increment = gda_fast_increment(
    ctx.rounding(),
    negative,
    kept,
    if drop {
      quotient % 10UL
    } else {
      2UL * remainder
    },
    if drop {
      5UL
    } else {
      divisor
    },
    drop,
  )
  let exponent = lhs.exponent10() -
    rhs.exponent10() -
    scale +
    (if drop { 1 } else { 0 })
  gda_fast_result(
    negative,
    kept,
    exponent,
    precision,
    ctx,
    rounded=true,
    inexact=true,
    increment~,
  )
}
