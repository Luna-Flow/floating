///|
fn complete_decimal_gda(
  value : Decimal,
  context : GdaContext,
  flags : DecimalFlags,
) -> GdaOutcome[Decimal] {
  if context.extended() {
    complete_gda(value, context, flags)
  } else {
    complete_gda_subset(value, context, flags, false)
  }
}

///|
/// Operand rounding of a subset context (GDA 1.70, page 56, Appendix A,
/// "Operation differences", first item): an operand with more digits than the
/// precision is rounded to precision digits before use, with the conditions that
/// the rounding raises (Lost digits when non-zero digits go). An extended
/// context returns the operand as it is.
fn gda_prepare_operand(
  value : Decimal,
  ctx : GdaContext,
) -> (Decimal, DecimalFlags) {
  if ctx.extended() {
    (value, DecimalFlags::new())
  } else {
    prepare_operand_for_context(value, ctx.decimal_context())
  }
}

///|
fn gda_prepare_operands(
  lhs : Decimal,
  rhs : Decimal,
  ctx : GdaContext,
) -> (Decimal, Decimal, DecimalFlags) {
  if ctx.extended() {
    (lhs, rhs, DecimalFlags::new())
  } else {
    prepare_binary_operands_for_context(lhs, rhs, ctx.decimal_context())
  }
}

///|
fn complete_gda_subset(
  value : Decimal,
  context : GdaContext,
  flags : DecimalFlags,
  keep_exponent : Bool,
) -> GdaOutcome[Decimal] {
  let (value, flags) = gda_subset_result(value, flags, context, keep_exponent)
  complete_gda(value, context, flags)
}

///|
/// `complete_decimal_gda` for `quantize`, `rescale` and `to_number`: the result
/// keeps the exponent of a zero and a positive exponent (GDA 1.70, page 55:
/// "unless the operation is quantize"); a zero is still of sign 0.
fn complete_decimal_gda_keep_exponent(
  value : Decimal,
  context : GdaContext,
  flags : DecimalFlags,
) -> GdaOutcome[Decimal] {
  if context.extended() {
    complete_gda(value, context, flags)
  } else {
    complete_gda_subset(value, context, flags, true)
  }
}

///|
/// The last step of every operation in a subset context (`extended=false`), the
/// three result rules of GDA 1.70, page 55 (Appendix A, The X3.274 subset):
/// a subnormal result is not permitted and becomes the zero of the subset with
/// the conditions of an underflow (as `multiply` has always given), a zero has
/// sign 0 and exponent 0, and a positive exponent is reduced to 0 when the
/// coefficient then has at most precision digits. With `keep_exponent` (quantize)
/// the last two stop at the sign of a zero. The functions that apply the rules
/// in the operation itself (`add`, `divide`) meet the rules again here and
/// leave their result as it is.
fn gda_subset_result(
  value : Decimal,
  flags : DecimalFlags,
  context : GdaContext,
  keep_exponent : Bool,
) -> (Decimal, DecimalFlags) {
  guard value.is_finite() else { return (value, flags) }
  if !value.coefficient_repr().is_zero() &&
    adjusted_exponent64(value) < context.e_min().to_int64() {
    let zero = Decimal::zero_raw(precision=value.precision())
    let underflow = {
      ..flags,
      underflow: true,
      subnormal: true,
      inexact: true,
      rounded: true,
      clamped: false,
    }
    return (zero, underflow)
  }
  if keep_exponent {
    if value.coefficient_repr().is_zero() && value.is_signed() {
      (
        finite_with_exponent_repr(
          false,
          value.coefficient_repr(),
          value.exponent10(),
          value.precision(),
        ),
        flags,
      )
    } else {
      (value, flags)
    }
  } else {
    (
      finish_subset_finite_result(value, context.decimal_context(), false),
      flags,
    )
  }
}

///|
/// `complete_decimal_gda` for `next_plus` and `next_minus` in a subset context: rule S of
/// page 55 still turns a subnormal next number into 0, but the flags of the operation stay
/// as they were, because page 34 says that no flags are set for a numeric operand.
fn complete_decimal_gda_next(
  value : Decimal,
  context : GdaContext,
  flags : DecimalFlags,
) -> GdaOutcome[Decimal] {
  let (result, _) = gda_subset_result(value, flags, context, false)
  complete_gda(result, context, flags)
}

///|
fn gda_exact_small_result(
  negative : Bool,
  coefficient : UInt64,
  ctx : GdaContext,
  subset~ : Bool = false,
) -> Decimal? {
  guard (ctx.extended() || subset) &&
    coefficient > 0UL &&
    coefficient < dec_coeff_small_limit else {
    return None
  }
  let magnitude = DecCoeff::Small(coefficient)
  let adjusted = dec_coeff_small_digits(coefficient) - 1
  guard adjusted < ctx.precision() &&
    adjusted >= ctx.e_min() &&
    adjusted <= ctx.e_max() &&
    (!ctx.clamp() || 0 <= ctx.e_max() - ctx.precision() + 1) else {
    return None
  }
  Some(finite_with_exponent_repr(negative, magnitude, 0, ctx.precision()))
}

///|
/// The caller has checked for finite operands of exponent zero.
fn gda_exact_small_sum(
  lhs : Decimal,
  rhs : Decimal,
  ctx : GdaContext,
  subtract_rhs : Bool,
  subset~ : Bool = false,
) -> Decimal? {
  guard lhs.payload is Some(DecCoeff::Small(left)) &&
    rhs.payload is Some(DecCoeff::Small(right)) else {
    return None
  }
  let rhs_negative = rhs.is_signed() != subtract_rhs
  if lhs.is_signed() == rhs_negative {
    let sum = left + right
    guard sum >= left else { return None }
    gda_exact_small_result(lhs.is_signed(), sum, ctx, subset~)
  } else if left > right {
    gda_exact_small_result(lhs.is_signed(), left - right, ctx, subset~)
  } else if right > left {
    gda_exact_small_result(rhs_negative, right - left, ctx, subset~)
  } else {
    None
  }
}

///|
/// The caller has checked for finite operands of exponent zero.
fn gda_exact_small_product(
  lhs : Decimal,
  rhs : Decimal,
  ctx : GdaContext,
  subset~ : Bool = false,
) -> Decimal? {
  guard lhs.payload is Some(DecCoeff::Small(left)) &&
    rhs.payload is Some(DecCoeff::Small(right)) &&
    left > 0UL &&
    right > 0UL &&
    left <= (dec_coeff_small_limit - 1UL) / right else {
    return None
  }
  gda_exact_small_result(
    lhs.is_signed() != rhs.is_signed(),
    left * right,
    ctx,
    subset~,
  )
}

///|
fn gda_exact_small_fma(
  lhs : Decimal,
  rhs : Decimal,
  addend : Decimal,
  ctx : GdaContext,
) -> Decimal? {
  guard lhs.is_finite() &&
    rhs.is_finite() &&
    addend.is_finite() &&
    lhs.exponent10() == 0 &&
    rhs.exponent10() == 0 &&
    addend.exponent10() == 0 &&
    lhs.payload is Some(DecCoeff::Small(left)) &&
    rhs.payload is Some(DecCoeff::Small(right)) &&
    addend.payload is Some(DecCoeff::Small(extra)) &&
    left > 0UL &&
    right > 0UL &&
    left <= (dec_coeff_small_limit - 1UL) / right else {
    return None
  }
  let product = left * right
  let product_negative = lhs.is_signed() != rhs.is_signed()
  if product_negative == addend.is_signed() {
    let sum = product + extra
    guard sum >= product else { return None }
    gda_exact_small_result(product_negative, sum, ctx)
  } else if product > extra {
    gda_exact_small_result(product_negative, product - extra, ctx)
  } else if extra > product {
    gda_exact_small_result(addend.is_signed(), extra - product, ctx)
  } else {
    None
  }
}

///|
fn gda_exact_small_integer_parse(source : String, ctx : GdaContext) -> Decimal? {
  guard source.length() > 0 && source.length() <= 18 && source[0] != '0' else {
    return None
  }
  let magnitude = match dec_coeff_from_decimal_digits_repr(source) {
    Some(DecCoeff::Small(value)) => value
    _ => return None
  }
  gda_exact_small_result(false, magnitude, ctx)
}

///|
#owned(value)
fn gda_completed_exact(
  value : Decimal,
  ctx : GdaContext,
) -> GdaOutcome[Decimal] {
  Completed(value, ctx, GdaFlags::new())
}

///|
/// Converts a string to a `Decimal` with the GDA to-number conversion under the
/// context. The literal keeps its exponent unless it must be rounded to the
/// precision or fitted to the exponent range; overflow and underflow are decided
/// from the exact exponent of the text, however large. Text that is not a number
/// gives a quiet NaN with `conversion_syntax`; in a subset context
/// (`extended=false`) an infinity or a NaN is also a syntax error.
pub fn to_number(source : String, ctx : GdaContext) -> GdaOutcome[Decimal] {
  match gda_exact_small_integer_parse(source, ctx) {
    Some(value) => return gda_completed_exact(value, ctx)
    None => ()
  }
  let (value, flags) = Decimal::from_string_ctx(source, ctx.decimal_context())
  complete_decimal_gda_keep_exponent(value, ctx, flags)
}

///|
/// The decision of `add` and `subtract` (one structure for both: `subtract_rhs`
/// flips the sign of the second operand). Two finite operands go through the
/// lanes: the one-limb, exact small integer, wide and plain routes,
/// each answering a subset of what the general route (`add_ctx`/`sub_ctx`)
/// answers with the same value, flags and cohort, and declining with `None`
/// outside its range. In a subset context (`extended = false`) the lanes answer
/// when no operand needs rounding, no addend is absorbed and the sum keeps the
/// leading digit of the wider operand (`gda_subset_sum_lane`: the virtual-digit
/// rule of GDA 1.70 Appendix A rounds from the operands, not from the result);
/// the result then takes the subset form of the value (`gda_subset_finish`).
fn gda_add_core(
  lhs : Decimal,
  rhs : Decimal,
  ctx : GdaContext,
  subtract_rhs : Bool,
) -> GdaOutcome[Decimal] {
  if lhs.is_finite() && rhs.is_finite() {
    let subset = !ctx.extended()
    let min_digits = if subset {
      gda_subset_sum_lane(lhs, rhs, ctx, subtract_rhs)
    } else {
      0
    }
    if min_digits >= 0 {
      let precision = ctx.precision()
      if precision <= 18 &&
        gda_fast_sum(lhs, rhs, ctx, subtract_rhs, subset~, min_digits~)
        is Some(outcome) {
        return gda_subset_finish(outcome, ctx, subset)
      }
      // Only a Small coefficient can be zero. When both are larger,
      // neither the exact integer path nor (above 18 digits and
      // without clamping) the binary wide path can be selected.
      let has_small = lhs.payload is Some(DecCoeff::Small(_)) ||
        rhs.payload is Some(DecCoeff::Small(_))
      if has_small &&
        lhs.exponent10() == 0 &&
        rhs.exponent10() == 0 &&
        gda_exact_small_sum(lhs, rhs, ctx, subtract_rhs, subset~) is Some(value) {
        return gda_completed_exact(value, ctx)
      }
      let clamped = ctx.clamp()
      if precision <= 36 &&
        (precision <= 18 || clamped || has_small) &&
        gda_fast_wide_sum(lhs, rhs, ctx, subtract_rhs, subset~, min_digits~)
        is Some(outcome) {
        return gda_subset_finish(outcome, ctx, subset)
      }
      if precision >= 1 &&
        !clamped &&
        (
          !has_small ||
          (
            !(lhs.payload is Some(DecCoeff::Small(0UL))) &&
            !(rhs.payload is Some(DecCoeff::Small(0UL)))
          )
        ) &&
        gda_add_plain(lhs, rhs, ctx, subtract_rhs, subset~, min_digits~)
        is Some(outcome) {
        return gda_subset_finish(outcome, ctx, subset)
      }
    }
  }
  let (value, flags) = if subtract_rhs {
    lhs.sub_ctx(rhs, ctx.decimal_context())
  } else {
    lhs.add_ctx(rhs, ctx.decimal_context())
  }
  complete_decimal_gda(value, ctx, flags)
}

///|
/// The subset form of a value answered by a lane of the extended routes: an
/// integer whose digits and exponent fit the precision has exponent 0 (GDA 1.70
/// Appendix A; the nonzero value, the flags and the context are those of the
/// lane, and only a non-negative exponent can change).
#inline
#owned(outcome)
fn gda_subset_finish(
  outcome : GdaOutcome[Decimal],
  ctx : GdaContext,
  subset : Bool,
) -> GdaOutcome[Decimal] {
  if subset {
    gda_subset_convert(outcome, ctx)
  } else {
    outcome
  }
}

///|
#owned(outcome)
fn gda_subset_convert(
  outcome : GdaOutcome[Decimal],
  ctx : GdaContext,
) -> GdaOutcome[Decimal] {
  match outcome {
    Completed(value, context, raised) =>
      if value.exponent10() >= 0 {
        Completed(
          finish_subset_finite_result(value, ctx.decimal_context(), false),
          context,
          raised,
        )
      } else {
        outcome
      }
    Trapped(signal, value, context, raised) =>
      if value.exponent10() >= 0 {
        Trapped(
          signal,
          finish_subset_finite_result(value, ctx.decimal_context(), false),
          context,
          raised,
        )
      } else {
        outcome
      }
  }
}

///|
/// Whether a subset (`extended = false`) sum of two finite operands may be
/// answered by a lane, and from how many exact digits: `-1` when it may not
/// (a zero operand; an operand wider than the precision, which the subset
/// rounds first), else the least digit count of the exact sum (`0`, or the span
/// of the aligned operands when a subtraction can lose leading digits and the
/// span exceeds the precision: the general route rounds such a sum from the
/// virtual digit, which includes the absorbed power of ten of #898; an addend
/// below the last retained digit is declined by the range guards of the lanes
/// or rounded exactly, as the subset absorption does).
fn gda_subset_sum_lane(
  lhs : Decimal,
  rhs : Decimal,
  ctx : GdaContext,
  subtract_rhs : Bool,
) -> Int32 {
  guard !lhs.coefficient_repr().is_zero() && !rhs.coefficient_repr().is_zero() else {
    return -1
  }
  let precision = ctx.precision()
  let left_digits = lhs.coefficient_repr().digits10()
  let right_digits = rhs.coefficient_repr().digits10()
  guard left_digits <= precision && right_digits <= precision else { return -1 }
  if lhs.is_signed() == (rhs.is_signed() != subtract_rhs) {
    return 0
  }
  let left_adjusted = lhs.exponent10().to_int64() + left_digits.to_int64() - 1L
  let right_adjusted = rhs.exponent10().to_int64() +
    right_digits.to_int64() -
    1L
  let span = Int64::max(left_adjusted, right_adjusted) +
    1L -
    Int32::min(lhs.exponent10(), rhs.exponent10()).to_int64()
  if span > precision.to_int64() {
    Int64::min(span, 2147483647L).to_int()
  } else {
    0
  }
}

///|
/// Adds two values and rounds the exact sum once to the context. An exact
/// result has the ideal exponent `min(q1, q2)`. An exact zero sum is -0 when
/// both operands are negative, +0 when both are positive, and otherwise +0, or
/// -0 under `Floor`. `inf - inf`, the sum of opposite infinities, is invalid.
pub fn add(
  lhs : Decimal,
  rhs : Decimal,
  ctx : GdaContext,
) -> GdaOutcome[Decimal] {
  gda_add_core(lhs, rhs, ctx, false)
}

///|
/// Subtracts the second value from the first and rounds the exact difference
/// once to the context: the operation of `add` on the first operand and the
/// second with its sign flipped, with the same ideal exponent `min(q1, q2)` and
/// zero-sign rule (`subtract(-0, +0)` is -0 in every rounding; a zero
/// difference of `+0 - +0` is +0, or -0 under `Floor`).
pub fn subtract(
  lhs : Decimal,
  rhs : Decimal,
  ctx : GdaContext,
) -> GdaOutcome[Decimal] {
  gda_add_core(lhs, rhs, ctx, true)
}

///|
/// The decision of `multiply`: two finite operands go through the lanes (one
/// limb, exact small integers, plain), which answer a subset of what `mul_ctx`
/// answers with the same value, flags and cohort. In a subset context they
/// answer when neither operand is zero or wider than the precision (the subset
/// rounds those first); the result then takes the subset form of the value.
fn gda_mul_core(
  lhs : Decimal,
  rhs : Decimal,
  ctx : GdaContext,
) -> GdaOutcome[Decimal] {
  if lhs.is_finite() && rhs.is_finite() {
    let subset = !ctx.extended()
    if !subset || gda_subset_product_lane(lhs, rhs, ctx) {
      if ctx.precision() <= 18 &&
        gda_fast_product(lhs, rhs, ctx, subset~) is Some(outcome) {
        return gda_subset_finish(outcome, ctx, subset)
      }
      let left = lhs.exponent10()
      let right = rhs.exponent10()
      let exponent = left.to_int64() + right.to_int64()
      // Etiny <= Emin. Only the outer bands can reach the range
      // shortcut below. Leave the precise Etiny check in that helper.
      if !subset &&
        (
          exponent >= ctx.e_max().to_int64() - 1L ||
          exponent <= ctx.e_min().to_int64() - 3L
        ) &&
        gda_mul_out_of_range(lhs, rhs, ctx, exponent) is Some(outcome) {
        return outcome
      }
      if left == 0 &&
        right == 0 &&
        gda_exact_small_product(lhs, rhs, ctx, subset~) is Some(value) {
        return gda_completed_exact(value, ctx)
      }
      if gda_plain_context_ok(ctx, subset~) &&
        gda_mul_plain(lhs, rhs, ctx, exponent) is Some(outcome) {
        return gda_subset_finish(outcome, ctx, subset)
      }
    }
  }
  let (value, flags) = lhs.mul_ctx(rhs, ctx.decimal_context())
  complete_decimal_gda(value, ctx, flags)
}

///|
/// The product of two finite nonzero operands whose exponent range is decided
/// by the digit counts alone, without forming the product (an extended
/// context): the exact product has `d1 + d2 - 1` or `d1 + d2` digits, so its
/// adjusted exponent lies in `[s + d1 + d2 - 2, s + d1 + d2 - 1]` with
/// `s = q1 + q2`. Above `e_max` the result overflows whatever the rounding
/// does (rounding only raises the adjusted exponent); below `Etiny - 1` it is
/// smaller than a tenth of the smallest subnormal and rounds as any such value
/// does (`decimal_power_tiny_result`). Other cases continue to the lanes
/// and the general route, which decide from the exact product.
fn gda_mul_out_of_range(
  lhs : Decimal,
  rhs : Decimal,
  ctx : GdaContext,
  exponent : Int64,
) -> GdaOutcome[Decimal]? {
  let top = ctx.e_max().to_int64()
  let bottom = etiny(ctx.decimal_context()).to_int64()
  guard exponent >= top - 1L || exponent <= bottom - 3L else { return None }
  guard !lhs.coefficient_repr().is_zero() && !rhs.coefficient_repr().is_zero() else {
    return None
  }
  let negative = lhs.is_signed() != rhs.is_signed()
  let low = exponent +
    lhs.coefficient_repr().digits10().to_int64() +
    rhs.coefficient_repr().digits10().to_int64() -
    2L
  if low > top {
    let (value, flags) = decimal_overflow_result(
      negative,
      ctx.decimal_context(),
    )
    Some(complete_decimal_gda(value, ctx, flags))
  } else if low + 1L <= bottom - 2L {
    let (value, flags) = decimal_power_tiny_result(
      negative,
      ctx.decimal_context(),
    )
    Some(complete_decimal_gda(value, ctx, flags))
  } else {
    None
  }
}

///|
/// Whether a subset product of two finite operands may be answered by a lane:
/// neither operand is zero or wider than the precision.
fn gda_subset_product_lane(
  lhs : Decimal,
  rhs : Decimal,
  ctx : GdaContext,
) -> Bool {
  !lhs.coefficient_repr().is_zero() &&
  !rhs.coefficient_repr().is_zero() &&
  lhs.coefficient_repr().digits10() <= ctx.precision() &&
  rhs.coefficient_repr().digits10() <= ctx.precision()
}

///|
/// Multiplies two values and rounds the exact product once to the context. An
/// exact result has the ideal exponent `q1 + q2`. Zero times infinity is
/// invalid.
pub fn multiply(
  lhs : Decimal,
  rhs : Decimal,
  ctx : GdaContext,
) -> GdaOutcome[Decimal] {
  gda_mul_core(lhs, rhs, ctx)
}

///|
/// Divides the first value by the second and rounds the quotient once to the
/// context. An exact quotient has the ideal exponent `q1 - q2`; an inexact one
/// has a full `precision`-digit coefficient.
///
/// A non-zero finite value divided by zero is an infinity with
/// `DivisionByZero`. `0 / 0` is NaN with `division_undefined` and `inf / inf` is
/// invalid. A finite value divided by an infinity is a zero with the exponent
/// `e_min - precision + 1` and `Clamped`.
pub fn divide(
  lhs : Decimal,
  rhs : Decimal,
  ctx : GdaContext,
) -> GdaOutcome[Decimal] {
  match gda_fast_quotient(lhs, rhs, ctx) {
    Some(outcome) => return outcome
    None => ()
  }
  if gda_short_exact_quotient(lhs, rhs, ctx) is Some(outcome) {
    return outcome
  }
  match gda_div_plain(lhs, rhs, ctx) {
    Some(outcome) => return outcome
    None => ()
  }
  let (value, flags) = lhs.div_ctx(rhs, ctx.decimal_context())
  complete_decimal_gda(value, ctx, flags)
}
