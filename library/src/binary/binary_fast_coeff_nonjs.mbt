///|
/// Coefficient-level fast paths for `Binary::add`, `mul`, `div` and `sqrt`
/// on operands that are wider than one machine word. They run the same
/// exact integer arithmetic as the general path
/// (`add_ctx`/`mul_ctx`/`div_ctx`/`sqrt_ctx` with
/// `binary_working_context(max precision)`, round to nearest even) but skip
/// the context, the exception flags, the result tuple and the repeated
/// rounding decisions: the exact result (or, for a quotient, a truncated
/// result carrying at least two bits more than the precision plus a sticky
/// bit; for a root, the integer root and its remainder) is rounded once, to nearest even, and the value is built
/// directly. Each function returns `None` outside its range (a NaN, an
/// infinity, a zero, a very wide coefficient, a very large precision,
/// exponents near the implementation limits, an exact zero sum, operands
/// whose exponents are far apart), and the general path then answers, so the
/// results are bit for bit those of the general path.

///|
using @binary_kernel {
  bin_coeff_sqrt_rem_scaled,
  bin_words_sqrt_scaled_rounded,
  bin_coeff_div_scaled_ok,
  bin_coeff_div_short_ok,
  bin_limbs_submul_1,
  bin_words_div_short_quotient,
  bin_coeff_short_division_guard_bits,
  bin_words_div_scaled_quotient,
  bin_words_mul,
  bin_words_mul_short,
  bin_coeff_mul_short_ok,
  bin_coeff_short_product_limbs,
}

///|
/// Coefficients wider than this, and precisions above it, are left to the
/// general path.
let binary_coeff_fast_bits_limit : Int32 = 1048576

///|
/// The precision of a plain operation (`result_precision` 0: the larger operand
/// precision) or the given one.
fn binary_coeff_result_precision(
  result_precision : Int32,
  left : Int32,
  right : Int32,
) -> Int32 {
  if result_precision > 0 {
    result_precision
  } else {
    Int32::max(left, right)
  }
}

///|
/// Rounds the nonzero `magnitude * 2^exponent`, plus a tiny positive amount
/// when `inexact` (only allowed when `magnitude` has more than `precision`
/// bits), to `precision` bits, to nearest even, and builds the result with an
/// odd coefficient. The magnitude is copied once into a fresh array, which
/// `bin_finish_words` rounds and normalises in place and keeps.
fn[R : BinaryFinishResult] binary_coeff_fast_finish(
  negative : Bool,
  magnitude : Coeff,
  exponent : Int32,
  precision : Int32,
  inexact : Bool,
  mode~ : BinaryRoundingMode = BinaryRoundingMode::RoundTiesToEven,
) -> R {
  let bits = magnitude.bit_length()
  if bits <= precision {
    let zeros = magnitude.ctz()
    if zeros == 0 {
      return R::make(
        finite_normalized(negative, magnitude, exponent, precision),
        false,
      )
    }
    return R::make(
      finite_normalized(
        negative,
        magnitude.shift_right(zeros),
        exponent + zeros,
        precision,
      ),
      false,
    )
  }
  let count = (bits + 63) / 64
  let words = FixedArray::make(count, 0UL)
  match magnitude.0 {
    Heap(source, _) => FixedArray::unsafe_blit(words, 0, source, 0, count)
    _ =>
      for index in 0..<count {
        words.unsafe_set(index, bin_coeff_word(magnitude, index))
      }
  }
  bin_finish_words(negative, words, count, exponent, precision, inexact, mode)
}

///|
/// Rounds a kernel result that is an array (the first `count` limbs, the top
/// ones possibly zero) to `precision` bits and builds the value: rounded in place, no
/// coefficient box between the kernel and the result. The array must be fresh
/// (the array forms of the kernel guarantee it).
fn[R : BinaryFinishResult] binary_coeff_fast_finish_array(
  negative : Bool,
  words : FixedArray[UInt64],
  count : Int32,
  exponent : Int32,
  precision : Int32,
  inexact : Bool,
  mode~ : BinaryRoundingMode = BinaryRoundingMode::RoundTiesToEven,
) -> R {
  bin_finish_words(negative, words, count, exponent, precision, inexact, mode)
}

///|
/// The bit length of the value in the first `count` limbs of `words` (not all
/// zero).
fn binary_coeff_fast_words_bits(
  words : FixedArray[UInt64],
  count : Int32,
) -> Int32 {
  let mut top = count - 1
  while words.unsafe_get(top) == 0UL {
    top -= 1
  }
  64 * top + binary_fast_bits(words.unsafe_get(top))
}

///|
/// The little-endian words of `value`: the array of a heap coefficient itself
/// (not to be modified), a fresh small array otherwise. The count comes from
/// `binary_coeff_fast_len`; a returned tuple would be a heap object.
fn binary_coeff_fast_array(value : Coeff) -> FixedArray[UInt64] {
  match value.0 {
    Heap(words, _) => words
    Inline64(low) => [low]
    Inline128(high, low) => [low, high]
  }
}

///|
fn binary_coeff_fast_len(value : Coeff) -> Int32 {
  match value.0 {
    Heap(_, len) => len
    Inline64(_) => 1
    Inline128(_, _) => 2
  }
}

///|
/// `binary_coeff_fast_operands_ok` on scalars already read: the precision of the
/// result and the two exponents of finite non-zero operands.
fn binary_coeff_fast_scalars_ok(
  precision : Int32,
  left_exponent : Int32,
  right_exponent : Int32,
) -> Bool {
  precision <= binary_coeff_fast_bits_limit &&
  left_exponent <= binary_fast_exponent_limit &&
  left_exponent >= -binary_fast_exponent_limit &&
  right_exponent <= binary_fast_exponent_limit &&
  right_exponent >= -binary_fast_exponent_limit
}

///|
/// `words = -words` modulo `2^(64 * count)`.
fn bin_window_negate(words : FixedArray[UInt64], count : Int32) -> Unit {
  let mut carry = 1UL
  for index in 0..<count {
    let value = words.unsafe_get(index).lnot() + carry
    carry = if carry == 1UL && value == 0UL { 1UL } else { 0UL }
    words.unsafe_set(index, value)
  }
}

///|
/// Sum of two finite non-zero operands, rounded to nearest even at the
/// larger precision, for coefficients wider than one word. The operand `x`
/// with the larger top bit is placed in a window of `count` limbs whose bit 0
/// has weight `2^base`. The window is sized for at most `p + 3` bits and
/// a carry, then aligned to the lower exponent if both operands fit in
/// those limbs. We read `y` in the same pass. When it reaches below the
/// window its dropped part is non-zero (its coefficient is odd) and becomes
/// the sticky bit; when it lies entirely below, none of its limbs is read.
/// If the high and low words prove the normalization shift, the window
/// starts at the last kept bit. Otherwise the window holds the exact sum
/// or at least `p + 2` bits and a sticky bit. `bin_finish_words` rounds it in place
/// (design page, "Finishing a wide result in place", and the note on far-apart
/// operands). Returns `None` for an exact zero sum and outside the range of
/// the coefficient paths; the general path then answers.
fn[R : BinaryFinishResult] binary_coeff_fast_add_signed(
  left : Binary,
  right : Binary,
  flip : Bool,
  result_precision~ : Int32 = 0,
  mode~ : BinaryRoundingMode = BinaryRoundingMode::RoundTiesToEven,
) -> R? {
  // `right` with its sign flipped when `flip` (a subtraction), without a new value.
  // Two wide operands are read by one match; any other pair through the
  // accessors (a small operand builds its coefficient once).
  match (left.0, right.0) {
    (
      FinBig(
        negative=left_negative,
        coefficient=left_coefficient,
        exponent2=left_exponent,
        precision=left_precision,
      ),
      FinBig(
        negative=right_negative,
        coefficient=right_coefficient,
        exponent2=right_exponent,
        precision=right_precision,
      ),
    ) =>
      binary_coeff_fast_add_parts(
        left_negative,
        left_coefficient,
        left_exponent,
        right_negative != flip,
        right_coefficient,
        right_exponent,
        binary_coeff_result_precision(
          result_precision, left_precision, right_precision,
        ),
        mode,
      )
    _ => {
      guard left.class() == FpClass::Finite && right.class() == FpClass::Finite else {
        return None
      }
      guard !left.coefficient_is_zero() && !right.coefficient_is_zero() else {
        return None
      }
      binary_coeff_fast_add_parts(
        left.negative(),
        left.coefficient_(),
        left.exponent2_(),
        right.negative() != flip,
        right.coefficient_(),
        right.exponent2_(),
        binary_coeff_result_precision(
          result_precision,
          left.precision_(),
          right.precision_(),
        ),
        mode,
      )
    }
  }
}

///|
/// The first prefix alone does not determine the width. Truncate both
/// operands on one grid, using at most 63 bits from each highest limb.
/// The actual high part is high or high - 1, depending on the incoming
/// carry or borrow, so a power of two is the only ambiguous case.
#inline(never)
fn binary_sum_refined_bits(
  high_x : UInt64,
  width_x : Int32,
  ys : FixedArray[UInt64],
  ny : Int32,
  top : Int32,
  gap : Int32,
  subtract : Bool,
) -> Int32 {
  let width_y = top - gap - 64 * (ny - 1)
  let width = Int32::min(63, Int32::min(width_x, width_y + gap))
  let u = high_x >> (width_x - width)
  let v = if gap < width {
    ys.unsafe_get(ny - 1) >> (width_y + gap - width)
  } else {
    0UL
  }
  let high = if subtract { u - v } else { u + v + 1UL }
  if (high & (high - 1UL)) == 0UL {
    0
  } else {
    top + binary_fast_bits(high) - width
  }
}

///|
/// Larger rows keep the existing native or portable dispatch. At the
/// current crossover, the C row starts at 14 limbs.
let binary_sum_short_max_limbs : Int32 = 13

///|
/// Write the low count words of ((X << delta) +/- Y) >> position.
/// Both sources have count words, the destination is fresh, both shifts
/// are in 1..=63 and low is word zero of the unshifted result. Combine
/// one pair per step and splice the new sum word into the previous one.
fn binary_sum_short_words(
  words : FixedArray[UInt64],
  xs : FixedArray[UInt64],
  ys : FixedArray[UInt64],
  delta : Int32,
  position : Int32,
  subtract : Bool,
  low : UInt64,
) -> Unit {
  let count = words.length()
  let down = 64 - delta
  let up = 64 - position
  let mask = if subtract { 0xffff_ffff_ffff_ffffUL } else { 0UL }
  let mut previous_x = xs.unsafe_get(0)
  let first = previous_x << delta
  // Addition carries iff low < first. Subtraction uses X + ~Y + 1,
  // whose carry is one iff there was no borrow, i.e. low <= first.
  let mut carry = if low < first || (subtract && low == first) {
    1UL
  } else {
    0UL
  }
  let mut previous = low
  for i in 1..<count {
    let current_x = xs.unsafe_get(i)
    let a = (current_x << delta) | (previous_x >> down)
    let b = ys.unsafe_get(i) ^ mask
    let partial = a + b
    let sum = partial + carry
    let c1 = if partial < a { 1UL } else { 0UL }
    let c2 = if sum < partial { 1UL } else { 0UL }
    carry = c1 | c2
    words.unsafe_set(i - 1, (previous >> position) | (sum << up))
    previous_x = current_x
    previous = sum
  }
  // At word count, X contributes its spill and Y contributes zero.
  // For subtraction mask + carry is minus the incoming borrow.
  let spill = (previous_x >> down) + mask + carry
  words.unsafe_set(count - 1, (previous >> position) | (spill << up))
}

///|
/// Write the rounded odd coefficient directly when the top word proves
/// the width and the low word determines the rounding and normalization.
/// Otherwise the ordinary window and `bin_finish_words` handle the pair.
fn[R : BinaryFinishResult] binary_sum_normalized_window(
  x : Coeff,
  y : Coeff,
  delta : Int32,
  exponent : Int32,
  gap : Int32,
  shift : Int32,
  precision : Int32,
  negative : Bool,
  subtract : Bool,
  mode : BinaryRoundingMode,
) -> R? {
  // In units of 2^exponent the magnitude is (x << delta) +/- y.
  guard delta >= 0 &&
    delta < 64 &&
    gap >= 2 &&
    x.0 is Heap(xs, nx) &&
    y.0 is Heap(ys, ny) else {
    return None
  }
  // The first d bits of x lie strictly above y. A carry can move the
  // top only across all ones, and a borrow only across 100...0.
  let high = xs.unsafe_get(nx - 1)
  let width = binary_fast_bits(high)
  let d = Int32::min(width, gap)
  let prefix = high >> (width - d)
  let boundary = if subtract {
    1UL << (d - 1)
  } else {
    0xffff_ffff_ffff_ffffUL >> (64 - d)
  }
  let top = precision + shift
  let bits = if prefix == boundary {
    let refined = binary_sum_refined_bits(
      high, width, ys, ny, top, gap, subtract,
    )
    guard refined != 0 else { return None }
    refined
  } else {
    top
  }
  let discard = Int32::max(0, bits - precision)
  guard discard < 64 else { return None }
  let a = xs.unsafe_get(0) << delta
  let b = ys.unsafe_get(0)
  let low = if subtract { a - b } else { a + b }
  let mask = (1UL << discard) - 1UL
  let lost = low & mask
  let increment = bin_finish_round_up(
    mode,
    negative,
    lost > mask >> 1,
    (lost & (mask >> 1)) != 0UL,
    ((low >> discard) & 1UL) != 0UL,
  )
  // An increment carries to the first zero. Otherwise keep the first
  // one. In both cases the lowest output bit is one.
  let kept = (if increment { low.lnot() } else { low }) >> discard
  guard kept != 0UL else { return None }
  let position = discard + kept.reinterpret_as_int64().ctz()
  let count = (bits - position + 63) / 64
  let words = FixedArray::make(count, 0UL)
  if count <= binary_sum_short_max_limbs &&
    nx == count &&
    ny == count &&
    delta > 0 &&
    position > 0 {
    binary_sum_short_words(words, xs, ys, delta, position, subtract, low)
  } else {
    // At any bit the sum or difference is the xor of its two input
    // bits and the incoming carry or borrow. Recover that bit from low.
    let carry = ((a ^ b ^ low) >> position) & 1UL
    let x_shift = delta - position
    ignore(
      bin_limbs_window_combine(
        words,
        count,
        xs,
        nx,
        x_shift >> 6,
        x_shift & 63,
        ys,
        ny,
        -position >> 6,
        -position & 63,
        subtract,
        carry,
      ),
    )
  }
  words.unsafe_set(0, words.unsafe_get(0) | 1UL)
  Some(
    R::make(
      finite_normalized(
        negative,
        bin_coeff_from_words(words, count),
        exponent + position,
        precision,
      ),
      lost != 0UL,
    ),
  )
}

///|
/// The sum of two finite non-zero operands given by their parts.
fn[R : BinaryFinishResult] binary_coeff_fast_add_parts(
  left_negative : Bool,
  left_coefficient : Coeff,
  left_exponent : Int32,
  right_negative : Bool,
  right_coefficient : Coeff,
  right_exponent : Int32,
  precision : Int32,
  mode : BinaryRoundingMode,
) -> R? {
  guard binary_coeff_fast_scalars_ok(precision, left_exponent, right_exponent) else {
    return None
  }
  let left_bits = left_coefficient.bit_length()
  let right_bits = right_coefficient.bit_length()
  guard left_bits <= binary_coeff_fast_bits_limit &&
    right_bits <= binary_coeff_fast_bits_limit else {
    return None
  }
  let left_top = left_exponent + left_bits
  let right_top = right_exponent + right_bits
  let left_is_x = left_top >= right_top
  let x_coefficient = if left_is_x {
    left_coefficient
  } else {
    right_coefficient
  }
  let y_coefficient = if left_is_x {
    right_coefficient
  } else {
    left_coefficient
  }
  let x_exponent = if left_is_x { left_exponent } else { right_exponent }
  let y_exponent = if left_is_x { right_exponent } else { left_exponent }
  let x_negative = if left_is_x { left_negative } else { right_negative }
  let y_negative = if left_is_x { right_negative } else { left_negative }
  let top = Int32::max(left_top, right_top)
  let y_top = Int32::min(left_top, right_top)
  let subtract = x_negative != y_negative
  let direct : R? = binary_sum_normalized_window(
    x_coefficient,
    y_coefficient,
    x_exponent - y_exponent,
    y_exponent,
    top - y_top,
    top - y_exponent - precision,
    precision,
    x_negative,
    subtract,
    mode,
  )
  if direct is Some(_) {
    return direct
  }
  let common = Int32::min(x_exponent, y_exponent)
  let lower = Int32::max(common, top - (precision + 3))
  let count = (top - lower) / 64 + 1
  // Spare bits in the allocated limbs can hold the exact low end. Use
  // one unshifted operand in that case, leaving one bit for a carry.
  let base = if top - common < 64 * count { common } else { lower }
  let x_shift = x_exponent - base
  let y_shift = y_exponent - base
  let sticky = y_shift < 0
  let y_word_shift = if y_shift >= 0 {
    y_shift / 64
  } else {
    -((63 - y_shift) / 64)
  }
  let y_bit_shift = y_shift - 64 * y_word_shift
  let words = FixedArray::make(count, 0UL)
  let borrow = bin_limbs_window_combine(
    words,
    count,
    binary_coeff_fast_array(x_coefficient),
    binary_coeff_fast_len(x_coefficient),
    x_shift / 64,
    x_shift % 64,
    binary_coeff_fast_array(y_coefficient),
    if y_top > base {
      binary_coeff_fast_len(y_coefficient)
    } else {
      0
    },
    y_word_shift,
    y_bit_shift,
    subtract,
    if subtract && sticky {
      1UL
    } else {
      0UL
    },
  )
  if !subtract {
    return Some(
      bin_finish_words(x_negative, words, count, base, precision, sticky, mode),
    )
  }
  // equal tops: the result is exact, and may be zero or negative
  if y_top == top {
    let mut nonzero = false
    for index in 0..<count {
      if words.unsafe_get(index) != 0UL {
        nonzero = true
        break
      }
    }
    if !nonzero {
      return None
    }
  }
  let negative = if borrow != 0UL {
    bin_window_negate(words, count)
    y_negative
  } else {
    x_negative
  }
  Some(bin_finish_words(negative, words, count, base, precision, sticky, mode))
}

///|
fn[R : BinaryFinishResult] binary_coeff_fast_mul(
  left : Binary,
  right : Binary,
  result_precision~ : Int32 = 0,
  mode~ : BinaryRoundingMode = BinaryRoundingMode::RoundTiesToEven,
) -> R? {
  match (left.0, right.0) {
    (
      FinBig(
        negative=left_negative,
        coefficient=left_coefficient,
        exponent2=left_exponent,
        precision=left_precision,
      ),
      FinBig(
        negative=right_negative,
        coefficient=right_coefficient,
        exponent2=right_exponent,
        precision=right_precision,
      ),
    ) =>
      binary_coeff_fast_mul_parts(
        left_negative != right_negative,
        left_coefficient,
        left_exponent,
        right_coefficient,
        right_exponent,
        binary_coeff_result_precision(
          result_precision, left_precision, right_precision,
        ),
        mode,
      )
    _ => {
      guard left.class() == FpClass::Finite && right.class() == FpClass::Finite else {
        return None
      }
      guard !left.coefficient_is_zero() && !right.coefficient_is_zero() else {
        return None
      }
      binary_coeff_fast_mul_parts(
        left.negative() != right.negative(),
        left.coefficient_(),
        left.exponent2_(),
        right.coefficient_(),
        right.exponent2_(),
        binary_coeff_result_precision(
          result_precision,
          left.precision_(),
          right.precision_(),
        ),
        mode,
      )
    }
  }
}

///|
/// The product of two finite non-zero operands given by their parts.
fn[R : BinaryFinishResult] binary_coeff_fast_mul_parts(
  negative : Bool,
  left_coefficient : Coeff,
  left_exponent : Int32,
  right_coefficient : Coeff,
  right_exponent : Int32,
  precision : Int32,
  mode : BinaryRoundingMode,
) -> R? {
  guard binary_coeff_fast_scalars_ok(precision, left_exponent, right_exponent) else {
    return None
  }
  let left_bits = left_coefficient.bit_length()
  let right_bits = right_coefficient.bit_length()
  guard left_bits <= binary_coeff_fast_bits_limit &&
    right_bits <= binary_coeff_fast_bits_limit else {
    return None
  }
  let exponent = left_exponent + right_exponent
  // short product: the high limbs only, used when its rounding is certain
  if bin_coeff_mul_short_ok(left_coefficient, right_coefficient, precision) {
    let approximate = bin_words_mul_short(
      left_coefficient, right_coefficient, precision,
    )
    if approximate.length() > 0 {
      // a fresh array (`bin_words_mul_short`), rounded in place
      return Some(
        binary_coeff_fast_finish_array(
          negative,
          approximate,
          bin_coeff_short_product_limbs(precision),
          exponent +
          left_bits +
          right_bits -
          64 * bin_coeff_short_product_limbs(precision),
          precision,
          false,
          mode~,
        ),
      )
    }
  }
  let product = bin_words_mul(left_coefficient, right_coefficient)
  Some(
    binary_coeff_fast_finish_array(
      negative,
      product,
      product.length(),
      exponent,
      precision,
      false,
      mode~,
    ),
  )
}

///|
fn[R : BinaryFinishResult] binary_coeff_fast_div(
  left : Binary,
  right : Binary,
  result_precision~ : Int32 = 0,
  mode~ : BinaryRoundingMode = BinaryRoundingMode::RoundTiesToEven,
  exact_first~ : Bool = false,
) -> R? {
  match (left.0, right.0) {
    (
      FinBig(
        negative=left_negative,
        coefficient=dividend,
        exponent2=left_exponent,
        precision=left_precision,
      ),
      FinBig(
        negative=right_negative,
        coefficient=divisor,
        exponent2=right_exponent,
        precision=right_precision,
      ),
    ) =>
      binary_coeff_fast_div_parts(
        left_negative != right_negative,
        dividend,
        left_exponent,
        divisor,
        right_exponent,
        binary_coeff_result_precision(
          result_precision, left_precision, right_precision,
        ),
        mode,
        exact_first~,
      )
    _ => {
      guard left.class() == FpClass::Finite && right.class() == FpClass::Finite else {
        return None
      }
      guard !left.coefficient_is_zero() && !right.coefficient_is_zero() else {
        return None
      }
      binary_coeff_fast_div_parts(
        left.negative() != right.negative(),
        left.coefficient_(),
        left.exponent2_(),
        right.coefficient_(),
        right.exponent2_(),
        binary_coeff_result_precision(
          result_precision,
          left.precision_(),
          right.precision_(),
        ),
        mode,
        exact_first~,
      )
    }
  }
}

///|
/// The way a quotient is first tried for exactness: 0 not at all (the plain
/// operations, zero scale or a dividend narrower than the divisor), 1 the
/// multiword test or a division in two stages, 2 the single-word test.
fn binary_div_exact_first_route(
  exact_first : Bool,
  scale : Int32,
  dividend_bits : Int32,
  divisor_bits : Int32,
) -> Int32 {
  let gap = dividend_bits - divisor_bits
  if !exact_first || scale <= 0 || gap < 0 {
    0
  } else if gap >= binary_ctx_div_exact_first_bits {
    1
  } else {
    2
  }
}

///|
/// The exact quotient `dividend / divisor` when it is below `2^(gap + 1)` and
/// below `2^64`, else `None` (no quotient, an inexact one, a zero low word).
/// An exact quotient is the low word of the dividend times the inverse
/// of the odd divisor modulo 2^64. Keep only a nonzero candidate of at most
/// `gap + 1` bits, then verify its product with the divisor at full width.
/// `gap` is
/// `dividend_bits - divisor_bits` (at most 62 at the call site).
fn binary_div_low_word_quotient(
  dividend : Coeff,
  divisor : Coeff,
  gap : Int32,
) -> UInt64? {
  let low = bin_coeff_word(divisor, 0)
  guard (low & 1UL) == 1UL else { return None }
  let candidate = bin_coeff_word(dividend, 0) * binary_div_word_inverse(low)
  guard candidate != 0UL && binary_fast_bits(candidate) <= gap + 1 else {
    return None
  }
  if Coeff::from_uint64(candidate).mul(divisor).compare(dividend) == 0 {
    Some(candidate)
  } else {
    None
  }
}

///|
/// Inverse of an odd word modulo 2^64. Newton doubles the number of correct
/// bits at each step, starting with three since low * low = 1 modulo 8.
fn binary_div_word_inverse(low : UInt64) -> UInt64 {
  let mut inverse = low
  for _ in 0..<5 {
    inverse = inverse * (2UL - low * inverse)
  }
  inverse
}

///|
/// Find an integer quotient below 2^(64*k + top_bits). For odd D
/// the low k + 1 words of N and D determine a unique Q modulo
/// 2^(64*(k+1)) with D*Q congruent to N. After cancelling k low words,
/// recover the next word from the residual. The caller bounds N/D
/// as above, so a word wider than top_bits rules out divisibility.
/// Verify every survivor by the full product because changing N
/// above the window leaves Q unchanged.
fn binary_div_low_words_quotient(
  dividend : Coeff,
  divisor : Coeff,
  k : Int32,
  top_bits~ : Int32 = 0,
) -> Coeff? {
  guard dividend.0 is Heap(n, nl) &&
    divisor.0 is Heap(d, dl) &&
    nl > k &&
    dl > k else {
    return None
  }
  let low = d.unsafe_get(0)
  guard (low & 1UL) != 0UL else { return None }
  let inverse = binary_div_word_inverse(low)
  let q = if k == 1 {
    // The two-word case needs no array. Only the carry of d[0] * q[0]
    // and the low half of d[1] * q[0] affect the next word.
    let first = n.unsafe_get(0) * inverse
    let carry = binary_fast_mul_high(low, first)
    let high = (n.unsafe_get(1) - carry - d.unsafe_get(1) * first) * inverse
    guard binary_fast_bits(high) <= top_bits else { return None }
    bin_coeff_inline(high, first)
  } else {
    let work = FixedArray::make(k + 1, 0UL)
    FixedArray::unsafe_blit(work, 0, n, 0, k + 1)
    for i in 0..<k {
      let word = work.unsafe_get(i) * inverse
      // Reuse the cancelled position for the quotient word.
      ignore(bin_limbs_submul_1(work, i, d, 0, k + 1 - i, word))
      work.unsafe_set(i, word)
    }
    let high = work.unsafe_get(k) * inverse
    guard binary_fast_bits(high) <= top_bits else { return None }
    work.unsafe_set(k, high)
    bin_coeff_from_words(work, k + 1)
  }
  if q.mul(divisor).compare(dividend) == 0 {
    Some(q)
  } else {
    None
  }
}

///|
/// The quotient of two finite non-zero operands given by their parts.
fn[R : BinaryFinishResult] binary_coeff_fast_div_parts(
  negative : Bool,
  dividend : Coeff,
  left_exponent : Int32,
  divisor : Coeff,
  right_exponent : Int32,
  precision : Int32,
  mode : BinaryRoundingMode,
  exact_first~ : Bool = false,
) -> R? {
  guard binary_coeff_fast_scalars_ok(precision, left_exponent, right_exponent) else {
    return None
  }
  let exponent = left_exponent - right_exponent
  let dividend_bits = dividend.bit_length()
  let divisor_bits = divisor.bit_length()
  guard dividend_bits <= binary_coeff_fast_bits_limit &&
    divisor_bits <= binary_coeff_fast_bits_limit else {
    return None
  }
  // A unit coefficient leaves the dividend unchanged. Only the sign
  // and exponent change before rounding to the destination precision.
  if divisor_bits == 1 {
    return Some(
      binary_coeff_fast_finish(
        negative,
        dividend,
        exponent,
        precision,
        false,
        mode~,
      ),
    )
  }
  // the quotient of `dividend * 2^scale / divisor` has at least
  // `precision + 2` bits
  let scale = Int32::max(0, precision + 2 + divisor_bits - dividend_bits)
  // an exact quotient (the interval layer divides exact operands in a context
  // of about three times their width): the short division below cannot certify
  // the rounding of an exact quotient and declines after its whole pass, and
  // the scaled division then repeats the work at the full scale.
  let exact_route = binary_div_exact_first_route(
    exact_first, scale, dividend_bits, divisor_bits,
  )
  let gap = dividend_bits - divisor_bits
  // An integer quotient has at most gap + 1 bits. Inspect at least
  // eight bits beyond that bound, using a whole extra word if needed.
  // Bound the quadratic work to eight cancellations and require both
  // operands to cover the k + 1 inspected words (#978).
  let k = (gap + 8) / 64
  let wide = exact_route == 1 && bin_coeff_div_scaled_ok(dividend, 0, divisor)
  if wide && gap < 512 && divisor_bits > Int32::max(128, k * 64) {
    let top_bits = Int32::max(0, gap + 1 - k * 64)
    if binary_div_low_words_quotient(dividend, divisor, k, top_bits~) is Some(q) {
      return Some(
        binary_coeff_fast_finish(negative, q, exponent, precision, false, mode~),
      )
    }
  } else if wide {
    let deferred = scale / 64
    let prefix = scale - 64 * deferred
    let packed = bin_words_div_scaled_quotient(
      dividend,
      prefix,
      divisor,
      deferred~,
    )
    // An odd divisor divides the full scaled numerator exactly iff it
    // already divides the prefix. Its low bit tells which scale to use.
    let shift = if (packed.unsafe_get(0) & 1UL) == 0UL { prefix } else { scale }
    return Some(
      binary_coeff_fast_finish_array(
        negative,
        packed,
        packed.length(),
        exponent - shift - 1,
        precision,
        false,
        mode~,
      ),
    )
  }
  // a quotient of fewer than 64 bits (the gap is below the constant): decided
  // by the low word, without an allocation unless it is exact
  if exact_route == 2 {
    match
      binary_div_low_word_quotient(
        dividend,
        divisor,
        dividend_bits - divisor_bits,
      ) {
      Some(word) =>
        return Some(
          binary_coeff_fast_finish(
            negative,
            Coeff::from_uint64(word),
            exponent,
            precision,
            false,
            mode~,
          ),
        )
      None => ()
    }
  }
  // short division: an approximate quotient with guard bits, used only when
  // its rounding is certain (the exact division handles every other case)
  let short_scale = scale + bin_coeff_short_division_guard_bits
  if bin_coeff_div_short_ok(dividend, short_scale, divisor) {
    let approximate = bin_words_div_short_quotient(
      dividend, short_scale, divisor, precision,
    )
    if approximate.length() > 0 {
      return Some(
        binary_coeff_fast_finish_array(
          negative,
          approximate,
          approximate.length(),
          exponent - short_scale,
          precision,
          false,
          mode~,
        ),
      )
    }
  }
  if bin_coeff_div_scaled_ok(dividend, scale, divisor) {
    // the lowest bit of the quotient is the inexact flag
    let packed = bin_words_div_scaled_quotient(dividend, scale, divisor)
    return Some(
      binary_coeff_fast_finish_array(
        negative,
        packed,
        packed.length(),
        exponent - scale - 1,
        precision,
        false,
        mode~,
      ),
    )
  }
  guard bin_coeff_short_div_rem_checked(dividend.shift_left(scale), divisor)
    is Some((quotient, remainder)) else {
    return None
  }
  Some(
    binary_coeff_fast_finish(
      negative,
      quotient,
      exponent - scale,
      precision,
      !remainder.is_zero(),
      mode~,
    ),
  )
}

///|
fn bin_coeff_short_div_rem_checked(
  numerator : Coeff,
  denominator : Coeff,
) -> (Coeff, Coeff)? {
  if denominator.is_zero() {
    None
  } else {
    Some(bin_coeff_short_div_rem(numerator, denominator))
  }
}

///|
/// `(root, remainder)` of `magnitude * 2^scale` (`scale >= 0`), the radicand
/// shifted once into the limb array that the root recursion works on.
fn binary_sqrt_rem_scaled(magnitude : Coeff, scale : Int32) -> (Coeff, Coeff) {
  bin_coeff_sqrt_rem_scaled(magnitude, scale)
}

///|
fn binary_coeff_fast_sqrt(value : Binary) -> Binary? {
  let precision = value.precision_()
  guard precision <= binary_coeff_fast_bits_limit &&
    value.class() == FpClass::Finite &&
    !value.negative() &&
    !value.coefficient_is_zero() else {
    return None
  }
  let exponent = value.exponent2_()
  guard exponent <= binary_fast_exponent_limit &&
    exponent >= -binary_fast_exponent_limit else {
    return None
  }
  let bits = value.coefficient_bits()
  guard bits <= binary_coeff_fast_bits_limit else { return None }
  // radicand coefficient * 2^scale with an even exponent and at least
  // 2 * precision - 1 bits, so that the root has at least precision bits
  let mut scale = Int32::max(0, 2 * precision - 1 - bits)
  if (exponent - scale) % 2 != 0 {
    scale += 1
  }
  let packed = bin_words_sqrt_scaled_rounded(
    value.coefficient_(),
    scale,
    precision,
  )
  // a root of exactly `precision` bits comes back rounded, at its own
  // exponent; a longer one carries its round and sticky bits two below it
  let adjust = if binary_coeff_fast_words_bits(packed, packed.length()) <=
    precision + 1 {
    0
  } else {
    -2
  }
  Some(
    binary_coeff_fast_finish_array(
      false,
      packed,
      packed.length(),
      (exponent - scale) / 2 + adjust,
      precision,
      false,
    ),
  )
}
