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
fn Decimal::divide_integer(
  self : Decimal,
  other : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  let (lhs, rhs, operand_flags) = prepare_binary_operands_for_context(
    self, other, ctx,
  )
  let result = lhs.divide_integer_impl(rhs, ctx)
  (result.0, operand_flags.combine(result.1))
}

///|
fn Decimal::divide_integer_impl(
  self : Decimal,
  other : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  let precision = finite_precision_for_default(ctx)
  match quiet_nan_pair(self, other, ctx) {
    Some(result) => result
    None =>
      match (self.classify(), other.classify()) {
        (FpClass::Infinity, FpClass::Finite) if other.is_zero() =>
          (
            Decimal::inf_with_sign(
              if self.is_signed() != other.is_signed() {
                Sign::Negative
              } else {
                Sign::Positive
              },
              precision~,
            ),
            DecimalFlags::new(),
          )
        (_, FpClass::Finite) if other.is_zero() =>
          if self.is_zero() {
            (Decimal::nan_raw(precision~), div_zero_flags(true))
          } else {
            (
              Decimal::inf_with_sign(
                if self.is_signed() != other.is_signed() {
                  Sign::Negative
                } else {
                  Sign::Positive
                },
                precision~,
              ),
              div_zero_flags(false),
            )
          }
        (FpClass::Infinity, FpClass::Finite) =>
          (
            Decimal::inf_with_sign(
              if self.is_signed() != other.is_signed() {
                Sign::Negative
              } else {
                Sign::Positive
              },
              precision~,
            ),
            DecimalFlags::new(),
          )
        (FpClass::Finite, FpClass::Infinity) => {
          let zero = finite_with_exponent_repr(
            self.is_signed() != other.is_signed(),
            dec_coeff_zero(),
            0,
            precision,
          )
          if ctx.extended && ctx.clamp && ctx.precision > 0 {
            finalize_finite_ctx(zero, DecimalFlags::new(), ctx)
          } else {
            (zero, DecimalFlags::new())
          }
        }
        (FpClass::Infinity, FpClass::Infinity) =>
          (Decimal::nan_raw(precision~), invalid_flags())
        (FpClass::Finite, FpClass::Finite) =>
          decimal_integer_quotient(self, other, ctx)
        (FpClass::NaN, _) | (_, FpClass::NaN) =>
          (Decimal::nan_raw(precision~), invalid_flags())
      }
  }
}

///|
/// Both remainder operations prepare the operands first. Only a finite
/// dividend and a nonzero finite divisor proceed to the quotient.
fn remainder_special(
  lhs : Decimal,
  rhs : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags)? {
  if quiet_nan_pair(lhs, rhs, ctx) is Some(result) {
    return Some(result)
  }
  if lhs.is_infinite() {
    return Some(
      (
        Decimal::nan_raw(precision=finite_precision_for_default(ctx)),
        invalid_flags(),
      ),
    )
  }
  if rhs.is_infinite() {
    return Some(apply_finite_ctx(lhs, ctx))
  }
  if rhs.is_zero() {
    let flags = if lhs.is_zero() {
      div_zero_flags(true)
    } else {
      invalid_flags()
    }
    return Some(
      (Decimal::nan_raw(precision=finite_precision_for_default(ctx)), flags),
    )
  }
  None
}

///|
/// A zero remainder inherits the dividend's sign in extended mode. Subset
/// arithmetic canonicalizes it to positive zero with exponent zero.
fn finish_remainder(
  lhs : Decimal,
  negative : Bool,
  magnitude : DecCoeff,
  target : Int32,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  let zero = magnitude.is_zero()
  if zero && !ctx.extended {
    return (
      Decimal::zero_raw(precision=finite_precision_for_default(ctx)),
      DecimalFlags::new(),
    )
  }
  normalize_decimal_parts_ctx_repr(
    if zero {
      lhs.is_signed()
    } else {
      negative
    },
    magnitude,
    target,
    ctx,
  )
}

///|
fn Decimal::remainder(
  self : Decimal,
  other : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  let (lhs, rhs, operand_flags) = prepare_binary_operands_for_context(
    self, other, ctx,
  )
  if remainder_special(lhs, rhs, ctx) is Some((value, flags)) {
    return (value, operand_flags.combine(flags))
  }
  let (quotient, quotient_flags0) = decimal_integer_quotient(
    lhs,
    rhs,
    ctx,
    clamp_zero=false,
  )
  let quotient_flags = operand_flags.combine(quotient_flags0)
  if quotient.is_nan() || quotient_flags.has_error() {
    return (quotient, quotient_flags)
  }
  if quotient.is_zero() {
    let (value, flags) = zero_quotient_remainder_result(lhs, rhs, ctx)
    return (value, quotient_flags.combine(flags))
  }
  // The quotient rounded to the context may have overflowed or been
  // clamped, and its flags describe it, not the remainder. The remainder
  // is taken with the exact integer quotient, under the operand flags.
  let exact_quotient = decimal_exact_integer_quotient_repr(lhs, rhs)
  let (lhs_units, rhs_units, target) = decimal_division_common_magnitude_units(
    lhs, rhs,
  )
  let product = dec_coeff_multiply_repr(exact_quotient, rhs_units)
  // lhs - q * rhs with q of sign lhs.negative != rhs.negative, so the
  // subtracted term has the sign of -lhs.
  let (exact_negative, exact_magnitude) = dec_coeff_signed_add_repr(
    lhs.is_signed(),
    lhs_units,
    !lhs.is_signed(),
    product,
  )
  let (value, flags) = finish_remainder(
    lhs, exact_negative, exact_magnitude, target, ctx,
  )
  (value, operand_flags.combine(flags))
}

///|
fn Decimal::remainder_near(
  self : Decimal,
  other : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  let (lhs, rhs, operand_flags) = prepare_binary_operands_for_context(
    self, other, ctx,
  )
  if remainder_special(lhs, rhs, ctx) is Some((value, flags)) {
    return (value, operand_flags.combine(flags))
  }
  // GDA remainder-near is defined only when the nearest integer quotient has
  // at most `precision` digits (division impossible otherwise). The quotient
  // is internal: it decides that and nothing else, so its rounding, overflow
  // or clamping flags never reach the delivered remainder.
  let (quotient, quotient_flags0) = decimal_nearest_integer_quotient(
    lhs, rhs, ctx, true,
  )
  let quotient_error_flags = operand_flags.combine(quotient_flags0)
  if quotient.is_nan() || quotient_error_flags.has_error() {
    return (quotient, quotient_error_flags)
  }
  let quotient_flags = operand_flags.combine(
    divide_integer_zero_quotient_flags(lhs, rhs, ctx),
  )
  if finite_nearest_integer_quotient_is_zero(lhs, rhs) {
    let (value, flags) = zero_quotient_remainder_result(lhs, rhs, ctx)
    return (value, quotient_flags.combine(flags))
  }
  let (exact_negative, exact_magnitude, target) = decimal_nearest_remainder_parts(
    lhs, rhs,
  )
  let (value, flags) = finish_remainder(
    lhs, exact_negative, exact_magnitude, target, ctx,
  )
  (value, quotient_flags.combine(flags))
}

///|
fn Decimal::quantize(
  self : Decimal,
  quantum : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  let (lhs, rhs, operand_flags) = prepare_binary_operands_for_context(
    self, quantum, ctx,
  )
  let result = lhs.quantize_impl(rhs, ctx)
  (result.0, operand_flags.combine(result.1))
}

///|
fn Decimal::quantize_impl(
  self : Decimal,
  quantum : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  let precision = finite_precision_for_coeff(self.coefficient_repr(), ctx)
  match quiet_nan_pair(self, quantum, ctx) {
    Some(result) => result
    None =>
      match (self.classify(), quantum.classify()) {
        (FpClass::Infinity, FpClass::Infinity) =>
          (
            self.with_precision_raw(precision, ctx.rounding),
            DecimalFlags::new(),
          )
        (FpClass::Infinity, _) | (_, FpClass::Infinity) =>
          (Decimal::nan_raw(precision~), invalid_flags())
        (FpClass::Finite, FpClass::Finite) => {
          let target = if !ctx.extended &&
            quantum.is_finite() &&
            !quantum.coefficient_repr().is_zero() &&
            quantum.exponent10() < -999_999_999 {
            0
          } else {
            quantum.exponent10()
          }
          quantize_finite_to_exponent(self, target, precision, ctx)
        }
        (FpClass::NaN, _) | (_, FpClass::NaN) =>
          (Decimal::nan_raw(precision~), invalid_flags())
      }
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
  let lower = if ctx.extended { etiny(ctx) } else { ctx.e_min }
  guard target >= lower && target <= ctx.e_max else {
    return (Decimal::nan_raw(precision~), invalid_flags())
  }
  let negative = value.is_signed()
  if value.coefficient_repr().is_zero() {
    // A zero takes the exponent asked for (at most `e_max`, the bound of
    // `decQuantizeOp` for a one-digit zero), and then the finishing step of
    // decNumber (`decFinalize`) folds an exponent above `e_max - precision + 1`
    // down under `clamp` and raises Clamped, as every other zero result does
    // (issue 419).
    if ctx.clamp && ctx.precision > 0 {
      let top = etop(ctx, precision)
      if target > top {
        return (
          finite_with_exponent_repr(
            negative && ctx.extended,
            dec_coeff_zero(),
            top,
            precision,
          ),
          { ..DecimalFlags::new(), clamped: true, },
        )
      }
    }
    return (
      finite_with_exponent_repr(
        negative && ctx.extended,
        dec_coeff_zero(),
        target,
        precision,
      ),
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
    flags = { ..flags, rounded: true, inexact, }
    rounded
  } else if exponent_delta < 0L {
    let shift64 = -exponent_delta
    if ctx.precision > 0 &&
      shift64 > (ctx.precision - value.coefficient_repr().digits10()).to_int64() {
      return (Decimal::nan_raw(precision~), invalid_flags())
    }
    let shift = shift64.to_int()
    dec_coeff_shift_power10_repr(value.coefficient_repr(), shift)
  } else {
    value.coefficient_repr()
  }
  if ctx.precision > 0 && coeff.digits10() > ctx.precision {
    return (Decimal::nan_raw(precision~), invalid_flags())
  }
  if target.to_int64() > ctx.e_max.to_int64() - coeff.digits10().to_int64() + 1L {
    return (Decimal::nan_raw(precision~), invalid_flags())
  }
  let (result, final_flags) = finalize_finite_ctx(
    finite_with_exponent_repr(negative, coeff, target, precision),
    flags,
    ctx,
  )
  let final_flags = { ..final_flags, underflow: false, }
  if !ctx.extended && result.coefficient_repr().is_zero() {
    (
      finite_with_exponent_repr(false, dec_coeff_zero(), target, precision),
      final_flags,
    )
  } else {
    (result, final_flags)
  }
}

///|
fn Decimal::rescale(
  self : Decimal,
  quantum : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  let (lhs, rhs, operand_flags) = prepare_binary_operands_for_context(
    self, quantum, ctx,
  )
  let result = lhs.rescale_impl(rhs, ctx)
  (result.0, operand_flags.combine(result.1))
}

///|
fn Decimal::rescale_impl(
  self : Decimal,
  quantum : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  let precision = finite_precision_for_coeff(self.coefficient_repr(), ctx)
  match quiet_nan_pair(self, quantum, ctx) {
    Some(result) => result
    None =>
      match (self.classify(), quantum.classify()) {
        (FpClass::Infinity, FpClass::Infinity) =>
          (
            self.with_precision_raw(precision, ctx.rounding),
            DecimalFlags::new(),
          )
        (FpClass::Infinity, _) | (_, FpClass::Infinity) =>
          (Decimal::nan_raw(precision~), invalid_flags())
        (FpClass::Finite, FpClass::Finite) =>
          match decimal_power_gda_integer_count(quantum) {
            Some(target) =>
              quantize_finite_to_exponent(self, target, precision, ctx)
            None => (Decimal::nan_raw(precision~), invalid_flags())
          }
        (FpClass::NaN, _) | (_, FpClass::NaN) =>
          (Decimal::nan_raw(precision~), invalid_flags())
      }
  }
}

///|
fn Decimal::to_integral_exact(
  self : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  match self.classify() {
    FpClass::NaN => quiet_nan_operand(self, ctx)
    FpClass::Infinity =>
      (
        self.with_precision_raw(finite_precision_for_default(ctx), ctx.rounding),
        DecimalFlags::new(),
      )
    FpClass::Finite =>
      if !ctx.extended && self.coefficient_repr().is_zero() {
        (
          Decimal::zero_raw(precision=finite_precision_for_default(ctx)),
          DecimalFlags::new(),
        )
      } else if !ctx.extended && self.exponent10() >= 0 {
        self.apply_ctx(ctx)
      } else {
        to_integral_finite(self, ctx)
      }
  }
}

///|
// GDA round-to-integral of a finite operand (decNumberToIntegralExact): an
// operand with a non-negative exponent is already an integer and is not
// rounded; otherwise it is quantized to exponent 0 with the working
// precision widened to the operand's length, so the integral part is never
// rounded to the context precision and the result is never invalid. In a
// subset context the operand is first rounded to the precision (lost digits).
fn to_integral_finite(
  value : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  let (operand, operand_flags) = prepare_operand_for_context(value, ctx)
  if !operand.is_finite() {
    return (operand, operand_flags)
  }
  if operand.exponent10() >= 0 {
    // An integer is unchanged (GDA 1.70 p.39). Apply the interchange
    // fold only where it preserves the value. An integer outside the
    // exponent range must not overflow just because it has few digits.
    if !ctx.extended ||
      (
        ctx.clamp &&
        (
          ctx.precision <= 0 ||
          operand.coefficient_repr().digits10() <= ctx.precision
        ) &&
        (
          operand.coefficient_repr().is_zero() ||
          adjusted_exponent64(operand) <= ctx.e_max.to_int64()
        )
      ) {
      let (result, flags) = operand.apply_ctx(ctx)
      return (result, operand_flags.combine(flags))
    }
    return (
      operand.with_stored_precision(
        finite_precision_for_coeff(operand.coefficient_repr(), ctx),
      ),
      operand_flags,
    )
  }
  // For a negative exponent the rounded integer has at most as many
  // digits as the operand, even after a carry. Allow exponent 0 at that
  // working precision so quantize neither rejects the integer nor appends
  // fractional zeros just because the precision was widened.
  let work_ctx = if ctx.extended && ctx.precision > 0 {
    let precision = Int32::max(
      ctx.precision,
      operand.coefficient_repr().digits10(),
    )
    { ..ctx, precision, e_max: Int32::max(ctx.e_max, precision - 1), }
  } else {
    ctx
  }
  let (result, flags) = operand.quantize(
    Decimal::one_raw(precision=finite_precision_for_default(ctx)),
    work_ctx,
  )
  // A context whose own Etop is negative still folds a representable
  // integer at its original precision.
  if ctx.extended &&
    ctx.clamp &&
    ctx.precision - 1 > ctx.e_max &&
    result.coefficient_repr().digits10() - 1 <= ctx.e_max {
    return finalize_finite_ctx(
      result.with_stored_precision(ctx.precision),
      operand_flags.combine(flags),
      ctx,
    )
  }
  (result, operand_flags.combine(flags))
}

///|
fn Decimal::to_integral_value(
  self : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  match self.classify() {
    FpClass::NaN => quiet_nan_operand(self, ctx)
    FpClass::Infinity =>
      (
        self.with_precision_raw(finite_precision_for_default(ctx), ctx.rounding),
        DecimalFlags::new(),
      )
    FpClass::Finite =>
      if !ctx.extended && self.coefficient_repr().is_zero() {
        (
          Decimal::zero_raw(precision=finite_precision_for_default(ctx)),
          DecimalFlags::new(),
        )
      } else if !ctx.extended && self.exponent10() >= 0 {
        self.apply_ctx(ctx)
      } else {
        let (value, flags) = to_integral_finite(self, ctx)
        // Only the rounding to an integer is silent; digits lost by a
        // subset operand are still reported.
        if flags.lost_digits {
          (value, flags)
        } else {
          (value, { ..flags, rounded: false, inexact: false, })
        }
      }
  }
}

///|
/// The same datum: the same class, sign, coefficient and exponent (for a NaN: the
/// same payload and the same kind, quiet or signaling) and the same precision
/// attribute. Two members of one cohort (`2.5` and `2.50`) are equal by `==` and
/// not identical; two NaNs with the same payload are identical although `==` and
/// `compare` treat every NaN alike. It is `compare_total` being 0 together with
/// equal precision attributes (GDA defines `compare_total` without a precision).
/// The attribute is part of it because the plain operators round to the larger
/// attribute of their operands: `identical(x, y)` implies the same result of every
/// function.
pub fn Decimal::identical(self : Decimal, other : Decimal) -> Bool {
  self.classify() == other.classify() &&
  self.is_signed() == other.is_signed() &&
  self.is_snan() == other.is_snan() &&
  self.exponent10() == other.exponent10() &&
  self.precision() == other.precision() &&
  dec_coeff_compare_repr(self.coefficient_repr(), other.coefficient_repr()) == 0
}
