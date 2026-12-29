///|
/// Floors of ln(2) at the two small word scales. Both ends
/// of the independent 384-bit enclosures must give these integers.
let short_ln2_192 : Coeff = bin_coeff_from_words(
  [0x40f343267298b62dUL, 0xc9e3b39803f2f6afUL, 0xb17217f7d1cf79abUL],
  3,
)

///|
let short_ln2_256 : Coeff = bin_coeff_from_words(
  [
    0x8a0d175b8baafa2bUL, 0x40f343267298b62dUL, 0xc9e3b39803f2f6afUL, 0xb17217f7d1cf79abUL,
  ],
  4,
)

///|
/// The top f+1 bits give floor(2^f pi/2). With |x| < 256 the
/// multiplier n is at most 163 and the extra word covers the carry.
fn binary_half_pi_multiple(f : Int32, n : UInt64) -> Coeff {
  let w = f / 64 + 1
  let words = FixedArray::make(w, 0UL)
  ignore(
    @binary_kernel.bin_limbs_addmul_1(
      words,
      0,
      binary_half_pi_words,
      133 - w,
      w,
      n,
    ),
  )
  bin_coeff_from_words(words, w)
}

///|
let short_half_pi_192 : Coeff = binary_half_pi_multiple(192, 1UL)

///|
let short_half_pi_256 : Coeff = binary_half_pi_multiple(256, 1UL)

///|
/// The magnitude lies in (mid +/- radius) * 2^exponent.
priv struct BinarySeriesPoint {
  mid : Coeff
  radius : Int32
  exponent : Int32
  negative : Bool
}

///|
/// Read the 64 bits immediately after the leading p+1 bits. In units
/// of this window a half-ulp cell spans 2^64, the radius is at most
/// its original value, and one ulp at work >= p+64 is at most two.
/// Reserve both so even the outward work-precision enclosure remains
/// strictly inside the cell. This certifies the binade, all p+1 leading
/// bits and a nonzero sticky bit at once. The exact and rounded values
/// stay in the normal range. On failure retain the ordinary refinement.
fn BinarySeriesPoint::certified(
  self : BinarySeriesPoint,
  ctx : BinaryContext,
) -> Bool {
  let bits = self.mid.bit_length()
  let offset = bits - ctx.precision - 65
  guard offset >= 0 else { return false }
  let low = @binary_kernel.bin_coeff_window(self.mid, offset)
  let err = self.radius.to_uint64() + 2UL
  let top = self.exponent + bits - 1
  low > err &&
  low.lnot() >= err &&
  top >= ctx.range_e_min() &&
  top < ctx.range_e_max()
}

///|
/// For p <= 128 keep the top four limbs with an explicit sticky bit.
/// Even a one-bit leading word then covers p+1 and the sticky bit.
/// For larger p round the full center inside its certified cell.
fn BinarySeriesPoint::rounded(
  self : BinarySeriesPoint,
  p : Int32,
  mode : BinaryRoundingMode,
) -> Binary {
  let a = self.mid
  if p > 128 {
    return Binary::make_coeff(
      a,
      self.exponent,
      p,
      negative=self.negative,
      mode~,
    )
  }
  let drop = Int32::max(0, a.used - 4)
  binary_pair_round_with(
    self.negative,
    bin_coeff_word(a, drop + 3),
    bin_coeff_word(a, drop + 2),
    bin_coeff_word(a, drop + 1),
    bin_coeff_word(a, drop) | 1UL,
    self.exponent + 64 * drop,
    p,
    mode,
  )
}

///|
/// Pick a nearby n from 32 leading fractional bits. The choice need
/// not be exact since 0 <= R = x - n L < L is checked on the full
/// integers. L differs from ln(2) by < 1/U. Throughout this short
/// correction exp has derivative below four, costing < 4 |n| units.
fn binary_short_exp(value : Binary, f : Int32) -> BinarySeriesPoint? {
  guard binary_top_bound(value) <= 8L &&
    fixed_scaled_exact(value.abs(), f) is Some(x) else {
    return None
  }
  let neg = value.is_sign_minus()
  let q = @binary_kernel.bin_coeff_window(x, f - 32) / 0xb17217f8UL
  let n = if neg { q + 1UL } else { q }
  let l = if f == 192 { short_ln2_192 } else { short_ln2_256 }
  let r = if n == 0UL {
    x
  } else {
    let product = if n == 1UL { l } else { l.mul(Coeff::from_uint64(n)) }
    let difference = if neg {
      product.sub_checked(x)
    } else {
      x.sub_checked(product)
    }
    guard difference is Ok(r) else { return None }
    r
  }
  guard r.compare(l) < 0 && binary_exp_dyadic_center(r, f) is Some((mid, upper)) else {
    return None
  }
  Some({
    mid,
    radius: Int32::max(104, upper) + 4 * n.to_int(),
    exponent: (if neg { -n.to_int() } else { n.to_int() }) - f,
    negative: false,
  })
}

///|
/// z < 2^-10. Sum U atanh(z) with 10 terms at f=192 or 13 at f=256.
/// The first omitted power has exponent 21 or 27 so the tail costs
/// < 1 unit. D is the least common multiple of the odd denominators.
/// Evaluate sum (D/(2i+1)) y^i for y = floor(U z0^2)/U, z0=floor(Uz)/U.
/// Each three-term block uses the powers of binary_series_powers, then
/// one final division and multiplication by z0 suffice.
///
/// A suffix divided by D is below 2. Per block allow 3 units per row,
/// 6 for the outer power and 2 for its product. There are at most five
/// blocks. The final division costs one, the product one and replacing
/// z0^2 by y at most two by the geometric derivative bound.
/// Replacing z by z0 costs < 2 by the derivative of atanh. Thus the
/// total deficit including the tail is below 128 units.
fn binary_short_atanh(z : Coeff, f : Int32) -> Coeff {
  if z.is_zero() {
    return z
  }
  let w = f / 64
  let terms = if w == 3 { 10 } else { 13 }
  let d = if w == 3 { 14549535UL } else { 1673196525UL }
  let scratch = FixedArray::make(2 * w + 1, 0UL)
  let powers = binary_series_powers(z.square().shift_right(f), w, 3, scratch)
  let acc = FixedArray::make(w + 1, 0UL)
  for n = terms - 1; n >= 0; n = n - 1 {
    let j = n % 3
    if j == 2 {
      ignore(
        binary_ln_table_product(acc, acc, w + 1, powers, 2 * w, w, scratch, w),
      )
    }
    let factor = d / (2 * n + 1).to_uint64()
    let carry = if j == 0 {
      factor
    } else {
      @binary_kernel.bin_limbs_addmul_1(acc, 0, powers, (j - 1) * w, w, factor)
    }
    acc.unsafe_set(w, acc.unsafe_get(w) + carry)
  }
  ignore(bin_coeff_words_div_small(acc, acc, w + 1, d))
  bin_coeff_from_words(acc, w + 1).mul(z).shift_right(f)
}

///|
/// The same first three factors as binary_ln_unit_table_bounds. For
/// a mantissa with at most 63 bits, v+d fits in one word and the
/// recurrence of remainders gives every limb of floor(U (v-d)/(v+d)).
/// Preserve the exponent contribution in this scale, losing < |n|
/// units from n ln(2). The three rows and 2 atanh(z) lose < 259.
fn binary_short_ln(value : Binary, f : Int32) -> BinarySeriesPoint? {
  let bits = value.coefficient_bits()
  let n = value.exponent2() + bits - 1
  guard value.is_pair() && n >= -65535 && n <= 65535 else { return None }
  let shift = Int32::max(18, bits - 1)
  let prefix = if bits <= 64 {
    (value.pair_low() << (64 - bits) >> 45).to_int()
  } else {
    @binary_kernel.bin_coeff_window(value.coefficient_(), bits - 19).to_int()
  }
  let a = prefix >> 15
  let b = (prefix >> 9) / a
  let c = prefix / (a * b)
  let abc = (a * b * c).to_uint64()
  let w = f / 64
  let z = if bits <= 63 {
    let v = value.pair_low() << (shift + 1 - bits)
    let d = abc << (shift - 18)
    let denominator = v + d
    let words = FixedArray::make(w, 0UL)
    let mut r = v - d
    for j = w - 1; j >= 0; j = j - 1 {
      let q = binary_fast_div_wide(r, 0UL, denominator)
      words.unsafe_set(j, q)
      r = 0UL - q * denominator
    }
    bin_coeff_from_words(words, w)
  } else {
    let v = value.coefficient_()
    let d = Coeff::from_uint64(abc).shift_left(shift - 18)
    v.sub_checked(d).unwrap().shift_left(f).div_rem_checked(v.add(d)).unwrap().0
  }
  let logs = FixedArray::make(w, 0UL)
  binary_ln_table_add(logs, 0, a - 8)
  binary_ln_table_add(logs, 1, b - 64)
  binary_ln_table_add(logs, 2, c - 512)
  let unit = bin_coeff_from_words(logs, w).add(
    binary_short_atanh(z, f).shift_left(1),
  )
  let magnitude = if n < 0 { -n } else { n }
  let mid = if n == 0 {
    unit
  } else {
    let l = if f == 192 { short_ln2_192 } else { short_ln2_256 }
    let product = if magnitude == 1 {
      l
    } else {
      l.mul(Coeff::from_uint64(magnitude.to_uint64()))
    }
    if n < 0 {
      guard product.sub_checked(unit) is Ok(diff) else { return None }
      diff
    } else {
      product.add(unit)
    }
  }
  Some({ mid, exponent: -f, negative: n < 0, radius: magnitude + 259, })
}

///|
fn binary_short_point(
  value : Binary,
  ctx : BinaryContext,
  is_exp : Bool,
) -> BinarySeriesPoint? {
  // The first work precision is p+64. Keep at least 30 guard bits,
  // including when a narrow interval requests a finer anchor.
  let bits = ctx.precision + 64 + 30
  guard bits <= 256 else { return None }
  let f = if bits <= 192 { 192 } else { 256 }
  let point = if is_exp {
    binary_short_exp(value, f)
  } else {
    binary_short_ln(value, f)
  }
  guard point is Some(p) && p.certified(ctx) else { return None }
  Some(p)
}

///|
fn binary_short_exp_ln(
  value : Binary,
  context : BinaryContext,
  is_exp : Bool,
) -> (Binary, BinaryFlags)? {
  guard binary_short_point(value, context, is_exp) is Some(p) else {
    return None
  }
  Some(
    (
      p.rounded(context.precision, context.rounding),
      binary_inexact_flags(false),
    ),
  )
}

///|
fn binary_short_directed_pair(
  value : Binary,
  context : BinaryContext,
  is_exp : Bool,
) -> (Binary, Binary)? {
  guard binary_short_point(value, context, is_exp) is Some(p) else {
    return None
  }
  Some(
    (
      p.rounded(context.precision, RoundTowardNegative),
      p.rounded(context.precision, RoundTowardPositive),
    ),
  )
}

///|
/// Choose the nearest quadrant using the leading 32 fractional bits.
/// Any n works provided the absolute residual is < 1. Multiplication
/// of the half-pi floor costs < n angle units. The signs depend only
/// on n, the residual and the original sign.
fn binary_short_trig(
  value : Binary,
  context : BinaryContext,
  cosine : Bool,
  initial : Int32,
) -> (Binary, BinaryFlags)? {
  // Match the first iteration of binary_ziv_round, including its cap
  // based on the initial working precision when the limit is None.
  guard initial <= 8418 &&
    @internal.certified_refinement_continues(
      context.refinement_limit,
      0,
      initial,
      initial,
    ) &&
    binary_top_bound(value) <= 8L else {
    return None
  }
  let f = Int32::max(192, (initial + 30 + 63) / 64 * 64)
  guard fixed_scaled_exact(value.abs(), f) is Some(x) else { return None }
  let head = @binary_kernel.bin_coeff_window(x, f - 32)
  let n = (head + 0xc90fdaa2UL) / 0x1921fb545UL
  let mut reflected = false
  let fraction = if n == 0UL {
    x
  } else {
    let product = if n == 1UL && f == 192 {
      short_half_pi_192
    } else if n == 1UL && f == 256 {
      short_half_pi_256
    } else {
      binary_half_pi_multiple(f, n)
    }
    if x.compare(product) >= 0 {
      x.sub_checked(product).unwrap()
    } else {
      reflected = true
      product.sub_checked(x).unwrap()
    }
  }
  let quadrant = n.to_int() + (if cosine { 1 } else { 0 })
  let uses_sine = (quadrant & 1) == 0
  let negative = (((quadrant & 2) != 0) != (reflected && uses_sine)) !=
    (!cosine && value.is_sign_minus())
  guard fraction.bit_length() <= f &&
    binary_trig_center(fraction, f, uses_sine) is Some((mid, error)) else {
    return None
  }
  let point : BinarySeriesPoint = {
    mid,
    radius: error + n.to_int(),
    exponent: -f,
    negative,
  }
  guard point.certified(context) else { return None }
  Some(
    (
      point.rounded(context.precision, context.rounding),
      binary_inexact_flags(false),
    ),
  )
}
