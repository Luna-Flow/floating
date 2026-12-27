///|
using @binary_kernel {type Coeff}

///|
using @interval {type Interval, type IntervalContext}

///|
/// Experimental. Enclose the natural logarithm of the product of the primes
/// at most `n`. The empty product has logarithm zero. From 599 the
/// enclosure uses finite bounds. Precision controls endpoint rounding
/// and cannot remove the uncertainty of those bounds.
/// An invalid precision or a failed elementary certification returns `Err`.
pub fn chebyshev_theta(
  n : UInt64,
  precision~ : Int32 = 53,
) -> Result[Interval, @def.ArithmeticError] {
  chebyshev(n, precision, include_powers=false)
}

///|
/// Experimental. Enclose the natural logarithm of lcm(1, ..., `n`), or zero
/// for `n` below two. From 74 the enclosure uses finite bounds.
/// Precision in bits controls endpoint rounding only.
/// An invalid precision or a failed elementary certification returns `Err`.
pub fn chebyshev_psi(
  n : UInt64,
  precision~ : Int32 = 53,
) -> Result[Interval, @def.ArithmeticError] {
  chebyshev(n, precision, include_powers=true)
}

///|
/// Below the first cutoff, multiply one factor per prime. For psi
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
/// Select the bound on the exact integer. All four ranges are unconditional.
fn chebyshev(
  n : UInt64,
  precision : Int32,
  include_powers~ : Bool,
) -> Result[Interval, @def.ArithmeticError] {
  let ctx = match IntervalContext::try_new(precision~) {
    Ok(ctx) => ctx
    Err(error) => return Err(error)
  }
  if n > 10000000000000000000UL {
    // A tangent majorizes Johnston's radius. The high word gives
    // floor(87*n/2^33) without overflowing. Only the sum needs 65 bits.
    let offset = if include_powers { 130000000000UL } else { 135200000000UL }
    let radius = n.mul_hi(87UL << 31) + offset
    let low = Coeff::from_uint64(n - radius)
    let high = Coeff::from_uint64(n).add(Coeff::from_uint64(radius))
    return directed_bounds(low, high, 0, precision)
  }
  if n >= (if include_powers { 130UL } else { 1423UL }) {
    return sqrt_enclosure(n, precision, include_powers~)
  }
  if n >= (if include_powers { 74UL } else { 599UL }) {
    // Endpoints in units of 1/64. The 880 cases are certified with
    // rational bounds on the exact sums in tools/chebyshev_bounds_test.py.
    let (low, high) = if include_powers {
      (60UL * n - 64UL, 64UL * n + 288UL)
    } else {
      (61UL * n - 736UL, 64UL * (n - 20UL))
    }
    return directed_bounds(
      Coeff::from_uint64(low),
      Coeff::from_uint64(high),
      -6,
      precision,
    )
  }
  let work = Int32::max(
    64,
    Int32::min(@binary.binary_precision_max, precision + 8),
  )
  let product = small_product(n.to_int(), include_powers~)
  Interval::from_coefficient(product, precision=work)
  .try_ln()
  .map(fn(bounds) { bounds.apply_ctx(ctx).0 })
}

///|
/// Return ceil(x * a / b), with b positive.
fn radius_ceiling(x : Coeff, a : UInt64, b : UInt64) -> Coeff {
  let product = x.mul(Coeff::from_uint64(a))
  let (q, rem) = product.div_rem_checked(Coeff::from_uint64(b)).unwrap()
  if rem.is_zero() {
    q
  } else {
    q.add(Coeff::one())
  }
}

///|
/// Büthe, Theorem 2 through 10^19, with multipliers 0.94 for psi
/// and 1.95 and 0.05 for theta. See the design notes for the proof.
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
  let radius = if include_powers {
    radius_ceiling(above, 47UL, 50UL)
  } else {
    radius_ceiling(above, 39UL, 20UL)
  }
  // n >= 130. Even with two upward roundings at scale 2^-s, radius < n.
  let low = center.sub_checked(radius).unwrap()
  let high = if include_powers {
    center.add(radius)
  } else {
    // The upper theta endpoint also subtracts. Its correction needs
    // a lower bound, so use the floor of the root and of the quotient.
    let small = root.div_rem_checked(Coeff::from_uint64(20UL)).unwrap().0
    center.sub_checked(small).unwrap()
  }
  directed_bounds(low, high, -s, p)
}

///|
/// Round each dyadic endpoint once, in its outward direction.
fn directed_bounds(
  low : Coeff,
  high : Coeff,
  exponent : Int32,
  p : Int32,
) -> Result[Interval, @def.ArithmeticError] {
  let lo = @binary.Binary::make(
    @binary.BinCoeff::from_kernel(low),
    exponent,
    p,
    mode=RoundTowardNegative,
  )
  let hi = @binary.Binary::make(
    @binary.BinCoeff::from_kernel(high),
    exponent,
    p,
    mode=RoundTowardPositive,
  )
  Interval::try_from_bounds(lo, hi, precision=p)
}
