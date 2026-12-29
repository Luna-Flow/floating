///|
/// Align at the higher exponent with one exact fractional word.
/// For W=10^18 and 0 <= d = padding < 18, compute
/// |Y W +/- X * 10^(18-d)| = z2 W^2 + z1 W + z0. The low word
/// is a multiple of 10^(18-d). When the integral part has p
/// digits this is already the final rounding position.
fn dec_coeff_sum_pair(
  x1 : UInt64,
  x0 : UInt64,
  x_negative : Bool,
  y1 : UInt64,
  y0 : UInt64,
  y_negative : Bool,
  padding : Int32,
  precision : Int32,
  mode : DecCoeffRounding,
) -> DecCoeffSum {
  let w = dec_coeff_small_limit
  let x = dec_coeff_shift_pair(x1, x0, 18 - padding)
  let mut z2 = 0UL
  let mut z1 = 0UL
  let mut z0 = x.lower
  let mut negative = y_negative
  if x_negative == y_negative {
    let total = y0 + x.middle
    let carry = if total >= w { 1UL } else { 0UL }
    z1 = total - carry * w
    z2 = y1 + x.upper + carry
  } else if y1 > x.upper || (y1 == x.upper && y0 > x.middle) {
    let borrow = if z0 != 0UL { 1UL } else { 0UL }
    let sub = x.middle + borrow
    let next = if y0 < sub { 1UL } else { 0UL }
    z0 = borrow * w - z0
    z1 = y0 + next * w - sub
    z2 = y1 - x.upper - next
  } else {
    negative = x_negative
    let borrow = if x.middle < y0 { 1UL } else { 0UL }
    z1 = x.middle + borrow * w - y0
    z2 = x.upper - y1 - borrow
  }
  let mut digits = precision + padding
  let mut half = w >> 1
  let mut sticky = false
  if z2 >= dec_coeff_word_powers10[precision - 18] {
    // One extra digit. Even when the leading column has carried
    // beyond W, z2 < 2 W still fits in one binary word. Divide
    // that column directly and keep the fractional word as sticky.
    sticky = z0 != 0UL
    half = 5UL
    z0 = z1 % 10UL
    z1 = z2 % 10UL * (w / 10UL) + z1 / 10UL
    z2 = z2 / 10UL
    digits += 1
  } else if z2 < dec_coeff_word_powers10[precision - 19] {
    // Restore up to d places after cancellation. If the entire
    // integral part vanished, the exact result fits in one word.
    if z2 == 0UL && z1 == 0UL {
      let value = dec_coeff_div_word_pow10(z0, 18 - padding)
      return {
        magnitude: Small(value),
        negative,
        digits: dec_coeff_small_digits(value),
        inexact: false,
      }
    }
    let width = if z2 == 0UL {
      dec_coeff_small_digits(z1)
    } else {
      18 + dec_coeff_small_digits(z2)
    }
    digits = width + padding
    let places = Int32::min(precision - width, padding)
    let restored = dec_coeff_shift_pair(z1, z0, places)
    z2 = z2 * dec_coeff_word_powers10[places] + restored.upper
    z1 = restored.middle
    z0 = restored.lower
    if z2 == 0UL {
      return { magnitude: Small(z1), negative, digits, inexact: false, }
    }
  }
  let inexact = z0 != 0UL || sticky
  let increment = inexact &&
    dec_coeff_word_increment(z1, z0, half, sticky, negative, mode)
  let magnitude = dec_coeff_finish_pair(z2, z1, precision, increment)
  { magnitude, negative, digits, inexact, }
}
