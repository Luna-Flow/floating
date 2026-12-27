///|
// Rounding decisions as pure functions of a coefficient and the digits that
// were discarded. They answer one question, "does the kept magnitude grow by
// one unit in the last place?", for the eight rounding directions; the
// standard-specific code around them (precision, exponent range, flags,
// subnormal and overflow handling) stays in `decimal` and `decimal_gda`.

///|
/// The eight rounding directions. Each decimal package converts its own
/// rounding-mode type into this one; the kernel does not know either type.
#derive(Eq)
pub(all) enum DecCoeffRounding {
  HalfEven
  HalfUp
  HalfDown
  Down
  Ceiling
  Floor
  Up
  ZeroFiveUp
}

///|
/// Whether `quotient` is incremented when the exact value is
/// `quotient + remainder / divisor` with `0 <= remainder < divisor`.
fn dec_coeff_should_increment_bigint(
  quotient : BigInt,
  remainder : BigInt,
  divisor : BigInt,
  negative : Bool,
  mode : DecCoeffRounding,
) -> Bool {
  if remainder.is_zero() {
    return false
  }
  match mode {
    Down => false
    Ceiling => !negative
    Floor => negative
    Up => true
    HalfEven => {
      let twice = remainder * BigInt::from_int(2)
      if twice > divisor {
        true
      } else if twice < divisor {
        false
      } else {
        !(quotient % BigInt::from_int(2)).is_zero()
      }
    }
    HalfUp => remainder * BigInt::from_int(2) >= divisor
    HalfDown => remainder * BigInt::from_int(2) > divisor
    ZeroFiveUp => {
      let last = quotient % BigInt::from_int(10)
      last.is_zero() || last == BigInt::from_int(5)
    }
  }
}

///|
// Mirrors decNumber's coefficient-first rounding step: compare the remainder
// against one-half ulp, then apply the mode-specific increment rule.
pub fn dec_coeff_should_increment(
  quotient : DecCoeff,
  remainder : DecCoeff,
  divisor : DecCoeff,
  negative : Bool,
  mode : DecCoeffRounding,
) -> Bool {
  if remainder.is_zero() {
    return false
  }
  match mode {
    Down => false
    Ceiling => !negative
    Floor => negative
    Up => true
    HalfEven => {
      let half_cmp = dec_coeff_compare_repr(
        dec_coeff_multiply_by_unit_repr(remainder, 2),
        divisor,
      )
      half_cmp > 0 || (half_cmp == 0 && dec_coeff_is_odd(quotient))
    }
    HalfUp =>
      dec_coeff_compare_repr(
        dec_coeff_multiply_by_unit_repr(remainder, 2),
        divisor,
      ) >=
      0
    HalfDown =>
      dec_coeff_compare_repr(
        dec_coeff_multiply_by_unit_repr(remainder, 2),
        divisor,
      ) >
      0
    ZeroFiveUp => {
      let last = dec_coeff_limb_at(quotient, 0).reinterpret_as_int() % 10
      last == 0 || last == 5
    }
  }
}

///|
/// `numerator / denominator` rounded to an integer in the given direction.
pub fn dec_coeff_round_div_bigint(
  numerator : BigInt,
  denominator : BigInt,
  negative : Bool,
  mode : DecCoeffRounding,
) -> BigInt {
  guard numerator >= BigInt::from_int(0) else {
    abort("dec_coeff_round_div_bigint expects non-negative numerator")
  }
  guard denominator > BigInt::from_int(0) else {
    abort("denominator must be positive")
  }
  let quotient = numerator / denominator
  let remainder = numerator % denominator
  if dec_coeff_should_increment_bigint(
      quotient, remainder, denominator, negative, mode,
    ) {
    quotient + BigInt::from_int(1)
  } else {
    quotient
  }
}

///|
/// `numerator / denominator` rounded to an integer in the given direction.
pub fn dec_coeff_round_div(
  numerator : DecCoeff,
  denominator : DecCoeff,
  negative : Bool,
  mode : DecCoeffRounding,
) -> DecCoeff {
  guard !denominator.is_zero() else {
    abort("dec_coeff_round_div expects denominator > 0")
  }
  let (quotient, remainder) = dec_coeff_div_rem_repr(numerator, denominator)
  if dec_coeff_should_increment(
      quotient, remainder, denominator, negative, mode,
    ) {
    dec_coeff_magnitude_add_unit(quotient, 1)
  } else {
    quotient
  }
}

///|
/// Whether the kept magnitude grows by one unit when `10^shift` divides the
/// numerator with a nonzero remainder: `half_cmp` is the sign of
/// `2 * remainder - 10^shift`, `last_limb` the lowest limb of the quotient.
fn dec_coeff_pow10_round_increment(
  last_limb : UInt32,
  half_cmp : Int32,
  negative : Bool,
  mode : DecCoeffRounding,
) -> Bool {
  match mode {
    Down => false
    Ceiling => !negative
    Floor => negative
    Up => true
    ZeroFiveUp => {
      let last = last_limb.reinterpret_as_int() % 10
      last == 0 || last == 5
    }
    HalfEven => half_cmp > 0 || (half_cmp == 0 && (last_limb & 0x01U) == 1U)
    HalfUp => half_cmp >= 0
    HalfDown => half_cmp > 0
  }
}

///|
/// Whether any of the first count little-endian limbs is nonzero.
#inline
fn dec_coeff_lower_nonzero(src : Array[UInt32], count : Int32) -> Bool {
  for index in 0..<count {
    if src[index] != 0U {
      return true
    }
  }
  false
}

///|
/// Classify the discarded suffix before overwriting the input. The first
/// discarded block is a remainder in [0, 2 * half). Lower limbs affect
/// only an exact zero or a tie. The return value packs the inexact bit
/// and the comparison with half as has_remainder + 2 * (half_cmp + 1).
#inline
fn dec_coeff_round_info_bits(
  src : Array[UInt32],
  count : Int32,
  remainder : Int32,
  half : Int32,
) -> Int32 {
  if remainder == 0 {
    return if dec_coeff_lower_nonzero(src, count) { 1 } else { 0 }
  }
  if remainder < half {
    1
  } else if remainder > half || dec_coeff_lower_nonzero(src, count) {
    5
  } else {
    3
  }
}

///|
/// On native targets mul_hi computes a word quotient without an
/// integer divide. For 0 <= x < 10^9 and d = 10^cut, 1 <= cut <= 8,
/// the error in x * ceil(2^64/d) / 2^64 is below x/2^64 < 1/d.
/// Its integer part is therefore exactly floor(x/d).
#cfg(target="native")
let dec_coeff_inverse_power : FixedArray[UInt64] = FixedArray::makei(
  dec_coeff_dpun,
  cut => {
    if cut == 0 {
      0UL
    } else {
      0xffff_ffff_ffff_ffffUL / dec_coeff_word_powers10[cut] + 1UL
    }
  },
)

///|
#cfg(target="native")
#inline
fn dec_coeff_limb_div_pow10(limb : UInt32, cut : Int32) -> Int32 {
  limb.to_uint64().mul_hi(dec_coeff_inverse_power[cut]).to_int()
}

///|
#cfg(not(target="native"))
#inline
fn dec_coeff_limb_div_pow10(limb : UInt32, cut : Int32) -> Int32 {
  limb.reinterpret_as_int() / dec_coeff_powers[cut]
}

///|
/// Shift a trimmed coefficient right by 0 < shift < digits decimal
/// places. The first quotient word also gives the discarded remainder.
/// The destination can be the source because each limb is read before
/// the loop can reach it as a destination.
fn dec_coeff_shift_right_info(
  src : Array[UInt32],
  src_len : Int32,
  shift : Int32,
  dst : Array[UInt32],
) -> Int32 {
  let whole = shift / dec_coeff_dpun
  let cut = shift - whole * dec_coeff_dpun
  if cut == 0 {
    let index = whole - 1
    let info = dec_coeff_round_info_bits(
      src,
      index,
      src[index].reinterpret_as_int(),
      dec_coeff_base / 2,
    )
    for i in 0..<(src_len - whole) {
      dst[i] = src[whole + i]
    }
    return info
  }
  let divisor = dec_coeff_powers[cut]
  let multiplier = dec_coeff_powers[dec_coeff_dpun - cut]
  let first = src[whole]
  let mut current = dec_coeff_limb_div_pow10(first, cut)
  let info = dec_coeff_round_info_bits(
    src,
    whole,
    first.reinterpret_as_int() - current * divisor,
    divisor / 2,
  )
  // A partial-limb shift removes either zero or one more limb.
  // Each pair of adjacent source limbs supplies one complete limb.
  let pairs = src_len - whole - 1
  for index in 0..<pairs {
    let limb = src[whole + index + 1]
    let quotient = dec_coeff_limb_div_pow10(limb, cut)
    let rest = limb.reinterpret_as_int() - quotient * divisor
    dst[index] = (current + rest * multiplier).reinterpret_as_uint()
    current = quotient
  }
  // Only a nonzero quotient of the top limb contributes another limb.
  if current != 0 {
    dst[pairs] = current.reinterpret_as_uint()
  }
  info
}

///|
/// Finishes a `digits`-digit quotient in `units[0..len)` (limbs below the base,
/// no leading zero limb): adds the rounding unit in place when `increment`,
/// carrying through the limbs and appending one limb only when every limb
/// carried, and builds the coefficient (two limbs or fewer are always below
/// `10^18`, hence `Small`).
fn dec_coeff_finish_owned_units(
  units : Array[UInt32],
  len : Int32,
  digits : Int32,
  increment : Bool,
) -> DecCoeff {
  let mut len = len
  let mut digits = digits
  if units.length() > len {
    units.truncate(len)
  }
  if increment {
    let mut index = 0
    while index < len {
      let value = units[index] + 1U
      if value == 1000000000U {
        units[index] = 0U
        index += 1
      } else {
        units[index] = value
        break
      }
    }
    // The known width changes only if a carry reaches the top limb.
    if index == len {
      units.push(1U)
      len += 1
      digits += 1
    } else if index == len - 1 {
      digits = index * dec_coeff_dpun +
        dec_coeff_small_digits(units[index].to_uint64())
    }
  }
  if len <= 2 {
    let high = if len == 2 {
      units[1].to_uint64() * dec_coeff_wide_base
    } else {
      0UL
    }
    return Small(units[0].to_uint64() + high)
  }
  Limbs(units, digits)
}

///|
/// `numerator / 10^shift` rounded to an integer in the given direction, and
/// whether the division was inexact. A coefficient of more than one word is
/// shifted and rounded in one pass into one new array (the rounding unit is
/// added there in place); only the whole-value cases (`shift` at least the
/// digit count) take the general path through
/// `dec_coeff_div_pow10_round_info_repr`.
pub fn dec_coeff_round_div_pow10(
  numerator : DecCoeff,
  shift : Int32,
  negative : Bool,
  mode : DecCoeffRounding,
) -> (DecCoeff, Bool) {
  guard shift >= 0 else {
    abort("dec_coeff_round_div_pow10 expects non-negative shift")
  }
  if numerator is Limbs(units, digits) && shift > 0 && shift < digits {
    let kept = digits - shift
    let out_len = dec_coeff_d2u(kept)
    let result = Array::make(out_len, 0U)
    let info = dec_coeff_shift_right_info(units, units.length(), shift, result)
    let has_remainder = (info & 1) == 1
    let increment = has_remainder &&
      dec_coeff_pow10_round_increment(
        result[0],
        (info >> 1) - 1,
        negative,
        mode,
      )
    return (
      dec_coeff_finish_owned_units(result, out_len, kept, increment),
      has_remainder,
    )
  }
  let (quotient, has_remainder, half_cmp) = dec_coeff_div_pow10_round_info_repr(
    numerator, shift,
  )
  if !has_remainder {
    return (quotient, false)
  }
  let should_increment = dec_coeff_pow10_round_increment(
    dec_coeff_limb_at(quotient, 0),
    half_cmp,
    negative,
    mode,
  )
  (
    if should_increment {
      dec_coeff_magnitude_add_unit(quotient, 1)
    } else {
      quotient
    },
    has_remainder,
  )
}

///|
/// The same rounding for a caller that owns the limb array of a value of
/// `digits` digits (`units.length() == ceil(digits / 9)`, limbs below the
/// base, no leading zero limb, `shift >= 0`): the array is shifted, rounded
/// and truncated in place and becomes the limbs of the result, so nothing is
/// copied. The caller must not use `units` afterwards.
pub fn dec_coeff_round_div_pow10_owned(
  units : Array[UInt32],
  digits : Int32,
  shift : Int32,
  negative : Bool,
  mode : DecCoeffRounding,
) -> (DecCoeff, Bool) {
  guard shift >= 0 && digits >= 1 else {
    abort("dec_coeff_round_div_pow10_owned expects shift >= 0 and digits >= 1")
  }
  guard units.length() == (digits + dec_coeff_dpun - 1) / dec_coeff_dpun else {
    abort("dec_coeff_round_div_pow10_owned expects one limb per nine digits")
  }
  if shift == 0 || shift >= digits {
    let value = dec_coeff_from_unit_accumulator(units, units.length())
    return dec_coeff_round_div_pow10(value, shift, negative, mode)
  }
  let rounded = dec_coeff_round_nontrivial_owned(
    units, digits, shift, negative, mode,
  )
  (rounded.magnitude, rounded.inexact)
}

///|
/// The digit count is that of the exact coefficient, before rounding.
#valtype
pub struct DecCoeffRounded {
  magnitude : DecCoeff
  digits : Int32
  inexact : Bool
}

///|
/// Round an owned, trimmed array by 0 < shift < digits decimal places.
fn dec_coeff_round_nontrivial_owned(
  units : Array[UInt32],
  digits : Int32,
  shift : Int32,
  negative : Bool,
  mode : DecCoeffRounding,
) -> DecCoeffRounded {
  let kept = digits - shift
  let out_len = dec_coeff_d2u(kept)
  let info = dec_coeff_shift_right_info(units, units.length(), shift, units)
  let has_remainder = (info & 1) == 1
  let increment = has_remainder &&
    dec_coeff_pow10_round_increment(units[0], (info >> 1) - 1, negative, mode)
  let magnitude = dec_coeff_finish_owned_units(units, out_len, kept, increment)
  { magnitude, digits, inexact: has_remainder, }
}

///|
/// Rounds `magnitude` to `target_digits` digits. Returns the rounded
/// magnitude, the exponent adjusted by the number of discarded digits, whether
/// any digit was discarded, and whether the result is inexact.
pub fn dec_coeff_round_to_digits(
  magnitude : DecCoeff,
  exponent10 : Int32,
  target_digits : Int32,
  negative : Bool,
  mode : DecCoeffRounding,
) -> (DecCoeff, Int32, Bool, Bool) {
  if magnitude.is_zero() {
    return (dec_coeff_zero(), 0, false, false)
  }
  let discard = magnitude.digits10() - target_digits
  if discard <= 0 {
    return (magnitude, exponent10, false, false)
  }
  let (rounded_magnitude, inexact) = dec_coeff_round_div_pow10(
    magnitude, discard, negative, mode,
  )
  (rounded_magnitude, exponent10 + discard, true, inexact)
}

///|
/// The rounded value (0 or 1) of a nonzero `coefficient` that a shift to the
/// right by more digits than it has leaves behind.
pub fn dec_coeff_huge_shift_rounded_unit(
  coefficient : DecCoeff,
  negative : Bool,
  mode : DecCoeffRounding,
) -> DecCoeff {
  guard !coefficient.is_zero() else { return dec_coeff_zero() }
  match mode {
    Down | HalfEven | HalfUp | HalfDown => dec_coeff_zero()
    Up | ZeroFiveUp => dec_coeff_from_int(1)
    Ceiling => if negative { dec_coeff_zero() } else { dec_coeff_from_int(1) }
    Floor => if negative { dec_coeff_from_int(1) } else { dec_coeff_zero() }
  }
}

///|
/// Whether a square-root quotient is incremented, given the sign of
/// `2 * remainder - (2 * quotient + 1)` as `midpoint_cmp`.
pub fn dec_coeff_sqrt_should_increment(
  quotient : DecCoeff,
  midpoint_cmp : Int32,
  inexact : Bool,
  mode : DecCoeffRounding,
) -> Bool {
  guard inexact else { return false }
  match mode {
    Down | Floor => false
    Up | Ceiling => true
    HalfUp => midpoint_cmp >= 0
    HalfDown => midpoint_cmp > 0
    HalfEven =>
      midpoint_cmp > 0 || (midpoint_cmp == 0 && dec_coeff_is_odd(quotient))
    ZeroFiveUp =>
      dec_coeff_limb_at(quotient, 0).reinterpret_as_int() % 10 == 0 ||
      dec_coeff_limb_at(quotient, 0).reinterpret_as_int() % 10 == 5
  }
}

///|
/// The step (-1, 0 or 1 unit in the last place) that a much smaller addend
/// of one sign moves a base value by, from the comparison of the addend with
/// half a unit and the direction of rounding.
pub fn dec_coeff_addend_rounding_step(
  base_is_odd : Bool,
  base_ends_zero_or_five : Bool,
  base_negative : Bool,
  low_negative : Bool,
  cmp_half : Int32,
  mode : DecCoeffRounding,
) -> Int32 {
  let delta_direction = if low_negative { -1 } else { 1 }
  let away_from_zero_direction = if base_negative { -1 } else { 1 }
  let toward_zero_direction = -away_from_zero_direction
  match mode {
    HalfEven =>
      if cmp_half > 0 {
        delta_direction
      } else if cmp_half < 0 {
        0
      } else if !base_is_odd {
        0
      } else {
        delta_direction
      }
    HalfUp =>
      if cmp_half > 0 {
        delta_direction
      } else if cmp_half < 0 {
        0
      } else if low_negative == base_negative {
        delta_direction
      } else {
        0
      }
    HalfDown =>
      if cmp_half > 0 {
        delta_direction
      } else if cmp_half < 0 {
        0
      } else if low_negative != base_negative {
        delta_direction
      } else {
        0
      }
    Ceiling => if delta_direction > 0 { 1 } else { 0 }
    Floor => if delta_direction < 0 { -1 } else { 0 }
    Up =>
      if low_negative == base_negative {
        away_from_zero_direction
      } else {
        0
      }
    Down =>
      if low_negative != base_negative {
        toward_zero_direction
      } else {
        0
      }
    ZeroFiveUp => if base_ends_zero_or_five { delta_direction } else { 0 }
  }
}

///|
/// Round high * 10^18 + low at a precision of 1 through 18 digits.
/// Each word is less than 10^18.
#inline
fn dec_coeff_round_words(
  high : UInt64,
  low : UInt64,
  precision : Int32,
  negative : Bool,
  mode : DecCoeffRounding,
) -> DecCoeffRounded {
  let base = dec_coeff_wide_base
  let digits = if high == 0UL {
    dec_coeff_small_digits(low)
  } else {
    18 + dec_coeff_small_digits(high)
  }
  let drop = digits - precision
  if drop <= 0 {
    return { magnitude: Small(low), digits, inexact: false, }
  }
  // The discarded suffix ends in the low half when drop <= 18. For a
  // longer suffix the low half only distinguishes zero and exact ties.
  let beyond = drop > 18
  let shift = if beyond { drop - 18 } else { drop }
  let word = if beyond { high } else { low }
  let divisor = dec_coeff_word_powers10[shift]
  let quotient = word / divisor
  let rem = word - quotient * divisor
  let mut kept = if beyond {
    quotient
  } else {
    high * dec_coeff_word_powers10[18 - shift] + quotient
  }
  let sticky = beyond && low != 0UL
  let inexact = rem != 0UL || sticky
  if inexact {
    let half = divisor >> 1
    let cmp = if rem < half { -1 } else if rem > half || sticky { 1 } else { 0 }
    if dec_coeff_pow10_round_increment(
        (kept % base).to_uint(),
        cmp,
        negative,
        mode,
      ) {
      kept += 1UL
    }
  }
  // A carry to 10^18 needs a third limb until the caller shifts it by one.
  let magnitude : DecCoeff = if kept == dec_coeff_small_limit {
    dec_coeff_power10_repr(18)
  } else {
    Small(kept)
  }
  { magnitude, digits, inexact, }
}

///|
/// The sign and rounded magnitude of a sum. The digit count is taken
/// before rounding so both contexts can check the adjusted exponent.
#valtype
pub struct DecCoeffSum {
  magnitude : DecCoeff
  negative : Bool
  digits : Int32
  inexact : Bool
}

///|
#inline
fn DecCoeffRounded::as_sum(
  self : DecCoeffRounded,
  negative : Bool,
) -> DecCoeffSum {
  {
    magnitude: self.magnitude,
    negative,
    digits: self.digits,
    inexact: self.inexact,
  }
}

///|
/// `gap` is the first exponent minus the second. The caller supplies a
/// positive precision and bounds |gap| before requesting exact alignment.
#inline
pub fn dec_coeff_sum_rounded(
  x : DecCoeff,
  x_negative : Bool,
  y : DecCoeff,
  y_negative : Bool,
  gap : Int32,
  precision : Int32,
  mode : DecCoeffRounding,
) -> DecCoeffSum {
  if gap > 0 {
    dec_coeff_aligned_sum(y, y_negative, x, x_negative, gap, precision, mode)
  } else {
    dec_coeff_aligned_sum(x, x_negative, y, y_negative, -gap, precision, mode)
  }
}

///|
#inline
fn dec_coeff_sum_negative(
  low_negative : Bool,
  high_negative : Bool,
  high_larger : Bool,
) -> Bool {
  if high_larger {
    high_negative
  } else {
    low_negative
  }
}

///|
/// Both coefficients have p digits and 0 < d < 9. In units of
/// U = B^(n-1), B = 10^9, the high operand H is in [h,h+1) and
/// the aligned low operand L/10^d in [z,z+1). Only use the short
/// alignment when the sum or difference is certain to retain p digits.
#inline
fn dec_coeff_alignment_keeps_width(
  low : Array[UInt32],
  high : Array[UInt32],
  padding : Int32,
  precision : Int32,
  subtract : Bool,
) -> Bool {
  let last = high.length() - 1
  let width = precision - last * dec_coeff_dpun
  let h = high[last].reinterpret_as_int()
  let z = dec_coeff_limb_div_pow10(low[last], padding)
  if subtract {
    h - z > dec_coeff_powers[width - 1]
  } else {
    h + z + 1 < dec_coeff_powers[width]
  }
}

///|
/// Divide the lower-exponent magnitude by f = 10^padding while
/// accumulating the signed result at the higher exponent. If L = Q f + r,
/// subtraction with r > 0 keeps H - Q - 1 and discards f - r.
/// In base B, complementing Q gives B^n - 1 - Q. Add the initial
/// unit only for exact subtraction, and ignore the final carry.
fn dec_coeff_sum_at_high_exponent(
  low : Array[UInt32],
  high : Array[UInt32],
  padding : Int32,
  precision : Int32,
  subtract : Bool,
  negative : Bool,
  mode : DecCoeffRounding,
) -> DecCoeffSum {
  let n = high.length()
  let divisor = dec_coeff_powers[padding]
  let multiplier = dec_coeff_powers[dec_coeff_dpun - padding]
  let mut current = dec_coeff_limb_div_pow10(low[0], padding)
  let tail = low[0].reinterpret_as_int() - current * divisor
  let inexact = tail != 0
  let remainder = if subtract && inexact { divisor - tail } else { tail }
  let mut carry = if subtract && !inexact { 1 } else { 0 }
  let units = Array::make(n, 0U)
  let last = n - 1
  for i in 0..<last {
    let limb = low[i + 1]
    let next = dec_coeff_limb_div_pow10(limb, padding)
    let rest = limb.reinterpret_as_int() - next * divisor
    let shifted = current + rest * multiplier
    current = next
    let term = if subtract { dec_coeff_base - 1 - shifted } else { shifted }
    // Both addends are below B, so even 2B - 1 fits in Int32.
    let total = high[i].reinterpret_as_int() + term + carry
    carry = if total >= dec_coeff_base { 1 } else { 0 }
    units[i] = (total - carry * dec_coeff_base).reinterpret_as_uint()
  }
  // The leading-word bounds keep the result at exactly this width.
  let top = high[last].reinterpret_as_int() + carry
  units[last] = (if subtract { top - current - 1 } else { top + current }).reinterpret_as_uint()
  let increment = inexact &&
    dec_coeff_pow10_round_increment(
      units[0],
      2 * remainder - divisor,
      negative,
      mode,
    )
  let magnitude = dec_coeff_finish_owned_units(units, n, precision, increment)
  { magnitude, negative, digits: precision + padding, inexact, }
}

///|
/// Return the rounded magnitude and the exact digit count at the lower
/// exponent. A proven width lets us combine the limbs at the higher
/// exponent. The context decides the sign of an exact cancellation.
fn dec_coeff_aligned_sum(
  low : DecCoeff,
  low_negative : Bool,
  high : DecCoeff,
  high_negative : Bool,
  padding : Int32,
  precision : Int32,
  mode : DecCoeffRounding,
) -> DecCoeffSum {
  if precision <= 18 && padding <= 18 && low is Small(x) && high is Small(y) {
    return dec_coeff_sum_words(
      x, low_negative, y, high_negative, padding, precision, mode,
    )
  }
  let subtract = low_negative != high_negative
  if padding > 0 &&
    padding < dec_coeff_dpun &&
    precision > 18 &&
    low is Limbs(low_units, low_digits) &&
    high is Limbs(high_units, high_digits) &&
    low_digits == precision &&
    high_digits == precision &&
    dec_coeff_alignment_keeps_width(
      low_units, high_units, padding, precision, subtract,
    ) {
    return dec_coeff_sum_at_high_exponent(
      low_units, high_units, padding, precision, subtract, high_negative, mode,
    )
  }
  let a = dec_coeff_limb_view(low)
  let b = dec_coeff_limb_view(high)
  let shift = padding / dec_coeff_dpun
  let scale = dec_coeff_powers[padding - shift * dec_coeff_dpun]
  let units = Array::make(Int32::max(a.length(), b.length() + shift) + 1, 0U)
  let signed_len = dec_coeff_unit_add_sub(
    a,
    a.length(),
    b,
    b.length(),
    shift,
    units,
    if low_negative == high_negative {
      scale
    } else {
      -scale
    },
  )
  let negative = dec_coeff_sum_negative(
    low_negative,
    high_negative,
    signed_len < 0,
  )
  let len = dec_coeff_trim_units(
    units,
    if signed_len < 0 {
      -signed_len
    } else {
      signed_len
    },
  )
  let digits = (len - 1) * dec_coeff_dpun +
    dec_coeff_small_digits(units[len - 1].to_uint64())
  if digits <= precision {
    let magnitude = dec_coeff_finish_owned_units(units, len, digits, false)
    return { magnitude, negative, digits, inexact: false, }
  }
  let info = dec_coeff_shift_right_info(units, len, digits - precision, units)
  let inexact = (info & 1) == 1
  let increment = inexact &&
    dec_coeff_pow10_round_increment(units[0], (info >> 1) - 1, negative, mode)
  let magnitude = dec_coeff_finish_owned_units(
    units,
    dec_coeff_d2u(precision),
    precision,
    increment,
  )
  { magnitude, negative, digits, inexact, }
}

///|
/// Write y * 10^padding in base B = 10^18 without forming that product.
/// Since x,y < B and 10^padding <= B, even their sum is at most
/// (B - 1)(B + 1) = B^2 - 1. One carry or borrow suffices.
fn dec_coeff_sum_words(
  x : UInt64,
  x_negative : Bool,
  y : UInt64,
  y_negative : Bool,
  padding : Int32,
  precision : Int32,
  mode : DecCoeffRounding,
) -> DecCoeffSum {
  let split = dec_coeff_word_powers10[18 - padding]
  let mut high = y / split
  let mut low = (y - high * split) * dec_coeff_word_powers10[padding]
  let high_larger = high != 0UL || low > x
  let negative = dec_coeff_sum_negative(x_negative, y_negative, high_larger)
  if x_negative == y_negative {
    low += x
    if low >= dec_coeff_small_limit {
      low -= dec_coeff_small_limit
      high += 1UL
    }
  } else if !high_larger {
    low = x - low
  } else if low >= x {
    low -= x
  } else {
    low += dec_coeff_small_limit - x
    high -= 1UL
  }
  dec_coeff_round_words(high, low, precision, negative, mode).as_sum(negative)
}

///|
/// Whether discarding the lowest `shift` digits (`0 < shift < digits`) of a
/// coefficient drops a nonzero digit. Reads the coefficient only and returns
/// a scalar.
pub fn dec_coeff_discards_nonzero(coeff : DecCoeff, shift : Int32) -> Bool {
  guard shift >= 1 && shift < coeff.digits10() else {
    abort("dec_coeff_discards_nonzero expects 0 < shift < digits")
  }
  match coeff {
    Small(value) => value % dec_coeff_small_powers10[shift] != 0UL
    Limbs(units, _) => {
      let whole = shift / dec_coeff_dpun
      let cut = shift - whole * dec_coeff_dpun
      units[whole].reinterpret_as_int() % dec_coeff_powers[cut] != 0 ||
      dec_coeff_lower_nonzero(units, whole)
    }
  }
}

///|
/// `numerator / 10^shift` rounded in the given direction (`0 < shift <
/// digits`), as `dec_coeff_round_div_pow10` but returning the coefficient
/// only, so it allocates no tuple; whether the division was inexact is
/// `dec_coeff_discards_nonzero`.
pub fn dec_coeff_round_pow10_coeff(
  numerator : DecCoeff,
  shift : Int32,
  negative : Bool,
  mode : DecCoeffRounding,
) -> DecCoeff {
  guard shift >= 1 && shift < numerator.digits10() else {
    abort("dec_coeff_round_pow10_coeff expects 0 < shift < digits")
  }
  match numerator {
    Limbs(units, digits) => {
      let kept = digits - shift
      let out_len = dec_coeff_d2u(kept)
      let result = Array::make(out_len, 0U)
      let info = dec_coeff_shift_right_info(
        units,
        units.length(),
        shift,
        result,
      )
      let increment = (info & 1) == 1 &&
        dec_coeff_pow10_round_increment(
          result[0],
          (info >> 1) - 1,
          negative,
          mode,
        )
      dec_coeff_finish_owned_units(result, out_len, kept, increment)
    }
    Small(value) => {
      let divisor = dec_coeff_small_powers10[shift]
      let quotient = value / divisor
      let remainder = value % divisor
      let twice = remainder * 2UL
      let half_cmp = if twice < divisor {
        -1
      } else if twice > divisor {
        1
      } else {
        0
      }
      let increment = remainder != 0UL &&
        dec_coeff_pow10_round_increment(
          (quotient % 1000000000UL).to_uint(),
          half_cmp,
          negative,
          mode,
        )
      Small(if increment { quotient + 1UL } else { quotient })
    }
  }
}
