///|
// Digit-wise logical helpers on coefficients (GDA 1.70 logical operations,
// shift and rotate), kept as exact functions of digit sequences.

///|
// The digits `lo .. lo + len` of `coeff` (least significant digit first, the
// digits above its length are zero) as a coefficient: `floor(coeff / 10^lo)
// mod 10^len`, read from the base-10^9 limbs without a digit array.
fn coeff_digit_slice(coeff : DecCoeff, lo : Int32, len : Int32) -> DecCoeff {
  if len <= 0 || coeff.is_zero() {
    return dec_coeff_zero()
  }
  let unit_len = dec_coeff_unit_len(coeff)
  let first = lo / dec_coeff_dpun
  let offset = lo % dec_coeff_dpun
  let count = (len + dec_coeff_dpun - 1) / dec_coeff_dpun
  let limbs : Array[UInt32] = Array::make(count, 0U)
  let low_power = dec_coeff_powers[offset].reinterpret_as_uint()
  let high_power = dec_coeff_powers[dec_coeff_dpun - offset].reinterpret_as_uint()
  for index in 0..<count {
    let at = first + index
    let a = if at < unit_len { dec_coeff_limb_at(coeff, at) } else { 0U }
    limbs[index] = if offset == 0 {
      a
    } else {
      let b = if at + 1 < unit_len {
        dec_coeff_limb_at(coeff, at + 1)
      } else {
        0U
      }
      a / low_power + b % low_power * high_power
    }
  }
  let kept = len - (count - 1) * dec_coeff_dpun
  if kept < dec_coeff_dpun {
    limbs[count - 1] = limbs[count - 1] %
      dec_coeff_powers[kept].reinterpret_as_uint()
  }
  dec_coeff_from_unit_accumulator(limbs, count)
}

///|
// GDA logical operations are digit-wise over coefficient digits in base 10, on
// the lowest `precision` digits: one pass over the limbs, a four-entry truth
// table for the operation, no digit arrays.
pub fn logical_binary_digits_repr(
  lhs : DecCoeff,
  rhs : DecCoeff,
  precision : Int32,
  op : (Bool, Bool) -> Bool,
) -> DecCoeff {
  let table : Array[UInt32] = [
    if op(false, false) {
      1U
    } else {
      0U
    },
    if op(false, true) {
      1U
    } else {
      0U
    },
    if op(true, false) {
      1U
    } else {
      0U
    },
    if op(true, true) {
      1U
    } else {
      0U
    },
  ]
  let count = (precision + dec_coeff_dpun - 1) / dec_coeff_dpun
  let lhs_len = dec_coeff_unit_len(lhs)
  let rhs_len = dec_coeff_unit_len(rhs)
  let limbs : Array[UInt32] = Array::make(count, 0U)
  for index in 0..<count {
    let mut a = if index < lhs_len { dec_coeff_limb_at(lhs, index) } else { 0U }
    let mut b = if index < rhs_len { dec_coeff_limb_at(rhs, index) } else { 0U }
    let width = Int32::min(dec_coeff_dpun, precision - index * dec_coeff_dpun)
    let mut limb = 0U
    let mut power = 1U
    for _ in 0..<width {
      let pick = (if a % 10U == 1U { 2 } else { 0 }) +
        (if b % 10U == 1U { 1 } else { 0 })
      limb += table[pick] * power
      power *= 10U
      a /= 10U
      b /= 10U
    }
    limbs[index] = limb
  }
  dec_coeff_from_unit_accumulator(limbs, count)
}

///|
pub fn coefficient_shift_digits_repr(
  coefficient : DecCoeff,
  count : Int32,
  precision : Int32,
) -> DecCoeff {
  if coefficient.is_zero() {
    return coefficient
  }
  if count == 0 {
    return coefficient
  }
  // the lowest `precision` digits move by `count` places inside their window
  if count > 0 {
    if count >= precision {
      return dec_coeff_zero()
    }
    dec_coeff_shift_power10_repr(
      coeff_digit_slice(coefficient, 0, precision - count),
      count,
    )
  } else {
    let shift = -count
    if shift >= precision {
      return dec_coeff_zero()
    }
    coeff_digit_slice(coefficient, shift, precision - shift)
  }
}

///|
pub fn coefficient_rotate_digits_repr(
  coefficient : DecCoeff,
  count : Int32,
  precision : Int32,
) -> DecCoeff {
  if coefficient.is_zero() {
    return coefficient
  }
  let mut shift = count % precision
  if shift < 0 {
    shift += precision
  }
  if shift == 0 {
    return coefficient
  }
  // digit `i` of the result is digit `i - shift` (mod `precision`) of the window
  let upper = dec_coeff_shift_power10_repr(
    coeff_digit_slice(coefficient, 0, precision - shift),
    shift,
  )
  let lower = coeff_digit_slice(coefficient, precision - shift, shift)
  dec_coeff_magnitude_add_repr(upper, lower)
}

///|
pub fn logical_coeff_digits_lsd(
  coeff : DecCoeff,
  precision : Int32,
) -> Array[Int32] {
  let digits : Array[Int32] = []
  for index in 0..<precision {
    let limb_index = index / dec_coeff_dpun
    let digit_index = index % dec_coeff_dpun
    let limb = if limb_index < dec_coeff_unit_len(coeff) {
      dec_coeff_limb_at(coeff, limb_index)
    } else {
      0U
    }
    digits.push(
      (limb / dec_coeff_powers[digit_index].reinterpret_as_uint() % 10U).reinterpret_as_int(),
    )
  }
  digits
}

///|
pub fn logical_coeff_from_digits_lsd(digits : Array[Int32]) -> DecCoeff {
  let limbs : Array[UInt32] = []
  let mut index = 0
  while index < digits.length() {
    let end = Int32::min(index + dec_coeff_dpun, digits.length())
    let mut limb = 0U
    let mut power = 1U
    for digit_index in index..<end {
      limb += digits[digit_index].reinterpret_as_uint() * power
      power *= 10U
    }
    limbs.push(limb)
    index = end
  }
  dec_coeff_from_unit_accumulator(limbs, limbs.length())
}
