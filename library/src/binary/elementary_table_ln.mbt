///|
/// Only the C native crossover has been measured. The ordinary scalar ln
/// starts with 64 working bits beyond the requested precision.
let binary_ln_table_min_work : Int32 = 128 + 64

///|
/// Use the full table while rounding work + 30 up to whole words.
let binary_ln_table_max_work : Int32 = 8320 - 30

///|
/// Row 7 * level + j - 1 stores floor(2^8320 ln(1 + j/2^k)),
/// k = 3 * (level + 1), for 1 <= j <= 7. The last f/64 words
/// give the exact floor at f bits. Zero rows need no storage.
/// The three floors sum to at most 2^f ln(d) < 2^f, so no
/// carry leaves the accumulator.
fn binary_ln_table_add(
  sum : FixedArray[UInt64],
  level : Int32,
  j : Int32,
) -> Unit {
  if j == 0 {
    return
  }
  let len = sum.length()
  let start = (7 * level + j) * 130 - len
  let mut carry = false
  for i in 0..<len {
    let a = sum.unsafe_get(i)
    let t = a + binary_ln_table_words.unsafe_get(start + i)
    let u = if carry { t + 1UL } else { t }
    carry = t < a || (carry && u == 0UL)
    sum.unsafe_set(i, u)
  }
}

///|
/// For 1 < v < 2 take a = floor(8v), b = floor(2^9 v / a),
/// c = floor(2^18 v / (ab)), d = abc/2^18. Then 8 <= a < 16,
/// 64 <= b < 72 and 512 <= c < 520. In particular d <= v < d(1+1/c),
/// so z = (v - d)/(v + d) < 2^-10 and
/// ln(v) = ln(a/8) + ln(b/64) + ln(c/512) + 2 atanh(z).
/// The numerator and denominator are exact. The three table floors
/// lose less than three units in total. A floored z of zero costs less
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
  binary_ln_table_add(words, 0, a - 8)
  binary_ln_table_add(words, 1, b - 64)
  binary_ln_table_add(words, 2, c - 512)
  let shift = Int32::max(18, -value.exponent2())
  let v = value.coefficient_().shift_left(shift + value.exponent2())
  let d = Coeff::from_uint64((a * b * c).to_uint64()).shift_left(shift - 18)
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
  let high = low.add(Coeff::from_uint64(slack.to_uint64()))
  Some(fixed_enclosure(low, high, -f, work_precision, negative=false))
}
