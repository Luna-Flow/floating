///|
using @binary {type Binary, type BinCoeff}

///|
using @binary_kernel {type Coeff}

///|
using @interval {type Interval, type IntervalContext}

///|
/// Experimental. Enclose the natural logarithm of the product of all primes
/// at most `n`. Through 10^19 use the unconditional finite bounds. Beyond
/// that point use the Riemann hypothesis. Precision controls outward
/// rounding. An invalid precision or failed elementary certification returns
/// `Err`.
pub fn chebyshev_theta(
  n : UInt64,
  precision~ : Int32 = 53,
) -> Result[Interval, @def.ArithmeticError] {
  if n <= 10000000000000000000UL {
    @non_rh.chebyshev_theta(n, precision~)
  } else {
    word_bounds(n, precision)
  }
}

///|
/// Experimental. Enclose the natural logarithm of lcm(1, ..., `n`). Through
/// 10^19 use the unconditional finite bounds. Beyond that point use the
/// Riemann hypothesis. Precision controls outward rounding. An invalid
/// precision or failed elementary certification returns `Err`.
pub fn chebyshev_psi(
  n : UInt64,
  precision~ : Int32 = 53,
) -> Result[Interval, @def.ArithmeticError] {
  if n <= 10000000000000000000UL {
    @non_rh.chebyshev_psi(n, precision~)
  } else {
    word_bounds(n, precision)
  }
}

///|
/// Like `chebyshev_theta`, accepting a nonnegative integer coefficient.
/// A coefficient wider than `binary_value_e_max + 1` bits returns `Err`.
/// A rounded upper endpoint may overflow to positive infinity.
pub fn chebyshev_theta_coeff(
  n : BinCoeff,
  precision~ : Int32 = 53,
) -> Result[Interval, @def.ArithmeticError] {
  match n.to_uint64() {
    Some(value) => chebyshev_theta(value, precision~)
    None => wide_bounds(n.to_kernel(), precision)
  }
}

///|
/// Like `chebyshev_psi`, accepting a nonnegative integer coefficient.
/// A coefficient wider than `binary_value_e_max + 1` bits returns `Err`.
/// A rounded upper endpoint may overflow to positive infinity.
pub fn chebyshev_psi_coeff(
  n : BinCoeff,
  precision~ : Int32 = 53,
) -> Result[Interval, @def.ArithmeticError] {
  match n.to_uint64() {
    Some(value) => chebyshev_psi(value, precision~)
    None => wide_bounds(n.to_kernel(), precision)
  }
}

///|
/// Lee and Nosal, Theorem 1.2, (2) and (3). The same radius applies to
/// both functions. With log log n > 3.77, a tangent at (3.85 * 10^9)^2
/// gives the affine majorant certified in tools/chebyshev_bounds_test.py.
fn word_bounds(n : UInt64, p : Int32) -> Result[Interval, @def.ArithmeticError] {
  if IntervalContext::try_new(precision=p) is Err(error) {
    return Err(error)
  }
  let radius = n.mul_hi(87UL << 31) + 123200000000UL
  // n > 10^19. The difference fits one word, the sum may need 65 bits.
  let low = Coeff::from_uint64(n - radius)
  let high = Coeff::from_uint64(n).add(Coeff::from_uint64(radius))
  directed_bounds(low, high, 0, p)
}

///|
/// Bound sqrt(n) * log(n) * (log(n) - log log(n)) / (8*pi) from above.
/// Keep 61 or 62 leading bits of n so truncation removes an even number.
/// The next integer above the floor root covers the entire discarded tail.
fn wide_radius(n : Coeff, bits : Int32) -> (Coeff, Int32) {
  let s = (bits - 61) / 2
  let prefix = n.shift_right(2 * s)
  let (root, _) = @binary_kernel.bin_coeff_sqrt_rem_kernel(prefix)
  let above = root.to_uint64().unwrap() + 1UL
  // Write n = u * 2^(bits-1), 1 <= u < 2. A tangent at 3/2 gives
  // log2(u) <= u - 7/8. With m = floor(16*u), log2(n) <= b/16.
  let m = prefix.to_uint64().unwrap() >> (bits - 2 * s - 5)
  let b = 16UL * bits.to_uint64() + m - 29UL
  // For j = floor(log2(bits-1)), log2(log n) >= j - 10/16
  // since log 2 > 2/3 > 2^(-10/16). Both bounds are positive.
  let j = 31 - (bits - 1).clz()
  let difference = b - 16UL * j.to_uint64() + 10UL
  // 82105250 / 2^32 > (log 2)^2 / (8*pi). The root bound fits
  // 32 bits and the two scaled log factors fit 35 bits apiece.
  let radius = Coeff::from_uint64(above * 82105250UL)
    .mul(Coeff::from_uint64(b))
    .mul(Coeff::from_uint64(difference))
  (radius, s - 40)
}

///|
fn wide_bounds(n : Coeff, p : Int32) -> Result[Interval, @def.ArithmeticError] {
  if IntervalContext::try_new(precision=p) is Err(error) {
    return Err(error)
  }
  guard n.bit_length_within(@binary.binary_value_e_max + 1) is Some(bits) &&
    bits >= 65 else {
    return Err(
      @def.ArithmeticError::domain_error(
        "Chebyshev input exceeds the binary exponent range",
      ),
    )
  }
  let (magnitude, scale) = wide_radius(n, bits)
  // Keep at most p+64 bits in the center. If any bits were omitted,
  // one extra unit at the upper endpoint covers the unknown tail.
  let e = Int32::max(0, bits - p - 64)
  let center = n.shift_right(e)
  let radius = if scale >= e {
    magnitude.shift_left(scale - e)
  } else {
    magnitude.shift_right(e - scale).add(Coeff::one())
  }
  // At 65 bits and above the radius is smaller than the center.
  let low = center.sub_checked(radius).unwrap()
  let upper = center.add(radius)
  let high = if e == 0 { upper } else { upper.add(Coeff::one()) }
  directed_bounds(low, high, e, p)
}

///|
fn directed_bounds(
  low : Coeff,
  high : Coeff,
  exponent : Int32,
  p : Int32,
) -> Result[Interval, @def.ArithmeticError] {
  let lo = Binary::make(
    BinCoeff::from_kernel(low),
    exponent,
    p,
    mode=RoundTowardNegative,
  )
  let hi = Binary::make(
    BinCoeff::from_kernel(high),
    exponent,
    p,
    mode=RoundTowardPositive,
  )
  Interval::try_from_bounds(lo, hi, precision=p)
}
