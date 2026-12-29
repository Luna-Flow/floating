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
/// Upper bound on Lee and Nosal's radius in units of 2^e. The prefix
/// has 61 or 62 bits. The successor of its floor root covers the tail.
fn wide_radius(
  head : UInt64,
  bits : Int32,
  s : Int32,
  j : Int32,
  e : Int32,
) -> Coeff {
  // Even widths use 62 leading bits and odd widths use 61.
  let prefix = Coeff::from_uint64(head >> (2 + (bits & 1)))
  let (root, _) = @binary_kernel.bin_coeff_sqrt_rem_kernel(prefix)
  let above = root.to_uint64().unwrap() + 1UL
  // Write n = u * 2^(bits-1), 1 <= u < 2. A tangent at 3/2 gives
  // log2(u) <= u - 7/8. With m = floor(16*u), log2(n) <= b/16.
  let m = head >> 59
  let b = 16UL * bits.to_uint64() + m - 29UL
  // For j = floor(log2(bits-1)), log2(log n) >= j - 10/16
  // since log 2 > 2/3 > 2^(-10/16). Both bounds are positive.
  let difference = b - 16UL * j.to_uint64() + 10UL
  // 82105250 / 2^32 > (log 2)^2 / (8*pi). The root bound fits
  // 32 bits and the two scaled log factors fit 35 bits apiece.
  // B*D < (16*bits)^2. The two logarithmic factors usually fit
  // in one word together, even at a bit length of 2^28.
  let logs = if bits <= 0x1000_0000 {
    Coeff::from_uint64(b * difference)
  } else {
    Coeff::from_uint64(b).mul(Coeff::from_uint64(difference))
  }
  let radius = logs.mul(Coeff::from_uint64(above * 82105250UL))
  let shift = s - 40 - e
  if shift >= 0 {
    radius.shift_left(shift)
  } else {
    radius.shift_right(-shift).add(Coeff::one())
  }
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
  // With B*D < (16*bits)^2, bits <= 2^(j+1) and a*K < 5*2^55,
  // the RH radius majorant H is strictly below (5/8)*2^w.
  let s = (bits - 61) / 2
  let j = 31 - (bits - 1).clz()
  let w = s + 28 + 2 * j
  let gap = bits - p
  let e = Int32::max(0, gap - 64)
  let check_prefix = p <= 62 && gap >= w + 2
  // Reuse the leading word when the prefix check cannot decide.
  // A unit radius with no prefix check needs no leading word.
  let head = if check_prefix || e < w {
    @binary_kernel.bin_coeff_window(n, bits - 64)
  } else {
    0UL
  }
  if check_prefix {
    // U = 2^(bits-64) is one unit of head. The rounded radius is at
    // most margin * U, since H is strictly smaller and 2^e divides U.
    // d <= 62-p <= 61, so the numerator fits in one word.
    let d = Int32::max(0, w - (bits - 64))
    let margin = ((5UL << d) + 7UL) >> 3
    let mask = (1UL << (64 - p)) - 1UL
    let tail = head & mask
    let floor = head >> (64 - p)
    // The center and any upper correction fit in [head, head+1] * U.
    if tail >= margin && mask - tail >= margin {
      return directed_bounds(
        Coeff::from_uint64(floor),
        Coeff::from_uint64(floor + 1UL),
        gap,
        p,
      )
    }
    if e >= w {
      return unit_bounds(floor, @binary_kernel.bin_coeff_window(n, e), gap, p)
    }
  }
  // Keep at most p+64 bits in the center. If any bits were omitted,
  // one extra unit at the upper endpoint covers the unknown tail.
  let center = n.shift_right(e)
  // When H < 2^e, the scaled radius 1 + floor(H/2^e) is exactly one.
  let radius = if e >= w {
    Coeff::one()
  } else {
    wide_radius(head, bits, s, j, e)
  }
  // At 65 bits and above the radius is smaller than the center.
  let low = center.sub_checked(radius).unwrap()
  let upper = center.add(radius)
  let high = if e == 0 { upper } else { upper.add(Coeff::one()) }
  directed_bounds(low, high, e, p)
}

///|
/// Q = 1 and C = floor * 2^64 + tail. Only tail = 0 can put C-1
/// below this spacing, and only an all-ones tail can put C+2 above it.
/// Half a spacing selects the same outward neighbors, even at powers
/// of two. With p <= 62, the largest coefficient is at most 2^63 + 1.
fn unit_bounds(
  floor : UInt64,
  tail : UInt64,
  gap : Int32,
  p : Int32,
) -> Result[Interval, @def.ArithmeticError] {
  let low = 2UL * floor - (if tail == 0UL { 1UL } else { 0UL })
  let high = 2UL * (floor + 1UL) +
    (if tail == 0xffff_ffff_ffff_ffffUL { 1UL } else { 0UL })
  directed_bounds(Coeff::from_uint64(low), Coeff::from_uint64(high), gap - 1, p)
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
