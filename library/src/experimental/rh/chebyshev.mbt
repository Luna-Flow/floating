///|
using @binary_kernel {type Coeff}

///|
using @interval {type Interval, type IntervalContext}

///|
/// Experimental. Enclose the natural logarithm of the product of the primes
/// at most `n`. The empty product has logarithm zero. Analytic bounds
/// start at 599 and use a square root alone from 1423. The precision
/// controls endpoint rounding. Analytic uncertainty remains.
/// An invalid precision or a failed elementary certification returns `Err`.
pub fn chebyshev_theta(
  n : UInt64,
  precision~ : Int32 = 53,
) -> Result[Interval, @def.ArithmeticError] {
  chebyshev(n, precision, include_powers=false)
}

///|
/// Experimental. Enclose the natural logarithm of lcm(1, ..., `n`), or zero
/// for `n` below two. Analytic bounds start at 74 and use a square root
/// alone from 130. Precision in bits controls endpoint rounding only.
/// An invalid precision or a failed elementary certification returns `Err`.
pub fn chebyshev_psi(
  n : UInt64,
  precision~ : Int32 = 53,
) -> Result[Interval, @def.ArithmeticError] {
  chebyshev(n, precision, include_powers=true)
}

///|
/// Below the theorem's threshold, multiply one factor per prime. For psi
/// this factor is the largest power of that prime at most n. Here n <= 598,
/// so the sieve, the narrowing conversion and the integer loops are bounded.
fn small_product(n : Int32, include_powers~ : Bool) -> @binary.BinCoeff {
  let composite = Array::make(n + 1, false)
  let mut product = @binary_kernel.Coeff::one()
  for p in 2..<=n {
    if composite[p] {
      continue
    }
    for multiple = p * p; multiple <= n; multiple = multiple + p {
      composite[multiple] = true
    }
    let mut factor = p
    if include_powers {
      while factor * p <= n {
        factor = factor * p
      }
    }
    product = product.mul(@binary_kernel.Coeff::from_uint64(factor.to_uint64()))
  }
  @binary.BinCoeff::from_kernel(product)
}

///|
/// Schoenfeld (1976), Theorem 10, (6.2) and (6.3). The real cutoffs
/// are 73.2 for psi and 599 for theta. Test them on the exact integer.
fn chebyshev(
  n : UInt64,
  precision : Int32,
  include_powers~ : Bool,
) -> Result[Interval, @def.ArithmeticError] {
  let ctx = match IntervalContext::try_new(precision~) {
    Ok(ctx) => ctx
    Err(error) => return Err(error)
  }
  // Büthe's psi bound starts at 12. It improves on Schoenfeld's
  // radius once log(n)^2 / (8*pi) exceeds 0.94, from 130 onward.
  if n >= (if include_powers { 130UL } else { 1423UL }) {
    return sqrt_enclosure(n, precision, include_powers~)
  }
  // Keep the integer center exact. Eight guard bits also limit accumulated
  // outward rounding, even when the requested output already has 64 bits.
  let work = Int32::max(
    64,
    Int32::min(@binary.binary_precision_max, precision + 8),
  )
  let cutoff = if include_powers { 74UL } else { 599UL }
  if n < cutoff {
    let product = small_product(n.to_int(), include_powers~)
    return Interval::from_coefficient(product, precision=work)
      .try_ln()
      .map(fn(bounds) { bounds.apply_ctx(ctx).0 })
  }
  // A 64-bit center is exact even for UInt64::MAX and a one-bit output.
  let x = Interval::from_coefficient(
    @binary.BinCoeff::from_uint64(n),
    precision=work,
  )
  let log_x = match x.try_ln() {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let pi = match Interval::from_int(-1, precision=work).try_acos() {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let denominator = pi.mul(Interval::from_int(8, precision=work))
  let radius = x.sqrt().mul(log_x.sqr()).div(denominator)
  // Use the outer radius for BOTH endpoints. Subtraction rounds down and
  // addition rounds up at the requested precision.
  Interval::try_from_midpoint_radius(
    x.lower_bound(),
    radius.upper_bound(),
    precision~,
  )
}

///|
/// Return ceil(x * a / b), with b positive.
fn radius_ceiling(x : Coeff, a : UInt64, b : UInt64) -> Coeff {
  let product = x.mul(Coeff::from_uint64(a))
  if b == 1UL {
    return product
  }
  let (q, rem) = product.div_rem_checked(Coeff::from_uint64(b)).unwrap()
  if rem.is_zero() {
    q
  } else {
    q.add(Coeff::one())
  }
}

///|
/// Büthe, Theorem 2 up to 10^19. Above it Johnston, Proposition 3.1
/// bounds the multipliers by 74 for psi and 75 for theta throughout
/// UInt64. See the design notes for the inequalities and references.
fn sqrt_enclosure(
  n : UInt64,
  p : Int32,
  include_powers~ : Bool,
) -> Result[Interval, @def.ArithmeticError] {
  // At least sixteen guard bits in the center and eight fractional
  // bits even for low requested precision. No floating-point conversion.
  let x = Coeff::from_uint64(n)
  let s = Int32::max(8, p + 16 - x.bit_length())
  let center = x.shift_left(s)
  let (root, rem) = @binary_kernel.bin_coeff_sqrt_rem_kernel(
    x.shift_left(2 * s),
  )
  let above = if rem.is_zero() { root } else { root.add(Coeff::one()) }
  let finite = n <= 10000000000000000000UL
  let radius = if !finite {
    radius_ceiling(above, if include_powers { 74UL } else { 75UL }, 1UL)
  } else if include_powers {
    radius_ceiling(above, 47UL, 50UL)
  } else {
    radius_ceiling(above, 39UL, 20UL)
  }
  // n >= 130 with coefficient <= 1.95 or n > 10^19 with coefficient
  // <= 75. Even with two upward roundings at scale 2^-s, radius < n.
  let low = center.sub_checked(radius).unwrap()
  let high = if finite && !include_powers {
    // The upper theta endpoint also subtracts. Its correction needs
    // a lower bound, so use the floor of the root and of the quotient.
    let small = root.div_rem_checked(Coeff::from_uint64(20UL)).unwrap().0
    center.sub_checked(small).unwrap()
  } else {
    center.add(radius)
  }
  let lo = @binary.Binary::make(
    @binary.BinCoeff::from_kernel(low),
    -s,
    p,
    mode=RoundTowardNegative,
  )
  let hi = @binary.Binary::make(
    @binary.BinCoeff::from_kernel(high),
    -s,
    p,
    mode=RoundTowardPositive,
  )
  Interval::try_from_bounds(lo, hi, precision=p)
}
