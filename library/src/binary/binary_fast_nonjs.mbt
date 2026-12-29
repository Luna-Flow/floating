///|
/// Allocation-light paths for `Binary::add`, `mul` and `div` on operands whose
/// coefficients are a single machine word. The general path builds several
/// `Coeff` values, a context, a flags record and a result tuple for each
/// operation; here the arithmetic runs on `UInt64` pairs and only the result is
/// allocated. Each function returns `None` outside its range (a NaN, an
/// infinity, a zero, a coefficient or precision that is too wide, exponents
/// near the implementation limits, an exact zero sum), and the general path
/// then answers, so the results, which are the results of
/// `add_ctx`/`mul_ctx`/`div_ctx` with `binary_working_context(max precision)`
/// (round to nearest even), are bit for bit those of the general path.

///|
/// Operand exponents are limited to this magnitude, far inside the
/// implementation exponent range, so the fast paths never overflow or
/// underflow.
let binary_fast_exponent_limit : Int32 = 268435456

///|
/// Both inputs fit the endpoint precision. Use the value-only finisher
/// with the requested direction, retaining the usual exponent guards.
#inline
fn binary_fast_endpoint(
  left : Binary,
  right : Binary,
  flip : Bool,
  precision : Int32,
  mode : BinaryRoundingMode,
) -> Binary? {
  if precision <= binary_word_precision_limit {
    binary_word_add_with(left, right, flip, precision, mode)
  } else if precision <= binary_pair_precision_limit {
    binary_pair_add_signed_with(left, right, flip, precision, mode)
  } else {
    binary_coeff_fast_add_signed(left, right, flip, precision, mode~)
  }
}

///|
/// As in `binary_fast_endpoint`, the caller has checked the result
/// precision. Use the value-only instance of the product kernels.
#inline
fn binary_fast_mul_endpoint(
  left : Binary,
  right : Binary,
  precision : Int32,
  mode : BinaryRoundingMode,
) -> Binary? {
  if precision <= 62 {
    binary_word_mul_with(left, right, precision, mode)
  } else if precision <= binary_pair_precision_limit {
    binary_pair_mul_with(left, right, precision, mode)
  } else {
    binary_coeff_fast_mul(left, right, mode~)
  }
}

///|
/// The 53-bit path corrects the hardware quotient by its exact residual.
#inline
fn binary_fast_div_endpoint(
  left : Binary,
  right : Binary,
  precision : Int32,
  mode : BinaryRoundingMode,
) -> Binary? {
  if precision <= 60 {
    if precision == 53 &&
      mode != RoundTiesToAway &&
      binary_div53_ok(left, right) {
      return Some(binary_div53(left, right, mode))
    }
    binary_word_div_with(left, right, precision, mode)
  } else if precision <= binary_pair_precision_limit {
    binary_pair_div_with(left, right, precision, mode)
  } else {
    binary_coeff_fast_div(left, right, mode~, exact_first=true)
  }
}

///|
/// The integer root has checked the shift and bit count before this call.
#inline
fn binary_rootn_shift_left(value : Coeff, shift : Int32) -> Coeff {
  value.shift_left(shift)
}

///|
/// Whether `value` is finite with a nonzero one-word coefficient. A function
/// returning `UInt64?` allocates a box for the `Some`, so the test and the word
/// are two functions that return scalars.
fn binary_fast_is_word(value : Binary) -> Bool {
  value.is_word()
}

///|
/// The one-word coefficient of a value for which `binary_fast_is_word` holds.
fn binary_fast_word_of(value : Binary) -> UInt64 {
  value.word_()
}

///|
/// Rounds the positive 128-bit value `high * 2^64 + low` (nonzero) times
/// `2^exponent` to `precision` bits, to nearest even, and builds the result:
/// odd coefficient, adjusted exponent, `precision` as the result precision.
/// `precision` is at most 62.
fn binary_fast_round(
  negative : Bool,
  high : UInt64,
  low : UInt64,
  exponent : Int32,
  precision : Int32,
) -> Binary {
  let width = if high != 0UL {
    64 + binary_fast_bits(high)
  } else {
    binary_fast_bits(low)
  }
  let mut quotient = low
  let mut result_exponent = exponent
  if width > precision {
    let shift = width - precision
    quotient = if shift < 64 {
      (low >> shift) | (high << (64 - shift))
    } else {
      high >> (shift - 64)
    }
    // the bit below the kept ones and the sticky bits under it
    let round_index = shift - 1
    let round_bit = if round_index < 64 {
      (low >> round_index) & 1UL
    } else {
      (high >> (round_index - 64)) & 1UL
    }
    let sticky = if round_index == 0 {
      false
    } else if round_index <= 64 {
      (if round_index == 64 { low } else { low & ((1UL << round_index) - 1UL) }) !=
      0UL
    } else {
      low != 0UL || (high & ((1UL << (round_index - 64)) - 1UL)) != 0UL
    }
    if round_bit == 1UL && (sticky || (quotient & 1UL) == 1UL) {
      quotient += 1UL
    }
    result_exponent += shift
  }
  let zeros = quotient.reinterpret_as_int64().ctz()
  bin_repr_word(negative, quotient >> zeros, result_exponent + zeros, precision)
}

///|
/// Both operands fit the result precision p. Align only the operand
/// with the larger stored exponent. For a distance d <= 62, the exact
/// magnitude has at most p + d + 1 bits, so every discarded bit is in
/// the low word. Larger distances use the wider kernels.
/// Keep the entire sum integral even at p = 53. Converting to Double
/// or adding two Doubles can follow the host rounding mode instead
/// of the policy requested by the caller.
fn[M : BinarySumRounding] binary_word_add_with(
  left : Binary,
  right : Binary,
  flip : Bool,
  precision : Int32,
  policy : M,
) -> Binary? {
  let mode = policy.sum_rounding()
  guard precision > 0 &&
    precision <= binary_word_precision_limit &&
    left.0 is Fin64(negative=ln, word=a, exponent2=le, ..) &&
    right.0 is Fin64(negative=rn, word=b, exponent2=re, ..) &&
    a != 0UL &&
    b != 0UL &&
    // Raw internal words can exceed their precision labels. Check the
    // actual magnitudes before using p as a bound on the signed sum.
    (a | b) >> precision == 0UL &&
    le >= -binary_fast_exponent_limit &&
    le <= binary_fast_exponent_limit &&
    re >= -binary_fast_exponent_limit &&
    re <= binary_fast_exponent_limit else {
    return None
  }
  let delta = le - re
  let d = delta.abs()
  let subtract = ln != (rn != flip)
  // Keep the sign relative to the left operand, independent of
  // which exponent is larger. Both aligned magnitudes are below
  // 2^62 and their signed sum fits Int64.
  if precision + d <= 62 {
    let rhs = if subtract { 0UL - b } else { b }
    let signed = if delta >= 0 { (a << d) + rhs } else { a + (rhs << d) }
    guard signed != 0UL else { return None }
    let reversed = signed >> 63 != 0UL
    let negative = ln != reversed
    let base = Int32::min(le, re)
    // The rounded magnitude is at most 2^63, so its low one exists.
    let mag = if reversed { 0UL - signed } else { signed }
    let cut = binary_fast_bits(mag) - precision
    let pos = if cut <= 0 {
      mag.reinterpret_as_int64().ctz()
    } else {
      binary_sum_position(mag, (1UL << cut) - 1UL, policy, negative)
    }
    return Some(
      bin_repr_word(negative, (mag >> pos) | 1UL, base + pos, precision),
    )
  }
  guard d <= 62 else { return None }
  let x = if delta >= 0 { a } else { b }
  let y = if delta >= 0 { b } else { a }
  let x_negative = if delta >= 0 { ln } else { rn != flip }
  let aligned = x << d
  // Arithmetic modulo 2^128. A negated nonzero y has low word -y
  // and high word -1. A negative result has magnitude <= y.
  let sum = aligned + (if subtract { 0UL - y } else { y })
  let carry = if sum < aligned { 1UL } else { 0UL }
  let top = (x >> 1 >> (63 - d)) + carry - (if subtract { 1UL } else { 0UL })
  let reversed = top == 0xffff_ffff_ffff_ffffUL
  let negative = x_negative != reversed
  let low = if reversed { 0UL - sum } else { sum }
  let high = if reversed { 0UL } else { top }
  guard (low | high) != 0UL else { return None }
  let bits = if high == 0UL {
    binary_fast_bits(low)
  } else {
    64 + binary_fast_bits(high)
  }
  let shift = Int32::max(0, bits - precision)
  let retained = (low >> shift) | (high << 1 << (63 - shift))
  // All discarded bits are in low. A raw internal operand can
  // be even, so test the bits below the guard directly. Both
  // masks are zero for an exact, unshifted result.
  let unit = 1UL << shift
  let increment = bin_finish_round_up(
    mode,
    negative,
    (low & (unit >> 1)) != 0UL,
    (low & ((unit - 1UL) >> 1)) != 0UL,
    (retained & 1UL) != 0UL,
  )
  let rounded = retained + (if increment { 1UL } else { 0UL })
  let zeros = rounded.reinterpret_as_int64().ctz()
  Some(
    bin_repr_word(
      negative,
      rounded >> zeros,
      Int32::min(le, re) + shift + zeros,
      precision,
    ),
  )
}

///|
fn binary_fast_mul(left : Binary, right : Binary) -> Binary? {
  guard left.0
    is Fin64(negative=ln, word=left_word, exponent2=left_exponent, precision=lp) &&
    right.0
    is Fin64(
      negative=rn,
      word=right_word,
      exponent2=right_exponent,
      precision=rp,
    ) &&
    left_word != 0UL &&
    right_word != 0UL else {
    return None
  }
  let precision = Int32::max(lp, rp)
  guard precision <= 62 else { return None }
  guard left_exponent <= binary_fast_exponent_limit &&
    left_exponent >= -binary_fast_exponent_limit &&
    right_exponent <= binary_fast_exponent_limit &&
    right_exponent >= -binary_fast_exponent_limit else {
    return None
  }
  let negative = ln != rn
  let exponent = left_exponent + right_exponent
  let high = binary_fast_mul_high(left_word, right_word)
  let low = left_word * right_word
  let width = if high != 0UL {
    64 + binary_fast_bits(high)
  } else {
    binary_fast_bits(low)
  }
  let shift = width - precision
  // For canonical words, shift <= p <= 62 and the product is odd.
  // Check the actual low bit and guard position too. Raw even products
  // and guards above the low word need the full rounding decision.
  guard shift >= 2 && shift <= 64 && (low & 1UL) != 0UL else {
    return Some(binary_fast_round(negative, high, low, exponent, precision))
  }
  // Bit zero is below the guard, so the guard alone decides rounding.
  // The retained bits plus the guard occupy at most 63 bits.
  let index = shift - 1
  let guarded = (low >> index) | (high << (64 - index))
  let rounded = (guarded + 1UL) >> 1
  let zeros = rounded.reinterpret_as_int64().ctz()
  Some(
    bin_repr_word(
      negative,
      rounded >> zeros,
      exponent + shift + zeros,
      precision,
    ),
  )
}

///|
fn binary_fast_div_words(left : Binary, right : Binary) -> Binary? {
  let precision = Int32::max(left.precision_(), right.precision_())
  guard precision <= 60 else { return None }
  guard binary_fast_is_word(left) && binary_fast_is_word(right) else {
    return None
  }
  let dividend = binary_fast_word_of(left)
  let divisor = binary_fast_word_of(right)
  let left_exponent = left.exponent2_()
  let right_exponent = right.exponent2_()
  guard left_exponent <= binary_fast_exponent_limit &&
    left_exponent >= -binary_fast_exponent_limit &&
    right_exponent <= binary_fast_exponent_limit &&
    right_exponent >= -binary_fast_exponent_limit else {
    return None
  }
  // quotient of `dividend * 2^k / divisor` with at least `precision + 2` bits
  let dividend_bits = binary_fast_bits(dividend)
  let divisor_bits = binary_fast_bits(divisor)
  let scale = Int32::max(0, precision + 2 + divisor_bits - dividend_bits)
  guard dividend_bits + scale <= 126 else { return None }
  let high = binary_fast_shl_high(dividend, scale)
  let low = binary_fast_shl_low(dividend, scale)
  guard high < divisor else { return None }
  let quotient = binary_fast_div_wide(high, low, divisor)
  let remainder = low - quotient * divisor
  // one more low bit stands for "the remainder is not zero"
  let sticky = if remainder != 0UL { 1UL } else { 0UL }
  Some(
    binary_fast_round(
      left.negative() != right.negative(),
      quotient >> 63,
      (quotient << 1) | sticky,
      left_exponent - right_exponent - scale - 1,
      precision,
    ),
  )
}

///|
/// Certify either `q - 1` or `q` as the integer root of a positive `high:low`
/// using one wide square. Return zero if neither is certified. For a
/// truncated binary64 estimate up to 2^53 both candidates fit exactly.
/// Correctness depends only on the integer bounds, even if the estimate
/// was rounded in an unexpected direction.
#inline
fn binary_checked_small_root(high : UInt64, low : UInt64, q : UInt64) -> UInt64 {
  guard q > 0UL && q <= 1UL << 53 else { return 0UL }
  let previous = q - 1UL
  let square_low = previous * previous
  let borrow = if low < square_low { 1UL } else { 0UL }
  let delta_high = high - binary_fast_mul_high(previous, previous) - borrow
  let delta_low = low - square_low
  // (q + 1)^2 - (q - 1)^2 = 4q fits one word. A nonzero high
  // word also rejects a negative difference after unsigned subtraction.
  guard delta_high == 0UL && delta_low < q << 2 else { return 0UL }
  // q^2 - (q - 1)^2 = 2q - 1.
  if delta_low < (q << 1) - 1UL {
    previous
  } else {
    q
  }
}

///|
/// `floor(sqrt(high * 2^64 + low))` of a positive value of at most 128 bits.
/// If the estimate misses the checked bracket, refine it with a wide
/// Newton step and exact square comparisons. Zero asks for the general path.
fn binary_fast_isqrt(high : UInt64, low : UInt64) -> UInt64 {
  let estimate = (high.to_double() * 18446744073709551616.0 + low.to_double()).sqrt()
  // The last high word always gives floor root B-1. Clamp an
  // estimate rounded up to B before converting it to a machine word.
  if high == 0xffff_ffff_ffff_ffffUL {
    return high
  }
  let mut root = if estimate >= 18446744073709551616.0 {
    0xffff_ffff_ffff_ffffUL
  } else {
    estimate.to_uint64()
  }
  let checked = binary_checked_small_root(high, low, root)
  if checked != 0UL {
    return checked
  }
  if root == 0UL {
    root = 1UL
  }
  guard high < root else { return 0UL }
  let quotient = binary_fast_div_wide(high, low, root)
  root = (root >> 1) + (quotient >> 1) + (root & quotient & 1UL)
  // settle: root^2 <= value < (root + 1)^2
  let mut steps = 0
  while steps < 4 {
    steps += 1
    let square_high = binary_fast_mul_high(root, root)
    let square_low = root * root
    if square_high > high || (square_high == high && square_low > low) {
      root -= 1UL
      continue
    }
    if root == 0xffff_ffff_ffff_ffffUL {
      return root
    }
    let next = root + 1UL
    let next_high = binary_fast_mul_high(next, next)
    let next_low = next * next
    if next_high < high || (next_high == high && next_low <= low) {
      root = next
      continue
    }
    return root
  }
  0UL
}

///|
fn binary_fast_sqrt_words(value : Binary) -> Binary? {
  let precision = value.precision_()
  guard precision <= 60 && !value.negative() else { return None }
  guard binary_fast_is_word(value) else { return None }
  let word = binary_fast_word_of(value)
  let exponent = value.exponent2_()
  guard exponent <= binary_fast_exponent_limit &&
    exponent >= -binary_fast_exponent_limit else {
    return None
  }
  // radicand word * 2^scale with an even exponent and at least 2 * (precision + 2) bits
  let bits = binary_fast_bits(word)
  let mut scale = Int32::max(0, 2 * (precision + 2) - bits)
  if (exponent - scale) % 2 != 0 {
    scale += 1
  }
  guard bits + scale <= 126 else { return None }
  let high = binary_fast_shl_high(word, scale)
  let low = binary_fast_shl_low(word, scale)
  let root = binary_fast_isqrt(high, low)
  guard root != 0UL else { return None }
  let exact = binary_fast_mul_high(root, root) == high && root * root == low
  let sticky = if exact { 0UL } else { 1UL }
  Some(
    binary_fast_round(
      false,
      root >> 63,
      (root << 1) | sticky,
      (exponent - scale) / 2 - 1,
      precision,
    ),
  )
}

///|
/// Whether `sqrt_ctx` of the finite positive `value` can use at most two
/// words: a precision of at most 128 bits and a
/// result in the normal range of the context. Its leading bit at `top` has
/// `e_min <= top < e_max`, so rounding cannot overflow or underflow, even
/// when rounding up carries into the next binade.
fn binary_sqrt_ctx_words_ok(value : Binary, context : BinaryContext) -> Bool {
  let precision = context.precision
  if precision > binary_pair_precision_limit || !value.is_pair() {
    return false
  }
  let exponent = value.exponent2_()
  if exponent > binary_fast_exponent_limit ||
    exponent < -binary_fast_exponent_limit {
    return false
  }
  let bits = value.coefficient_bits()
  let top = binary_floor_div2(exponent + bits - 1)
  top >= context.range_e_min() && top < context.range_e_max()
}

///|
/// `sqrt_ctx` of a value for which `binary_sqrt_ctx_words_ok` holds: the root
/// of `word * 2^scale` with its exact remainder, rounded once in the
/// direction of the context.
fn binary_sqrt_ctx_words(
  value : Binary,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  match binary_small_sqrt_with(value, context.precision, context.rounding) {
    Some(result) => result
    None => binary_round_sqrt(value.coefficient_(), value.exponent2_(), context)
  }
}

///|
/// At most two words, positive finite input, normal result. Both
/// callers check the exponent and the result precision up front.
fn[R : BinaryFinishResult] binary_small_sqrt_with(
  value : Binary,
  precision : Int32,
  mode : BinaryRoundingMode,
) -> R? {
  if precision > 60 || !value.is_word() {
    return binary_pair_sqrt_with(value, precision, mode)
  }
  let word = binary_fast_word_of(value)
  let exponent = value.exponent2_()
  let bits = binary_fast_bits(word)
  // Use the smallest nonnegative shift giving an even residual exponent
  // and at least 2p - 1 bits. The radicand has at most max(65, 2p) bits,
  // so the root has between p and max(33, p) <= 60 bits.
  let minimum = Int32::max(0, 2 * precision - 1 - bits)
  let scale = minimum + ((exponent - minimum) & 1)
  let high = binary_fast_shl_high(word, scale)
  let low = binary_fast_shl_low(word, scale)
  let root = binary_fast_isqrt(high, low)
  guard root != 0UL else { return None }
  // 0 <= N - root^2 <= 2*root, so the low word alone is exact.
  let remainder = low - root * root
  let shift = (bits + scale + 1) / 2 - precision
  let retained = root >> shift
  let below = root & ((1UL << shift) - 1UL)
  let inexact = (below | remainder) != 0UL
  let increment = match mode {
    RoundTiesToEven | RoundTiesToAway =>
      if shift == 0 {
        // (root + 1/2)^2 = root^2 + root + 1/4. An integer cannot tie.
        remainder > root
      } else {
        // The input was already wider than needed. Its extra root bits
        // determine the midpoint and a positive remainder breaks a tie.
        let half = 1UL << (shift - 1)
        below > half ||
        (
          below == half &&
          (
            remainder != 0UL ||
            mode == RoundTiesToAway ||
            (retained & 1UL) == 1UL
          )
        )
      }
    RoundTowardPositive => inexact
    RoundTowardNegative | RoundTowardZero => false
  }
  let coefficient = if increment { retained + 1UL } else { retained }
  let zeros = coefficient.reinterpret_as_int64().ctz()
  Some(
    R::make(
      bin_repr_word(
        false,
        coefficient >> zeros,
        (exponent - scale) / 2 + shift + zeros,
        precision,
      ),
      inexact,
    ),
  )
}

///|
/// Directed endpoints have no use for flags or result tuples.
#inline
fn binary_fast_sqrt_endpoint(
  value : Binary,
  precision : Int32,
  mode : BinaryRoundingMode,
) -> Binary? {
  guard precision > 0 &&
    precision <= binary_pair_precision_limit &&
    !value.negative() &&
    value.is_pair() &&
    value.exponent2_() >= -binary_fast_exponent_limit &&
    value.exponent2_() <= binary_fast_exponent_limit else {
    return None
  }
  if precision == 53 &&
    value.is_word() &&
    value.word_() < binary_fast_double_limit {
    return Some(binary_sqrt53(value.word_(), value.exponent2_(), mode))
  }
  binary_small_sqrt_with(value, precision, mode)
}

///|
/// With m in [2^52, 2^53), the scaled radicand m² + residual
/// is integral. It exceeds (m+1/2)² iff residual > m and is below
/// (m-1/2)² iff residual <= -m. At a power of two the previous
/// spacing is half as large, so the lower midpoint is m-1/4.
/// Neither midpoint can tie. Both signed differences fit in 64 bits.
#inline
fn binary_sqrt53_nearest_bits(
  bits : UInt64,
  m : UInt64,
  residual : UInt64,
) -> UInt64 {
  let threshold = if m == 1UL << 52 { m >> 1 } else { m }
  let higher = (m - residual) >> 63
  let lower = (residual + threshold - 1UL) >> 63
  bits + higher - lower
}

///|
/// For L=floor(log2(a)), the input binade gives N=a*2^(104-2*floor(L/2)).
/// Split the shift at 42 so both counts are below 64. In this scale,
/// -m < N-m² <= m is the nearest test. Its middle expression fits in
/// a signed word for either adjacent candidate in the same binade.
///
/// The only possible crossing is from below a power of two P. It needs
/// 0 < P²-a < P²/2^52, impossible for P <= 2^26. At P=2^27 the input
/// is even, so a=2^54-2. Then m=2^52 and N-m² is -2m modulo 2^64.
/// The unsigned test fails, leaving the finer lower step to the caller.
#inline
fn binary_sqrt53_is_nearest(a : UInt64, m : UInt64) -> Bool {
  let n = a << 42 << (a.reinterpret_as_int64().clz() & 62)
  n - 1UL - m * (m - 1UL) < m << 1
}

///|
/// Doubling the word for an odd exponent adds no significant bits.
/// Any IEEE rounding direction gives the exact root or a neighbour.
#inline
fn binary_sqrt53(
  word : UInt64,
  exponent : Int32,
  mode : BinaryRoundingMode,
) -> Binary {
  let a = word << (exponent & 1)
  let root = a.reinterpret_as_int64().to_double().sqrt()
  binary_sqrt53_finish(a, root, exponent >> 1, mode)
}

///|
/// Round either hardware neighbour of sqrt(a), then restore the
/// separate power of two. The candidate need not be the nearest.
#inline
fn binary_sqrt53_finish(
  a : UInt64,
  root : Double,
  exponent : Int32,
  mode : BinaryRoundingMode,
) -> Binary {
  let bits = root.reinterpret_as_uint64()
  let m = (bits & 0xf_ffff_ffff_ffffUL) | (1UL << 52)
  if mode == RoundTiesToEven || mode == RoundTiesToAway {
    if binary_sqrt53_is_nearest(a, m) {
      return binary_fast_from_double(false, root, exponent)
    }
  }
  let scale = 2 * (1075 - (bits >> 52).to_int())
  // The scaled root is m+e with |e| < 1 even for directed hardware
  // rounding. The signed integer 2me+e² has magnitude at most 2m.
  let residual = (if scale >= 64 { 0UL } else { a << scale }) - m * m
  if mode == RoundTiesToEven || mode == RoundTiesToAway {
    let adjusted = binary_sqrt53_nearest_bits(bits, m, residual)
    return binary_fast_from_double(
      false,
      adjusted.reinterpret_as_double(),
      exponent,
    )
  }
  binary_directed53(false, bits, residual, exponent, mode)
}

///|
/// Coefficients up to this value are exactly representable as binary64.
let binary_fast_double_limit : UInt64 = 0x20_0000_0000_0000UL

///|
/// The result `mantissa * 2^(exponent + e)` of a positive normal binary64 `value`
/// (`mantissa * 2^e` its exact value) as a 53-bit `Binary` with an odd
/// coefficient.
#inline
fn binary_fast_from_double(
  negative : Bool,
  value : Double,
  exponent : Int32,
) -> Binary {
  let bits = value.reinterpret_as_uint64()
  let biased = ((bits >> 52) & 0x7ffUL).to_int()
  let mantissa = (bits & 0xf_ffff_ffff_ffffUL) | 0x10_0000_0000_0000UL
  let zeros = mantissa.reinterpret_as_int64().ctz()
  bin_repr_word(
    negative,
    mantissa >> zeros,
    exponent + (biased - 1075) + zeros,
    53,
  )
}

///|
/// The inputs and positive result are normal binary64 numbers. The
/// residual is the exact scaled difference modulo 2^64, with magnitude
/// less than 2^63. Its sign decides which neighbour to take. Stepping the
/// encoding also gets the finer spacing just below a power of two.
#inline
fn binary_directed53(
  negative : Bool,
  bits : UInt64,
  residual : UInt64,
  exponent : Int32,
  mode : BinaryRoundingMode,
) -> Binary {
  let up = match mode {
    RoundTowardPositive => !negative
    RoundTowardNegative => negative
    _ => false
  }
  // Both signs fit a signed word. The high bit of -residual is
  // one exactly when the approximation is low, even at an exact root.
  let adjusted = if up {
    bits + ((0UL - residual) >> 63)
  } else {
    bits - (residual >> 63)
  }
  binary_fast_from_double(negative, adjusted.reinterpret_as_double(), exponent)
}

///|
#inline
fn binary_div53_ok(left : Binary, right : Binary) -> Bool {
  left.is_word() &&
  right.is_word() &&
  (left.word_() | right.word_()) < binary_fast_double_limit &&
  binary_coeff_fast_scalars_ok(53, left.exponent2_(), right.exponent2_())
}

///|
/// A power of two P > x/y satisfies P*y >= x+1 for P >= 1, or
/// x/P <= y-1 for P < 1. Since x,y < 2^53, x/y <= P*(1-2^-53)
/// in both cases. Thus rounding up stops at or below the predecessor
/// of P. The candidate's own spacing gives the half step y/2.
/// A dyadic quotient is exact at 53 bits, so a midpoint is impossible.
#inline
fn binary_div53_nearest_bits(
  bits : UInt64,
  y : UInt64,
  residual : UInt64,
) -> UInt64 {
  let half = y >> 1
  let higher = (half - residual) >> 63
  let lower = (half + residual) >> 63
  bits + higher - lower
}

///|
/// At 53 bits both integer inputs are exact in binary64. For the
/// quotient m*2^-s in any IEEE rounding direction, |x*2^s - y*m| < y.
/// The low word recovers the full signed residual.
#inline
fn binary_div53(
  left : Binary,
  right : Binary,
  mode : BinaryRoundingMode,
) -> Binary {
  let x = left.word_()
  let y = right.word_()
  let quotient = x.reinterpret_as_int64().to_double() /
    y.reinterpret_as_int64().to_double()
  let exponent = left.exponent2_() - right.exponent2_()
  let negative = left.negative() != right.negative()
  let bits = quotient.reinterpret_as_uint64()
  let m = (bits & 0xf_ffff_ffff_ffffUL) | (1UL << 52)
  let shift = 1075 - (bits >> 52).to_int()
  let residual = (if shift >= 64 { 0UL } else { x << shift }) - y * m
  if mode == RoundTiesToEven {
    let adjusted = binary_div53_nearest_bits(bits, y, residual)
    return binary_fast_from_double(
      negative,
      adjusted.reinterpret_as_double(),
      exponent,
    )
  }
  binary_directed53(negative, bits, residual, exponent, mode)
}

///|
fn binary_fast_div(left : Binary, right : Binary) -> Binary? {
  if Int32::max(left.precision_(), right.precision_()) == 53 &&
    binary_div53_ok(left, right) {
    Some(binary_div53(left, right, RoundTiesToEven))
  } else {
    binary_fast_div_words(left, right)
  }
}

///|
/// At precision 53, correct the binary64 root with its exact integer
/// residual, independently of the host rounding direction.
fn binary_fast_sqrt(value : Binary) -> Binary? {
  if value.0 is Fin64(negative=false, word~, exponent2~, precision=53) &&
    word != 0UL &&
    word < binary_fast_double_limit &&
    exponent2 <= binary_fast_exponent_limit &&
    exponent2 >= -binary_fast_exponent_limit {
    return Some(binary_sqrt53(word, exponent2, RoundTiesToEven))
  }
  if value.precision_() > 60 &&
    value.precision_() <= binary_pair_precision_limit &&
    !value.negative() &&
    value.is_pair() &&
    value.exponent2_() <= binary_fast_exponent_limit &&
    value.exponent2_() >= -binary_fast_exponent_limit {
    return binary_pair_sqrt_with(value, value.precision_(), RoundTiesToEven)
  }
  binary_fast_sqrt_words(value)
}
