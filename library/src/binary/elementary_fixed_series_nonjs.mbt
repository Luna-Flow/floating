///|
/// A fixed-point series run: the partial sums by class of the term index, the
/// last term computed and its index.
priv struct FixedSeries {
  sums : Array[Coeff]
  term : Coeff
  index : Int32
}

///|
/// `power[0 ..< length] = floor(power[0 ..< length] * factor / 2^(64 whole +
/// part))` for a factor of at most `2^(64 whole + part)` (so the floor fits in
/// `length` limbs); the new length without leading zero limbs. The product goes
/// to `scratch` (`length + factor_limbs` limbs) by one call of `bin_limbs_product`,
/// the floor shift is one copy pass.
fn fixed_limbs_mul_shift(
  power : FixedArray[UInt64],
  length : Int32,
  factor : FixedArray[UInt64],
  factor_limbs : Int32,
  scratch : FixedArray[UInt64],
  whole : Int32,
  part : Int32,
) -> Int32 {
  if length == 0 {
    return 0
  }
  let product_limbs = length + factor_limbs
  bin_limbs_product(scratch, 0, factor, 0, factor_limbs, power, 0, length)
  let available = product_limbs - whole
  for i in 0..<length {
    let limb = if i >= available {
      0UL
    } else if part == 0 {
      scratch.unsafe_get(whole + i)
    } else {
      let high = if whole + i + 1 < product_limbs {
        scratch.unsafe_get(whole + i + 1)
      } else {
        0UL
      }
      (scratch.unsafe_get(whole + i) >> part) | (high << (64 - part))
    }
    power.unsafe_set(i, limb)
  }
  let mut trimmed = length
  while trimmed > 0 && power.unsafe_get(trimmed - 1) == 0UL {
    trimmed -= 1
  }
  trimmed
}

///|
/// `sum += term[0 ..< length]` in place, the carry running up to `capacity`
/// limbs (the caller sized `sum` so that it cannot leave them).
fn fixed_limbs_add(
  sum : FixedArray[UInt64],
  term : FixedArray[UInt64],
  length : Int32,
  capacity : Int32,
) -> Unit {
  let mut carry = false
  for k in 0..<length {
    let a = sum.unsafe_get(k)
    let t = a + term.unsafe_get(k)
    let u = if carry { t + 1UL } else { t }
    carry = t < a || (carry && u == 0UL)
    sum.unsafe_set(k, u)
  }
  let mut k = length
  while carry && k < capacity {
    let u = sum.unsafe_get(k) + 1UL
    sum.unsafe_set(k, u)
    carry = u == 0UL
    k += 1
  }
}

///|
/// The recurrence shared by the fixed-point `exp`, `sin` and `cos` series
/// (the exp kernel, the burst exp stage, the fixed trig series and the burst
/// trig stage): `t_0 = term0`, `t_i = floor(floor(t_{i-1} M / 2^shift) / d(i))`,
/// where `M = multiplier` is at most `2^shift`, so a term never exceeds the one
/// before it. Each term is added to `sums[i mod classes]` (`sums[0]` starts
/// with `t_0`, the others with zero). The run stops at the first `t_i < 2^stop_bits`
/// and returns it with `i`; that term is added to its sum when `add_last`, and
/// is left out of every sum otherwise. `None` when `max_index` terms were not
/// enough, when `M > 2^shift`, or when a divisor `d(i)` is zero or not below
/// `2^32`.
///
/// Every integer is the one the `Coeff` form computes (`elementary_fixed_series_js.mbt`),
/// the floors in the same order, so the error bounds proved by each caller hold
/// unchanged. The state lives in limb arrays made once (term, product scratch,
/// one sum per class): a term allocates nothing. The product is one call of
/// `bin_limbs_product` (the multiplier as the short side), the floor shift is one
/// copy pass, the division by `d(i)` runs in place on the limbs.
fn fixed_series_run(
  term0 : Coeff,
  multiplier : Coeff,
  shift : Int32,
  classes : Int32,
  stop_bits : Int32,
  add_last : Bool,
  max_index : Int32,
  divisor : (Int32) -> UInt64,
) -> FixedSeries? {
  // A tiny argument can have shift >= 2^30. Compare to 2^shift without
  // building it: if the top bit is at shift it must be the only set bit.
  let bits = multiplier.bit_length()
  guard bits <= shift || (bits - 1 == shift && multiplier.ctz() == shift) else {
    return None
  }
  let limbs = Int32::max((term0.bit_length() + 63) / 64, 1)
  let multiplier_limbs = Int32::max((bits + 63) / 64, 1)
  let power = FixedArray::make(limbs, 0UL)
  let scratch = FixedArray::make(limbs + multiplier_limbs, 0UL)
  let factor = FixedArray::make(multiplier_limbs, 0UL)
  let sums : Array[FixedArray[UInt64]] = Array::makei(classes, fn(_) {
    FixedArray::make(limbs + 1, 0UL)
  })
  for i in 0..<limbs {
    let word = bin_coeff_word(term0, i)
    power.unsafe_set(i, word)
    sums[0].unsafe_set(i, word)
  }
  for i in 0..<multiplier_limbs {
    factor.unsafe_set(i, bin_coeff_word(multiplier, i))
  }
  let whole = shift / 64
  let part = shift % 64
  let mut length = limbs
  while length > 0 && power.unsafe_get(length - 1) == 0UL {
    length -= 1
  }
  let mut index = 0
  while index < max_index {
    index += 1
    let d = divisor(index)
    guard d > 0UL && d < 4294967296UL else { return None }
    length = fixed_limbs_mul_shift(
      power, length, factor, multiplier_limbs, scratch, whole, part,
    )
    ignore(bin_coeff_words_div_small(power, power, length, d))
    while length > 0 && power.unsafe_get(length - 1) == 0UL {
      length -= 1
    }
    let last = length == 0 ||
      (length - 1) * 64 + (64 - power[length - 1].clz()) <= stop_bits
    if add_last || !last {
      fixed_limbs_add(sums[index % classes], power, length, limbs + 1)
    }
    if last {
      return Some({
        sums: sums.map(fn(sum) { bin_coeff_from_words(sum, limbs + 1) }),
        term: bin_coeff_from_words(power, Int32::max(length, 1)),
        index,
      })
    }
  }
  None
}

///|
/// The low word after shifting right by k, with zero extension.
fn burst_window(value : Coeff, k : Int32) -> UInt64 {
  let q = k / 64
  let t = k % 64
  let low = bin_coeff_word(value, q)
  if t == 0 {
    low
  } else {
    (low >> t) | (bin_coeff_word(value, q + 1) << (64 - t))
  }
}

///|
/// Try to obtain exactly floor((A*r + B*s + t) / 2^f). With a full
/// product P, t is P mod 2^f. Without one it is r*s. Keep the 32
/// bits immediately below the binary point. The omitted fractions
/// contribute less than r+s+1 to this short sum, so equal floors
/// certify the integer. Otherwise the caller uses full coefficients.
fn burst_short_cross(
  a : Coeff,
  b : Coeff,
  r : Coeff,
  s : Coeff,
  f : Int32,
  product : Coeff?,
) -> UInt64? {
  // The prefixes of a and b fit in 34 bits. Even after adding
  // the 32-bit tail and u + v the sum fits in UInt64.
  // For f >= 88, r*s
  // is below 2^(f-32), so its whole contribution can be omitted.
  guard f >= 88 &&
    a.bit_length() - f <= 2 &&
    b.bit_length() - f <= 2 &&
    r.bit_length() <= 28 &&
    s.bit_length() <= 28 else {
    return None
  }
  let k = f - 32
  let u = bin_coeff_word(r, 0)
  let v = bin_coeff_word(s, 0)
  let tail = match product {
    None => 0UL
    Some(p) => burst_window(p, k) & 0xffffffffUL
  }
  let low = burst_window(a, k) * u + burst_window(b, k) * v + tail
  let result = low >> 32
  if (low + u + v) >> 32 == result {
    Some(result)
  } else {
    None
  }
}
