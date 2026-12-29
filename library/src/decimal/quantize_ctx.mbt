///|
// Public quantum, remainder, and integral context operations.

pub fn Decimal::same_quantum(self : Decimal, other : Decimal) -> Bool {
  match (self.classify(), other.classify()) {
    (FpClass::Finite, FpClass::Finite) =>
      self.exponent10() == other.exponent10()
    (FpClass::Infinity, FpClass::Infinity) => true
    (FpClass::NaN, FpClass::NaN) => true
    _ => false
  }
}

///|
// IEEE 754 remainder: the quotient is rounded to nearest, ties to even, and
// the remainder is formed from the exact unrounded operands.
pub fn Decimal::remainder_ctx(
  self : Decimal,
  other : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  if quiet_nan_pair(self, other, ctx) is Some(result) {
    return result
  }
  if self.is_infinite() {
    return (
      Decimal::nan(precision=finite_precision_for(bigint_one(), ctx)),
      invalid_flags(),
    )
  }
  if other.is_infinite() {
    return apply_finite_ctx(self, ctx)
  }
  if other.is_zero() {
    let flags = if self.is_zero() {
      div_zero_flags(true)
    } else {
      invalid_flags()
    }
    return (
      Decimal::nan(precision=finite_precision_for(bigint_one(), ctx)),
      flags,
    )
  }
  // A zero quotient leaves the dividend, without scaling the divisor by
  // the exponent gap. This includes a zero dividend and the half-way tie.
  if finite_nearest_integer_quotient_is_zero(self, other) {
    return zero_quotient_remainder_result(self, other, ctx)
  }
  let (negative, magnitude, target) = decimal_nearest_remainder_parts(
    self, other,
  )
  normalize_decimal_parts_ctx_repr(
    if magnitude.is_zero() {
      self.is_sign_minus()
    } else {
      negative
    },
    magnitude,
    target,
    ctx,
  )
}

///|
/// The operation `quantum` of IEEE 754-2019 5.3.2: for a finite `x`, the number
/// `(0, q, 1)`, that is `1E+q`, with `q` the exponent of `x` (zeros included);
/// for an infinite `x`, `+inf` with no exception; a NaN operand follows 6.2
/// (a signaling NaN signals invalid and gives a quiet NaN, a quiet NaN is
/// propagated with its payload). The preferred exponent is `Q(x)`, which the
/// exact result has. It is a general-computational operation that signals for a
/// signaling NaN, so it takes the context and returns the flags, like `logb_ctx`
/// and `next_up_ctx`; the accessor of the exponent is `exponent10`.
pub fn Decimal::quantum_ctx(
  self : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  match self.classify() {
    FpClass::NaN => quiet_nan_operand(self, ctx)
    FpClass::Infinity =>
      (
        Decimal::inf(precision=finite_precision_for(bigint_zero(), ctx)),
        DecimalFlags::new(),
      )
    FpClass::Finite =>
      finalize_finite_ctx(
        finite_with_exponent_repr(
          false,
          dec_coeff_from_int(1),
          self.exponent10(),
          finite_precision_for(bigint_one(), ctx),
        ),
        DecimalFlags::new(),
        ctx,
      )
  }
}

///|
/// Returns `self` with the exponent of `quantum`, rounding in the direction of
/// `ctx` when digits are dropped, and the flags it raised (IEEE 754-2019 5.3.2).
/// Only the exponent of `quantum` counts, not its value. `inexact` is raised
/// when a dropped digit is not zero.
///
/// The result is NaN with `invalid_operation` when the exponent of `quantum` is
/// outside the range of the context, when the result would need more than
/// `precision` digits, or when exactly one operand is infinite. Two infinities
/// give the infinity of `self`. A target exponent above `e_max - p + 1` that
/// the format cannot hold is folded down to `e_max - p + 1`, as for any result.
pub fn Decimal::quantize_ctx(
  self : Decimal,
  quantum : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  let precision = finite_precision_for_coeff(self.coefficient_repr(), ctx)
  if quiet_nan_pair(self, quantum, ctx) is Some(result) {
    return result
  }
  match (self.classify(), quantum.classify()) {
    (FpClass::Finite, FpClass::Finite) =>
      quantize_finite_to_exponent(self, quantum.exponent10(), precision, ctx)
    (FpClass::Infinity, FpClass::Infinity) =>
      (
        self.with_precision_round(precision, ctx.decimal_rounding),
        DecimalFlags::new(),
      )
    _ => (Decimal::nan(precision~), invalid_flags())
  }
}

///|
fn quantize_finite_to_exponent(
  value : Decimal,
  target : Int32,
  precision : Int32,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  guard value.is_finite() else {
    abort("quantize_finite_to_exponent expects a finite operand")
  }
  let lower = etiny(ctx)
  guard target >= lower && target <= ctx.e_max else {
    return (Decimal::nan(precision~), invalid_flags())
  }
  let negative = value.is_sign_minus()
  if value.coefficient_repr().is_zero() {
    // A zero result above `e_max - precision + 1` is not a member of the
    // format: its exponent is folded down (issue 234).
    if ctx.clamp && ctx.precision > 0 {
      let top = etop(ctx, precision)
      if target > top {
        return (
          finite_with_exponent_repr(negative, dec_coeff_zero(), top, precision),
          DecimalFlags::new(),
        )
      }
    }
    return (
      finite_with_exponent_repr(negative, dec_coeff_zero(), target, precision),
      DecimalFlags::new(),
    )
  }
  let mut flags = DecimalFlags::new()
  let exponent_delta = target.to_int64() - value.exponent10().to_int64()
  let coeff = if exponent_delta > 0L {
    let (rounded, inexact) = if exponent_delta >
      value.coefficient_repr().digits10().to_int64() {
      let increment = match ctx.decimal_rounding {
        Down | HalfEven | HalfUp | HalfDown => false
        Ceiling => !negative
        Floor => negative
        Up => true
        ZeroFiveUp => true
      }
      (if increment { dec_coeff_from_int(1) } else { dec_coeff_zero() }, true)
    } else {
      round_positive_decimal_div_pow10_repr(
        value.coefficient_repr(),
        exponent_delta.to_int(),
        negative,
        ctx.decimal_rounding,
      )
    }
    flags = { ..flags, inexact, }
    rounded
  } else if exponent_delta < 0L {
    let shift64 = -exponent_delta
    if ctx.precision > 0 &&
      shift64 > (ctx.precision - value.coefficient_repr().digits10()).to_int64() {
      return (Decimal::nan(precision~), invalid_flags())
    }
    let shift = shift64.to_int()
    dec_coeff_shift_power10_repr(value.coefficient_repr(), shift)
  } else {
    value.coefficient_repr()
  }
  if ctx.precision > 0 && coeff.digits10() > ctx.precision {
    return (Decimal::nan(precision~), invalid_flags())
  }
  if target.to_int64() > ctx.e_max.to_int64() - coeff.digits10().to_int64() + 1L {
    return (Decimal::nan(precision~), invalid_flags())
  }
  let (result, final_flags) = finalize_finite_ctx(
    finite_with_exponent_repr(negative, coeff, target, precision),
    flags,
    ctx,
  )
  let final_flags = { ..final_flags, underflow: false, }
  (result, final_flags)
}

///|
pub fn Decimal::to_integral_exact_ctx(
  self : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  match self.classify() {
    FpClass::NaN => quiet_nan_operand(self, ctx)
    FpClass::Infinity =>
      (
        self.with_precision_round(
          finite_precision_for(bigint_one(), ctx),
          ctx.decimal_rounding,
        ),
        DecimalFlags::new(),
      )
    FpClass::Finite => to_integral_finite(self, ctx)
  }
}

///|
// roundToIntegral of a finite operand. IEEE 754-2019 §5.9 defines it for an
// operand in the destination format (at most p digits), and for such an
// operand this is its result. An operand longer than the precision is not a
// value of the format, so §5.9 does not cover it and the result is
// implementation-defined. The behaviour chosen here is GDA-style (General
// Decimal Arithmetic rounds at the operand's own precision): an operand with
// a non-negative exponent is already an integer and is returned unchanged,
// and an operand with a fraction is quantized to exponent 0 at a working
// precision of max(p, its digit count), so the integral part is never rounded
// to the context precision and the result is never invalid. In a subset
// context the operand is first rounded to the precision (lost digits).
fn to_integral_finite(
  value : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  if !value.is_finite() {
    return (value, DecimalFlags::new())
  }
  if value.exponent10() >= 0 {
    // An integer is unchanged (GDA 1.70 p.39). Apply the interchange
    // fold only where it preserves the value. An integer outside the
    // exponent range must not overflow just because it has few digits.
    if ctx.clamp &&
      (
        ctx.precision <= 0 ||
        value.coefficient_repr().digits10() <= ctx.precision
      ) &&
      (
        value.coefficient_repr().is_zero() ||
        adjusted_exponent64(value) <= ctx.e_max.to_int64()
      ) {
      return value.apply_ctx(ctx)
    }
    return (
      value.with_stored_precision(
        finite_precision_for_coeff(value.coefficient_repr(), ctx),
      ),
      DecimalFlags::new(),
    )
  }
  // For a negative exponent the rounded integer has at most as many
  // digits as the operand, even after a carry. Allow exponent 0 at that
  // working precision so quantize neither rejects the integer nor appends
  // fractional zeros just because the precision was widened.
  let work_ctx = if ctx.precision > 0 {
    let precision = Int32::max(
      ctx.precision,
      value.coefficient_repr().digits10(),
    )
    { ..ctx, precision, e_max: Int32::max(ctx.e_max, precision - 1), }
  } else {
    ctx
  }
  let (result, flags) = quantize_finite_to_exponent(
    value,
    0,
    finite_precision_for_coeff(value.coefficient_repr(), work_ctx),
    work_ctx,
  )
  // A context whose own Etop is negative still folds a representable
  // integer at its original precision.
  if ctx.clamp &&
    ctx.precision - 1 > ctx.e_max &&
    result.coefficient_repr().digits10() - 1 <= ctx.e_max {
    return finalize_finite_ctx(
      result.with_stored_precision(ctx.precision),
      flags,
      ctx,
    )
  }
  (result, flags)
}

///|
pub fn Decimal::to_integral_value_ctx(
  self : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  match self.classify() {
    FpClass::NaN => quiet_nan_operand(self, ctx)
    FpClass::Infinity =>
      (
        self.with_precision_round(
          finite_precision_for(bigint_one(), ctx),
          ctx.decimal_rounding,
        ),
        DecimalFlags::new(),
      )
    FpClass::Finite => {
      // Only the rounding to an integer is silent.
      let (value, flags) = to_integral_finite(self, ctx)
      (value, { ..flags, inexact: false, })
    }
  }
}
