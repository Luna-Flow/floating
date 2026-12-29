///|
/// Only the C native crossover has been measured. The ordinary scalar ln
/// starts with 64 working bits beyond the requested precision.
let binary_ln_table_min_work : Int32 = 128 + 64

///|
/// Use the full table while rounding work + 30 up to whole words.
let binary_ln_table_max_work : Int32 = 8320 - 30

///|
/// The first three levels each have seven nonzero rows. The remaining
/// levels k = 10..32 have just j = 1 at zero-based row k + 11.
/// The last f/64 words of a row give floor(2^f ln(1+j/2^k)).
/// Both clients keep the product D below 2, so no carry leaves the sum.
fn binary_ln_table_add(
  sum : FixedArray[UInt64],
  level : Int32,
  j : Int32,
) -> Unit {
  if j == 0 {
    return
  }
  binary_log_row_add(sum, 7 * level + j - 1)
}

///|
fn binary_log_row_add(sum : FixedArray[UInt64], row : Int32) -> Unit {
  let len = sum.length()
  let start = (row + 1) * 130 - len
  ignore(
    @binary_kernel.bin_limbs_addmul_1(
      sum, 0, binary_ln_table_words, start, len, 1UL,
    ),
  )
}

///|
/// D starts as abc / 2^18. Each selected bit multiplies it by
/// (2^k+1) / 2^k and adds one log floor. Even with every bit selected
/// the shift is at most 18 + (10+...+32) = 501. D < 2 keeps the
/// numerator within eight limbs. Only the log sum loses precision.
fn binary_log_factor(
  sum : FixedArray[UInt64],
  a : Int32,
  b : Int32,
  c : Int32,
  extra : Int32,
) -> (Coeff, Int32) {
  binary_ln_table_add(sum, 0, a - 8)
  binary_ln_table_add(sum, 1, b - 64)
  binary_ln_table_add(sum, 2, c - 512)
  let initial = (a * b * c).to_uint64()
  if extra == 0 {
    return (Coeff::from_uint64(initial), 18)
  }
  let words = FixedArray::make(8, 0UL)
  words[0] = initial
  let mut len = 1
  let mut shift = 18
  let mut mask = extra
  while mask != 0 {
    let k = mask.ctz() + 10
    mask = mask & (mask - 1)
    binary_log_row_add(sum, k + 11)
    let carry = @binary_kernel.bin_limbs_mul_1(
      words,
      0,
      words,
      0,
      len,
      (1UL << k) + 1UL,
    )
    if carry != 0UL {
      words[len] = carry
      len += 1
    }
    shift += k
  }
  (bin_coeff_from_words(words, len), shift)
}

///|
/// Choose extra factors with just a leading word. At scale 2^63
/// upper is an upper bound on D, target a lower bound on v.
/// A rounded-up candidate that overflows would be at least 2.
/// Refusing it or a near tie only leaves a larger residual.
fn binary_ln_extra(value : Binary, abc : Int32) -> Int32 {
  let bits = value.coefficient_bits()
  let target = if bits <= 64 {
    bin_coeff_word(value.coefficient_(), 0) << (64 - bits)
  } else {
    @binary_kernel.bin_coeff_window(value.coefficient_(), bits - 64)
  }
  let mut upper = abc.to_uint64() << 45
  let mut mask = 0
  for k in 10..<=32 {
    let next = upper + ((upper - 1UL) >> k) + 1UL
    if next > upper && next <= target {
      upper = next
      mask = mask | (1 << (k - 10))
    }
  }
  mask
}

///|
/// For 1 < v < 2 take a = floor(8v), b = floor(2^9 v / a),
/// c = floor(2^18 v / (ab)), d = abc/2^18. Then 8 <= a < 16,
/// 64 <= b < 72 and 512 <= c < 520. In particular d <= v < d(1+1/c),
/// so z = (v - d)/(v + d) < 2^-10 and
/// ln(v) = ln(a/8) + ln(b/64) + ln(c/512) + 2 atanh(z).
/// At high precision choose D in [d,v] by binary_ln_extra, reducing z
/// further. The numerator and denominator are exact. Each table floor
/// loses less than one unit. A floored z of zero costs less
/// than four more units since then z < 2^-f. For nonzero Z the series
/// supplies its own error bound. Use the original kernel below the
/// first nontrivial reduction point so ln(v) here exceeds 2^-10.
fn binary_ln_unit_table_bounds(
  value : Binary,
  work_precision : Int32,
) -> (Binary, Binary)? {
  guard work_precision >= binary_ln_table_min_work &&
    work_precision <= binary_ln_table_max_work &&
    value.classify() == FpClass::Finite &&
    !value.is_zero() &&
    !value.is_sign_minus() &&
    binary_top_bound(value) == 1L &&
    value.coefficient_bits() <= work_precision else {
    return None
  }
  let prefix = fixed_scaled_floor(value, 18).to_uint64().unwrap().to_int()
  let a = prefix >> 15
  let b = (prefix >> 9) / a
  let c = prefix / (a * b)
  if a == 8 && b == 64 && c == 512 {
    return None
  }
  let f = (work_precision + 30 + 63) / 64 * 64
  let words = FixedArray::make(f / 64, 0UL)
  let extra = if f >= 4096 { binary_ln_extra(value, a * b * c) } else { 0 }
  let (factor, denominator_bits) = binary_log_factor(words, a, b, c, extra)
  let shift = Int32::max(denominator_bits, -value.exponent2())
  let v = value.coefficient_().shift_left(shift + value.exponent2())
  let d = factor.shift_left(shift - denominator_bits)
  let numerator = v.sub_checked(d).unwrap()
  let denominator = v.add(d)
  let z = numerator.shift_left(f).div_rem_checked(denominator).unwrap().0
  let t = bin_coeff_from_words(words, f / 64)
  let (low, slack) = if z.is_zero() {
    (t, 7)
  } else {
    guard binary_ln_table_sum(z, f) is Some((sum, err)) else { return None }
    (t.add(sum.shift_left(1)), 2 * err + 3)
  }
  let high = low.add(Coeff::from_uint64((slack + extra.popcnt()).to_uint64()))
  Some(fixed_enclosure(low, high, -f, work_precision, negative=false))
}
