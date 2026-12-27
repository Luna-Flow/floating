///|
/// 64 bits starting at bit offset, with zero padding on either side.
/// The word reader returns zero for an index outside the coefficient.
#inline
fn sqrt_window(x : @binary_kernel.Coeff, offset : Int32) -> UInt64 {
  let word = offset >> 6
  let shift = offset & 63
  let low = @binary_kernel.bin_coeff_word(x, word)
  if shift == 0 {
    low
  } else {
    (low >> shift) |
    (@binary_kernel.bin_coeff_word(x, word + 1) << (64 - shift))
  }
}

///|
/// Check L + 1 = H in units of the lower binade's ulp, without constructing
/// either shifted integer. A carry into bit p includes a change of binade.
fn sqrt_adjacent(
  lo : @binary_kernel.Coeff,
  lo_shift : Int32,
  hi : @binary_kernel.Coeff,
  hi_shift : Int32,
  p : Int32,
) -> Bool {
  let mut carry = 1UL
  for bit = 0; bit <= p; bit = bit + 64 {
    let a = sqrt_window(lo, bit - lo_shift)
    let b = sqrt_window(hi, bit - hi_shift)
    let sum = a + carry
    if sum != b {
      return false
    }
    carry = if sum < a { 1UL } else { 0UL }
  }
  true
}

///|
/// Test r + 2^d > 2q + 1. Both integers fit in p + 2 bits and the
/// increment is in the first window. Lower windows matter only on a tie.
fn sqrt_past_next(
  q : @binary_kernel.Coeff,
  r : @binary_kernel.Coeff,
  p : Int32,
  d : Int32,
) -> Bool {
  let mut bit = p - 62
  let mut bump = 1UL << (d - bit)
  while true {
    let lhs = sqrt_window(r, bit) + bump
    let rhs = sqrt_window(q, bit - 1) |
      (if bit <= 0 { 1UL << -bit } else { 0UL })
    if lhs != rhs || bit <= 0 {
      return lhs > rhs
    }
    bit -= 64
    bump = 0UL
  }
  false
}

///|
/// The lower bound is finite and positive. Keep the short word path.
/// Equal endpoints reuse one directed result, including its exactness flag.
fn Interval::try_narrow_sqrt(self : Interval) -> Interval? {
  let p = self.precision_
  if p <= 60 || !self.hi_.is_finite() {
    return None
  }
  let a = self.lo_.exponent2()
  let b = self.hi_.exponent2()
  if a == b {
    if self.lo_ != self.hi_ {
      return None
    }
    let ctx = @binary.BinaryContext::new(
      precision=p,
      rounding=RoundTowardNegative,
    )
    let (lo, status) = self.lo_.sqrt_ctx(ctx)
    let hi = if status.inexact() { lo.next_up_ctx(ctx).0 } else { lo }
    return Some(store_ordered_interval(lo, hi, p))
  }
  let lo = self.lo_.coefficient().to_kernel()
  let top = a + lo.bit_length() - 1
  let ulp = top - (p - 1)
  // Odd stored coefficients force one exponent to equal the unit.
  // Reject subnormals and remote exponents before taking a difference.
  if top < @binary.binary_value_e_min || Int32::min(a, b) != ulp || b > top + 1 {
    return None
  }
  let hi = self.hi_.coefficient().to_kernel()
  if b + hi.bit_length() - 1 > top + 1 ||
    !sqrt_adjacent(lo, a - ulp, hi, b - ulp, p) {
    return None
  }
  // On the grid 2^e, the two radicands are N and N + 2^d. If N = q^2 + r,
  // the upper ceiling is q + 1 or q + 2, since 2^d <= 2^p <= 2q.
  let e = (top >> 1) - (p - 1)
  let d = p - 1 + (top & 1)
  let (q, r) = @binary_kernel.bin_coeff_sqrt_rem_scaled(lo, a - ulp + d)
  let step = if sqrt_past_next(q, r, p, d) { 2UL } else { 1UL }
  let ceil = q.add(@binary_kernel.Coeff::from_uint64(step))
  Some(
    store_ordered_interval(
      @binary.Binary::make(@binary.BinCoeff::from_kernel(q), e, p),
      @binary.Binary::make(@binary.BinCoeff::from_kernel(ceil), e, p),
      p,
    ),
  )
}
