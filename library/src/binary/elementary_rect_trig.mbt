///|
/// Drop h whole words at the crossing from block b+1 to b. Besides
/// y^m <= 2^(-2km), block b > 0 divides the suffix by 2m integers
/// each at least 2bm-1. Thus the propagation factor across a full
/// block is at most one even after rescaling by 2^(64h). Deferred
/// divisions are included by interpreting the accumulator as acc/d.
/// For b > 0 the cumulative drop before b, in bits, is bounded by
/// 2kbm + sum_{i=1}^{2bm-2} floor(log2 i). Since 2bm < N and m >= 2,
/// this is strictly less than f by the minimality of N.
#inline
fn binary_trig_step(b : Int32, m : Int32, k : Int32) -> Int32 {
  let extra = if b == 0 { 0 } else { 31 - (2 * b * m - 1).clz() }
  2 * m * (k + extra) / 64
}

///|
/// Compute one of cos(x) and sin(x)/x with the shared powers of
/// y = floor(U x^2)/U. The exponent N in the exponential
/// tail bound suffices for both series. Pad to a whole pair, so every
/// block starts and ends with a complete pair. Its first exponent is
/// still below N. A noninitial block therefore has at least one word.
///
/// Let d_n = (2n)(2n +/- 1), d_0 = 1. In descending order add
/// P_j = y^j and subtract the previous suffix, then divide by d_n.
/// At block boundaries multiply that suffix by y^m first. Two steps
/// combined give (d_(n+1) P_j - P_(j+1) + suffix)/(d_n d_(n+1)).
/// Since the stored powers are decreasing, each single step stays
/// between zero and P_j, including at a block crossing where the
/// previous suffix is at most one. The intermediate subtraction can
/// wrap modulo B^(width+1), but the second addition restores the
/// nonnegative value and the extra word covers either scalar product.
///
/// Per block the error budget is the same as binary_exp_tapered,
/// now in absolute value. Replacing x^2 by y costs < 2 units by
/// sum_{i>=1} i (x^2)^(i-1) < 2. The Taylor tail costs one unit.
fn binary_trig_component(
  powers : FixedArray[UInt64],
  scratch : FixedArray[UInt64],
  w : Int32,
  m : Int32,
  k : Int32,
  total_drop : Int32,
  terms : Int32,
  sine : Bool,
) -> Coeff {
  let acc = FixedArray::make(w + 1, 0UL)
  let mut d = 1UL
  let last = (terms - 1) / m
  let mut drop = total_drop
  let offset = if sine { 1UL } else { 0UL }
  for b = last; b >= 0; b = b - 1 {
    let width = w - drop
    if b != last {
      let prev = width - binary_trig_step(b, m, k)
      ignore(
        binary_ln_table_product(
          acc,
          acc,
          prev + 1,
          powers,
          (m - 1) * w + drop,
          width,
          scratch,
          prev,
        ),
      )
    }
    for j = Int32::min(terms - b * m, m) - 2; j >= 0; j = j - 2 {
      let n = b * m + j
      let t = 2UL * n.to_uint64() + offset
      let odd = (t + 1UL) * (t + 2UL)
      let even = if n == 0 { 1UL } else { t * (t - 1UL) }
      // k >= 4, f <= 8448, so N <= 2113. A pair fits 48 bits.
      // A large pair is divided in two stages after clearing d.
      let pair = even * odd
      if d > 1UL && (pair > 0xffff_ffffUL || d * pair > 0xffff_ffffUL) {
        ignore(bin_coeff_words_div_small(acc, acc, width + 1, d))
        d = 1UL
      }
      let borrow = @binary_kernel.bin_limbs_submul_1(
        acc,
        0,
        powers,
        j * w + drop,
        width,
        d,
      )
      let carry = if j == 0 {
        d * odd
      } else {
        @binary_kernel.bin_limbs_addmul_1(
          acc,
          0,
          powers,
          (j - 1) * w + drop,
          width,
          d * odd,
        )
      }
      acc.unsafe_set(width, acc.unsafe_get(width) - borrow + carry)
      if pair > 0xffff_ffffUL {
        ignore(bin_coeff_words_div_small(acc, acc, width + 1, odd))
        d = even
      } else {
        d = d * pair
      }
    }
    if b > 0 {
      drop -= binary_trig_step(b - 1, m, k)
    }
  }
  if d > 1UL {
    ignore(bin_coeff_words_div_small(acc, acc, w + 1, d))
  }
  bin_coeff_from_words(acc, w + 1)
}

///|
/// The first omitted exponent is at least N. The final multiplication
/// of sin(x)/x by x costs less than two more units. A zero residual is
/// exact. The caller checks 0 <= x = a/U < 2^-k <= 1/16.
fn binary_trig_tapered(
  a : Coeff,
  f : Int32,
  k : Int32,
) -> (Coeff, Coeff, Int32) {
  if a.is_zero() {
    return (Coeff::one().shift_left(f), Coeff::zero(), 0)
  }
  let terms = (rect_factorial_terms(k, f) + 3) / 4 * 2
  let m = (binary_series_block(2 * terms) + 1) / 2 * 2
  let w = f / 64
  let last = (terms - 1) / m
  let mut drop = 0
  for b in 0..<last {
    drop += binary_trig_step(b, m, k)
  }
  let scratch = FixedArray::make(2 * w + 1, 0UL)
  let y = a.square().shift_right(f)
  let powers = binary_series_powers(y, w, m, scratch)
  let cos = binary_trig_component(powers, scratch, w, m, k, drop, terms, false)
  let sinc = binary_trig_component(powers, scratch, w, m, k, drop, terms, true)
  let out = FixedArray::make(w + 1, 0UL)
  let size = binary_ln_table_product(
    out,
    sinc.words,
    sinc.used,
    a.words,
    0,
    a.used,
    scratch,
    w,
  )
  (cos, bin_coeff_from_words(out, size), 5 * terms + 10 * last + 5)
}

///|
/// Approximate a nonnegative angle below one radian by a sum of
/// alpha_k = 2 atan(2^-k). The leading word uses ceilings, so the
/// sum never exceeds the angle. Each full row contributes its floor,
/// losing < 1 unit. For Z = A+iB = product(2^k+i), the exact rotation
/// through the selected sum is Z^2/|Z|^2. Since arg Z < 1/2, A > B.
/// A word suffices as long as the sum of the selected k is <= 63,
/// since the product of the corrections sqrt(1+4^-k) is less than 2.
fn binary_trig_rotation(angle : Coeff, f : Int32) -> (Coeff, Coeff, Coeff) {
  let w = f / 64
  let sum = FixedArray::make(w, 0UL)
  let mut left = bin_coeff_word(angle, w - 1)
  let limit = if f < 4096 { 16 } else { 31 }
  let mut mask = 0
  for k in 2..<=limit {
    let end = (k - 1) * 132
    let cost = binary_rotation_words[end - 1] + 1UL
    if cost <= left {
      left -= cost
      mask = mask | (1 << (k - 2))
      ignore(
        @binary_kernel.bin_limbs_addmul_1(
          sum,
          0,
          binary_rotation_words,
          end - w,
          w,
          1UL,
        ),
      )
    }
  }
  let mut a = 1UL
  let mut b = 0UL
  let mut budget = 63
  while mask != 0 && mask.ctz() + 2 <= budget {
    let k = mask.ctz() + 2
    budget -= k
    mask = mask & (mask - 1)
    let next = (a << k) - b
    b = (b << k) + a
    a = next
  }
  let mut real = Coeff::from_uint64(a)
  let mut imag = Coeff::from_uint64(b)
  while mask != 0 {
    let k = mask.ctz() + 2
    mask = mask & (mask - 1)
    let next = real.shift_left(k).sub_checked(imag).unwrap()
    imag = imag.shift_left(k).add(real)
    real = next
  }
  let remainder = angle.sub_checked(bin_coeff_from_words(sum, w)).unwrap()
  (real, imag, remainder)
}

///|
/// For |x| < 1 use its exact dyadic magnitude. Otherwise retain the
/// quadrant and cancellation guard of fixed_trig_reduce. Rounding the
/// scale down to whole words adds at most one angle unit to its two.
fn binary_trig_word_reduce(
  value : Binary,
  cosine : Bool,
  work : Int32,
) -> FixedTrigReduction? {
  let top = binary_top_bound(value)
  if top <= 0L && top >= -62L && value.coefficient_bits() <= work {
    let lz = 2 - top.to_int()
    let f = (work + 30 + lz + 63) / 64 * 64
    guard fixed_scaled_exact(value.abs(), f) is Some(fraction) else {
      return None
    }
    return Some({
      fraction,
      f,
      lz,
      uses_sine: !cosine,
      negative: !cosine && value.is_sign_minus(),
    })
  }
  guard fixed_trig_reduce(value, cosine, work + 30 + 63) is Some(reduction) else {
    return None
  }
  let drop = reduction.f % 64
  Some({
    ..reduction,
    f: reduction.f - drop,
    fraction: reduction.fraction.shift_right(drop),
  })
}

///|
/// Use the first signed digit of the existing sine/cosine table
/// at small precisions. For 0 <= x < 1, a = round(64x)/64 is in
/// [0,1] and |x-a| <= 2^-7. Rotate by a, retaining one component.
/// Each product costs less than two units and the corresponding row
/// costs less than one, since both true components are bounded by one.
fn binary_trig_dyadic_center(
  x : Coeff,
  f : Int32,
  uses_sine : Bool,
) -> (Coeff, Int32)? {
  let w = f / 64
  let head = (bin_coeff_word(x, w - 1) >> 57).to_int()
  let j = (head + 1) / 2
  let reflected = (head & 1) != 0
  let residual = if j == 0 {
    x
  } else {
    let base = Coeff::from_uint64(j.to_uint64()).shift_left(f - 6)
    if reflected {
      base.sub_checked(x).unwrap()
    } else {
      x.sub_checked(base).unwrap()
    }
  }
  let k = f - residual.bit_length()
  let (cos, sin, error) = binary_trig_tapered(residual, f, k)
  if j == 0 {
    return Some((if uses_sine { sin } else { cos }, error))
  }
  let row = 2 * (j - 1) + (if uses_sine { 1 } else { 0 })
  let scratch = FixedArray::make(2 * w + 1, 0UL)
  let first = FixedArray::make(w + 1, 0UL)
  let second = FixedArray::make(w + 1, 0UL)
  let n = binary_ln_table_product(
    first,
    cos.words,
    cos.used,
    binary_trig_table_words,
    (row + 1) * 35 - w,
    w,
    scratch,
    w,
  )
  let m = binary_ln_table_product(
    second,
    sin.words,
    sin.used,
    binary_trig_table_words,
    ((row ^ 1) + 1) * 35 - w,
    w,
    scratch,
    w,
  )
  let a = bin_coeff_from_words(first, n)
  let b = bin_coeff_from_words(second, m)
  let mid = if uses_sine != reflected {
    a.add(b)
  } else {
    guard a.sub_checked(b) is Ok(difference) else { return None }
    difference
  }
  Some((mid, 2 * error + 6))
}

///|
/// Reconstruct only the requested component. The rational coefficients
/// lie in [0,1], so the two series errors add. Allow one unit for the
/// quotient and up to thirty for the rows, since both sine and
/// cosine are 1-Lipschitz. The caller adds the angle reduction error.
fn binary_trig_center(
  fraction : Coeff,
  f : Int32,
  uses_sine : Bool,
) -> (Coeff, Int32)? {
  if f <= 1024 {
    return binary_trig_dyadic_center(fraction, f, uses_sine)
  }
  let (a, b, residual) = binary_trig_rotation(fraction, f)
  let k = f - residual.bit_length()
  guard k >= 4 else { return None }
  let (cos, sin, error) = binary_trig_tapered(residual, f, k)
  let mid = if b.is_zero() {
    if uses_sine {
      sin
    } else {
      cos
    }
  } else {
    let aa = a.square()
    let bb = b.square()
    let c = aa.sub_checked(bb).unwrap()
    let s = a.mul(b).shift_left(1)
    let numerator = if uses_sine {
      c.mul(sin).add(s.mul(cos))
    } else {
      guard c.mul(cos).sub_checked(s.mul(sin)) is Ok(result) else {
        return None
      }
      result
    }
    numerator.div_rem_checked(aa.add(bb)).unwrap().0
  }
  Some((mid, 2 * error + 31))
}

///|
fn binary_trig_tapered_bounds(
  value : Binary,
  cosine : Bool,
  work_precision : Int32,
) -> (Binary, Binary)? {
  guard work_precision >= 192 &&
    work_precision <= 8354 &&
    value.classify() == FpClass::Finite &&
    !value.is_zero() else {
    return None
  }
  guard binary_trig_word_reduce(value, cosine, work_precision)
    is Some({ fraction, f, uses_sine, negative, .. }) &&
    f <= 8448 &&
    binary_trig_center(fraction, f, uses_sine) is Some((mid, error)) else {
    return None
  }
  let radius = Coeff::from_uint64((error + 3).to_uint64())
  guard mid.sub_checked(radius) is Ok(low) && !low.is_zero() else {
    return None
  }
  let high = mid.add(radius)
  let capped = if high.bit_length() > f {
    Coeff::one().shift_left(f)
  } else {
    high
  }
  Some(fixed_enclosure(low, capped, -f, work_precision, negative~))
}
