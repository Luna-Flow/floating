///|
/// The two normalized buffers here belong to the division and can be
/// repacked in place. Square root can lend its high root as the divisor
/// and calls dec_coeff_knuth_core directly to keep that divisor intact.
#inline
fn dec_coeff_knuth_divide(
  numerator : FixedArray[UInt64],
  numerator_len : Int32,
  denominator : FixedArray[UInt64],
  denominator_len : Int32,
  quotient : FixedArray[UInt32],
) -> Unit {
  if DEC_COEFF_WIDE_PRODUCTS &&
    denominator_len >= 8 &&
    numerator_len - denominator_len >= 5 {
    dec_coeff_knuth_words(
      numerator, numerator_len, denominator, denominator_len, quotient,
    )
  } else {
    dec_coeff_knuth_core(
      numerator, numerator_len, denominator, denominator_len, quotient,
    )
  }
}

///|
/// Given W/2 <= d < W for W = 10^18, return floor(2^122 / d).
/// Append two groups of 30 bits to floor(2^62 / d). As in
/// dec_coeff_quotient_words, the truncated ratio differs by less
/// than 1 / top. Since top >= 2^31, the trial needs at most one
/// correction and the signed low word in (-d, 2d) is exact.
fn dec_coeff_word_inverse(d : UInt64) -> UInt64 {
  let skip = 32 - d.clz()
  let top = d >> skip
  let start = 1UL << 62
  let mut q = start / d
  let mut rem = start - q * d
  for _ in 0..<2 {
    let t = (rem >> skip << 30) / top
    let error = ((rem << 30) - t * d).reinterpret_as_int64()
    q = (q << 30) + t
    if error < 0L {
      q -= 1UL
      rem = (error + d.reinterpret_as_int64()).reinterpret_as_uint64()
    } else if error >= d.reinterpret_as_int64() {
      q += 1UL
      rem = error.reinterpret_as_uint64() - d
    } else {
      rem = error.reinterpret_as_uint64()
    }
  }
  q
}

///|
/// Knuth D3 on paired words. For X = upper * W + next < W^2,
/// t = floor(X / 2^58) and M = floor(2^122 / top), the error
/// X/top - t M/2^64 is below 2^58/(W/2) + W^2/2^122 < 1.
/// The low word gives the trial remainder exactly even when the
/// two products wrap. Capping the digit leaves a remainder < 2 W.
#inline
fn dec_coeff_word_trial(
  upper : UInt64,
  next : UInt64,
  below : UInt64,
  top : UInt64,
  second : UInt64,
  inverse : UInt64,
) -> UInt64 {
  let w = dec_coeff_small_limit
  let lo = upper * w + next
  let hi = upper.mul_hi(w) + (if lo < next { 1UL } else { 0UL })
  let mut q = ((hi << 6) | (lo >> 58)).mul_hi(inverse)
  if q >= w {
    q = w - 1UL
  }
  let mut rem = lo - q * top
  if rem >= top && q < w - 1UL {
    q += 1UL
    rem -= top
  }
  while rem < w {
    let right = rem * w + below
    let high = rem.mul_hi(w) + (if right < below { 1UL } else { 0UL })
    let left = q.mul_hi(second)
    if left < high || (left == high && q * second <= right) {
      break
    }
    rem += top
    q -= 1UL
  }
  q
}

///|
#valtype
priv struct DecCoeffWordTriple {
  upper : UInt64
  middle : UInt64
  lower : UInt64
}

///|
/// Multiply (high W + low) by 10^places for 0 <= places <= 18.
/// The spill from low is below 10^places, so adding it to the next
/// column cannot generate another carry.
#inline
fn dec_coeff_shift_pair(
  high : UInt64,
  low : UInt64,
  places : Int32,
) -> DecCoeffWordTriple {
  let w = dec_coeff_small_limit
  let scale = dec_coeff_word_powers10[places]
  let upper = dec_coeff_div_word_pow10(high, 18 - places)
  let carry = dec_coeff_div_word_pow10(low, 18 - places)
  {
    upper,
    middle: high * scale - upper * w + carry,
    lower: low * scale - carry * w,
  }
}

///|
/// For two 19..36 digit operands, pad each to 36 digits. Let A,B be
/// those padded values. A * 10^places / B has exactly p integral
/// digits, where places = p - [A >= B]. Compute the two radix-W
/// quotient words and the exact remainder with Knuth's D3 step.
fn dec_coeff_quotient_pair(
  nh : UInt64,
  nl : UInt64,
  n_pad : Int32,
  dh : UInt64,
  dl : UInt64,
  d_pad : Int32,
  precision : Int32,
  negative : Bool,
  mode : DecCoeffRounding,
) -> DecCoeffRounded {
  let w = dec_coeff_small_limit
  let a = dec_coeff_shift_pair(nh, nl, n_pad)
  let b = dec_coeff_shift_pair(dh, dl, d_pad)
  let drop = if a.middle > b.middle ||
    (a.middle == b.middle && a.lower >= b.lower) {
    1
  } else {
    0
  }
  // Keep the last zero word implicit. Normalization needs a factor
  // of at most nine, since b.middle >= W/10. Each product fits UInt64.
  let x = dec_coeff_shift_pair(a.middle, a.lower, precision - drop - 18)
  let scale = w / (b.middle + 1UL)
  let low = b.lower * scale
  let top = b.middle * scale + low / w
  let second = low % w
  let first = x.lower * scale
  let next = x.middle * scale + first / w
  // The leading three words are below the normalized divisor times
  // W, since the complete quotient is less than W^2.
  let mut upper = x.upper * scale + next / w
  let mut middle = next % w
  let mut lower = first % w
  let inverse = dec_coeff_word_inverse(top)
  let mut high = 0UL
  let mut digit = 0UL
  for _ in 0..<2 {
    high = digit
    digit = dec_coeff_word_trial(upper, middle, lower, top, second, inverse)
    // D3 compares against the entire divisor here. Its digit is exact,
    // so the upper remainder word is below W even when products wrap.
    let product = digit * second
    let carry = dec_coeff_word_carry(digit.mul_hi(second), product)
    let last = product - carry * w
    let borrow = if lower < last { 1UL } else { 0UL }
    upper = upper * w + middle - digit * top - carry - borrow
    middle = lower + borrow * w - last
    lower = 0UL
  }
  if upper == 0UL && middle == 0UL {
    return { magnitude: dec_coeff_zero(), digits: 1, inexact: false, }
  }
  // A halfway case would terminate and is excluded by the caller.
  let twice = 2UL * middle
  let twice_top = 2UL * upper + twice / w
  let cmp = if twice_top > top || (twice_top == top && twice % w > second) {
    1
  } else {
    -1
  }
  let increment = dec_coeff_pow10_round_increment(
    (digit % 10UL).to_uint(),
    cmp,
    negative,
    mode,
  )
  {
    magnitude: dec_coeff_finish_pair(high, digit, precision, increment),
    digits: precision + 2 + drop,
    inexact: true,
  }
}

///|
/// Pair consecutive 10^9 limbs from low to high. With an odd number
/// of divisor limbs, multiply both inputs by 10^9 first so the leading
/// paired divisor word is at least W/2. Every write follows the last
/// read of the old limb at that index.
fn dec_coeff_pack_words(
  limbs : FixedArray[UInt64],
  len : Int32,
  pad : Int32,
) -> Unit {
  let b = dec_coeff_wide_base
  if pad == 1 {
    limbs.unsafe_set(0, limbs.unsafe_get(0) * b)
  }
  let count = (len + pad) / 2
  for i in pad..<count {
    let j = 2 * i - pad
    limbs.unsafe_set(i, limbs.unsafe_get(j) + limbs.unsafe_get(j + 1) * b)
  }
  if (len + pad) % 2 == 1 {
    limbs.unsafe_set(count, limbs.unsafe_get(len - 1))
  }
}

///|
/// Algorithm D with radix W = 10^18. Both buffers are scratch space.
/// Unpack the quotient as each digit is found and restore the low
/// denominator_len limbs of numerator to the normalized remainder.
fn dec_coeff_knuth_words(
  numerator : FixedArray[UInt64],
  numerator_len : Int32,
  denominator : FixedArray[UInt64],
  denominator_len : Int32,
  quotient : FixedArray[UInt32],
) -> Unit {
  let w = dec_coeff_small_limit
  let b = dec_coeff_wide_base
  let pad = denominator_len % 2
  let n = (denominator_len + pad) / 2
  dec_coeff_pack_words(denominator, denominator_len, pad)
  dec_coeff_pack_words(numerator, numerator_len + 1, pad)
  let top = denominator.unsafe_get(n - 1)
  let second = denominator.unsafe_get(n - 2)
  let inverse = dec_coeff_word_inverse(top)
  let mut shift = (numerator_len - denominator_len) / 2
  while shift >= 0 {
    let upper = numerator.unsafe_get(shift + n)
    let mut q = dec_coeff_word_trial(
      upper,
      numerator.unsafe_get(shift + n - 1),
      numerator.unsafe_get(shift + n - 2),
      top,
      second,
      inverse,
    )
    // D4 divides v*q + W - 1 - u before adding the incoming debt.
    // Including that debt the sum is at most (W-1)^2 + 2(W-1) < W^2.
    let mut debt = 0UL
    for i in 0..<n {
      let j = shift + i
      let complement = w - 1UL - numerator.unsafe_get(j)
      let v = denominator.unsafe_get(i)
      let lo = v * q + complement
      let hi = v.mul_hi(q) + (if lo < complement { 1UL } else { 0UL })
      let high = dec_coeff_word_carry(hi, lo)
      let low = lo - high * w + debt
      let extra = if low >= w { 1UL } else { 0UL }
      debt = high + extra
      numerator.unsafe_set(j, w - 1UL + extra * w - low)
    }
    if upper < debt {
      // D6. The next step never reads the exhausted upper word.
      q -= 1UL
      let mut carry = 0UL
      for i in 0..<n {
        let j = shift + i
        let sum = numerator.unsafe_get(j) + denominator.unsafe_get(i) + carry
        carry = if sum >= w { 1UL } else { 0UL }
        numerator.unsafe_set(j, sum - carry * w)
      }
    }
    let high = q / b
    quotient[2 * shift] = (q - high * b).to_uint()
    if 2 * shift < numerator_len - denominator_len {
      quotient[2 * shift + 1] = high.to_uint()
    }
    shift -= 1
  }
  // Undo the padding and expand the remainder in reverse order to
  // avoid overwriting any paired words before reading them.
  let mut i = n
  while i > 0 {
    i -= 1
    let j = 2 * i - pad
    let word = numerator.unsafe_get(i)
    let high = word / b
    numerator.unsafe_set(j + 1, high)
    if j >= 0 {
      numerator.unsafe_set(j, word - high * b)
    }
  }
}
