///|
/// Two-word fast paths for `Binary::add` and `mul` on operands whose
/// coefficients take at most two machine words (up to 128 bits) at a result
/// precision of at most 128 bits, the range just above the one-word paths of
/// `binary_fast_nonjs.mbt`. The arithmetic runs on `UInt64` words (a
/// 192-bit sum, a 256-bit product) and only the result is allocated. Each
/// function returns `None` outside its range and the wider paths answer, so
/// the results, which are the results of `add_ctx`/`mul_ctx` with
/// `binary_working_context(max precision)` (round to nearest even), are bit
/// for bit those of the general path.
///
/// The kernels are generic in the precision of the result, the rounding
/// direction and the result type (`BinaryFinishResult`): the plain operations
/// ask for a `Binary` at the larger operand precision in the nearest-even
/// direction, the contextual route of `bin_finish_ctx_pair_nonjs.mbt` for the
/// value with its `inexact` flag in the direction and at the precision of its
/// context. There is one rounding decision (`bin_finish_round_up`) for both.

///|
let binary_pair_precision_limit : Int32 = 128

///|
/// Whether `value` is finite with a nonzero coefficient of one or two words.
/// The words come from `binary_pair_high_of` and `binary_pair_low_of`: an
/// option of a tuple would allocate two objects per operand.
fn binary_pair_is_words(value : Binary) -> Bool {
  value.is_pair()
}

///|
fn binary_pair_high_of(value : Binary) -> UInt64 {
  value.pair_high()
}

///|
fn binary_pair_low_of(value : Binary) -> UInt64 {
  value.pair_low()
}

///|
/// Bit length of the 256-bit value `w3:w2:w1:w0` (nonzero).
fn binary_pair_bits(
  word3 : UInt64,
  word2 : UInt64,
  word1 : UInt64,
  word0 : UInt64,
) -> Int32 {
  if word3 != 0UL {
    192 + binary_fast_bits(word3)
  } else if word2 != 0UL {
    128 + binary_fast_bits(word2)
  } else if word1 != 0UL {
    64 + binary_fast_bits(word1)
  } else {
    binary_fast_bits(word0)
  }
}

///|
/// Word `index` (0 to 3) of `high:low << shift`, `0 <= shift < 256`.
fn binary_pair_shl_word(
  high : UInt64,
  low : UInt64,
  shift : Int32,
  index : Int32,
) -> UInt64 {
  let word_shift = shift / 64
  let bit_shift = shift % 64
  // the word of the unshifted value that lands in `index`, and the one below
  let source = index - word_shift
  let below = source - 1
  let part = if source == 0 { low } else if source == 1 { high } else { 0UL }
  if bit_shift == 0 {
    return part
  }
  let lower = if below == 0 { low } else if below == 1 { high } else { 0UL }
  (part << bit_shift) | (lower >> (64 - bit_shift))
}

///|
/// Whether any of the lowest `count` bits (`0 <= count < 256`) of
/// `word3:word2:word1:word0` is set.
fn binary_pair_low_nonzero(
  word3 : UInt64,
  word2 : UInt64,
  word1 : UInt64,
  word0 : UInt64,
  count : Int32,
) -> Bool {
  let whole = count / 64
  let rest = count % 64
  if (whole > 0 && word0 != 0UL) ||
    (whole > 1 && word1 != 0UL) ||
    (whole > 2 && word2 != 0UL) {
    return true
  }
  if rest == 0 {
    return false
  }
  let partial = match whole {
    0 => word0
    1 => word1
    2 => word2
    _ => word3
  }
  (partial & ((1UL << rest) - 1UL)) != 0UL
}

///|
/// Rounds the positive `word3:word2:word1:word0 * 2^exponent` (nonzero) to
/// `precision` bits, `precision <= 128`, in the direction `mode`, and builds the
/// result: odd coefficient, adjusted exponent, `precision` as the result
/// precision. `negative` is the sign of the result (the directed modes depend
/// on it). The result type `R` says whether the evidence (`inexact`: a
/// nonzero part was dropped) comes with the value.
fn[R : BinaryFinishResult] binary_pair_round_with(
  negative : Bool,
  word3 : UInt64,
  word2 : UInt64,
  word1 : UInt64,
  word0 : UInt64,
  exponent : Int32,
  precision : Int32,
  mode : BinaryRoundingMode,
) -> R {
  let bits = binary_pair_bits(word3, word2, word1, word0)
  let mut high = word1
  let mut low = word0
  let mut result_exponent = exponent
  let mut inexact = false
  if bits > precision {
    let shift = bits - precision
    let mut round_bit = false
    // whether any bit under the round bit is set; computed where the decision
    // or the evidence needs it
    let mut below = false
    if word3 == 0UL && shift < 64 {
      // the common case (a sum or a product that is a few bits or at most a
      // word too wide): the kept words and the dropped bits from three words
      let back = 64 - shift
      low = (word0 >> shift) | (word1 << back)
      high = (word1 >> shift) | (word2 << back)
      round_bit = ((word0 >> (shift - 1)) & 1UL) == 1UL
      below = shift > 1 && (word0 & ((1UL << (shift - 1)) - 1UL)) != 0UL
    } else {
      // The word holding the round bit and its two successors cover
      // that bit and up to 128 kept bits. Select the window only once.
      let round_index = shift - 1
      let mut head = word0
      match round_index / 64 {
        0 => {
          low = word1
          high = word2
        }
        1 => {
          head = word1
          low = word2
          high = word3
        }
        2 => {
          head = word2
          low = word3
          high = 0UL
        }
        _ => {
          head = word3
          low = 0UL
          high = 0UL
        }
      }
      let bit = round_index % 64
      round_bit = ((head >> bit) & 1UL) != 0UL
      if bit != 63 {
        let take = bit + 1
        let back = 64 - take
        high = (high << back) | (low >> take)
        low = (low << back) | (head >> take)
      }
      let needed = if R::track() {
        true
      } else {
        match mode {
          RoundTiesToEven => round_bit
          RoundTiesToAway | RoundTowardZero => false
          _ => true
        }
      }
      below = needed &&
        binary_pair_low_nonzero(word3, word2, word1, word0, round_index)
    }
    inexact = round_bit || below
    if bin_finish_round_up(mode, negative, round_bit, below, (low & 1UL) == 1UL) {
      low += 1UL
      if low == 0UL {
        high += 1UL
        if high == 0UL {
          // 2^128: the kept bits were all ones
          low = 1UL
          result_exponent += 128
        }
      }
    }
    result_exponent += shift
  }
  let zeros = if low == 0UL {
    64 + high.reinterpret_as_int64().ctz()
  } else {
    low.reinterpret_as_int64().ctz()
  }
  if zeros > 0 {
    if zeros >= 64 {
      low = high >> (zeros - 64)
      high = 0UL
    } else {
      low = (low >> zeros) | (high << (64 - zeros))
      high = high >> zeros
    }
    result_exponent += zeros
  }
  R::make(
    bin_repr_pair(negative, high, low, result_exponent, precision),
    inexact,
  )
}

///|
/// `left + right` (`right` negated when `flip`) of two finite nonzero operands of
/// at most two words, rounded once to `precision` bits (at most 128) in the
/// direction `mode`; `None` outside the range of the kernel (see the guards).
fn[R : BinaryFinishResult, M : BinarySumRounding] binary_pair_add_signed_with(
  left : Binary,
  right : Binary,
  flip : Bool,
  precision : Int32,
  policy : M,
) -> R? {
  let mode = policy.sum_rounding()
  guard precision <= binary_pair_precision_limit else { return None }
  // Match each coefficient once. Keep these as scalar locals: returning
  // two limbs, sign and exponent as a record can require a stack buffer.
  let mut a1 = 0UL
  let mut a0 = 0UL
  let mut le = 0
  let mut ln = false
  match left.0 {
    Fin128(high~, low~, exponent2~, negative~, ..) => {
      a1 = high
      a0 = low
      le = exponent2
      ln = negative
    }
    Fin64(word~, exponent2~, negative~, ..) if word != 0UL => {
      a0 = word
      le = exponent2
      ln = negative
    }
    _ => return None
  }
  let mut b1 = 0UL
  let mut b0 = 0UL
  let mut re = 0
  let mut rn = false
  match right.0 {
    Fin128(high~, low~, exponent2~, negative~, ..) => {
      b1 = high
      b0 = low
      re = exponent2
      rn = negative
    }
    Fin64(word~, exponent2~, negative~, ..) if word != 0UL => {
      b0 = word
      re = exponent2
      rn = negative
    }
    _ => return None
  }
  guard le >= -binary_fast_exponent_limit &&
    le <= binary_fast_exponent_limit &&
    re >= -binary_fast_exponent_limit &&
    re <= binary_fast_exponent_limit else {
    return None
  }
  let delta = le - re
  let d = delta.abs()
  let x1 = if delta >= 0 { a1 } else { b1 }
  let x0 = if delta >= 0 { a0 } else { b0 }
  let y1 = if delta >= 0 { b1 } else { a1 }
  let y0 = if delta >= 0 { b0 } else { a0 }
  rn = rn != flip
  let x_negative = if delta >= 0 { ln } else { rn }
  let subtract = ln != rn
  let mut spill = 0UL
  let mut mid = x1
  let mut low = x0
  if d > 0 {
    if d < 64 {
      spill = x1 >> (64 - d)
      mid = (x1 << d) | (x0 >> (64 - d))
      low = x0 << d
    } else {
      // The exact three-word sum needs only one size bound. For
      // d < 64 the shifted operand already fits 191 bits. Otherwise
      // count its bits here. The unshifted operand is at most 128
      // bits, so a carry still fits, independent of the target precision.
      let width = if x1 == 0UL {
        binary_fast_bits(x0)
      } else {
        64 + binary_fast_bits(x1)
      }
      guard d + width <= 191 else { return None }
      if d < 128 {
        spill = (x1 << (d - 64)) | (x0 >> 1 >> (127 - d))
        mid = x0 << (d - 64)
      } else {
        // d + width <= 191 implies x1 == 0.
        spill = x0 << (d - 128)
        mid = 0UL
      }
      low = 0UL
    }
  }
  // Subtraction adds the complement of Y plus one. When a raw
  // internal pair has a zero low word, -y0 is zero and the one
  // carries into the middle word even without an unsigned wrap.
  let mask = if subtract { 0xffff_ffff_ffff_ffffUL } else { 0UL }
  let sum0 = low + (if subtract { 0UL - y0 } else { y0 })
  let carry = if sum0 < low || (subtract && y0 == 0UL) { 1UL } else { 0UL }
  let partial = mid + (y1 ^ mask)
  let sum1 = partial + carry
  let c1 = if partial < mid { 1UL } else { 0UL }
  let c2 = if sum1 < partial { 1UL } else { 0UL }
  let sum2 = spill + mask + (c1 | c2)
  guard (sum0 | sum1 | sum2) != 0UL else { return None }
  // A negative difference fits two words. The top word of every
  // nonnegative result is at most 2^63, so all ones is unambiguous.
  let reversed = sum2 == 0xffff_ffff_ffff_ffffUL
  let negative = x_negative != reversed
  let w0 = if reversed { 0UL - sum0 } else { sum0 }
  let w1 = if reversed {
    sum1.lnot() + (if sum0 == 0UL { 1UL } else { 0UL })
  } else {
    sum1
  }
  let w2 = if reversed { 0UL } else { sum2 }
  let base = Int32::min(le, re)
  // At full pair precision only the spill can force rounding. Its
  // bit length is the exact cut, including the empty spill. A cut of
  // zero needs just the normalization shift, in every rounding mode.
  let discard = if precision == binary_pair_precision_limit {
    binary_fast_bits(w2)
  } else {
    Int32::max(0, binary_pair_bits(0UL, w2, w1, w0) - precision)
  }
  if discard < 64 {
    let mask = (1UL << discard) - 1UL
    let position = if discard == 0 {
      w0.reinterpret_as_int64().ctz()
    } else {
      binary_sum_position(w0, mask, policy, negative)
    }
    if position < 64 {
      // One shift both rounds and removes the trailing zeros. An
      // increment changes only the bit at position and those below.
      let back = 63 - position
      let lo = (w0 >> position) | (w1 << 1 << back) | 1UL
      let hi = (w1 >> position) | (w2 << 1 << back)
      return Some(
        R::make(
          bin_repr_pair(negative, hi, lo, base + position, precision),
          (w0 & mask) != 0UL,
        ),
      )
    }
  }
  Some(binary_pair_round_with(negative, 0UL, w2, w1, w0, base, precision, mode))
}

///|
fn binary_pair_add_signed(
  left : Binary,
  right : Binary,
  flip : Bool,
  precision~ : Int32,
) -> Binary? {
  binary_pair_add_signed_with(left, right, flip, precision, ())
}

///|
/// `left * right` of two finite nonzero operands of at most two words, rounded
/// once to `precision` bits (at most 128) in the direction `mode`.
fn[R : BinaryFinishResult] binary_pair_mul_with(
  left : Binary,
  right : Binary,
  precision : Int32,
  mode : BinaryRoundingMode,
) -> R? {
  guard precision <= binary_pair_precision_limit else { return None }
  guard binary_pair_is_words(left) && binary_pair_is_words(right) else {
    return None
  }
  let left_high = binary_pair_high_of(left)
  let left_low = binary_pair_low_of(left)
  let right_high = binary_pair_high_of(right)
  let right_low = binary_pair_low_of(right)
  let left_exponent = left.exponent2_()
  let right_exponent = right.exponent2_()
  guard left_exponent <= binary_fast_exponent_limit &&
    left_exponent >= -binary_fast_exponent_limit &&
    right_exponent <= binary_fast_exponent_limit &&
    right_exponent >= -binary_fast_exponent_limit else {
    return None
  }
  // the 256-bit product from the four word products
  let word0 = left_low * right_low
  let mut word1 = binary_fast_mul_high(left_low, right_low)
  let mut word2 = 0UL
  let mut word3 = 0UL
  // The high word of a word product is at most 2^64 - 2. Add each
  // cross product's low carry to its own high word before combining
  // the two. Neither sum can overflow.
  if right_high != 0UL {
    let low01 = left_low * right_high
    let high01 = binary_fast_mul_high(left_low, right_high)
    word1 += low01
    word2 = high01 + (if word1 < low01 { 1UL } else { 0UL })
  }
  if left_high != 0UL {
    let low10 = left_high * right_low
    let high10 = binary_fast_mul_high(left_high, right_low)
    word1 += low10
    let upper = high10 + (if word1 < low10 { 1UL } else { 0UL })
    word2 += upper
    word3 = if word2 < upper { 1UL } else { 0UL }
    if right_high != 0UL {
      let low11 = left_high * right_high
      let high11 = binary_fast_mul_high(left_high, right_high)
      word2 += low11
      word3 += high11 + (if word2 < low11 { 1UL } else { 0UL })
    }
  }
  // At a cut in the second word the odd low word is wholly
  // discarded. It supplies both sticky and inexact, so a tie is
  // impossible and nearest rounding only needs the guard bit.
  // Extract the two kept words with the same shift. A zero low
  // result may carry into the upper half, handled below.
  if word3 != 0UL && (word0 & 1UL) != 0UL {
    let back = word3.reinterpret_as_int64().clz() - (128 - precision)
    if back >= 0 {
      let negative = left.negative() != right.negative()
      let guarded = word1 >> (63 - back)
      let increment = match mode {
        RoundTiesToEven | RoundTiesToAway => guarded & 1UL
        RoundTowardPositive => if negative { 0UL } else { 1UL }
        RoundTowardNegative => if negative { 1UL } else { 0UL }
        RoundTowardZero => 0UL
      }
      let low = ((word2 << back) | (guarded >> 1)) + increment
      if low != 0UL {
        let high = (word3 << back) | (word2 >> 1 >> (63 - back))
        let zeros = low.reinterpret_as_int64().ctz()
        let exponent = left_exponent + right_exponent + 128 - back + zeros
        return Some(
          R::make(
            bin_repr_pair(
              negative,
              high >> zeros,
              (low >> zeros) | (high << 1 << (63 - zeros)),
              exponent,
              precision,
            ),
            true,
          ),
        )
      }
    }
  }
  Some(
    binary_pair_round_with(
      left.negative() != right.negative(),
      word3,
      word2,
      word1,
      word0,
      left_exponent + right_exponent,
      precision,
      mode,
    ),
  )
}

///|
fn binary_pair_mul(left : Binary, right : Binary) -> Binary? {
  binary_pair_mul_with(
    left,
    right,
    Int32::max(left.precision_(), right.precision_()),
    RoundTiesToEven,
  )
}

///|
/// Normalize both operands to [B²/2, B²), B=2^64. The integer part of
/// their quotient is one bit. After subtracting it, two quotient digits
/// give 128 or 129 significant bits. Their remainder suffices for every
/// supported precision, including a midpoint at 128 bits.
fn[R : BinaryFinishResult] binary_pair_div_with(
  left : Binary,
  right : Binary,
  precision : Int32,
  mode : BinaryRoundingMode,
) -> R? {
  guard precision <= binary_pair_precision_limit &&
    left.is_pair() &&
    right.is_pair() else {
    return None
  }
  let left_exponent = left.exponent2_()
  let right_exponent = right.exponent2_()
  guard left_exponent <= binary_fast_exponent_limit &&
    left_exponent >= -binary_fast_exponent_limit &&
    right_exponent <= binary_fast_exponent_limit &&
    right_exponent >= -binary_fast_exponent_limit else {
    return None
  }
  let lx = 128 - left.coefficient_bits()
  let ly = 128 - right.coefficient_bits()
  let d1 = binary_pair_shl_word(right.pair_high(), right.pair_low(), ly, 1)
  let d0 = binary_pair_shl_word(right.pair_high(), right.pair_low(), ly, 0)
  let mut r1 = binary_pair_shl_word(left.pair_high(), left.pair_low(), lx, 1)
  let mut r0 = binary_pair_shl_word(left.pair_high(), left.pair_low(), lx, 0)
  let mut top = 0UL
  if r1 > d1 || (r1 == d1 && r0 >= d0) {
    top = 1UL
    r1 = r1 - d1 - (if r0 < d0 { 1UL } else { 0UL })
    r0 -= d0
  }
  let mut q1 = 0UL
  let mut q0 = 0UL
  for _ in 0..<2 {
    // R < D. The next digit of R*B/D is at most the estimate
    // t = min(B-1, floor(R/d1)). Its uncorrected remainder is
    // (R-t*d1)*B - t*d0. Only the second term needs a product
    // spanning two words. A negative remainder exceeds -B² and
    // needs at most two additions of D >= B²/2.
    let digit = if r1 == d1 {
      0xffff_ffff_ffff_ffffUL
    } else {
      binary_fast_div_wide(r1, r0, d1)
    }
    let partial = r0 - digit * d1
    let overflow = r1 == d1 && partial < r0
    let low = 0UL - digit * d0
    let sub = binary_fast_mul_high(digit, d0) +
      (if low != 0UL { 1UL } else { 0UL })
    r1 = partial - sub
    r0 = low
    q1 = q0
    q0 = digit
    if !overflow && partial < sub {
      while true {
        q0 -= 1UL
        let previous = r1
        r0 += d0
        r1 = r1 + d1 + (if r0 < d0 { 1UL } else { 0UL })
        // d1 plus carry lies in [B/2,B], so <= detects the wrap
        // even when the high word is unchanged.
        if r1 <= previous {
          break
        }
      }
    }
  }
  let tail = if (r1 | r0) == 0UL {
    0UL
  } else if top != 0UL || precision < 128 {
    // At least one discarded quotient bit supplies the round bit.
    1UL
  } else {
    let hi = (r1 << 1) | (r0 >> 63)
    let lo = r0 << 1
    if r1 >> 63 != 0UL || hi > d1 || (hi == d1 && lo > d0) {
      3UL
    } else if hi == d1 && lo == d0 {
      2UL
    } else {
      1UL
    }
  }
  Some(
    binary_pair_round_with(
      left.negative() != right.negative(),
      0UL,
      (top << 2) | (q1 >> 62),
      (q1 << 2) | (q0 >> 62),
      (q0 << 2) | tail,
      left_exponent - right_exponent + ly - lx - 130,
      precision,
      mode,
    ),
  )
}

///|
fn binary_pair_div(left : Binary, right : Binary) -> Binary? {
  binary_pair_div_with(
    left,
    right,
    Int32::max(left.precision_(), right.precision_()),
    RoundTiesToEven,
  )
}

///|
/// Integer square root of a scaled one- or two-word coefficient. Scale
/// to 255 or 256 bits, keeping the remaining exponent even. For B=2^64
/// the radicand has the form U B^2 + V, with V either 0 or B^2/2.
/// Writing U = h^2 + r gives B/2 <= h < B and 0 <= r <= 2h.
///
/// Divide (r B + V/B)/2 by h, obtaining q and remainder u. Division
/// by two is exact. For s=hB+q the remaining error is
///     D = U B^2 + V - s^2 = 2u B - q^2.
/// When q < B we have -(2s-1) < D < 2s+1. Thus the floor is s or s-1.
/// For floor t the round bit is [N-t^2 > t], since a squared midpoint
/// is not integral. No 256-bit square or general coefficient is needed.
fn[R : BinaryFinishResult] binary_pair_sqrt_with(
  value : Binary,
  precision : Int32,
  mode : BinaryRoundingMode,
) -> R? {
  let bits = value.coefficient_bits()
  let minimum = 255 - bits
  let exponent = value.exponent2_()
  let shift = minimum + ((exponent - minimum) & 1)
  let high = value.pair_high()
  let low = value.pair_low()
  let a = binary_pair_shl_word(high, low, shift, 3)
  let b = binary_pair_shl_word(high, low, shift, 2)
  let h = binary_fast_isqrt(a, b)
  guard h != 0UL else { return None }
  let square = h * h
  let r = b - square
  let top = a -
    binary_fast_mul_high(h, h) -
    (if b < square { 1UL } else { 0UL })
  let numerator = (top << 63) | (r >> 1)
  // The only bit below U can be bit 127, from a 128-bit coefficient.
  let half = shift == 127 && (low & 1UL) != 0UL
  let mut q = 0UL
  let mut tail = 0UL
  if numerator == h {
    // r = 2h, so the trial digit is B. The floor is (h+1)B-1,
    // the remainder exceeds it iff (h+1)B + V > B^2.
    q = 0xffff_ffff_ffff_ffffUL
    tail = if half { 3UL } else { 1UL }
  } else {
    let bottom = (r << 63) | (if half { 1UL << 62 } else { 0UL })
    q = binary_fast_div_wide(numerator, bottom, h)
    let u = bottom - q * h
    // Signed D uses at most 129 bits. The extra bit of 2u and the
    // borrow from the high word determine its sign or overflow.
    let dl = 0UL - q * q
    let sub = binary_fast_mul_high(q, q) + (if dl != 0UL { 1UL } else { 0UL })
    let dh = (u << 1) - sub
    let borrow = u << 1 < sub
    if u >> 63 == 0UL && borrow {
      // D < 0 implies q > 0. The corrected root cannot be exact.
      // D + 2s - 1 > s - 1 iff D > -s.
      let above = dh > h.lnot() || (dh == h.lnot() && dl > 0UL - q)
      q -= 1UL
      tail = if above { 3UL } else { 1UL }
    } else if (u >> 63 != 0UL && !borrow) || dh > h || (dh == h && dl > q) {
      tail = 3UL
    } else if (dh | dl) != 0UL {
      tail = 1UL
    }
  }
  Some(
    binary_pair_round_with(
      false,
      0UL,
      h >> 62,
      (h << 2) | (q >> 62),
      (q << 2) | tail,
      (exponent - shift) / 2 - 2,
      precision,
      mode,
    ),
  )
}
