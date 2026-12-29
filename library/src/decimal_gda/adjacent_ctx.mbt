///|
// Public adjacent-value and logb context operations.

fn signed_units_at_quantum_repr(
  value : Decimal,
  quantum : Int32,
) -> ((Bool, DecCoeff), (Bool, DecCoeff), Bool) {
  let shift = value.exponent10().to_int64() - quantum.to_int64()
  if shift >= 0 {
    let units = dec_coeff_shift_power10_repr(
      value.coefficient_repr(),
      shift.to_int(),
    )
    let signed = (value.is_signed(), units)
    return (signed, signed, true)
  }
  let scale = -shift
  let (quotient, exact) = if scale >=
    value.coefficient_repr().digits10().to_int64() {
    (dec_coeff_zero(), false)
  } else {
    // Truncating the magnitude gives the units toward zero. Only whether
    // a nonzero digit was discarded matters for the opposite neighbor.
    let (units, inexact) = dec_coeff_round_div_pow10(
      value.coefficient_repr(),
      scale.to_int(),
      false,
      Down,
    )
    (units, !inexact)
  }
  if value.is_signed() {
    let ceil = if quotient.is_zero() && !exact {
      (false, dec_coeff_zero())
    } else {
      (true, quotient)
    }
    let floor = if exact {
      ceil
    } else {
      (true, dec_coeff_magnitude_add_unit(quotient, 1))
    }
    (floor, ceil, exact)
  } else {
    let floor = (false, quotient)
    let ceil = if exact {
      floor
    } else {
      (false, dec_coeff_magnitude_add_unit(quotient, 1))
    }
    (floor, ceil, exact)
  }
}

///|
fn next_quantum(
  value : Decimal,
  adjusted : Int64,
  ctx : DecimalContext,
  toward_positive : Bool,
) -> Int32 {
  let precision = finite_precision_for_coeff(value.coefficient_repr(), ctx)
  let moving_away_from_zero = if value.is_signed() {
    !toward_positive
  } else {
    toward_positive
  }
  // Only an exact power of ten has finer spacing toward zero.
  // The kernel predicate covers positive powers, so include 10^0 here.
  let boundary_adjust = if !moving_away_from_zero &&
    (
      value.coefficient_repr() is DecCoeff::Small(1UL) ||
      is_power_of_ten_coeff(value.coefficient_repr())
    ) {
    0
  } else {
    1
  }
  Int32::max(
    etiny(ctx),
    decimal_int_from_int64_clamped(
      adjusted - precision.to_int64() + boundary_adjust.to_int64(),
    ),
  )
}

///|
fn next_toward_flags(
  source : Decimal,
  result : Decimal,
  ctx : DecimalContext,
) -> DecimalFlags {
  guard source.is_finite() else { return DecimalFlags::new() }
  if result.is_infinite() {
    return {
      ..DecimalFlags::new(),
      overflow: true,
      rounded: true,
      inexact: true,
    }
  }
  guard result.is_finite() else { return DecimalFlags::new() }
  if result.coefficient_repr().is_zero() {
    {
      ..DecimalFlags::new(),
      underflow: true,
      subnormal: true,
      inexact: true,
      rounded: true,
      clamped: !source.coefficient_repr().is_zero(),
    }
  } else if adjusted_exponent64(result) < ctx.e_min.to_int64() {
    {
      ..DecimalFlags::new(),
      underflow: true,
      subnormal: true,
      inexact: true,
      rounded: true,
    }
  } else {
    DecimalFlags::new()
  }
}

///|
fn finite_next_candidate_repr(
  negative : Bool,
  magnitude : DecCoeff,
  quantum : Int32,
  precision : Int32,
) -> Decimal {
  let extra_digits = magnitude.digits10() - precision
  let (magnitude2, exponent10, _) = if extra_digits > 0 {
    trim_trailing_decimal_zeros_repr(magnitude, quantum, max_drop=extra_digits)
  } else {
    (magnitude, quantum, 0)
  }
  finite_with_exponent_repr(negative, magnitude2, exponent10, precision)
}

///|
fn max_finite_for(ctx : DecimalContext, negative : Bool) -> Decimal {
  let precision = finite_precision_for_default(ctx)
  finite_with_exponent_repr(
    negative,
    dec_coeff_magnitude_sub_unit(dec_coeff_power10_repr(precision), 1),
    etop(ctx, precision),
    precision,
  )
}

///|
// At infinity or beyond Emax the inward neighbor is the finite endpoint,
// and the outward neighbor is infinity. No alignment at precision p is needed.
fn next_outside_range(
  negative : Bool,
  ctx : DecimalContext,
  toward_positive : Bool,
) -> (Decimal, DecimalFlags) {
  let result = if toward_positive == negative {
    max_finite_for(ctx, negative)
  } else {
    Decimal::inf(negative~, precision=finite_precision_for_default(ctx))
  }
  (result, DecimalFlags::new())
}

///|
fn decimal_next(
  value : Decimal,
  ctx : DecimalContext,
  toward_positive : Bool,
) -> (Decimal, DecimalFlags) {
  let precision = finite_precision_for_default(ctx)
  match value.classify() {
    FpClass::NaN => quiet_nan_operand(value, ctx)
    FpClass::Infinity =>
      next_outside_range(value.is_signed(), ctx, toward_positive)
    FpClass::Finite =>
      if value.coefficient_repr().is_zero() {
        // The neighbors of either zero depend only on the destination format.
        (
          finite_with_exponent_repr(
            !toward_positive,
            dec_coeff_from_int(1),
            etiny(ctx),
            precision,
          ),
          DecimalFlags::new(),
        )
      } else {
        let adjusted = adjusted_exponent64(value)
        if adjusted > ctx.e_max.to_int64() {
          return next_outside_range(value.is_signed(), ctx, toward_positive)
        }
        let quantum = next_quantum(value, adjusted, ctx, toward_positive)
        let (floor_units, ceil_units, exact) = signed_units_at_quantum_repr(
          value, quantum,
        )
        let (units_negative, units_magnitude) = if toward_positive {
          if exact {
            dec_coeff_signed_step_unit_repr(ceil_units.0, ceil_units.1, true)
          } else {
            ceil_units
          }
        } else if exact {
          dec_coeff_signed_step_unit_repr(floor_units.0, floor_units.1, false)
        } else {
          floor_units
        }
        if units_magnitude.is_zero() {
          return (
            finite_with_exponent_repr(
              value.is_signed(),
              dec_coeff_zero(),
              quantum,
              precision,
            ),
            DecimalFlags::new(),
          )
        }
        let candidate = finite_next_candidate_repr(
          units_negative, units_magnitude, quantum, precision,
        )
        if adjusted_exponent64(candidate) > ctx.e_max.to_int64() {
          (
            Decimal::inf_with_sign(
              if candidate.is_signed() {
                Sign::Negative
              } else {
                Sign::Positive
              },
              precision~,
            ),
            DecimalFlags::new(),
          )
        } else {
          (candidate, DecimalFlags::new())
        }
      }
  }
}

///|
fn logb_finite_result_ctx(
  adjusted : Int32,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  // GDA decNumberLogB computes rhs->exponent + rhs->digits - 1 and lays that
  // Int out with decNumberFromInt32 (decNumber.c lines 1333-1352). Keep the
  // same adjusted-exponent value and decimal-unit layout throughout here.
  let negative = adjusted < 0
  let precision = finite_precision_for_coeff(dec_coeff_zero(), ctx)
  let mut magnitude = dec_coeff_from_int_magnitude(adjusted)
  let mut exponent10 = 0
  let mut flags = DecimalFlags::new()
  let digits = magnitude.digits10()
  if ctx.precision > 0 && digits > precision {
    let shift = digits - precision
    let (rounded, inexact) = round_positive_decimal_div_pow10_repr(
      magnitude,
      shift,
      negative,
      ctx.decimal_rounding,
    )
    flags = { ..flags, rounded: true, }
    if inexact {
      flags = { ..flags, inexact: true, }
    }
    exponent10 += shift
    magnitude = rounded
    if magnitude.digits10() > precision {
      exponent10 += 1
      magnitude = dec_coeff_div_rem_by_unit_repr(magnitude, 10).0
    }
  }
  finalize_finite_ctx(
    finite_with_exponent_repr(negative, magnitude, exponent10, precision),
    flags,
    ctx,
  )
}

///|
fn Decimal::next_plus(
  self : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  decimal_next(self, ctx, true)
}

///|
fn Decimal::next_minus(
  self : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  decimal_next(self, ctx, false)
}

///|
fn Decimal::next_toward(
  self : Decimal,
  other : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  match quiet_nan_pair_for_next_toward(self, other, ctx) {
    Some(result) => result
    None => {
      let cmp = self.compare(other)
      if cmp == 0 {
        if self.is_finite() &&
          other.is_finite() &&
          self.coefficient_repr().is_zero() &&
          other.coefficient_repr().is_zero() {
          (self.with_sign_bit(other.is_signed()), DecimalFlags::new())
        } else {
          (self, DecimalFlags::new())
        }
      } else {
        let toward_positive = cmp < 0
        let (next, next_flags) = decimal_next(self, ctx, toward_positive)
        (next, next_flags.combine(next_toward_flags(self, next, ctx)))
      }
    }
  }
}

///|
fn Decimal::logb_ctx(
  self : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  let precision = finite_precision_for_default(ctx)
  match self.classify() {
    FpClass::NaN => quiet_nan_operand(self, ctx)
    FpClass::Infinity =>
      (Decimal::inf_with_sign(Sign::Positive, precision~), DecimalFlags::new())
    FpClass::Finite =>
      if self.coefficient_repr().is_zero() {
        (
          Decimal::inf_with_sign(Sign::Negative, precision~),
          { ..DecimalFlags::new(), division_by_zero: true, },
        )
      } else {
        let adjusted = adjusted_exponent(self)
        logb_finite_result_ctx(adjusted, ctx)
      }
  }
}
