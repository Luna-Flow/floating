///|
using @interval {type Interval, type IntervalContext}

///|
/// Experimental. Enclose the natural logarithm of the product of the primes
/// at most `n`. The empty product has logarithm zero. From 599 onward this
/// uses Schoenfeld's bound under the Riemann hypothesis. The precision in
/// bits controls rounding of the endpoints, not the analytic error.
/// An invalid precision or a failed elementary certification returns `Err`.
pub fn chebyshev_theta(
  n : UInt64,
  precision~ : Int32 = 53,
) -> Result[Interval, @def.ArithmeticError] {
  chebyshev(n, precision, include_powers=false)
}

///|
/// Experimental. Enclose the natural logarithm of lcm(1, ..., `n`), or zero
/// for `n` below two. From 74 onward this uses Schoenfeld's bound under the
/// Riemann hypothesis. Precision in bits controls endpoint rounding only.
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
