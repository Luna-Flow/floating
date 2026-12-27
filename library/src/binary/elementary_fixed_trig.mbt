///|
/// One component of a reduced angle. The result is the indicated signed
/// sine or cosine of `fraction / 2^f`, with an error of at most two units
/// of `2^-f` from the angle reduction.
priv struct FixedTrigReduction {
  fraction : Coeff
  f : Int32
  lz : Int32
  uses_sine : Bool
  negative : Bool
}

///|
/// Shared reduction for the fixed-point series and bit-burst. For
/// `x = |value|`, `F0 = base + 64`, `G = F0 + max(1, top) + 2`, take
/// `H = floor(2^G pi_low/2) / 2^G`. Check that flooring both endpoints
/// at this scale gives equal or adjacent integers, so
/// `0 <= pi/2 - H < 2^(1-G)`. One integer division gives the nearest
/// integer n to x/H and R = x - n H with |R| <= H/2 < 1.
/// The true argument `r = x - n pi/2` satisfies
/// `|r - R| <= n 2^(1-G) <= 2^(-F0-1)`. At `F = base + lz <= F0` truncating
/// |R| costs less than another unit. Sine and cosine are 1-Lipschitz, so
/// both kernels add two units to the radius, after applying the quadrant.
/// `pi_drop_bits` is a test hook that deliberately weakens the pi bound.
fn fixed_trig_reduce(
  value : Binary,
  cosine : Bool,
  base : Int32,
  pi_drop_bits~ : Int32 = 0,
) -> FixedTrigReduction? {
  guard value.classify() == FpClass::Finite && !value.is_zero() else {
    return None
  }
  let top = binary_top_bound(value)
  guard top <= 4096L && top >= -64L else { return None }
  let top_bits = top.to_int()
  let f_max = base + 64
  let n_bits = Int32::max(1, top_bits)
  let g = f_max + n_bits + 2
  guard binary_pi_bounds(Int32::max(64, (g + 3 + 63) / 64 * 64 - pi_drop_bits))
    is Some((pi_low, pi_high)) else {
    return None
  }
  let half_pi = fixed_scaled_floor(pi_low, g - 1)
  let upper = fixed_scaled_floor(pi_high, g - 1)
  guard upper.compare(half_pi) == 0 ||
    upper.compare(half_pi.add(Coeff::one())) == 0 else {
    return None
  }
  guard fixed_scaled_exact(value.abs(), g) is Some(magnitude) else {
    return None
  }
  let (quotient, remainder) = magnitude.div_rem_checked(half_pi).unwrap()
  // Nearest integer: the remainder above half of H rounds up.
  let round_up = remainder.shift_left(1).compare(half_pi) > 0
  let (n, reduced, reduced_negative) = if round_up {
    (quotient.add(Coeff::one()), half_pi.sub_checked(remainder).unwrap(), true)
  } else {
    (quotient, remainder, false)
  }
  guard reduced.bit_length() >= 1 else { return None }
  let reduced_top = reduced.bit_length() - g
  let lz = Int32::max(0, 2 - reduced_top)
  guard lz <= 64 else { return None }
  let f = base + lz
  let fraction = reduced.shift_right(g - f)
  guard !fraction.is_zero() else { return None }
  // Map the sine and cosine of the reduced argument to the result.
  let quarter = (if n.test_bit(0) { 1 } else { 0 }) +
    (if n.test_bit(1) { 2 } else { 0 })
  let (uses_sine, negative_quadrant) = if !cosine {
    match quarter {
      0 => (true, false)
      1 => (false, false)
      2 => (true, true)
      _ => (false, true)
    }
  } else {
    match quarter {
      0 => (false, false)
      1 => (true, true)
      2 => (false, true)
      _ => (true, false)
    }
  }
  let mut negative = negative_quadrant
  if !cosine && value.is_sign_minus() {
    negative = !negative
  }
  if uses_sine && reduced_negative {
    negative = !negative
  }
  Some({ fraction, f, lz, uses_sine, negative, })
}

///|
let binary_fixed_trig_guard_bits : Int32 = 20

///|
/// For |x| <= 1 use the alternating series directly, without computing pi.
/// Otherwise only the component selected by the quadrant is needed. Carry
/// the angle error into the series radius before rounding either endpoint.
fn binary_trig_bounds_fixed(
  value : Binary,
  cosine : Bool,
  work_precision : Int32,
) -> (Binary, Binary)? {
  let top = binary_top_bound(value)
  if top <= 0L || (top == 1L && value.coefficient_bits() == 1) {
    return binary_sin_cos_fixed_series(
      value,
      cosine,
      work_precision,
      cap_cosine=true,
    )
  }
  let precision = binary_trig_series_precision(top, work_precision)
  guard fixed_trig_reduce(
      value,
      cosine,
      precision + binary_fixed_trig_guard_bits,
    )
    is Some({ fraction, f, uses_sine, negative, .. }) else {
    return None
  }
  fixed_trig_series(
    fraction,
    f,
    !uses_sine,
    precision,
    negative~,
    angle_error=2,
    cap_cosine=true,
  )
}

///|
/// Enclosure of `sin(value)` or `cos(value)` for a nonzero `value` with
/// `|value| <= 1` that is exact at the working precision, by the Taylor series
/// in fixed point; `None` when the argument is not covered (the general series
/// then runs).
///
/// With `|value| = x`, everything is measured in units of `2^-F`,
/// `F = work + 20 + lz` for the sine and `work + 20` for the cosine, where
/// `2^-lz <= x`, so the sine keeps `work + 20` significant bits for a small
/// argument. `X = x 2^F` is an integer because `x` has at most `work` bits
/// below its leading bit for sine. Decline a cosine argument with bits
/// below the fixed-point unit.
fn binary_sin_cos_fixed_series(
  value : Binary,
  cosine : Bool,
  work_precision : Int32,
  cap_cosine~ : Bool = false,
) -> (Binary, Binary)? {
  guard value.classify() == FpClass::Finite && !value.is_zero() else {
    return None
  }
  // A finite nonzero Binary stores an odd coefficient.
  guard value.coefficient_bits() <= work_precision else { return None }
  let top = binary_top_bound(value) - 1L
  guard top < 0L || (top == 0L && value.coefficient_bits() == 1) else {
    return None
  }
  let lz = if cosine { 0L } else { -top }
  guard lz <= 4L * work_precision.to_int64() + 64L else { return None }
  let fractional = work_precision + binary_fixed_trig_guard_bits + lz.to_int()
  guard fixed_scaled_exact(value.abs(), fractional) is Some(x_fixed) else {
    return None
  }
  fixed_trig_series(
    x_fixed,
    fractional,
    cosine,
    work_precision,
    negative=!cosine && value.is_sign_minus(),
    angle_error=0,
    cap_cosine~,
  )
}

///|
/// For `x = X / 2^F` in (0, 1] the computed terms are `Q = floor(X^2 / 2^F)`,
/// `T(0) = X` (sine) or `2^F` (cosine) and
/// `T(k) = floor(floor(T(k-1) Q / 2^F) / D(k))` with `D(k) = 2k (2k + 1)`
/// (sine) or `(2k - 1) 2k` (cosine). Each is at most the exact term, and the
/// exact term minus it, `d(k)`, satisfies `d(k) <= (d(k-1) x^2 + 2) / D(k) + 1`
/// (the floors lose less than 1 each and `Q` is short by less than 1, which
/// weighs at most `T(k-1) / 2^F <= 1`), hence `d(k) <= 4` by induction since
/// `D(k) >= 2` and `x <= 1`. The series alternates with terms that decrease in
/// magnitude (`x^2 / D(k) < 1`), so after the computed `T(n) < 2^4` the omitted
/// tail is at most the exact `T(n) <= T(n) + 4` in size. With
/// `S = T(0) - T(1) + T(2) - ...` over the computed terms before `n`, the
/// value lies within `4n + 2^4 + 4` of `S`. Add the supplied angle error
/// in the same units by the 1-Lipschitz bound on sine and cosine.
fn fixed_trig_series(
  x_fixed : Coeff,
  fractional : Int32,
  cosine : Bool,
  work_precision : Int32,
  negative~ : Bool,
  angle_error~ : Int32,
  cap_cosine~ : Bool,
) -> (Binary, Binary)? {
  let square = x_fixed.mul(x_fixed).shift_right(fractional)
  guard fixed_series_run(
      if cosine {
        Coeff::one().shift_left(fractional)
      } else {
        x_fixed
      },
      square,
      fractional,
      2,
      4,
      false,
      10000,
      fn(index) {
        let k = index.to_uint64()
        if cosine {
          (2UL * k - 1UL) * (2UL * k)
        } else {
          2UL * k * (2UL * k + 1UL)
        }
      },
    )
    is Some({ sums, index, .. }) else {
    return None
  }
  let slack = Coeff::from_uint64((4 * index + 24 + angle_error).to_uint64())
  let signed_sum = sums[0].sub_checked(sums[1]).unwrap()
  guard signed_sum.sub_checked(slack) is Ok(low) else { return None }
  // For a tiny argument, do not widen the cosine across the exact
  // range endpoint 1, which is also a directed rounding breakpoint.
  let upper = signed_sum.add(slack)
  let high = if cap_cosine && cosine && upper.bit_length() > fractional {
    Coeff::one().shift_left(fractional)
  } else {
    upper
  }
  Some(fixed_enclosure(low, high, -fractional, work_precision, negative~))
}
