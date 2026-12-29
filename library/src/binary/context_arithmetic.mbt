///|
let binary_int_min : Int32 = -2147483648

///|
let binary_int_max : Int32 = 2147483647

///|
/// At this destination width, checking a one-word coefficient before
/// scaling pays off for exact roots and quotients. See the binary
/// performance notes for measurements including inexact controls.
let binary_compact_exact_min_precision : Int32 = 65536

///|
fn binary_add_sat(left : Int32, right : Int32) -> Int32 {
  let value = left.to_int64() + right.to_int64()
  if value > 2147483647L {
    binary_int_max
  } else if value < -2147483648L {
    binary_int_min
  } else {
    value.to_int()
  }
}

///|
fn binary_sub_sat(left : Int32, right : Int32) -> Int32 {
  let value = left.to_int64() - right.to_int64()
  if value > 2147483647L {
    binary_int_max
  } else if value < -2147483648L {
    binary_int_min
  } else {
    value.to_int()
  }
}

///|
fn binary_mul_sat(left : Int32, right : Int32) -> Int32 {
  let value = left.to_int64() * right.to_int64()
  if value > 2147483647L {
    binary_int_max
  } else if value < -2147483648L {
    binary_int_min
  } else {
    value.to_int()
  }
}

///|
fn binary_mul_int_uint_sat(left : Int32, right : UInt32) -> Int32 {
  let value = left.to_int64() * right.to_uint64().reinterpret_as_int64()
  if value > 2147483647L {
    binary_int_max
  } else if value < -2147483648L {
    binary_int_min
  } else {
    value.to_int()
  }
}

///|
fn binary_abs_uint(value : Int32) -> UInt32 {
  if value < 0 {
    (-(value + 1)).reinterpret_as_uint() + 1U
  } else {
    value.reinterpret_as_uint()
  }
}

///|
fn binary_floor_div2(value : Int32) -> Int32 {
  if value >= 0 {
    value / 2
  } else {
    -(-(value + 1) / 2) - 1
  }
}

///|
fn binary_exact_top(magnitude : Coeff, exponent2 : Int32) -> Int32 {
  binary_add_sat(magnitude.bit_length() - 1, exponent2)
}

///|
fn binary_apply_round_bits(
  retained : Coeff,
  round_bit : Bool,
  sticky : Bool,
  negative : Bool,
  mode : BinaryRoundingMode,
) -> Coeff {
  let inexact = round_bit || sticky
  let increment = match mode {
    RoundTiesToEven => round_bit && (sticky || retained.test_bit(0))
    RoundTiesToAway => round_bit
    RoundTowardZero => false
    RoundTowardPositive => !negative && inexact
    RoundTowardNegative => negative && inexact
  }
  if increment {
    retained.add(Coeff::one())
  } else {
    retained
  }
}

///|
fn binary_split_quotient(
  numerator : Coeff,
  denominator : Coeff,
) -> (Coeff, Bool, Bool) {
  let (quotient, remainder) = bin_coeff_short_div_rem(numerator, denominator)
  if remainder.is_zero() {
    return (quotient, false, false)
  }
  let half_comparison = remainder.shift_left(1).compare(denominator)
  (quotient, half_comparison >= 0, half_comparison != 0)
}

///|
fn binary_split_shift(magnitude : Coeff, shift : Int32) -> (Coeff, Bool, Bool) {
  if shift <= 0 {
    return (magnitude, false, false)
  }
  if magnitude.is_zero() {
    return (magnitude, false, false)
  }
  let quotient = magnitude.shift_right(shift)
  let trailing_zeros = magnitude.ctz()
  if trailing_zeros >= shift {
    (quotient, false, false)
  } else {
    let round_bit = magnitude.test_bit(shift - 1)
    (quotient, round_bit, trailing_zeros < shift - 1)
  }
}

///|
fn binary_compare_shifted(
  left : Coeff,
  left_shift : Int32,
  right : Coeff,
  right_shift : Int32,
) -> Int32 {
  if left.is_zero() || right.is_zero() {
    return left.compare(right)
  }
  let left_top = left.bit_length().to_int64() + left_shift.to_int64()
  let right_top = right.bit_length().to_int64() + right_shift.to_int64()
  if left_top != right_top {
    return if left_top < right_top { -1 } else { 1 }
  }
  // Equal top positions bound the shift difference by the difference of
  // the coefficient lengths, even when the shifts themselves have opposite signs.
  if left_shift > right_shift {
    binary_compare_aligned(left, left_shift - right_shift, right)
  } else if right_shift > left_shift {
    -binary_compare_aligned(right, right_shift - left_shift, left)
  } else {
    left.compare(right)
  }
}

///|
fn binary_split_scaled_quotient(
  numerator : Coeff,
  denominator : Coeff,
  scale : Int32,
) -> (Coeff, Bool, Bool) {
  if scale >= 0 {
    return binary_split_quotient(numerator.shift_left(scale), denominator)
  }
  if scale == binary_int_min {
    return (Coeff::zero(), false, true)
  }
  let denominator_shift = -scale
  if binary_compare_shifted(numerator, 0, denominator, denominator_shift) < 0 {
    let half_comparison = binary_compare_shifted(
      numerator, 1, denominator, denominator_shift,
    )
    return (Coeff::zero(), half_comparison >= 0, half_comparison != 0)
  }
  binary_split_quotient(numerator, denominator.shift_left(denominator_shift))
}

///|
fn binary_overflow_to_infinity(
  negative : Bool,
  mode : BinaryRoundingMode,
) -> Bool {
  match mode {
    RoundTiesToEven | RoundTiesToAway => true
    RoundTowardZero => false
    RoundTowardPositive => !negative
    RoundTowardNegative => negative
  }
}

///|
fn binary_max_finite(negative : Bool, context : BinaryContext) -> Binary {
  let e_max = context.range_e_max()
  let magnitude = Coeff::one()
    .shift_left(context.precision)
    .sub_checked(Coeff::one())
    .unwrap()
  finite_from_parts(
    negative,
    magnitude,
    binary_sub_sat(e_max, context.precision - 1),
    context.precision,
  )
}

///|
fn binary_overflow_result(
  negative : Bool,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  let value = if binary_overflow_to_infinity(negative, context.rounding) {
    Binary::inf_raw(
      if negative {
        Sign::Negative
      } else {
        Sign::Positive
      },
      precision=context.precision,
    )
  } else {
    binary_max_finite(negative, context)
  }
  (value, binary_overflow_flags())
}

///|
fn binary_tiny_nonzero_result(
  negative : Bool,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  let rounds_away = match context.rounding {
    RoundTowardPositive => !negative
    RoundTowardNegative => negative
    RoundTiesToEven | RoundTiesToAway | RoundTowardZero => false
  }
  let value = if rounds_away {
    let exponent2 = binary_sub_sat(context.range_e_min(), context.precision - 1)
    finite_from_parts(negative, Coeff::one(), exponent2, context.precision)
  } else {
    finite_from_parts(negative, Coeff::zero(), 0, context.precision)
  }
  (value, binary_inexact_flags(true))
}

///|
/// The finite value `magnitude * 2^exponent2` known to fit `precision` bits and
/// to lie inside the implementation range (checked by the caller): stores it in
/// normal form (odd coefficient) without the general normalization chain.
fn binary_finite_in_range(
  negative : Bool,
  magnitude : Coeff,
  exponent2 : Int32,
  precision : Int32,
) -> Binary {
  if magnitude.is_odd() {
    finite_normalized(negative, magnitude, exponent2, precision)
  } else {
    let strip = magnitude.ctz()
    finite_normalized(
      negative,
      magnitude.shift_right(strip),
      binary_add_sat(exponent2, strip),
      precision,
    )
  }
}

///|
/// Finishes a rounded result whose top bit `rounded_top` is already known.
fn binary_finalize_known_top(
  negative : Bool,
  magnitude : Coeff,
  exponent2 : Int32,
  inexact : Bool,
  exact_top : Int32,
  unbounded_rounded_top : Int32,
  rounded_top : Int32,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  if !magnitude.is_zero() && rounded_top > context.range_e_max() {
    return binary_overflow_result(negative, context)
  }
  let value = if magnitude.is_zero() {
    finite_from_parts(negative, magnitude, exponent2, context.precision)
  } else {
    binary_finite_in_range(negative, magnitude, exponent2, context.precision)
  }
  if !inexact {
    return (value, BinaryFlags::new())
  }
  let e_min = context.range_e_min()
  let tiny = match context.tininess {
    BeforeRounding => exact_top < e_min
    AfterRounding => unbounded_rounded_top < e_min
  }
  (value, binary_inexact_flags(tiny))
}

///|
fn binary_finalize_rounded(
  negative : Bool,
  magnitude : Coeff,
  exponent2 : Int32,
  inexact : Bool,
  exact_top : Int32,
  unbounded_rounded_top : Int32,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  let rounded_top = if magnitude.is_zero() {
    exact_top
  } else {
    binary_exact_top(magnitude, exponent2)
  }
  binary_finalize_known_top(
    negative, magnitude, exponent2, inexact, exact_top, unbounded_rounded_top, rounded_top,
    context,
  )
}

///|
fn binary_round_pack(
  negative : Bool,
  retained : Coeff,
  round_bit : Bool,
  sticky : Bool,
  exponent2 : Int32,
  exact_top : Int32,
  unbounded_rounded_top : Int32,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  binary_finalize_rounded(
    negative,
    binary_apply_round_bits(
      retained,
      round_bit,
      sticky,
      negative,
      context.rounding,
    ),
    exponent2,
    round_bit || sticky,
    exact_top,
    unbounded_rounded_top,
    context,
  )
}

///|
fn binary_round_dyadic(
  negative : Bool,
  magnitude : Coeff,
  exponent2 : Int32,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  if magnitude.is_zero() {
    return (
      finite_from_parts(negative, Coeff::zero(), 0, context.precision),
      BinaryFlags::new(),
    )
  }
  let bits = magnitude.bit_length()
  let exact_top = binary_add_sat(bits - 1, exponent2)
  // A value of at most `precision` bits whose top bit lies in the range is
  // exactly representable (also in a bounded context): no rounding, no flags.
  if bits <= context.precision &&
    exact_top >= context.range_e_min() &&
    exact_top <= context.range_e_max() {
    return (
      binary_finite_in_range(negative, magnitude, exponent2, context.precision),
      BinaryFlags::new(),
    )
  }
  // Strictly below half the smallest quantum, the sign and rounding
  // direction decide the result. The distance to the grid can exceed
  // Int32 even when the exponent itself is representable.
  if exact_top < binary_sub_sat(context.range_e_min(), context.precision) {
    return binary_tiny_nonzero_result(negative, context)
  }
  let precision_shift = Int32::max(0, bits - context.precision)
  let range_shift = Int32::max(
    0,
    binary_sub_sat(
      binary_sub_sat(context.range_e_min(), context.precision - 1),
      exponent2,
    ),
  )
  let (precision_retained, precision_guard, precision_sticky) = binary_split_shift(
    magnitude, precision_shift,
  )
  let precision_rounded = binary_apply_round_bits(
    precision_retained,
    precision_guard,
    precision_sticky,
    negative,
    context.rounding,
  )
  let unbounded_rounded_top = binary_exact_top(
    precision_rounded,
    binary_add_sat(exponent2, precision_shift),
  )
  if range_shift <= precision_shift {
    // The precision rounding is the final rounding: round once.
    return binary_finalize_known_top(
      negative,
      precision_rounded,
      binary_add_sat(exponent2, precision_shift),
      precision_guard || precision_sticky,
      exact_top,
      unbounded_rounded_top,
      unbounded_rounded_top,
      context,
    )
  }
  let (retained, round_bit, sticky) = binary_split_shift(magnitude, range_shift)
  binary_round_pack(
    negative,
    retained,
    round_bit,
    sticky,
    binary_add_sat(exponent2, range_shift),
    exact_top,
    unbounded_rounded_top,
    context,
  )
}

///|
fn binary_floor_log2_ratio(numerator : Coeff, denominator : Coeff) -> Int32 {
  let candidate = numerator.bit_length() - denominator.bit_length()
  if candidate >= 0 {
    if numerator.compare(denominator.shift_left(candidate)) < 0 {
      candidate - 1
    } else {
      candidate
    }
  } else if numerator.shift_left(-candidate).compare(denominator) < 0 {
    candidate - 1
  } else {
    candidate
  }
}

///|
fn binary_target_exponent(exact_top : Int32, context : BinaryContext) -> Int32 {
  let normal = binary_sub_sat(exact_top, context.precision - 1)
  Int32::max(
    normal,
    binary_sub_sat(context.range_e_min(), context.precision - 1),
  )
}

///|
fn binary_round_rational(
  negative : Bool,
  numerator : Coeff,
  denominator : Coeff,
  exponent2 : Int32,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  // With one-word operands and a much wider destination, try the
  // unscaled division first. A zero remainder proves the exact dyadic
  // quotient. Below this crossover the extra division costs too much
  // on inexact inputs.
  if context.precision >= binary_compact_exact_min_precision &&
    numerator.compare(denominator) >= 0 &&
    numerator.bit_length() <= 64 {
    let (quotient, remainder) = numerator.div_rem_checked(denominator).unwrap()
    if remainder.is_zero() {
      return binary_round_dyadic(negative, quotient, exponent2, context)
    }
  }
  let exact_top = binary_add_sat(
    binary_floor_log2_ratio(numerator, denominator),
    exponent2,
  )
  if exact_top > context.range_e_max() {
    return binary_overflow_result(negative, context)
  }
  if exact_top < binary_sub_sat(context.range_e_min(), context.precision) {
    return binary_tiny_nonzero_result(negative, context)
  }
  let target_exponent = binary_target_exponent(exact_top, context)
  let scale = binary_sub_sat(exponent2, target_exponent)
  let (retained, round_bit, sticky) = binary_split_scaled_quotient(
    numerator, denominator, scale,
  )
  // Rounding at precision p can raise the leading exponent by at most
  // one. Only the binade below the smallest normal can cross its boundary.
  let tininess_top = if exact_top == context.range_e_min() - 1 &&
    context.tininess == AfterRounding &&
    (round_bit || sticky) {
    let finer = binary_sub_sat(target_exponent, 1)
    let (whole, guard_bit, tail) = binary_split_scaled_quotient(
      numerator,
      denominator,
      binary_sub_sat(exponent2, finer),
    )
    let rounded = binary_apply_round_bits(
      whole,
      guard_bit,
      tail,
      negative,
      context.rounding,
    )
    binary_exact_top(rounded, finer)
  } else {
    exact_top
  }
  binary_round_pack(
    negative, retained, round_bit, sticky, target_exponent, exact_top, tininess_top,
    context,
  )
}

///|
fn binary_sqrt_split(magnitude : Coeff, scale : Int32) -> (Coeff, Bool, Int32) {
  if scale >= 0 {
    // `root` and `remainder` are those of `N = magnitude * 2^scale`:
    // `N = root^2 + remainder`, `0 <= remainder <= 2 root`. The comparison of
    // `sqrt(N)` with the midpoint `root + 1/2` is made at that scale, on the
    // remainder: `sqrt(N) > root + 1/2` iff `N > root^2 + root + 1/4` iff
    // `remainder > root` (the integers `N - root^2` and `root` against the
    // non-integer `root + 1/4`). `sqrt(N) = root + 1/2` is impossible,
    // because it would need `N = root^2 + root + 1/4`, which is not an
    // integer; so there is no tie to round, and the three outcomes (exact
    // when `remainder = 0`, below the midpoint, above it) are complete.
    let (root, remainder) = binary_sqrt_rem_scaled(magnitude, scale)
    (
      root,
      remainder.is_zero(),
      if remainder.compare(root) > 0 {
        1
      } else {
        -1
      },
    )
  } else if scale == binary_int_min {
    (Coeff::zero(), false, -1)
  } else {
    let denominator_shift = -scale
    let (root, _) = bin_coeff_sqrt_rem_kernel(
      magnitude.shift_right(denominator_shift),
    )
    let root_square = root.square()
    let exact = !root.is_zero() &&
      binary_compare_shifted(root_square, denominator_shift, magnitude, 0) == 0
    let midpoint = root.shift_left(1).add(Coeff::one()).square()
    (
      root,
      exact,
      binary_compare_shifted(magnitude, 2, midpoint, denominator_shift),
    )
  }
}

///|
fn binary_sqrt_round_bits(
  exact : Bool,
  midpoint_comparison : Int32,
) -> (Bool, Bool) {
  if exact {
    (false, false)
  } else if midpoint_comparison == 0 {
    (true, false)
  } else if midpoint_comparison > 0 {
    (true, true)
  } else {
    (false, true)
  }
}

///|
fn binary_round_sqrt(
  magnitude : Coeff,
  exponent2 : Int32,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  // A compact perfect square needs no 2p-bit radicand. The exponent
  // must be even because the stored coefficient is odd.
  if context.precision >= binary_compact_exact_min_precision &&
    exponent2 % 2 == 0 &&
    magnitude.bit_length() <= 64 &&
    binary_exact_nth_root_coefficient(magnitude, 2) is Some(root) {
    return binary_round_dyadic(false, root, exponent2 / 2, context)
  }
  let exact_top = binary_floor_div2(binary_exact_top(magnitude, exponent2))
  if exact_top > context.range_e_max() {
    return binary_overflow_result(false, context)
  }
  if exact_top < binary_sub_sat(context.range_e_min(), context.precision) {
    return binary_tiny_nonzero_result(false, context)
  }
  let target_exponent = binary_target_exponent(exact_top, context)
  let scale = binary_sub_sat(exponent2, binary_mul_sat(2, target_exponent))
  let (floor_root, exact, midpoint_comparison) = binary_sqrt_split(
    magnitude, scale,
  )
  let (round_bit, sticky) = binary_sqrt_round_bits(exact, midpoint_comparison)
  // As for division, the finer grid only affects after-rounding
  // tininess immediately below the normal boundary.
  let tininess_top = if exact_top == context.range_e_min() - 1 &&
    context.tininess == AfterRounding &&
    (round_bit || sticky) {
    let finer = binary_sub_sat(target_exponent, 1)
    let (whole, is_exact, midpoint) = binary_sqrt_split(
      magnitude,
      binary_sub_sat(exponent2, binary_mul_sat(2, finer)),
    )
    let (guard_bit, tail) = binary_sqrt_round_bits(is_exact, midpoint)
    let rounded = binary_apply_round_bits(
      whole,
      guard_bit,
      tail,
      false,
      context.rounding,
    )
    binary_exact_top(rounded, finer)
  } else {
    exact_top
  }
  binary_round_pack(
    false, floor_root, round_bit, sticky, target_exponent, exact_top, tininess_top,
    context,
  )
}

///|
fn binary_quiet_nan(value : Binary, precision : Int32) -> Binary {
  binary_convert_nan(value.negative(), false, value.payload_(), precision)
}

///|
fn binary_nan_pair(
  left : Binary,
  right : Binary,
  precision : Int32,
) -> (Binary, BinaryFlags)? {
  if left.class() == FpClass::NaN || right.class() == FpClass::NaN {
    Some(binary_nan_result(left, right, precision))
  } else {
    None
  }
}

///|
fn binary_nan_result(
  left : Binary,
  right : Binary,
  precision : Int32,
) -> (Binary, BinaryFlags) {
  let source = if left.class() == FpClass::NaN { left } else { right }
  let invalid = left.is_signaling_nan() || right.is_signaling_nan()
  (
    binary_quiet_nan(source, precision),
    if invalid {
      binary_invalid_flags()
    } else {
      BinaryFlags::new()
    },
  )
}

///|
fn binary_exact_sum_zero_sign(
  left : Binary,
  right : Binary,
  mode : BinaryRoundingMode,
) -> Bool {
  if left.is_zero() && right.is_zero() && left.negative() == right.negative() {
    left.negative()
  } else {
    mode == BinaryRoundingMode::RoundTowardNegative
  }
}

///|
fn binary_add_far_exponents(
  left : Binary,
  right : Binary,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  let left_top = left.exact_top()
  let right_top = right.exact_top()
  let (high, low) = if left_top >= right_top {
    (left, right)
  } else {
    (right, left)
  }
  if high.is_zero() {
    return binary_round_dyadic(
      low.negative(),
      low.coefficient_(),
      low.exponent2_(),
      context,
    )
  }
  if low.is_zero() {
    return binary_round_dyadic(
      high.negative(),
      high.coefficient_(),
      high.exponent2_(),
      context,
    )
  }
  let compression_shift = binary_add_sat(context.precision, 3)
  let high_magnitude = high.coefficient_().shift_left(compression_shift)
  let relative_shift = low.exponent2_().to_int64() -
    high.exponent2_().to_int64() +
    compression_shift.to_int64()
  let (low_prefix, low_discarded) = if relative_shift > 2147483647L {
    (Coeff::zero(), true)
  } else if relative_shift >= 0L {
    (low.coefficient_().shift_left(relative_shift.to_int()), false)
  } else if relative_shift < -2147483647L {
    (Coeff::zero(), true)
  } else {
    let (prefix, round_bit, sticky) = binary_split_shift(
      low.coefficient_(),
      (-relative_shift).to_int(),
    )
    (prefix, round_bit || sticky)
  }
  let (magnitude, extra_shift) = if high.negative() == low.negative() {
    let integral = high_magnitude.add(low_prefix)
    if low_discarded {
      (integral.shift_left(1).add(Coeff::one()), 1)
    } else {
      (integral, 0)
    }
  } else {
    let integral = high_magnitude.sub_checked(low_prefix).unwrap()
    if low_discarded {
      (
        integral
        .sub_checked(Coeff::one())
        .unwrap()
        .shift_left(1)
        .add(Coeff::one()),
        1,
      )
    } else {
      (integral, 0)
    }
  }
  binary_round_dyadic(
    high.negative(),
    magnitude,
    binary_sub_sat(
      binary_sub_sat(high.exponent2_(), compression_shift),
      extra_shift,
    ),
    context,
  )
}

///|
/// Rounds a value into `context`, as the conversion of a wider value to a narrower
/// format. A finite value is rounded with the overflow,
/// subnormal and tininess rules of the context and carries the context precision;
/// an infinity is kept; a signaling NaN becomes quiet with `invalid_operation`.
/// Returns the value and the flags.
pub fn Binary::apply_ctx(
  self : Binary,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  match self.class() {
    FpClass::NaN =>
      (
        binary_quiet_nan(self, context.precision),
        if self.signaling() {
          binary_invalid_flags()
        } else {
          BinaryFlags::new()
        },
      )
    FpClass::Infinity =>
      (
        Binary::inf_raw(
          if self.negative() {
            Sign::Negative
          } else {
            Sign::Positive
          },
          precision=context.precision,
        ),
        BinaryFlags::new(),
      )
    FpClass::Finite =>
      binary_round_dyadic(
        self.negative(),
        self.coefficient_(),
        self.exponent2_(),
        context,
      )
  }
}

///|
/// The finite pair of `add_ctx`: the exact sum as `Coeff`s, rounded once by
/// `binary_round_dyadic` (the general route; the word route of
/// `bin_finish_ctx_nonjs.mbt` takes the pairs of one-word operands first).
fn Binary::add_ctx_general(
  self : Binary,
  other : Binary,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  let self_top = self.exact_top()
  let other_top = other.exact_top()
  let top_gap = self_top.to_int64() - other_top.to_int64()
  let far_threshold = binary_add_sat(context.precision, 3).to_int64()
  if top_gap > far_threshold || top_gap < -far_threshold {
    return match binary_ctx_add_coeff(self, other, false, context, far=true) {
      Some(result) => result
      None => binary_add_far_exponents(self, other, context)
    }
  }
  let self_exponent = self.exponent2_()
  let other_exponent = other.exponent2_()
  let target = Int32::min(self_exponent, other_exponent)
  let left = self
    .coefficient_()
    .shift_left(binary_sub_sat(self_exponent, target))
  let right = other
    .coefficient_()
    .shift_left(binary_sub_sat(other_exponent, target))
  if self.negative() == other.negative() {
    let (sum, normalization_shift) = bin_coeff_add_normalized_odd(left, right)
    binary_round_dyadic(
      self.negative(),
      sum,
      binary_add_sat(target, normalization_shift),
      context,
    )
  } else {
    let comparison = left.compare(right)
    if comparison == 0 {
      (
        finite_from_parts(
          binary_exact_sum_zero_sign(self, other, context.rounding),
          Coeff::zero(),
          0,
          context.precision,
        ),
        BinaryFlags::new(),
      )
    } else if comparison > 0 {
      let (difference, normalization_shift) = bin_coeff_sub_normalized_odd(
        left, right,
      )
      binary_round_dyadic(
        self.negative(),
        difference,
        binary_add_sat(target, normalization_shift),
        context,
      )
    } else {
      let (difference, normalization_shift) = bin_coeff_sub_normalized_odd(
        right, left,
      )
      binary_round_dyadic(
        other.negative(),
        difference,
        binary_add_sat(target, normalization_shift),
        context,
      )
    }
  }
}

///|
/// Both operands are finite. Subtraction flips the sign on each fast
/// route and materializes the negation only if all three decline.
#inline
fn Binary::add_finite_ctx(
  self : Binary,
  other : Binary,
  flip : Bool,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  match binary_ctx_add_words(self, other, flip, context) {
    Some(result) => result
    None => {
      if binary_ctx_add_pair(self, other, flip, context) is Some(result) {
        return result
      }
      if binary_ctx_add_coeff(self, other, flip, context) is Some(result) {
        return result
      }
      self.add_ctx_general(if flip { other.neg() } else { other }, context)
    }
  }
}

///|
/// Adds `self` and `other` and rounds the exact sum once under `context`. Returns
/// the value, carrying the context precision, and the flags this operation raised.
/// `inf + (-inf)` gives a quiet NaN with `invalid_operation`. An exact zero sum of
/// operands with opposite signs is `+0`, or `-0` under `RoundTowardNegative`
/// (IEEE 754-2019 6.3). A NaN operand propagates quieted, with
/// `invalid_operation` if it is signaling.
///
/// ```mbt check
/// test {
///   let ctx = @binary.BinaryContext::binary32()
///   let (sum, flags) = @binary.Binary::one().add_ctx(
///     @binary.Binary::from_int(2),
///     ctx,
///   )
///   inspect(sum.to_shortest_string_ctx(ctx).0, content="3")
///   inspect(flags.inexact(), content="false")
/// }
/// ```
pub fn Binary::add_ctx(
  self : Binary,
  other : Binary,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  match (self.class(), other.class()) {
    (FpClass::Finite, FpClass::Finite) =>
      self.add_finite_ctx(other, false, context)
    (FpClass::NaN, _) | (_, FpClass::NaN) =>
      binary_nan_result(self, other, context.precision)
    (FpClass::Infinity, FpClass::Infinity) if self.negative() !=
      other.negative() => binary_invalid_value(context)
    (FpClass::Infinity, _) =>
      (bin_repr_inf(self.negative(), context.precision), BinaryFlags::new())
    (_, FpClass::Infinity) =>
      (bin_repr_inf(other.negative(), context.precision), BinaryFlags::new())
  }
}

///|
/// Subtracts `other` from `self` and rounds the exact difference once under
/// `context`. Returns the value, carrying the context precision, and the flags this
/// operation raised. `inf - inf` of equal signs gives a quiet NaN with
/// `invalid_operation`; the sign rules for an exact zero result are those of
/// `add_ctx` applied to `self + (-other)`.
pub fn Binary::sub_ctx(
  self : Binary,
  other : Binary,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  match (self.class(), other.class()) {
    (FpClass::Finite, FpClass::Finite) =>
      self.add_finite_ctx(other, true, context)
    _ => self.add_ctx(other.neg(), context)
  }
}

///|
/// Round a sum or difference once in the default exponent range.
/// The interval package consumes the value only. The contextual route
/// supplies the usual sign for an exact zero and handles special values.
#internal(internal, "directed endpoint arithmetic for the interval package")
pub fn Binary::add_endpoint(
  self : Binary,
  other : Binary,
  precision : Int32,
  mode : BinaryRoundingMode,
  subtract~ : Bool,
) -> Binary {
  if precision == max_precision(self, other) &&
    binary_fast_endpoint(self, other, subtract, precision, mode) is Some(value) {
    return value
  }
  binary_sum_endpoint_fallback(self, other, precision, mode, subtract)
}

///|
/// Keep creation of a full context and flags out of the value-only
/// path. The context also handles a copied or negated infinity.
#inline(never)
fn binary_sum_endpoint_fallback(
  self : Binary,
  other : Binary,
  precision : Int32,
  mode : BinaryRoundingMode,
  subtract : Bool,
) -> Binary {
  let context = BinaryContext::new(precision~, rounding=mode)
  if subtract {
    self.sub_ctx(other, context).0
  } else {
    self.add_ctx(other, context).0
  }
}

///|
/// The default-range product rounded once to the requested endpoint.
/// The interval package only needs the value. Preserve the contextual
/// handling of zero, special values and products near the range limits.
#internal(internal, "directed endpoint arithmetic for the interval package")
pub fn Binary::mul_endpoint(
  self : Binary,
  other : Binary,
  precision : Int32,
  mode : BinaryRoundingMode,
) -> Binary {
  if precision == max_precision(self, other) &&
    binary_fast_mul_endpoint(self, other, precision, mode) is Some(value) {
    return value
  }
  self.mul_ctx(other, BinaryContext::new(precision~, rounding=mode)).0
}

///|
/// The quotient rounded once in the default exponent range. Preserve the
/// contextual treatment of zero, special values and exponent limits.
#internal(internal, "directed endpoint arithmetic for the interval package")
pub fn Binary::div_endpoint(
  self : Binary,
  other : Binary,
  precision : Int32,
  mode : BinaryRoundingMode,
) -> Binary {
  if precision == max_precision(self, other) &&
    binary_fast_div_endpoint(self, other, precision, mode) is Some(value) {
    return value
  }
  self.div_ctx(other, BinaryContext::new(precision~, rounding=mode)).0
}

///|
/// The square root rounded once in the default exponent range. Special
/// values and out-of-range inputs follow the contextual operation.
#internal(internal, "directed endpoint arithmetic for the interval package")
pub fn Binary::sqrt_endpoint(
  self : Binary,
  precision : Int32,
  mode : BinaryRoundingMode,
) -> Binary {
  if binary_fast_sqrt_endpoint(self, precision, mode) is Some(value) {
    return value
  }
  self.sqrt_ctx(BinaryContext::new(precision~, rounding=mode)).0
}

///|
/// The finite pair of `mul_ctx`: the exact product as a `Coeff`, rounded once by
/// `binary_round_dyadic` (the general route; the word route of
/// `bin_finish_ctx_nonjs.mbt` takes the pairs of one-word operands first).
fn Binary::mul_ctx_general(
  self : Binary,
  other : Binary,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  binary_round_dyadic(
    self.negative() != other.negative(),
    self.coefficient_().mul(other.coefficient_()),
    binary_add_sat(self.exponent2_(), other.exponent2_()),
    context,
  )
}

///|
/// Multiplies `self` by `other` and rounds the exact product once under `context`.
/// Returns the value, carrying the context precision, and the flags this operation
/// raised. `0 * inf` gives a quiet NaN with `invalid_operation`.
pub fn Binary::mul_ctx(
  self : Binary,
  other : Binary,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  // The word route already checks for two finite nonzero operands.
  match binary_ctx_mul_words(self, other, context) {
    Some(result) => result
    None => self.mul_ctx_fallback(other, context)
  }
}

///|
fn Binary::mul_ctx_fallback(
  self : Binary,
  other : Binary,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  let negative = self.negative() != other.negative()
  match (self.class(), other.class()) {
    (FpClass::Finite, FpClass::Finite) => {
      if binary_ctx_mul_pair(self, other, context) is Some(result) {
        return result
      }
      if binary_ctx_mul_coeff(self, other, context) is Some(result) {
        return result
      }
      self.mul_ctx_general(other, context)
    }
    (FpClass::NaN, _) | (_, FpClass::NaN) =>
      binary_nan_result(self, other, context.precision)
    _ => {
      if self.is_zero() || other.is_zero() {
        return binary_invalid_value(context)
      }
      (bin_repr_inf(negative, context.precision), BinaryFlags::new())
    }
  }
}

///|
/// General route for two finite non-zero operands of `div_ctx`.
fn Binary::div_ctx_general(
  self : Binary,
  other : Binary,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  let negative = self.negative() != other.negative()
  let exponent = binary_sub_sat(self.exponent2_(), other.exponent2_())
  let denominator = other.coefficient_()
  // Dividing by a signed power of two only changes sign and exponent.
  // Keep the numerator compact instead of padding it out to the target
  // precision and then stripping the zero bits again.
  if denominator.compare(Coeff::one()) == 0 {
    binary_round_dyadic(negative, self.coefficient_(), exponent, context)
  } else {
    binary_round_rational(
      negative,
      self.coefficient_(),
      denominator,
      exponent,
      context,
    )
  }
}

///|
/// Divides `self` by `other` and rounds the exact quotient once under `context`.
/// Returns the value, carrying the context precision, and the flags this operation
/// raised. `0 / 0` and `inf / inf` give a quiet NaN with `invalid_operation`; a
/// nonzero finite number divided by zero gives a signed infinity with
/// `division_by_zero`.
pub fn Binary::div_ctx(
  self : Binary,
  other : Binary,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  let negative = self.negative() != other.negative()
  match (self.class(), other.class()) {
    (FpClass::Finite, FpClass::Finite) => {
      if other.is_zero() {
        if self.is_zero() {
          return binary_invalid_value(context)
        }
        return (
          bin_repr_inf(negative, context.precision),
          binary_division_by_zero_flags(),
        )
      }
      if self.is_zero() {
        return (finite_zero(negative, context.precision), BinaryFlags::new())
      }
      match binary_ctx_div_words(self, other, context) {
        Some(result) => result
        None => {
          if binary_ctx_div_pair(self, other, context) is Some(result) {
            return result
          }
          if binary_ctx_div_coeff(self, other, context) is Some(result) {
            return result
          }
          self.div_ctx_general(other, context)
        }
      }
    }
    (FpClass::NaN, _) | (_, FpClass::NaN) =>
      binary_nan_result(self, other, context.precision)
    (FpClass::Infinity, FpClass::Infinity) => binary_invalid_value(context)
    (FpClass::Infinity, _) =>
      (bin_repr_inf(negative, context.precision), BinaryFlags::new())
    (_, FpClass::Infinity) =>
      (finite_zero(negative, context.precision), BinaryFlags::new())
  }
}

///|
/// Computes the square root of `self`, correctly rounded under `context`.
/// `sqrt(+-0)` is `+-0`, `sqrt(+inf)` is `+inf`, and a negative
/// nonzero argument, `-inf` included, gives a quiet NaN with `invalid_operation`.
/// Returns the value and the flags.
pub fn Binary::sqrt_ctx(
  self : Binary,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  match self.class() {
    FpClass::NaN =>
      (
        binary_quiet_nan(self, context.precision),
        if self.signaling() {
          binary_invalid_flags()
        } else {
          BinaryFlags::new()
        },
      )
    FpClass::Infinity =>
      if self.negative() {
        (Binary::nan_raw(precision=context.precision), binary_invalid_flags())
      } else {
        (
          Binary::inf_raw(Sign::Positive, precision=context.precision),
          BinaryFlags::new(),
        )
      }
    FpClass::Finite if self.is_zero() =>
      (
        finite_from_parts(self.negative(), Coeff::zero(), 0, context.precision),
        BinaryFlags::new(),
      )
    FpClass::Finite if self.negative() =>
      (Binary::nan_raw(precision=context.precision), binary_invalid_flags())
    FpClass::Finite =>
      if binary_sqrt_ctx_words_ok(self, context) {
        binary_sqrt_ctx_words(self, context)
      } else {
        binary_round_sqrt(self.coefficient_(), self.exponent2_(), context)
      }
  }
}

///|
fn binary_exponent_magnitude(exponent : Int32) -> UInt32 {
  binary_abs_uint(exponent)
}

///|
fn binary_uint_bits(value : UInt32) -> Int32 {
  if value == 0U {
    0
  } else {
    32 - value.clz()
  }
}

///|
fn binary_pow_exact_magnitude(
  base : Binary,
  exponent : UInt32,
  reciprocal : Bool,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  let negative = base.negative() && (exponent & 1U) != 0U
  let powered = base.coefficient_().pow_nat(exponent)
  let powered_exponent = binary_mul_int_uint_sat(base.exponent2_(), exponent)
  if reciprocal {
    binary_round_rational(
      negative,
      Coeff::one(),
      powered,
      binary_sub_sat(0, powered_exponent),
      context,
    )
  } else {
    binary_round_dyadic(negative, powered, powered_exponent, context)
  }
}

///|
fn binary_pow_positive_approximation(
  base : Binary,
  exponent : UInt32,
  work_precision : Int32,
) -> Binary {
  let work_context = binary_working_context(
    work_precision,
    rounding=BinaryRoundingMode::RoundTiesToEven,
  )
  let exponent_bits = binary_uint_bits(exponent)
  let magnitude = base.abs()
  match binary_pow_small_addition_chain(magnitude, exponent, work_context) {
    Some(result) => return result
    None => ()
  }
  let mut result = magnitude
  let mut bit_index = exponent_bits - 2
  while bit_index >= 0 {
    result = result.mul_ctx(result, work_context).0
    if (exponent & (1U << bit_index)) != 0U {
      result = result.mul_ctx(magnitude, work_context).0
    }
    bit_index -= 1
  }
  result
}

///|
fn binary_pow_small_chain_steps(
  exponent : UInt32,
) -> Array[(Int32, Int32, Int32)]? {
  match exponent {
    3U => Some([(2, 1, 1), (3, 2, 1)])
    4U => Some([(2, 1, 1), (4, 2, 2)])
    5U => Some([(2, 1, 1), (4, 2, 2), (5, 4, 1)])
    6U => Some([(2, 1, 1), (3, 2, 1), (6, 3, 3)])
    7U => Some([(2, 1, 1), (3, 2, 1), (6, 3, 3), (7, 6, 1)])
    8U => Some([(2, 1, 1), (4, 2, 2), (8, 4, 4)])
    9U => Some([(2, 1, 1), (4, 2, 2), (8, 4, 4), (9, 8, 1)])
    10U => Some([(2, 1, 1), (4, 2, 2), (5, 4, 1), (10, 5, 5)])
    11U => Some([(2, 1, 1), (4, 2, 2), (5, 4, 1), (10, 5, 5), (11, 10, 1)])
    12U => Some([(2, 1, 1), (3, 2, 1), (6, 3, 3), (12, 6, 6)])
    13U => Some([(2, 1, 1), (3, 2, 1), (6, 3, 3), (12, 6, 6), (13, 12, 1)])
    14U => Some([(2, 1, 1), (3, 2, 1), (6, 3, 3), (7, 6, 1), (14, 7, 7)])
    15U => Some([(2, 1, 1), (3, 2, 1), (6, 3, 3), (12, 6, 6), (15, 12, 3)])
    16U => Some([(2, 1, 1), (4, 2, 2), (8, 4, 4), (16, 8, 8)])
    _ => None
  }
}

///|
fn binary_pow_small_addition_chain(
  base : Binary,
  exponent : UInt32,
  context : BinaryContext,
) -> Binary? {
  let steps = match binary_pow_small_chain_steps(exponent) {
    Some(steps) => steps
    None => return None
  }
  let powers = FixedArray::make(17, base)
  powers.unsafe_set(1, base)
  for step in steps {
    let value = powers
      .unsafe_get(step.1)
      .mul_ctx(powers.unsafe_get(step.2), context).0
    powers.unsafe_set(step.0, value)
  }
  Some(powers.unsafe_get(exponent.reinterpret_as_int()))
}

///|
fn binary_pow_interval(
  approximation : Binary,
  error_shift : Int32,
) -> (Binary, Binary)? {
  let radius = Coeff::one().shift_left(error_shift)
  if approximation.coefficient_().compare(radius) <= 0 {
    return None
  }
  let lower = approximation.coefficient_().sub_checked(radius).unwrap()
  let upper = approximation.coefficient_().add(radius)
  // The endpoints keep the precision of the approximation: built at their own
  // bit length, an endpoint in the implementation subnormal range would be
  // flushed to zero or to the smallest value of that width.
  let precision = approximation.precision_()
  Some(
    (
      finite_from_parts(
        false,
        lower,
        approximation.exponent2_(),
        Int32::max(precision, lower.bit_length()),
      ),
      finite_from_parts(
        false,
        upper,
        approximation.exponent2_(),
        Int32::max(precision, upper.bit_length()),
      ),
    ),
  )
}

///|
/// Magnitude and exponent of the nonzero finite `value` rounded to
/// `context.precision` bits in `context.rounding` with no exponent range at all,
/// the coefficient made odd so that equal values compare equal.
fn binary_round_precision_only(
  value : Binary,
  context : BinaryContext,
) -> (Coeff, Int32) {
  let shift = Int32::max(0, value.coefficient_bits() - context.precision)
  let (retained, round_bit, sticky) = binary_split_shift(
    value.coefficient_(),
    shift,
  )
  let rounded = binary_apply_round_bits(
    retained,
    round_bit,
    sticky,
    value.negative(),
    context.rounding,
  )
  let trailing = rounded.ctz()
  (
    rounded.shift_right(trailing),
    binary_add_sat(binary_add_sat(value.exponent2_(), shift), trailing),
  )
}

///|
fn binary_pow_can_round_interval(
  lower_magnitude : Binary,
  upper_magnitude : Binary,
  negative : Bool,
  context : BinaryContext,
) -> (Binary, BinaryFlags)? {
  let lower = if negative { upper_magnitude.neg() } else { lower_magnitude }
  let upper = if negative { lower_magnitude.neg() } else { upper_magnitude }
  if lower.is_zero() || upper.is_zero() {
    return None
  }
  let lower_top = lower.exact_top()
  let upper_top = upper.exact_top()
  if lower_top != upper_top {
    return None
  }
  let lower_rounded = lower.apply_ctx(context)
  let upper_rounded = upper.apply_ctx(context)
  if !lower_rounded.0.identical(upper_rounded.0) {
    return None
  }
  if lower_rounded.1.overflow() != upper_rounded.1.overflow() {
    return None
  }
  // The p-bit rounding as though the exponent range were unbounded (IEEE 754
  // 7.5): a `BinaryContext::unbounded` still has the implementation subnormal
  // range, which would round values near 2^e_min onto its grid.
  let (lower_unbounded, lower_unbounded_exponent) = binary_round_precision_only(
    lower, context,
  )
  let (upper_unbounded, upper_unbounded_exponent) = binary_round_precision_only(
    upper, context,
  )
  if lower_unbounded != upper_unbounded ||
    lower_unbounded_exponent != upper_unbounded_exponent {
    return None
  }
  if lower_rounded.1.overflow() {
    return Some((lower_rounded.0, binary_overflow_flags()))
  }
  let rounded = lower_rounded.0
  let unbounded_top = binary_exact_top(
    lower_unbounded, lower_unbounded_exponent,
  )
  Some(
    binary_finalize_rounded(
      rounded.negative(),
      rounded.coefficient_(),
      rounded.exponent2_(),
      true,
      lower_top,
      unbounded_top,
      context,
    ),
  )
}

///|
fn binary_pow_initial_work_precision(
  precision : Int32,
  exponent : UInt32,
) -> Int32 {
  let precision_bits = binary_uint_bits(precision.reinterpret_as_uint())
  binary_add_sat(
    precision,
    binary_add_sat(binary_uint_bits(exponent), precision_bits + 4),
  )
}

///|
fn binary_pow_exact_positive_if_small(
  base : Binary,
  exponent : UInt32,
  context : BinaryContext,
) -> (Binary, BinaryFlags)? {
  let odd_bits = base.coefficient_bits()
  let available = context.precision - 1
  let growth = odd_bits - 1
  if available < 0 ||
    exponent.to_uint64() >
    (available / growth).reinterpret_as_uint().to_uint64() {
    return None
  }
  let powered = base.coefficient_().pow_nat(exponent)
  if powered.bit_length() > context.precision {
    return None
  }
  let negative = base.negative() && (exponent & 1U) != 0U
  let powered_exponent = binary_mul_int_uint_sat(base.exponent2_(), exponent)
  Some(binary_round_dyadic(negative, powered, powered_exponent, context))
}

///|
fn binary_pow_ziv(
  base : Binary,
  exponent : UInt32,
  reciprocal : Bool,
  context : BinaryContext,
) -> (Binary, BinaryFlags)? {
  let negative = base.negative() && (exponent & 1U) != 0U
  let mut work = binary_pow_initial_work_precision(context.precision, exponent)
  for _ in 0..<12 {
    let approximation_base = if reciprocal {
      Binary::one_raw(precision=work).div_ctx(
        base.abs(),
        binary_working_context(
          work,
          rounding=BinaryRoundingMode::RoundTiesToEven,
        ),
      ).0
    } else {
      base
    }
    let approximation = binary_pow_positive_approximation(
      approximation_base, exponent, work,
    )
    let error_shift = binary_uint_bits(exponent) +
      (if reciprocal { 3 } else { 2 })
    match binary_pow_interval(approximation, error_shift) {
      Some((lower, upper)) =>
        match binary_pow_can_round_interval(lower, upper, negative, context) {
          Some(result) => return Some(result)
          None => ()
        }
      // A power-of-two approximation 2^e can certify a power near a
      // binade edge of the base. Check e = n*k for signed n and either
      // adjacent edge k. Exact powers of two were handled before Ziv.
      None if approximation.is_finite() &&
        approximation.coefficient_bits() == 1 &&
        context.precision <= binary_precision_max &&
        approximation.exponent2_() >= binary_value_e_min - context.precision => {
        let e = approximation.exponent2_()
        let count = exponent.to_uint64().reinterpret_as_int64()
        let n = if reciprocal { -count } else { count }
        let offset = e.to_int64() - n * base.exact_top().to_int64()
        if offset == 0L || offset == n {
          // Let d = max(0, implementation e_min - e) <= p. Each
          // intermediate anchor A lies between 1 and 2^e, so both
          // A * (1 +/- 2^(1+d-work)) are on the working grid.
          // Multiplication and monotone rounding preserve either
          // exterior. Hence the relative leaf error is < 2^(1+d-work).
          // Bernoulli gives a relative power error < 2^(d-p-3).
          // For d <= 1 this is below the nearer p-bit half spacing.
          // For d >= 2 both values round tiny even without range
          // limits, and differ from 2^e by < 1/16 of a target
          // quantum. The sign of that difference also decides the
          // case where 2^e is half the smallest quantum.
          let above = (offset == 0L) != reciprocal
          let shift = context.precision + 2
          let unit = Coeff::one().shift_left(shift)
          let proxy = if above {
            unit.add(Coeff::one())
          } else {
            unit.sub_checked(Coeff::one()).unwrap()
          }
          return Some(binary_round_dyadic(negative, proxy, e - shift, context))
        }
      }
      None => ()
    }
    let next_work = binary_mul_sat(work, 2)
    if next_work <= work {
      break
    }
    work = next_work
  }
  None
}

///|
/// Returns the overflow or tiny result when `|base|^(±exponent)` is certainly
/// outside the context range. The Ziv loop below works in unbounded contexts
/// and cannot certify a result that its own approximations overflow.
fn binary_pow_out_of_range(
  base : Binary,
  exponent : UInt32,
  reciprocal : Bool,
  context : BinaryContext,
) -> (Binary, BinaryFlags)? {
  let negative = base.negative() && (exponent & 1U) != 0U
  let overflow_log = context.range_e_max().to_int64() + 1L
  let tiny_log = context.range_e_min().to_int64() - context.precision.to_int64()
  // |base| lies in [2^top, 2^(top + 1)), which gives a cheap first bound.
  let top = base.exact_top().to_int64()
  let n = exponent.to_uint64().reinterpret_as_int64()
  let (low, high) = if reciprocal {
    (-(top + 1L) * n, -top * n)
  } else {
    (top * n, (top + 1L) * n)
  }
  if low >= overflow_log {
    return Some(binary_overflow_result(negative, context))
  }
  if high < tiny_log {
    return Some(binary_tiny_nonzero_result(negative, context))
  }
  if low >= tiny_log && high < overflow_log {
    return None
  }
  // The cheap bound straddles a limit; refine it with certified log2 bounds.
  let down = binary_working_context(64, rounding=RoundTowardNegative)
  let up = binary_working_context(64, rounding=RoundTowardPositive)
  let magnitude = base.abs()
  guard magnitude.try_log2_ctx(down) is Ok((log_low, _)) &&
    magnitude.try_log2_ctx(up) is Ok((log_high, _)) else {
    return None
  }
  let count = Binary::from_coefficient_raw(
    Coeff::from_uint64(exponent.to_uint64()),
    precision=64,
  )
  let (result_low, result_high) = if reciprocal {
    (log_high.mul_ctx(count, up).0.neg(), log_low.mul_ctx(count, down).0.neg())
  } else {
    (log_low.mul_ctx(count, down).0, log_high.mul_ctx(count, up).0)
  }
  let overflow_bound = Binary::from_int_raw(overflow_log.to_int(), precision=64)
  if result_low.compare(overflow_bound) >= 0 {
    return Some(binary_overflow_result(negative, context))
  }
  let tiny_bound = Binary::from_int_raw(tiny_log.to_int(), precision=64)
  if result_high.compare(tiny_bound) < 0 {
    return Some(binary_tiny_nonzero_result(negative, context))
  }
  None
}

///|
/// The finite nonzero core of `pown` and `pow_nat`: `base^(±exponent)` rounded
/// once in `context`. The base's coefficient is odd, so `coefficient_bits() == 1`
/// is exactly "the base is a power of two". Each test is made once, in the order
/// of dependence: the two cheap exponents, the exact routes, the range check
/// (the Ziv loop cannot certify a value outside the range), the exact small
/// power, then the Ziv loop and its exact fallback.
fn binary_pow_finite(
  base : Binary,
  exponent : UInt32,
  reciprocal : Bool,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  if !reciprocal && exponent == 1U {
    return base.apply_ctx(context)
  }
  if !reciprocal && exponent == 2U {
    return base.mul_ctx(base, context)
  }
  if binary_pow_should_use_exact_fast(base, exponent, reciprocal) {
    return binary_pow_exact_magnitude(base, exponent, reciprocal, context)
  }
  if base.coefficient_bits() == 1 {
    return binary_pow_power_of_two(base, exponent, reciprocal, context)
  }
  match binary_pow_out_of_range(base, exponent, reciprocal, context) {
    Some(result) => return result
    None => ()
  }
  if !reciprocal {
    match binary_pow_exact_positive_if_small(base, exponent, context) {
      Some(result) => return result
      None => ()
    }
  }
  match binary_pow_ziv(base, exponent, reciprocal, context) {
    Some(result) => result
    None => binary_pow_exact_magnitude(base, exponent, reciprocal, context)
  }
}

///|
fn binary_pow_should_use_exact_fast(
  base : Binary,
  exponent : UInt32,
  reciprocal : Bool,
) -> Bool {
  if reciprocal || exponent == 0U {
    return false
  }
  let coefficient_bits = base.coefficient_bits()
  coefficient_bits > 0 &&
  exponent.to_uint64() <=
  (2048 / coefficient_bits).reinterpret_as_uint().to_uint64()
}

///|
fn binary_pow_power_of_two(
  base : Binary,
  exponent : UInt32,
  reciprocal : Bool,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  let negative = base.negative() && (exponent & 1U) != 0U
  let magnitude_product = base.exponent2_().to_int64() *
    exponent.to_uint64().reinterpret_as_int64()
  let product = if reciprocal { -magnitude_product } else { magnitude_product }
  if product > 2147483647L {
    return binary_overflow_result(negative, context)
  }
  if product < -2147483648L {
    return binary_tiny_nonzero_result(negative, context)
  }
  binary_round_dyadic(negative, Coeff::one(), product.to_int(), context)
}

///|
/// Shared by `pown_ctx` (`magnitude = |n|`, `reciprocal = n < 0`) and
/// `pow_nat_ctx` (`reciprocal = false`): the zero exponent, NaN, infinity and
/// zero classes, then `binary_pow_finite`.
fn binary_pow_ctx(
  base : Binary,
  magnitude : UInt32,
  reciprocal : Bool,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  // IEEE 754-2019 9.2.1: pown(x, 0) is 1 if x is not a signaling NaN; a
  // signaling NaN is an invalid operation (7.2 a), handled below (#286).
  if magnitude == 0U && !base.signaling() {
    return (Binary::one_raw(precision=context.precision), BinaryFlags::new())
  }
  if base.class() == FpClass::NaN {
    return (
      binary_quiet_nan(base, context.precision),
      if base.signaling() {
        binary_invalid_flags()
      } else {
        BinaryFlags::new()
      },
    )
  }
  let negative = base.negative() && (magnitude & 1U) != 0U
  match base.class() {
    FpClass::Infinity =>
      if reciprocal {
        (
          finite_from_parts(negative, Coeff::zero(), 0, context.precision),
          BinaryFlags::new(),
        )
      } else {
        (
          Binary::inf_raw(
            if negative {
              Sign::Negative
            } else {
              Sign::Positive
            },
            precision=context.precision,
          ),
          BinaryFlags::new(),
        )
      }
    FpClass::Finite if base.is_zero() =>
      if reciprocal {
        (
          Binary::inf_raw(
            if negative {
              Sign::Negative
            } else {
              Sign::Positive
            },
            precision=context.precision,
          ),
          binary_division_by_zero_flags(),
        )
      } else {
        (
          finite_from_parts(negative, Coeff::zero(), 0, context.precision),
          BinaryFlags::new(),
        )
      }
    FpClass::Finite => binary_pow_finite(base, magnitude, reciprocal, context)
    FpClass::NaN => abort("unreachable Binary::pow_ctx NaN")
  }
}

///|
pub fn Binary::pown_ctx(
  self : Binary,
  exponent : Int32,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  binary_pow_ctx(
    self,
    binary_exponent_magnitude(exponent),
    exponent < 0,
    context,
  )
}

///|
fn Binary::pow_nat_ctx(
  self : Binary,
  exponent : UInt32,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  binary_pow_ctx(self, exponent, false, context)
}
