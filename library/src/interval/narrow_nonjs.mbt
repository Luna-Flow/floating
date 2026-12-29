///|
/// 64 bits starting at bit offset, with zero padding on either side.
/// The word reader returns zero for an index outside the coefficient.
#inline
fn narrow_window(x : @binary_kernel.Coeff, offset : Int32) -> UInt64 {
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
fn narrow_adjacent(
  lo : @binary_kernel.Coeff,
  lo_shift : Int32,
  hi : @binary_kernel.Coeff,
  hi_shift : Int32,
  p : Int32,
) -> Bool {
  // One exponent equals the grid exponent. For a shift of 1..63 the
  // other odd coefficient has a nonzero even low word after shifting.
  // Adding or subtracting one cannot carry or borrow past this word.
  let shift = lo_shift + hi_shift
  if shift > 0 && shift < 64 && lo.used == hi.used {
    let left = if lo_shift == 0 { lo.words } else { hi.words }
    let right = if lo_shift == 0 { hi.words } else { lo.words }
    let mut prev = right.unsafe_get(0)
    let low = prev << shift
    let expected = if lo_shift == 0 { low - 1UL } else { low + 1UL }
    guard left.unsafe_get(0) == expected else { return false }
    for i in 1..<lo.used {
      let next = right.unsafe_get(i)
      guard left.unsafe_get(i) == ((next << shift) | (prev >> (64 - shift))) else {
        return false
      }
      prev = next
    }
    return prev >> (64 - shift) == 0UL
  }
  let mut carry = 1UL
  for bit = 0; bit <= p; bit = bit + 64 {
    let a = narrow_window(lo, bit - lo_shift)
    let b = narrow_window(hi, bit - hi_shift)
    let sum = a + carry
    if sum != b {
      return false
    }
    carry = if sum < a { 1UL } else { 0UL }
  }
  true
}

///|
/// The magnitudes are in ascending order. On the grid of the
/// smaller endpoint, accept a point or one step, even across a
/// binade. The stored coefficients are odd.
fn narrow_step(
  x : @binary_kernel.Coeff,
  shift : Int32,
  y : @binary_kernel.Coeff,
  other : Int32,
  p : Int32,
) -> Int32 {
  if shift == other {
    return if x == y { 0 } else { -1 }
  }
  guard shift >= 0 &&
    other >= 0 &&
    Int32::min(shift, other) == 0 &&
    other + y.bit_length() <= p + 1 &&
    narrow_adjacent(x, shift, y, other, p) else {
    return -1
  }
  1
}

///|
/// For normal magnitudes on their own p-bit grids, write the bounds
/// as A,A+alpha and D,D+beta. If alpha,beta are 0 or 1, the quotient
/// bounds in increasing magnitude, up to a common power of two, are
///
///   L = A/(D+beta),   (A+alpha)/D = L + (alpha+beta L)/D.
///
/// The compact kernel uses the full monic quotient and its reciprocal
/// for both endpoints. Otherwise evaluate just L with 40 guard bits.
/// Put Y=2^p L, T=2^28 and
/// Q=2^40 u+r, 0 <= r < 2^40. Short division ensures
/// Q-512 < 2^40 Y < Q+1. Thus f=floor(r/2^12) is within 1 of
/// T(Y-u) and t=floor(Q/2^(p+12)) is within 1 of TL.
///
/// Let d=floor(TD/2^p) >= T/2. In scaled units the separation
/// T 2^p (alpha+beta L)/D differs from floor((alpha T+beta t)T/d)
/// by less than 15. The error from t is below 2, replacing the
/// denominator costs less than 3T^2/d^2 <= 12, and the floor costs
/// less than 1. Include one more for f. If both bounds avoid an
/// integer, their directed integer roundings determine the directed
/// p-bit results too. Above 2^p the grid spacing doubles to two.
fn try_narrow_div(
  numerator : Interval,
  denominator : Interval,
  p : Int32,
) -> Interval? {
  let neg_a = numerator.lo_.is_sign_minus()
  let neg_d = denominator.lo_.is_sign_minus()
  guard numerator.hi_.is_sign_minus() == neg_a &&
    numerator.lo_.is_finite() &&
    numerator.hi_.is_finite() &&
    denominator.lo_.is_finite() &&
    denominator.hi_.is_finite() else {
    return None
  }
  let a = if neg_a { numerator.hi_ } else { numerator.lo_ }
  let a_next = if neg_a { numerator.lo_ } else { numerator.hi_ }
  let d = if neg_d { denominator.hi_ } else { denominator.lo_ }
  let d_next = if neg_d { denominator.lo_ } else { denominator.hi_ }
  guard !a.is_zero() else { return None }
  let x = a.coefficient().to_kernel()
  let xs = p - x.bit_length()
  let ax = a.exponent2() - xs
  guard xs >= 0 &&
    ax + p - 1 >= @binary.binary_value_e_min &&
    a_next.exponent2() <= ax + p else {
    return None
  }
  let alpha = narrow_step(
    x,
    xs,
    a_next.coefficient().to_kernel(),
    a_next.exponent2() - ax,
    p,
  )
  guard alpha >= 0 else { return None }
  let y = d.coefficient().to_kernel()
  let ys = p - y.bit_length()
  let dy = d.exponent2() - ys
  guard ys >= 0 &&
    dy + p - 1 >= @binary.binary_value_e_min &&
    d_next.exponent2() <= dy + p else {
    return None
  }
  let top = ax - dy
  guard top > @binary.binary_value_e_min && top < @binary.binary_value_e_max else {
    return None
  }
  let den = d_next.coefficient().to_kernel()
  let ds = d_next.exponent2() - dy
  let beta = narrow_step(y, ys, den, ds, p)
  guard beta >= 0 else { return None }
  let n = x.used
  if n >= 4 &&
    n <= @binary_kernel.bin_compact_quotient_max &&
    n == den.used &&
    (p - 1) >> 6 == n - 1 &&
    xs <= 23 &&
    den.bit_length() + ds == p {
    let lo = FixedArray::make(n, 0UL)
    let hi = FixedArray::make(n, 0UL)
    let shifts = @binary_kernel.bin_compact_quotient_bounds(
      lo, hi, x, den, p, alpha, beta,
    )
    if shifts >= 0 {
      return Some(
        narrow_store(
          @binary_kernel.bin_coeff_view(lo, n),
          top - p + (shifts & 63),
          @binary_kernel.bin_coeff_view(hi, n),
          top - p + (shifts >> 6),
          p,
          neg_a != neg_d,
        ),
      )
    }
  }
  let scale = p + 40 + xs - ds
  guard @binary_kernel.bin_coeff_div_short_ok(x, scale, den) else {
    return None
  }
  let q = @binary_kernel.bin_coeff_div_short_quotient(x, scale, den, p)
  guard !q.is_zero() else { return None }
  let unit = 1UL << 28
  let f = (q.words.unsafe_get(0) >> 12) & (unit - 1UL)
  guard f > 0UL else { return None }
  let t = narrow_window(q, p + 12)
  let leading = narrow_window(y, p - 28 - ys)
  let span = (alpha.to_uint64() * unit + beta.to_uint64() * t) * unit / leading
  let sum = f + span
  let tail = sum & (unit - 1UL)
  guard tail > 16UL && tail < unit - 16UL else { return None }
  let steps = (sum >> 28) + 1UL
  Some(narrow_bounds(q, 40, steps, top - p, p, neg_a != neg_d))
}

///|
/// Both computations give an integer lower floor and an outward step
/// count on the finer p-bit grid. Rounding again to the requested grid
/// is exact or removes one bit at a binade transition. Reflection
/// exchanges the endpoints and both rounding directions.
fn narrow_bounds(
  value : @binary_kernel.Coeff,
  cut : Int32,
  steps : UInt64,
  e : Int32,
  p : Int32,
  negative : Bool,
) -> Interval {
  // In the upper binade direct both endpoints to even grid indices.
  // If the width crosses a binade, Binary::make still rounds outward.
  // Carries out of the low word use the general path below.
  let mask = if value.bit_length() > cut + p { 1UL } else { 0UL }
  let word = narrow_window(value, cut)
  let lo = word & mask.lnot()
  let hi = (word + steps + mask) & mask.lnot()
  if lo != 0UL && hi > word {
    let down = lo.reinterpret_as_int64().ctz()
    let up = hi.reinterpret_as_int64().ctz()
    let lower = value.shift_right(cut + down)
    let upper = value.shift_right(cut + up)
    // For p > 128 each shifted value still has at least 66 bits.
    // A positive right shift to a nonzero result owns its array.
    // All modified bits are in the first source word after cut.
    let patch = (word ^ hi) >> up
    upper.words.unsafe_set(0, upper.words.unsafe_get(0) ^ patch)
    return narrow_store(lower, e + down, upper, e + up, p, negative)
  }
  let lower = value.shift_right(cut)
  let upper = lower.add(@binary_kernel.Coeff::from_uint64(steps))
  narrow_store(lower, e, upper, e, p, negative)
}

///|
fn narrow_store(
  lower : @binary_kernel.Coeff,
  e : Int32,
  upper : @binary_kernel.Coeff,
  f : Int32,
  p : Int32,
  negative : Bool,
) -> Interval {
  let small = @binary.Binary::make(
    @binary.BinCoeff::from_kernel(lower),
    e,
    p,
    negative~,
    mode=RoundTowardZero,
  )
  let large = @binary.Binary::make(
    @binary.BinCoeff::from_kernel(upper),
    f,
    p,
    negative~,
    mode=if negative { RoundTowardNegative } else { RoundTowardPositive },
  )
  if negative {
    store_extrema(large, small, p)
  } else {
    store_extrema(small, large, p)
  }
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
    let lhs = narrow_window(r, bit) + bump
    let rhs = narrow_window(q, bit - 1) |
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
/// The lower bound is finite and positive. Keep the one- and two-word paths.
/// Equal endpoints reuse one directed result, including its exactness flag.
fn Interval::try_narrow_sqrt(self : Interval) -> Interval? {
  let p = self.precision()
  if p <= 128 || !self.hi_.is_finite() {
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
    !narrow_adjacent(lo, a - ulp, hi, b - ulp, p) {
    return None
  }
  // On the grid 2^e, the two radicands are N and N + 2^d. If N = q^2 + r,
  // the upper ceiling is q + 1 or q + 2, since 2^d <= 2^p <= 2q.
  let e = (top >> 1) - (p - 1)
  let d = p - 1 + (top & 1)
  // N has p+d bits, so floor(bits(N)/2) = d in both binades.
  let scale = a - ulp + d
  let (q, ceil) = match @binary_kernel.bin_coeff_sqrt_adjacent(lo, scale) {
    Some(pair) => pair
    None => {
      let (root, r) = @binary_kernel.bin_coeff_sqrt_rem_scaled(lo, scale)
      let step = if sqrt_past_next(root, r, p, d) { 2UL } else { 1UL }
      (root, root.add(@binary_kernel.Coeff::from_uint64(step)))
    }
  }
  Some(
    store_ordered_interval(
      @binary.Binary::make(@binary.BinCoeff::from_kernel(q), e, p),
      @binary.Binary::make(@binary.BinCoeff::from_kernel(ceil), e, p),
      p,
    ),
  )
}

///|
/// Share one short product between both ends of a sign-definite interval.
/// In operand ulps the two magnitude ranges are [A,A+u] and [D,D+v],
/// with p-bit A,D and u,v in {0,1}. On the finer of the two possible
/// output grids the lower magnitude is AD/2^(p-1) and the width is
/// (vA + uD + uv)/2^(p-1). Every directed boundary lies on this grid,
/// including a possible transition to the coarser binade.
fn try_narrow_product(
  a : Interval,
  b : Interval,
  p : Int32,
  negative_a : Bool,
  negative_b : Bool,
) -> Interval? {
  let x = if negative_a { a.hi_ } else { a.lo_ }
  let y = if negative_b { b.hi_ } else { b.lo_ }
  guard !x.is_zero() && !y.is_zero() else { return None }
  let ax = x.coefficient().to_kernel()
  let by = y.coefficient().to_kernel()
  guard @binary_kernel.bin_coeff_mul_short_ok(ax, by, p) else { return None }
  let xs = p - ax.bit_length()
  let ys = p - by.bit_length()
  let ex = x.exponent2() - xs
  let ey = y.exponent2() - ys
  let e64 = ex.to_int64() + ey.to_int64() + (p - 1).to_int64()
  // Use the ordinary endpoint operations near either exponent limit.
  guard e64 >= @binary.binary_value_e_min.to_int64() &&
    e64 + (p + 1).to_int64() <= @binary.binary_value_e_max.to_int64() else {
    return None
  }
  let x1 = if negative_a { a.lo_ } else { a.hi_ }
  let y1 = if negative_b { b.lo_ } else { b.hi_ }
  guard x1.exponent2() <= ex + p && y1.exponent2() <= ey + p else {
    return None
  }
  let u = narrow_step(
    ax,
    xs,
    x1.coefficient().to_kernel(),
    x1.exponent2() - ex,
    p,
  )
  guard u >= 0 else { return None }
  let v = narrow_step(
    by,
    ys,
    y1.coefficient().to_kernel(),
    y1.exponent2() - ey,
    p,
  )
  guard v >= 0 else { return None }
  let raw = @binary_kernel.bin_words_mul_short(ax, by, p)
  guard raw.length() > 0 else { return None }
  let drop = ax.used + by.used - raw.length()
  let cut = p - 1 - xs - ys - 64 * drop
  let value = @binary_kernel.bin_coeff_from_words(raw, raw.length())
  // cut >= 95. At 24 fractional bits the omitted triangle contributes
  // less than (drop+1)/128 units (drop < 384). Flooring the fraction
  // and the two prefixes and omitting uv costs less than four more.
  // Keep an open cell for the upper endpoint. The lower endpoint has
  // already been certified by bin_words_mul_short on a grid at least
  // as fine as ours.
  let mask = 0xff_ffffUL
  let fraction = narrow_window(value, cut - 24) & mask
  let da = if v == 0 { 0UL } else { narrow_window(ax, p - 25 - xs) }
  let db = if u == 0 { 0UL } else { narrow_window(by, p - 25 - ys) }
  let total = fraction + da + db
  let tail = total & mask
  guard tail != 0UL && tail <= mask - 8UL else { return None }
  let steps = (total >> 24) + 1UL
  Some(
    narrow_bounds(value, cut, steps, e64.to_int(), p, negative_a != negative_b),
  )
}
