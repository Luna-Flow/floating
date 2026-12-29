///|
fn rat_floor(value : CertifiedRat) -> SignedBinCoeff {
  let (quotient, remainder) = coeff_div_rem(
    signed_coeff_magnitude(value.num),
    value.den,
  )
  if rat_sign(value) < 0 {
    signed_coeff_from_parts(
      true,
      if coeff_is_zero(remainder) {
        quotient
      } else {
        coeff_increment(quotient)
      },
    )
  } else {
    signed_coeff_from_parts(false, quotient)
  }
}

///|
fn rat_ceil(value : CertifiedRat) -> SignedBinCoeff {
  let (quotient, remainder) = coeff_div_rem(
    signed_coeff_magnitude(value.num),
    value.den,
  )
  if rat_sign(value) > 0 && !coeff_is_zero(remainder) {
    signed_coeff_from_parts(false, coeff_increment(quotient))
  } else {
    signed_coeff_from_parts(rat_sign(value) < 0, quotient)
  }
}

///|
fn signed_coeff_mod4(value : SignedBinCoeff) -> Int32 {
  let remainder = coeff_mod_int(signed_coeff_magnitude(value), 4)
  if signed_coeff_sign(value) < 0 && remainder != 0 {
    4 - remainder
  } else {
    remainder
  }
}

///|
/// The floor (`ceil = false`) or ceiling (`ceil = true`) of a bound of `2 value / pi`, for the finite
/// `value` and the enclosure `[pi_lower, pi_upper]` of pi: the lower bound of the quotient when
/// `upper = false` (divide by the larger pi for a nonnegative value, by the smaller one for a
/// negative value), the upper bound when `upper = true`. One integer division of shifted
/// coefficients: `value = c 2^e`, `pi = d 2^f`, so `2 value / pi = (c 2^max(s, 0)) / (d 2^max(-s, 0))
/// 2^0` with `s = e + 1 - f`; the quotient and the remainder give the floor and the ceiling.
fn trig_quotient_round(
  value : @binary.Binary,
  pi_lower : @binary.Binary,
  pi_upper : @binary.Binary,
  upper~ : Bool,
  ceil~ : Bool,
  near_turn? : Ref[Bool],
) -> SignedBinCoeff {
  if value.is_zero() {
    return signed_coeff_from_int(0)
  }
  let negative = value.signum() == Sign::Negative
  let pi = if negative == upper { pi_upper } else { pi_lower }
  let shift = value.exponent2() + 1 - pi.exponent2()
  let numerator = if shift > 0 {
    coeff_shift_left(value.coefficient(), shift)
  } else {
    value.coefficient()
  }
  let denominator = if shift < 0 {
    coeff_shift_left(pi.coefficient(), -shift)
  } else {
    pi.coefficient()
  }
  let (quotient, remainder) = coeff_div_rem(numerator, denominator)
  // Near an integer multiple of pi/2 one of the two functions is
  // close to zero and the other to an extremum. A short slope often
  // loses too many bits there. This hint cannot change either index.
  if near_turn is Some(near) {
    let cut = denominator.bit_length() - 16
    near.val = remainder.bit_length() <= cut ||
      coeff_sub(denominator, remainder).bit_length() <= cut
  }
  let inexact = !coeff_is_zero(remainder)
  // the magnitude rounds up when the signed value rounds toward +inf for a positive value or
  // toward -inf for a negative one
  if negative {
    signed_coeff_from_parts(
      true,
      if !ceil && inexact {
        coeff_increment(quotient)
      } else {
        quotient
      },
    )
  } else {
    signed_coeff_from_parts(
      false,
      if ceil && inexact {
        coeff_increment(quotient)
      } else {
        quotient
      },
    )
  }
}

///|
fn trig_initial_work(value : @binary.Binary, precision : Int32) -> Int32 {
  let magnitude_bits = match value.ilogb() {
    Some(top) => Int32::max(0, top + 1)
    None => 0
  }
  precision + magnitude_bits + 96
}

///|
/// Since 3 < pi, the arc [-3/2,3/2] contains only one quarter turn.
let trig_inner_limit : @binary.Binary = @binary.Binary::make(
  @binary.BinCoeff::from_uint64(3UL),
  -1,
  2,
)

///|
/// For |x| <= 3/2, ceil(2x/pi) is 1 only for x > 0 and floor(2x/pi) is -1
/// only for x < 0. Avoid a denominator as wide as a tiny endpoint's exponent.
fn trig_small_index(value : @binary.Binary, ceil~ : Bool) -> SignedBinCoeff? {
  if value.abs().compare(trig_inner_limit) > 0 {
    None
  } else if ceil && value.signum() == Sign::Positive {
    Some(signed_coeff_from_int(1))
  } else if !ceil && value.signum() == Sign::Negative {
    Some(signed_coeff_from_int(-1))
  } else {
    Some(signed_coeff_from_int(0))
  }
}

///|
/// Range of quarter-turn indices `k` with `k pi/2` inside `value`, from one
/// enclosure of `pi` taken from `certified_pi_interval` (so a cached `pi`
/// benefits this path). The enclosure has `work + 48` bits, which is tighter
/// than the `certified_pi_rational(work + 16)` of the refinement loop that
/// this replaces (its series stop at `2^-(work + 24)`, so its width is about
/// `2^-(work + 19)` against `2^-(work + 47)` here); the range is therefore
/// contained in the first-round range of the old code. The quotient bounds are
/// conservative, so the range can only be too large, never too small: an index
/// is reported only for `|x - k pi/2| < 2^-(precision + 140)` or closer to
/// an actual critical point. The rational form is kept because the quotient
/// and the ceiling and floor of it are exact there.
fn trig_critical_indices(
  value : Interval,
  near_turn? : Ref[Bool],
) -> (SignedBinCoeff, SignedBinCoeff) {
  // At [0, 0] the reduction work limit does not apply and a guarded
  // precision for pi could exceed binary_precision_max.
  let lo = trig_small_index(value.lo_, ceil=true)
  let hi = trig_small_index(value.hi_, ceil=false)
  if lo is Some(first) && hi is Some(last) {
    return (first, last)
  }
  let work = Int32::max(
    trig_initial_work(value.lo_, value.precision()),
    trig_initial_work(value.hi_, value.precision()),
  )
  let pi = certified_pi_interval(work + 48)
  let first = match lo {
    Some(k) => k
    None =>
      trig_quotient_round(
        value.lo_,
        pi.lo_,
        pi.hi_,
        upper=false,
        ceil=true,
        near_turn?,
      )
  }
  let last = match hi {
    Some(k) => k
    None =>
      trig_quotient_round(value.hi_, pi.lo_, pi.hi_, upper=true, ceil=false)
  }
  (first, last)
}

///|
fn index_range_contains_residue(
  lower : SignedBinCoeff,
  upper : SignedBinCoeff,
  residue : Int32,
) -> Bool {
  if signed_coeff_compare(lower, upper) > 0 {
    return false
  }
  if signed_coeff_compare(
      signed_coeff_sub(upper, lower),
      signed_coeff_from_int(3),
    ) >=
    0 {
    return true
  }
  let mut candidate = lower
  while signed_coeff_compare(candidate, upper) <= 0 {
    if signed_coeff_mod4(candidate) == residue {
      return true
    }
    candidate = signed_coeff_add(candidate, signed_coeff_from_int(1))
  }
  false
}

///|
/// Largest working precision (bits) of the argument reduction of the point
/// evaluations (`Binary::try_sin_ctx` and its siblings, which report a
/// resource limit beyond it).
let trig_work_limit : Int64 = 8_000_000L

///|
/// `true` when the reduction of the argument needs more working bits than
/// `trig_work_limit`: `precision + adjusted exponent + 96`.
fn trig_work_limit_exceeded(value : Interval) -> Bool {
  if !value.is_common_interval() || value.is_empty() {
    return false
  }
  let magnitude = value.magnitude()
  if magnitude.is_zero() {
    return false
  }
  let adjusted = magnitude.ilogb().unwrap().to_int64()
  Int64::max(0L, adjusted) + value.precision().to_int64() + 96L >
  trig_work_limit
}

///|
fn unit_interval(precision : Int32) -> Interval {
  store_interval(
    @binary.Binary::from_int(-1, precision~),
    @binary.Binary::one(precision~),
    precision,
  )
}

///|
/// Total: the `try_sin` form, or the range of the function when the kernel cannot
/// certify a bound (issue 449).
pub fn Interval::sin(self : Interval) -> Interval {
  match self.try_sin() {
    Ok(result) => result
    Err(_) => unit_interval(self.precision())
  }
}

///|
/// Total: the `try_cos` form, or the range of the function when the kernel cannot
/// certify a bound (issue 449).
pub fn Interval::cos(self : Interval) -> Interval {
  match self.try_cos() {
    Ok(result) => result
    Err(_) => unit_interval(self.precision())
  }
}

///|
/// Total: the `try_tan` form, or the range of the function when the kernel cannot
/// certify a bound (issue 449).
pub fn Interval::tan(self : Interval) -> Interval {
  match self.try_tan() {
    Ok(result) => result
    Err(_) => whole_real(self.precision())
  }
}

///|
pub fn Interval::pow(self : Interval, exponent : Interval) -> Interval {
  let precision = Int32::max(self.precision(), exponent.precision())
  match self.try_pow(exponent) {
    Ok(result) => result
    Err(_) =>
      store_interval(
        @binary.Binary::zero(precision~),
        pos_inf(precision),
        precision,
      )
  }
}
