///|
// Public arithmetic and sqrt APIs.

///|

///|
fn add_finite_values_ctx(
  lhs_value : Decimal,
  rhs_value : Decimal,
  ctx : DecimalContext,
  allow_shortcuts~ : Bool = true,
) -> (Decimal, DecimalFlags) {
  guard lhs_value.is_finite() && rhs_value.is_finite() else {
    abort("add_finite_ctx expects finite operands")
  }
  if lhs_value.is_zero() && rhs_value.is_zero() {
    let precision = finite_precision_for_default(ctx)
    let negative = if ctx.decimal_rounding == DecimalRoundingMode::Floor {
      lhs_value.is_signed() || rhs_value.is_signed()
    } else {
      lhs_value.is_signed() && rhs_value.is_signed()
    }
    let preferred_zero_exponent = Int32::min(
      lhs_value.exponent10(),
      rhs_value.exponent10(),
    )
    let zero_exponent = if ctx.precision > 0 &&
      preferred_zero_exponent < etiny(ctx) {
      etiny(ctx)
    } else {
      preferred_zero_exponent
    }
    let zero = finite_with_exponent(
      negative,
      bigint_zero(),
      zero_exponent,
      precision,
    )
    let zero_flags = if ctx.precision > 0 &&
      preferred_zero_exponent < etiny(ctx) {
      { ..DecimalFlags::new(), clamped: true, }
    } else {
      DecimalFlags::new()
    }
    return finalize_finite_ctx(zero, zero_flags, ctx)
  }
  if lhs_value.is_zero() || rhs_value.is_zero() {
    let zero = if lhs_value.is_zero() { lhs_value } else { rhs_value }
    let nonzero = if lhs_value.is_zero() { rhs_value } else { lhs_value }
    if ctx.extended && ctx.precision > 0 {
      // The exact sum is the nonzero operand, with the smaller exponent as its
      // ideal exponent. Moving it towards that exponent by at most p + 1 -
      // digits places and normalizing once rounds and clamps the delivered
      // result only, so an exact product in fma no longer reports a clamp
      // that its own exponent would have needed.
      let preferred = Int32::min(zero.exponent10(), nonzero.exponent10())
      let room = Int32::max(
        0,
        ctx.precision + 1 - nonzero.coefficient_repr().digits10(),
      )
      let shift = Int64::min(
        nonzero.exponent10().to_int64() - preferred.to_int64(),
        room.to_int64(),
      ).to_int()
      return normalize_decimal_parts_ctx_repr(
        nonzero.is_signed(),
        dec_coeff_shift_power10_repr(nonzero.coefficient_repr(), shift),
        nonzero.exponent10() - shift,
        ctx,
      )
    }
    let (base, base_flags) = apply_finite_ctx(nonzero, ctx)
    guard base_flags.has_error() == false &&
      base.is_finite() &&
      !base.coefficient_repr().is_zero() else {
      return (base, base_flags)
    }
    let preferred_exponent = if ctx.extended {
      Int32::min(zero.exponent10(), base.exponent10())
    } else {
      Int32::min(base.exponent10(), Int32::max(0, zero.exponent10()))
    }
    if preferred_exponent < base.exponent10() && ctx.precision > 0 {
      let digits = base.coefficient_repr().digits10()
      let wanted_shift = base.exponent10() - preferred_exponent
      if digits + wanted_shift <= ctx.precision {
        let shifted = finite_with_exponent_repr(
          base.is_signed(),
          dec_coeff_shift_power10_repr(base.coefficient_repr(), wanted_shift),
          preferred_exponent,
          base.precision(),
        )
        return finalize_finite_ctx(shifted, base_flags, ctx)
      }
      let available_shift = Int32::max(0, ctx.precision - digits)
      if ctx.extended {
        let shifted = if available_shift > 0 {
          finite_with_exponent_repr(
            base.is_signed(),
            dec_coeff_shift_power10_repr(
              base.coefficient_repr(),
              available_shift,
            ),
            base.exponent10() - available_shift,
            base.precision(),
          )
        } else {
          base
        }
        return finalize_finite_ctx(
          shifted,
          { ..base_flags, rounded: true, },
          ctx,
        )
      }
    }
    return (base, base_flags)
  }
  if ctx.precision > 0 && allow_shortcuts {
    let self_adjusted = adjusted_exponent(lhs_value)
    let other_adjusted = adjusted_exponent(rhs_value)
    let precision = finite_precision_for_default(ctx)
    let (high, high_adjusted, low_adjusted) = if self_adjusted >= other_adjusted {
      (lhs_value, self_adjusted, other_adjusted)
    } else {
      (rhs_value, other_adjusted, self_adjusted)
    }
    // `target_exponent - precision` and `target_exponent - 2` below must stay
    // in Int32; within about 2 * precision of the smallest exponent they wrap to
    // a large positive number and the sub-ulp tests fire for an addend that is
    // not below the last retained digit (#896 family, #897). The operands in that
    // band take the exact route, which works at the lowest exponent of the two.
    // The Etiny of the plain context (-2,147,483,645) is not changed.
    let shortcut_ok = high_adjusted.to_int64() - 2L * precision.to_int64() - 1L >=
      -2147483648L
    let target_exponent = high_adjusted - precision + 1
    let low = if high == lhs_value { rhs_value } else { lhs_value }
    if shortcut_ok &&
      low_adjusted < target_exponent &&
      ctx.decimal_rounding != DecimalRoundingMode::ZeroFiveUp {
      let (base, base_flags) = apply_finite_ctx(high, ctx)
      // GDA 1.70, Exceptional conditions, Overflow: the condition is judged on
      // the adjusted exponent of the result after rounding, that is, of the
      // sum, not of `high` alone. An addend of the same sign only moves the
      // sum away from zero, so the sum overflows whenever `high` does. An
      // addend of the opposite sign can pull the sum back below e_max, and only
      // when precision >= 2 and `high` is at least two decades beyond e_max is
      // the sum (more than 0.9 * 10^adj(high)) certain to stay beyond it.
      // Every other extended case takes the exact path below. A non-extended
      // context rounds each operand to the precision first (GDA 1.70, Appendix
      // A), so an operand cannot round past e_max inside the operation, and
      // that path keeps the shortcut it always had.
      let overflow_is_certain = if ctx.extended {
        low.is_signed() == high.is_signed() ||
        (precision >= 2 && high_adjusted >= ctx.e_max + 2)
      } else {
        !(high_adjusted == ctx.e_max + 1 && low.is_signed() != high.is_signed())
      }
      if base_flags.overflow && overflow_is_certain {
        return (base, base_flags)
      }
      if base_flags == DecimalFlags::new() &&
        base.is_finite() &&
        !base.coefficient_repr().is_zero() &&
        !(low.is_signed() != base.is_signed() &&
        dec_coeff_compare_repr(
          remove_factor10_repr(base.coefficient_repr(), 0).0,
          dec_coeff_from_int(1),
        ) ==
        0) {
        return exact_base_small_addend_result(base, target_exponent, low, ctx)
      }
    }
    let can_absorb = shortcut_ok && low_adjusted < target_exponent - precision
    // Absorb the low operand as a sticky unit. Every rounding boundary of the
    // sum (the result grid, its midpoints, and those of the grid one digit
    // finer that a cancellation can reach) and every digit of `high` lies on
    // the grid of 10^sticky_limit. A nonzero `low` below that grid therefore
    // places the sum strictly between the same two neighbours as
    // `high + sign(low) * 10^(sticky_limit - 1)`, so rounding the latter
    // rounds the sum correctly in every mode.
    let sticky_limit = Int32::min(high.exponent10(), target_exponent - 2)
    if can_absorb && ctx.extended && low_adjusted < sticky_limit {
      let sticky_exponent = sticky_limit - 1
      let units = dec_coeff_shift_power10_repr(
        high.coefficient_repr(),
        high.exponent10() - sticky_exponent,
      )
      let magnitude = if low.is_signed() == high.is_signed() {
        dec_coeff_magnitude_add_unit(units, 1)
      } else {
        dec_coeff_magnitude_sub_unit(units, 1)
      }
      let (value, flags) = normalize_decimal_parts_ctx_repr(
        high.is_signed(),
        magnitude,
        sticky_exponent,
        ctx,
      )
      let sticky_adjusted = sticky_exponent.to_int64() +
        magnitude.digits10().to_int64() -
        1L
      return if sticky_adjusted < ctx.e_min.to_int64() && flags.inexact {
        (value, { ..flags, subnormal: true, underflow: true, })
      } else {
        (value, flags)
      }
    }
    if can_absorb &&
      !ctx.extended &&
      low.is_signed() != high.is_signed() &&
      dec_coeff_compare_repr(
        remove_factor10_repr(high.coefficient_repr(), 0).0,
        dec_coeff_from_int(1),
      ) ==
      0 {
      // GDA 1.70, page 56 (Appendix A): the sum is rounded counting from the
      // position of the most significant digit of the operands. A power of ten
      // minus an addend far below it loses its leading digit, and the absorb
      // route below would count from the digit of the result instead (p = 1,
      // Down: `1E+8 - 1E+6` gave 9E+7, the virtual-digit route gives 0 for
      // `1E+8 - 1E+7`; #898, the text wins over decNumber, as in #754). Any
      // addend of that sign below a tenth of the last retained place rounds the
      // same way, so a stand-in two places below that place is added by the
      // virtual-digit route, which has no gap too large to hold.
      let stand_in = finite_with_exponent_repr(
        low.is_signed(),
        dec_coeff_from_int(1),
        target_exponent - 2,
        low.precision(),
      )
      return add_finite_values_ctx(high, stand_in, ctx, allow_shortcuts=false)
    }
    if can_absorb && !ctx.extended {
      let preferred_exponent = Int32::min(high.exponent10(), target_exponent)
      let magnitude = dec_coeff_shift_power10_repr(
        high.coefficient_repr(),
        high.exponent10() - preferred_exponent,
      )
      let (base, base_flags) = normalize_decimal_parts_ctx_repr(
        high.is_signed(),
        magnitude,
        preferred_exponent,
        ctx,
      )
      return absorbed_sum_result(high, base, base_flags, low, ctx)
    }
  }
  if exact_aligned_gap_too_large(lhs_value, rhs_value) {
    return invalid_context_result(ctx)
  }
  let target = Int32::min(lhs_value.exponent10(), rhs_value.exponent10())
  let (exact_negative, exact_magnitude) = decimal_exact_aligned_sum_result(
    lhs_value, rhs_value, target,
  )
  let exact_digits = exact_magnitude.digits10()
  let exact_adjusted = if exact_magnitude.is_zero() {
    0L
  } else {
    target.to_int64() + exact_digits.to_int64() - 1L
  }
  let negative = if exact_magnitude.is_zero() {
    ctx.decimal_rounding == DecimalRoundingMode::Floor &&
    (lhs_value.is_signed() || rhs_value.is_signed())
  } else {
    exact_negative
  }
  if !ctx.extended && ctx.precision > 0 {
    let lhs_width = lhs_value.coefficient_repr().digits10() +
      lhs_value.exponent10() -
      target
    let rhs_width = rhs_value.coefficient_repr().digits10() +
      rhs_value.exponent10() -
      target
    let virtual_digits = Int32::max(lhs_width, rhs_width)
    let discard = virtual_digits - ctx.precision
    if discard > 0 &&
      virtual_digits > exact_digits &&
      !exact_magnitude.is_zero() {
      let target_digits = exact_digits - discard
      let (magnitude, exponent10, rounded, inexact) = decimal_round_coeff_to_digits_repr(
        exact_magnitude,
        target,
        target_digits,
        exact_negative,
        ctx.decimal_rounding,
      )
      let (magnitude, exponent10) = if virtual_digits > exact_digits &&
        inexact &&
        dec_coeff_compare_repr(
          remove_factor10_repr(magnitude, 0).0,
          dec_coeff_from_int(1),
        ) ==
        0 &&
        magnitude.digits10() < ctx.precision {
        let shift = ctx.precision - magnitude.digits10()
        (dec_coeff_shift_power10_repr(magnitude, shift), exponent10 - shift)
      } else {
        (magnitude, exponent10)
      }
      let (value, flags) = finalize_finite_ctx(
        finite_with_exponent_repr(
          exact_negative,
          magnitude,
          exponent10,
          finite_precision_for_coeff(magnitude, ctx),
        ),
        { ..DecimalFlags::new(), rounded, inexact, },
        ctx,
      )
      return (value, flags)
    }
  }
  let tiny_limit = etiny(ctx)
  let zero_below_tiny = exact_magnitude.is_zero() &&
    ctx.precision > 0 &&
    target < tiny_limit
  let zero_target = if zero_below_tiny { tiny_limit } else { target }
  let (value, flags) = normalize_decimal_parts_ctx_repr(
    negative, exact_magnitude, zero_target, ctx,
  )
  let flags = if zero_below_tiny { { ..flags, clamped: true, } } else { flags }
  if exact_adjusted < ctx.e_min.to_int64() && flags.inexact {
    (value, { ..flags, subnormal: true, underflow: true, })
  } else {
    (value, flags)
  }
}

///|

///|
fn Decimal::add_ctx(
  self : Decimal,
  other : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  let (lhs, rhs, operand_flags) = prepare_binary_operands_for_context(
    self, other, ctx,
  )
  match quiet_nan_pair(lhs, rhs, ctx) {
    Some((value, flags)) => return (value, operand_flags.combine(flags))
    None => ()
  }
  let result = match (lhs.classify(), rhs.classify()) {
    (FpClass::Infinity, FpClass::Infinity) if lhs.is_signed() != rhs.is_signed() =>
      (
        Decimal::nan_raw(precision=finite_precision_for_default(ctx)),
        invalid_flags(),
      )
    (FpClass::Infinity, _) =>
      (
        lhs.with_precision_raw(finite_precision_for_default(ctx), ctx.rounding),
        DecimalFlags::new(),
      )
    (_, FpClass::Infinity) =>
      (
        rhs.with_precision_raw(finite_precision_for_default(ctx), ctx.rounding),
        DecimalFlags::new(),
      )
    (FpClass::Finite, FpClass::Finite) => add_finite_values_ctx(lhs, rhs, ctx)
    (FpClass::NaN, _) | (_, FpClass::NaN) =>
      // Covered by quiet_nan_pair; keep the match total if the enum grows.
      (
        Decimal::nan_raw(precision=finite_precision_for_default(ctx)),
        invalid_flags(),
      )
  }
  let flags = operand_flags.combine(result.1)
  finish_context_result(result.0, flags, ctx, false)
}

///|
fn Decimal::sub_ctx(
  self : Decimal,
  other : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  match quiet_nan_pair(self, other, ctx) {
    Some(result) => return result
    None => ()
  }
  if !ctx.extended &&
    other.is_finite() &&
    (
      ctx.decimal_rounding == DecimalRoundingMode::Floor ||
      ctx.decimal_rounding == DecimalRoundingMode::Ceiling
    ) &&
    ctx.precision > 0 &&
    other.coefficient_repr().digits10() > ctx.precision {
    // GDA 1.70, page 56: the operand is rounded with its own sign first and the
    // sign is adjusted for the subtraction afterwards; negating first would
    // round the other way. Only Floor and Ceiling depend on the sign, so the
    // other algorithms keep the single rounding of `add_ctx`.
    let (rounded, operand_flags) = round_operand_for_subset(other, ctx)
    let (value, flags) = self.add_ctx(rounded.neg(), ctx)
    return (value, operand_flags.combine(flags))
  }
  self.add_ctx(other.neg(), ctx)
}

///|
fn Decimal::mul_ctx(
  self : Decimal,
  other : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  let (lhs, rhs, operand_flags) = prepare_binary_operands_for_context(
    self, other, ctx,
  )
  let result = lhs.decimal_mul_ctx_impl(rhs, ctx)
  let flags = operand_flags.combine(result.1)
  finish_context_result(result.0, flags, ctx, false)
}

///|
fn Decimal::decimal_mul_ctx_impl(
  self : Decimal,
  other : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  match quiet_nan_pair(self, other, ctx) {
    Some(result) => return result
    None => ()
  }
  match (self.classify(), other.classify()) {
    (FpClass::NaN, _) | (_, FpClass::NaN) =>
      (
        Decimal::nan_raw(precision=finite_precision_for_default(ctx)),
        nan_operand_flags(self, other),
      )
    (FpClass::Infinity, FpClass::Finite)
    | (FpClass::Finite, FpClass::Infinity) =>
      if self.is_zero() || other.is_zero() {
        (
          Decimal::nan_raw(precision=finite_precision_for_default(ctx)),
          invalid_flags(),
        )
      } else {
        (
          Decimal::inf_with_sign(
            if self.is_signed() == other.is_signed() {
              Sign::Positive
            } else {
              Sign::Negative
            },
            precision=finite_precision_for_default(ctx),
          ),
          DecimalFlags::new(),
        )
      }
    (FpClass::Infinity, FpClass::Infinity) =>
      (
        Decimal::inf_with_sign(
          if self.is_signed() == other.is_signed() {
            Sign::Positive
          } else {
            Sign::Negative
          },
          precision=finite_precision_for_default(ctx),
        ),
        DecimalFlags::new(),
      )
    (FpClass::Finite, FpClass::Finite) if self.is_zero() || other.is_zero() =>
      finalize_finite_ctx(
        finite_with_exponent_repr(
          self.is_signed() != other.is_signed(),
          dec_coeff_zero(),
          scaleb_int64_to_int(
            self.exponent10().to_int64() + other.exponent10().to_int64(),
          ),
          finite_precision_for_default(ctx),
        ),
        DecimalFlags::new(),
        ctx,
      )
    (FpClass::Finite, FpClass::Finite) => {
      let exact = dec_coeff_multiply_repr(
        self.coefficient_repr(),
        other.coefficient_repr(),
      )
      normalize_decimal_parts_ctx_wide_repr(
        self.is_signed() != other.is_signed(),
        exact,
        self.exponent10().to_int64() + other.exponent10().to_int64(),
        ctx,
      )
    }
  }
}

///|
fn Decimal::div_ctx(
  self : Decimal,
  other : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  let (lhs, rhs, operand_flags) = prepare_binary_operands_for_context(
    self, other, ctx,
  )
  let result = lhs.decimal_div_ctx_impl(rhs, ctx)
  let flags = operand_flags.combine(result.1)
  finish_context_result(result.0, flags, ctx, true)
}

///|
fn gda_exact_small_division_result(
  dividend : Decimal,
  divisor : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags)? {
  guard dividend.coefficient_repr() is DecCoeff::Small(numerator) &&
    divisor.coefficient_repr() is DecCoeff::Small(denominator) &&
    denominator != 0UL &&
    numerator % denominator == 0UL else {
    return None
  }
  let quotient = DecCoeff::Small(numerator / denominator)
  let precision = finite_precision_for_default(ctx)
  let negative = dividend.is_signed() != divisor.is_signed()
  let preferred_exponent = dividend.exponent10() - divisor.exponent10()
  let adjusted = preferred_exponent.to_int64() +
    quotient.digits10().to_int64() -
    1L
  if adjusted > ctx.e_max.to_int64() {
    return Some(decimal_overflow_result(negative, ctx))
  }
  let exact_unrounded = normalize_decimal_parts_gda_repr(
    negative,
    quotient,
    preferred_exponent,
    quotient.digits10(),
    ctx.decimal_rounding,
  )
  let exact_rounding = exact_result_rounding_flags(
    exact_unrounded, preferred_exponent, ctx,
  )
  let rounded_value = normalize_decimal_parts_gda_repr(
    negative,
    quotient,
    preferred_exponent,
    precision,
    ctx.decimal_rounding,
  )
  if exact_rounding.rounded {
    let prefinal = if exact_result_is_subnormal(exact_unrounded, precision, ctx) {
      exact_unrounded
    } else if !exact_rounding.inexact {
      expand_rounded_exact_cohort_toward_preferred_exponent(
        rounded_value, preferred_exponent, ctx,
      )
    } else {
      expand_inexact_division_cohort(rounded_value, ctx, pad_precision=true)
    }
    let (value, flags) = finalize_finite_ctx(prefinal, exact_rounding, ctx)
    Some((value, with_underflow_for_inexact_subnormal(value, flags, ctx)))
  } else {
    let exact_value = expand_exact_cohort_toward_preferred_exponent(
      rounded_value, preferred_exponent, ctx,
    )
    Some(finalize_finite_ctx(exact_value, DecimalFlags::new(), ctx))
  }
}

///|
// Quotients whose exponent arithmetic would leave `Int`. The adjusted exponent
// of a / b is adj(a) - adj(b) or one less, so a quotient above e_max always
// overflows, and one below 10^(etiny - 1) rounds like 10^(etiny - 2).
fn division_beyond_exponent_range(
  dividend : Decimal,
  divisor : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags)? {
  let difference = dividend.exponent10().to_int64() -
    divisor.exponent10().to_int64()
  let guard_digits = (finite_precision_for_default(ctx) +
  divisor.coefficient_repr().digits10() +
  2).to_int64()
  // Near the Int32 boundary the exponent arithmetic of the later routes wraps
  // (`exponent + digits - 1` of a guarded quotient), so a quotient above e_max is
  // also decided here when `difference` is still inside `Int` (#896).
  let near_boundary = difference > 1073741824L || difference < -1073741824L
  guard difference > 2147483647L ||
    difference - guard_digits < -2147483648L ||
    near_boundary ||
    // A wide precision can require billions of guard digits even when the
    // input exponents themselves fit in Int32.
    (ctx.extended && ctx.precision >= 128) else {
    return None
  }
  let negative = dividend.is_signed() != divisor.is_signed()
  let adjusted = difference +
    (dividend.coefficient_repr().digits10() -
    divisor.coefficient_repr().digits10()).to_int64()
  if adjusted - 1L > ctx.e_max.to_int64() {
    return Some(decimal_overflow_result(negative, ctx))
  }
  let tiny = etiny(ctx).to_int64()
  if adjusted <= tiny - 2L {
    return Some(
      normalize_decimal_parts_ctx_wide_repr(
        negative,
        dec_coeff_from_int(1),
        tiny - 2L,
        ctx,
      ),
    )
  }
  // The exponent difference is outside `Int` although the quotient is inside the
  // range. Below: the dividend has more digits than the divisor (`adjusted` is
  // above `tiny - 2` only then). Above: the divisor has more digits (the
  // quotient is `adjusted - 1 <= e_max`), so the ideal exponent of the quotient
  // is unreachable and the exact quotient keeps the exponent it has once its
  // trailing zeros are removed. Even a guard of zero digits would put the
  // quotient exponent outside `Int` below, and the preferred exponent above, so
  // the quotient is formed with the usual guard (the sticky rounding does not
  // depend on the exponent) and its exponent, an `Int64`, goes to the wide
  // normalization, which folds it into the context range.
  // The top of the range, still inside `Int` (#917): a quotient whose adjusted
  // exponent is `e_max` or `e_max + 1` is not certain to overflow here (the
  // certain-overflow test above needs `adjusted - 1 > e_max`), and it overflows
  // or not only after rounding, when a carry to the next power of ten (9.99 to
  // 10.0) raises it by one. The general route computes `exponent + digits - 1`
  // in Int32 and loses Overflow (GDA 1.70, page 24 and page 53: a result whose
  // adjusted exponent exceeds Emax after rounding overflows, with Inexact and
  // Rounded). So the quotient is decided in Int64 after rounding, by the wide
  // normalization. Only a plain working context reaches this: a public context
  // has `e_max <= 999,999,999`, below the band.
  let top_of_range = difference > 1073741824L &&
    difference <= 2147483647L &&
    adjusted >= ctx.e_max.to_int64()
  guard difference < -2147483648L || difference > 2147483647L || top_of_range else {
    return None
  }
  let extra = finite_precision_for_default(ctx) +
    divisor.coefficient_repr().digits10() +
    2
  let (q, exact) = dec_coeff_round_div_expansion(
    dec_coeff_shift_power10_repr(dividend.coefficient_repr(), extra),
    divisor.coefficient_repr(),
    negative,
    DecimalRoundingMode::ZeroFiveUp.kernel(),
  )
  if exact && difference > 2147483647L {
    // The ideal exponent is above `Int`, unreachable: the exact quotient is
    // delivered with all its trailing zeros removed (the exponent closest to the
    // ideal one), not padded to the precision with the guard zeros.
    let (reduced, exponent) = remove_factor10_repr(
      q,
      (difference - extra.to_int64()).to_int(),
    )
    return Some(
      normalize_decimal_parts_ctx_wide_repr(
        negative,
        reduced,
        exponent.to_int64(),
        ctx,
      ),
    )
  }
  if exact && top_of_range {
    // The ideal exponent `difference` is reachable: the exact quotient loses
    // its guard zeros and no more (the ideal exponent is the limit).
    let (reduced, exponent, _) = trim_trailing_decimal_zeros_repr(
      q,
      (difference - extra.to_int64()).to_int(),
      max_drop=extra,
    )
    return Some(
      normalize_decimal_parts_ctx_wide_repr(
        negative,
        reduced,
        exponent.to_int64(),
        ctx,
      ),
    )
  }
  // A nonzero remainder leaves the low digit of `q` off 0 and 5, so the
  // wide rounding reports `inexact` exactly when the quotient is inexact.
  Some(
    normalize_decimal_parts_ctx_wide_repr(
      negative,
      q,
      difference - extra.to_int64(),
      ctx,
    ),
  )
}

///|
fn Decimal::decimal_div_ctx_impl(
  self : Decimal,
  other : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  let precision = finite_precision_for_default(ctx)
  match quiet_nan_pair(self, other, ctx) {
    Some(result) => return result
    None => ()
  }
  match (self.classify(), other.classify()) {
    (FpClass::NaN, _) | (_, FpClass::NaN) =>
      (Decimal::nan_raw(precision~), nan_operand_flags(self, other))
    (_, FpClass::Finite) if other.is_zero() =>
      if self.is_infinite() {
        (
          Decimal::inf_with_sign(
            if self.is_signed() == other.is_signed() {
              Sign::Positive
            } else {
              Sign::Negative
            },
            precision~,
          ),
          DecimalFlags::new(),
        )
      } else if self.is_zero() {
        (Decimal::nan_raw(precision~), div_zero_flags(true))
      } else {
        (
          Decimal::inf_with_sign(
            if self.is_signed() == other.is_signed() {
              Sign::Positive
            } else {
              Sign::Negative
            },
            precision~,
          ),
          div_zero_flags(false),
        )
      }
    (FpClass::Infinity, FpClass::Infinity) =>
      (Decimal::nan_raw(precision~), invalid_flags())
    (FpClass::Infinity, _) =>
      (
        Decimal::inf_with_sign(
          if self.is_signed() == other.is_signed() {
            Sign::Positive
          } else {
            Sign::Negative
          },
          precision~,
        ),
        DecimalFlags::new(),
      )
    (_, FpClass::Infinity) =>
      (
        finite_with_exponent(
          self.is_signed() != other.is_signed(),
          bigint_zero(),
          etiny(ctx),
          precision,
        ),
        { ..DecimalFlags::new(), clamped: true, },
      )
    (FpClass::Finite, FpClass::Finite) if self.is_zero() =>
      finalize_finite_ctx(
        finite_with_exponent(
          self.is_signed() != other.is_signed(),
          bigint_zero(),
          scaleb_int64_to_int(
            self.exponent10().to_int64() - other.exponent10().to_int64(),
          ),
          precision,
        ),
        DecimalFlags::new(),
        ctx,
      )
    (FpClass::Finite, FpClass::Finite) => {
      match division_beyond_exponent_range(self, other, ctx) {
        Some(result) => return result
        None => ()
      }
      match gda_exact_small_division_result(self, other, ctx) {
        Some(result) => return result
        None => ()
      }
      match exact_division_by_power_of_ten_result(self, other, ctx) {
        Some(result) => return result
        None => ()
      }
      let denominator = other.coefficient_repr()
      let extra_wanted = precision + denominator.digits10() + 2
      // The quotient exponent `difference - extra` must stay in `Int`: near
      // the lowest exponent the guard is cut to what fits. The grid at -2^31 is
      // still finer than Etiny (the context floor is above it), so the guarded
      // rounding stays valid. `difference` itself is in `Int` here, a lower one
      // is answered by `division_beyond_exponent_range`.
      let room = self.exponent10().to_int64() -
        other.exponent10().to_int64() +
        2147483648L
      let extra = if room < extra_wanted.to_int64() {
        room.to_int()
      } else {
        extra_wanted
      }
      let numerator = dec_coeff_shift_power10_repr(
        self.coefficient_repr(),
        extra,
      )
      // The guarded quotient is rounded with `ZeroFiveUp` so that a nonzero
      // remainder always leaves the retained low digit off 0 and 5. Rounding it
      // with the target mode here could manufacture an exact tie that the exact
      // quotient had already decided, and the final rounding would then apply
      // the tie rule to it (decNumber uses DEC_ROUND_05UP for the same reason).
      // The same division tells whether the expansion of the quotient is
      // finite (`exact`), so no second division is needed.
      let (q, exact) = dec_coeff_round_div_expansion(
        numerator,
        denominator,
        self.is_signed() != other.is_signed(),
        DecimalRoundingMode::ZeroFiveUp.kernel(),
      )
      let (value, round_flags) = if exact {
        let exact_unrounded = normalize_decimal_parts_gda_repr(
          self.is_signed() != other.is_signed(),
          q,
          self.exponent10() - other.exponent10() - extra,
          q.digits10(),
          ctx.decimal_rounding,
        )
        let exact_rounding = exact_result_rounding_flags(
          exact_unrounded,
          self.exponent10() - other.exponent10(),
          ctx,
        )
        let rounded_value = normalize_decimal_parts_gda_repr(
          self.is_signed() != other.is_signed(),
          q,
          self.exponent10() - other.exponent10() - extra,
          precision,
          ctx.decimal_rounding,
        )
        if exact_rounding.rounded {
          let prefinal = if exact_result_is_subnormal(
              exact_unrounded, precision, ctx,
            ) {
            exact_unrounded
          } else if !exact_rounding.inexact {
            expand_rounded_exact_cohort_toward_preferred_exponent(
              rounded_value,
              self.exponent10() - other.exponent10(),
              ctx,
            )
          } else {
            expand_inexact_division_cohort(
              rounded_value,
              ctx,
              pad_precision=true,
            )
          }
          let (value, flags) = finalize_finite_ctx(
            prefinal, exact_rounding, ctx,
          )
          (value, with_underflow_for_inexact_subnormal(value, flags, ctx))
        } else {
          let exact_value = expand_exact_cohort_toward_preferred_exponent(
            rounded_value,
            self.exponent10() - other.exponent10(),
            ctx,
          )
          finalize_finite_ctx(exact_value, DecimalFlags::new(), ctx)
        }
      } else if !ctx.extended &&
        ctx.precision > 0 &&
        self.exponent10().to_int64() -
        other.exponent10().to_int64() -
        extra.to_int64() +
        (q.digits10() - 1).to_int64() <
        ctx.e_min.to_int64() {
        // GDA 1.70, page 55 (Appendix A): a subnormal result is an Underflow
        // error in the subset and the result after an error is undefined, which
        // this library keeps as 0 (#647, #754, #800), as the exact-quotient
        // route already does through `finalize_finite_ctx`. Rounding the
        // guarded quotient to Etiny here would give 1E-99 for `3E-250 / 7E+1`
        // (Up) and 0 for `3E-250 / 1E+1`: two routes of one class (#898).
        // The adjusted exponent of the quotient is that of the guarded `q`.
        (
          finite_with_exponent_repr(
            false,
            dec_coeff_zero(),
            0,
            self.precision(),
          ),
          {
            ..DecimalFlags::new(),
            underflow: true,
            subnormal: true,
            inexact: true,
            rounded: true,
          },
        )
      } else if ctx.precision > 0 {
        // With a bounded precision, round the guarded quotient once, straight
        // to its final grid: to `precision` digits when it is normal and to
        // Etiny when it is subnormal. Rounding to `precision` digits first and
        // then to Etiny would round a subnormal quotient twice.
        normalize_decimal_parts_ctx_repr(
          self.is_signed() != other.is_signed(),
          q,
          self.exponent10() - other.exponent10() - extra,
          ctx,
        )
      } else {
        finalize_finite_ctx(
          normalize_decimal_parts_gda_repr(
            self.is_signed() != other.is_signed(),
            q,
            self.exponent10() - other.exponent10() - extra,
            precision,
            ctx.decimal_rounding,
          ),
          DecimalFlags::new(),
          ctx,
        )
      }
      let result = if exact {
        (value, round_flags)
      } else {
        let value = expand_inexact_division_cohort(
          value,
          ctx,
          pad_precision=true,
        )
        let flags = with_underflow_for_inexact_subnormal(
          value,
          { ..round_flags, rounded: true, inexact: true, },
          ctx,
        )
        (value, flags)
      }
      result
    }
  }
}

///|
fn Decimal::fma_ctx(
  self : Decimal,
  multiplier : Decimal,
  addend : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  self.decimal_fma_ctx_impl(multiplier, addend, ctx)
}

///|
fn Decimal::decimal_fma_ctx_impl(
  self : Decimal,
  multiplier : Decimal,
  addend : Decimal,
  ctx : DecimalContext,
  precheck~ : Bool = true,
) -> (Decimal, DecimalFlags) {
  let precision = finite_precision_for_default(ctx)
  if !ctx.extended {
    return (Decimal::nan_raw(precision~), invalid_flags())
  }
  let invalid_product = (
      self.is_infinite() && multiplier.is_finite() && multiplier.is_zero()
    ) ||
    (multiplier.is_infinite() && self.is_finite() && self.is_zero())
  if invalid_product {
    match quiet_nan_triplet(self, multiplier, addend, ctx) {
      Some((value, flags)) => return (value, flags.combine(invalid_flags()))
      None => return (Decimal::nan_raw(precision~), invalid_flags())
    }
  }
  match quiet_nan_triplet(self, multiplier, addend, ctx) {
    Some(result) => return result
    None => ()
  }
  if invalid_product {
    return (Decimal::nan_raw(precision~), invalid_flags())
  }
  match (self.classify(), multiplier.classify(), addend.classify()) {
    (FpClass::NaN, _, _) | (_, FpClass::NaN, _) | (_, _, FpClass::NaN) =>
      (
        Decimal::nan_raw(precision~),
        nan_operand_flags(self, multiplier).combine(
          nan_operand_flags(self, addend),
        ),
      )
    (FpClass::Infinity, FpClass::Finite, _)
    | (FpClass::Finite, FpClass::Infinity, _) =>
      if self.is_zero() || multiplier.is_zero() {
        (Decimal::nan_raw(precision~), invalid_flags())
      } else {
        let product = Decimal::inf_with_sign(
          if self.is_signed() != multiplier.is_signed() {
            Sign::Negative
          } else {
            Sign::Positive
          },
          precision~,
        )
        match addend.classify() {
          FpClass::Finite => (product, DecimalFlags::new())
          FpClass::Infinity =>
            if product.is_signed() == addend.is_signed() {
              (product, DecimalFlags::new())
            } else {
              (Decimal::nan_raw(precision~), invalid_flags())
            }
          FpClass::NaN =>
            (Decimal::nan_raw(precision~), nan_operand_flags(self, addend))
        }
      }
    (FpClass::Infinity, FpClass::Infinity, _) => {
      let product = Decimal::inf_with_sign(
        if self.is_signed() != multiplier.is_signed() {
          Sign::Negative
        } else {
          Sign::Positive
        },
        precision~,
      )
      match addend.classify() {
        FpClass::Finite => (product, DecimalFlags::new())
        FpClass::Infinity =>
          if product.is_signed() == addend.is_signed() {
            (product, DecimalFlags::new())
          } else {
            (Decimal::nan_raw(precision~), invalid_flags())
          }
        FpClass::NaN =>
          (Decimal::nan_raw(precision~), nan_operand_flags(self, addend))
      }
    }
    (FpClass::Finite, FpClass::Finite, _) => {
      let product_negative = self.is_signed() != multiplier.is_signed()
      let product_exponent = self.exponent10().to_int64() +
        multiplier.exponent10().to_int64()
      // the overflow test below, decided before the product is formed from the
      // least adjusted exponent the product can have (`d1 + d2 - 2` above the
      // sum of the exponents): the test is monotone in the adjusted exponent
      if precheck &&
        addend.is_finite() &&
        !self.coefficient_repr().is_zero() &&
        !multiplier.coefficient_repr().is_zero() &&
        !addend.coefficient_repr().is_zero() {
        let least_adjusted = product_exponent +
          self.coefficient_repr().digits10().to_int64() +
          multiplier.coefficient_repr().digits10().to_int64() -
          2L
        let addend_adjusted = addend.exponent10().to_int64() +
          (addend.coefficient_repr().digits10() - 1).to_int64()
        if least_adjusted >= ctx.e_max.to_int64() + 2L &&
          least_adjusted - addend_adjusted > precision.to_int64() + 2L {
          return decimal_overflow_result(product_negative, ctx)
        }
      }
      let product_coeff = dec_coeff_multiply_repr(
        self.coefficient_repr(),
        multiplier.coefficient_repr(),
      )
      if addend.is_finite() &&
        !product_coeff.is_zero() &&
        !addend.coefficient_repr().is_zero() {
        let product_adjusted = product_exponent +
          (product_coeff.digits10() - 1).to_int64()
        let addend_adjusted = addend.exponent10().to_int64() +
          (addend.coefficient_repr().digits10() - 1).to_int64()
        // An adjusted exponent exactly at e_max + 1 can still round back to
        // the largest finite value after an opposite-sign addend.  Only a
        // product at least one full decade farther out is unconditionally
        // beyond the finite boundary.
        if product_adjusted >= ctx.e_max.to_int64() + 2L &&
          product_adjusted - addend_adjusted > precision.to_int64() + 2L {
          return decimal_overflow_result(product_negative, ctx)
        }
      }
      // A product whose adjusted exponent exceeds `Int` is at least 10^(2^31),
      // which no finite addend (adjusted exponent at most 2^31 - 1) brings back
      // below e_max.
      if addend.is_finite() &&
        !product_coeff.is_zero() &&
        product_exponent + (product_coeff.digits10() - 1).to_int64() >
        2147483647L {
        return decimal_overflow_result(product_negative, ctx)
      }
      if addend.is_finite() &&
        !product_coeff.is_zero() &&
        product_exponent < -2147483648L {
        if addend.is_zero() {
          return normalize_decimal_parts_ctx_wide_repr(
            product_negative, product_coeff, product_exponent, ctx,
          )
        }
        // The sum is rounded at a position R >= etiny, and, since a product
        // this small moves the adjusted exponent by at most one, R >=
        // adj(addend) - p. Every rounding boundary is then a multiple of
        // 10^m with m = min(addend exponent, max(etiny, adj(addend) - p) - 1),
        // and so is the addend. A product of magnitude below 10^m therefore
        // rounds like any other value strictly between 0 and 10^m with its
        // sign; 10^(m-1) keeps the alignment with the addend short.
        let addend_adjusted = addend.exponent10().to_int64() +
          (addend.coefficient_repr().digits10() - 1).to_int64()
        // Product and addend both below 10^(Etiny - 1): the sum is tiny and
        // carries the sign of the operand with the larger adjusted exponent
        // (the product's exponent is the smaller one only when its adjusted
        // exponent is, which it is not always). Equal adjusted exponents with
        // opposite signs may cancel; they are left to the exact path.
        if ctx.precision > 0 && addend_adjusted <= etiny(ctx).to_int64() - 2L {
          let product_adjusted_tiny = product_exponent +
            (product_coeff.digits10() - 1).to_int64()
          if product_adjusted_tiny != addend_adjusted {
            return decimal_power_tiny_result(
              if product_adjusted_tiny > addend_adjusted {
                product_negative
              } else {
                addend.is_signed()
              },
              ctx,
            )
          } else if product_negative == addend.is_signed() {
            return decimal_power_tiny_result(addend.is_signed(), ctx)
          }
        }
        let lowest_rounding = if ctx.precision > 0 {
          Int64::max(
            etiny(ctx).to_int64(),
            addend_adjusted - ctx.precision.to_int64(),
          )
        } else {
          etiny(ctx).to_int64()
        }
        let m = Int64::min(addend.exponent10().to_int64(), lowest_rounding - 1L)
        let product_adjusted = product_exponent +
          (product_coeff.digits10() - 1).to_int64()
        if product_adjusted < m && m - 1L >= -2147483648L {
          return add_finite_values_ctx(
            finite_with_exponent_repr(
              product_negative,
              dec_coeff_from_int(1),
              (m - 1L).to_int(),
              1,
            ),
            addend,
            ctx,
            allow_shortcuts=false,
          )
        }
      }
      // An exact zero product only contributes its exponent, which is
      // clamped to etiny anyway; keep it there instead of below `Int`.
      let product_exponent = if product_coeff.is_zero() &&
        product_exponent < -2147483648L {
        Int64::max(product_exponent, etiny(ctx).to_int64() - 1L)
      } else {
        product_exponent
      }
      let (product_coeff, product_exponent, _) = fold_exponent10_into_int_repr(
        product_negative, product_coeff, product_exponent,
      )
      let exact_product = finite_with_exponent_repr(
        product_negative,
        product_coeff,
        product_exponent,
        finite_precision_for_coeff(product_coeff, decimal_exact_work_context()),
      )
      match addend.classify() {
        FpClass::Finite =>
          add_finite_values_ctx(
            exact_product,
            addend,
            ctx,
            allow_shortcuts=true,
          )
        FpClass::Infinity =>
          (
            addend.with_precision_raw(precision, ctx.rounding),
            DecimalFlags::new(),
          )
        FpClass::NaN =>
          (Decimal::nan_raw(precision~), nan_operand_flags(self, addend))
      }
    }
  }
}

///|

///|

///|

///|
fn decimal_sqrt_should_increment(
  quotient : DecCoeff,
  midpoint_cmp : Int32,
  inexact : Bool,
  mode : DecimalRoundingMode,
) -> Bool {
  dec_coeff_sqrt_should_increment(
    quotient,
    midpoint_cmp,
    inexact,
    mode.kernel(),
  )
}

///|
/// An exact root `coefficient * 10^exponent` of a positive operand with the ideal
/// exponent `ideal` (GDA 1.70, square-root: "the exponent closest to the ideal
/// exponent"), normalized to the context. `Rounded` is raised when the exponent
/// stays above the ideal one, as the precision allows no more zeros.
fn decimal_sqrt_exact_result(
  coefficient : DecCoeff,
  exponent : Int32,
  ideal : Int32,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  let (value, flags) = normalize_decimal_parts_ctx_repr(
    false, coefficient, exponent, ctx,
  )
  if value.is_finite() &&
    !value.coefficient_repr().is_zero() &&
    value.exponent10() > ideal {
    (value, { ..flags, rounded: true, })
  } else {
    (value, flags)
  }
}

///|
/// The route of the square root of a finite positive nonzero operand that is
/// neither tiny nor taken by `decimal_sqrt_plain`: one integer root decides
/// the exactness, the rounding and, for an exact root, the ideal exponent.
///
/// With `E` the exponent of the result grid and `s = q - 2E` for the operand
/// `c * 10^q`: for `s >= 0` the root `r` of `R = c * 10^s` has `p` digits (fewer
/// when subnormal), the root is exact iff the remainder is 0, and the exact root
/// is above `r + 1/2` iff `rem > r` (GDA 1.70, square-root: half-even; no tie
/// can occur because `(r + 1/2)^2` is not an integer). For `s < 0` the root of `c`
/// (times 10 when `q` is odd) is divided by `10^k`; a root remainder 0 with a
/// nonzero discarded part is a square whose root has digits below the grid;
/// its digits are dropped by the normalization, which raises `Inexact` and `Rounded`.
fn decimal_sqrt_general(
  operand : Decimal,
  ctx : DecimalContext,
  precision : Int32,
) -> (Decimal, DecimalFlags) {
  let adjusted = adjusted_exponent(operand)
  let root_adjusted = adjusted >> 1
  // Round directly at the representable subnormal precision.  Rounding first
  // at the nominal context precision and then again in normalization can
  // double-round a tiny square root (for example 1.2E-19 at p=2).
  let root_exponent = Int32::max(etiny(ctx), root_adjusted - precision + 1)
  let scale = operand.exponent10() - root_exponent * 2
  let (quotient0, inexact, midpoint_cmp) = if scale >= 0 {
    let radicand = dec_coeff_shift_power10_repr(
      operand.coefficient_repr(),
      scale,
    )
    let (root, state) = dec_coeff_sqrt_rounding(radicand)
    // (r + 1/2)^2 = r^2 + r + 1/4: R > (r + 1/2)^2 exactly when rem > r
    (
      root,
      state != DecSqrtRemainder::Zero,
      match state {
        DecSqrtRemainder::Zero => 0
        DecSqrtRemainder::AboveRoot => 1
        _ => -1
      },
    )
  } else {
    let denominator_digits = -scale
    let odd_scale = denominator_digits % 2 == 1
    let normalized_radicand = if odd_scale {
      dec_coeff_multiply_by_unit_repr(operand.coefficient_repr(), 10)
    } else {
      operand.coefficient_repr()
    }
    let (root, root_remainder) = dec_coeff_integer_sqrt_rem_repr(
      normalized_radicand,
    )
    let parity_adjustment = if odd_scale { 1 } else { 0 }
    let root_divisor = dec_coeff_power10_repr(
      (denominator_digits + parity_adjustment) / 2,
    )
    let (quotient, discarded) = dec_coeff_div_rem_repr(root, root_divisor)
    let denominator = dec_coeff_power10_repr(denominator_digits)
    if root_remainder.is_zero() && !discarded.is_zero() {
      // the operand is a square whose root has digits below the grid
      let ideal = operand.exponent10() >> 1
      return normalize_decimal_parts_ctx_repr(false, root, ideal, ctx)
    }
    let inexact = !root_remainder.is_zero() || !discarded.is_zero()
    let midpoint = dec_coeff_magnitude_add_unit(
      dec_coeff_multiply_by_unit_repr(quotient, 2),
      1,
    )
    (
      quotient,
      inexact,
      if inexact {
        dec_coeff_compare_repr(
          dec_coeff_multiply_by_unit_repr(operand.coefficient_repr(), 4),
          dec_coeff_multiply_repr(dec_coeff_square_repr(midpoint), denominator),
        )
      } else {
        0
      },
    )
  }
  if !inexact {
    // exact root of p digits (or fewer when subnormal) at the exponent root_exponent
    let ideal = operand.exponent10() >> 1
    let target = Int32::max(ideal, root_exponent)
    let strip = target - root_exponent
    let coeff = if strip > 0 {
      match exact_divide_by_power_of_ten_repr(quotient0, strip) {
        Some(v) => v
        None => abort("decimal sqrt exact root was not divisible")
      }
    } else {
      quotient0
    }
    return decimal_sqrt_exact_result(coeff, target, ideal, ctx)
  }
  let quotient = if decimal_sqrt_should_increment(
      quotient0,
      midpoint_cmp,
      inexact,
      ctx.decimal_rounding,
    ) {
    dec_coeff_magnitude_add_unit(quotient0, 1)
  } else {
    quotient0
  }
  let (quotient, result_exponent) = if quotient.digits10() > precision {
    match exact_divide_by_power_of_ten_repr(quotient, 1) {
      Some(value) => (value, root_exponent + 1)
      None => abort("decimal sqrt carry normalization was not exact")
    }
  } else {
    (quotient, root_exponent)
  }
  let (value, normalized_flags) = normalize_decimal_parts_ctx_repr(
    false, quotient, result_exponent, ctx,
  )
  let flags = {
    ..normalized_flags,
    rounded: normalized_flags.rounded || inexact,
    inexact: normalized_flags.inexact || inexact,
  }
  let flags = if inexact && root_adjusted < ctx.e_min {
    {
      ..flags,
      subnormal: true,
      underflow: true,
      clamped: flags.clamped || value.coefficient_repr().is_zero(),
    }
  } else {
    with_underflow_for_inexact_subnormal(value, flags, ctx)
  }
  (value, flags)
}

///|
/// A positive operand whose square root has an adjusted exponent of at most
/// `Etiny - 2` is below `10^(Etiny - 1)`, a tenth of the smallest subnormal,
/// so the root is tiny and inexact and rounds like any such value (zero in the
/// nearest modes). Deciding it from the adjusted exponent avoids forming
/// coefficients with an exponent distance of billions of digits.
fn decimal_sqrt_tiny_result(
  operand : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags)? {
  // the caller has established: finite, positive, nonzero
  guard ctx.precision > 0 else { return None }
  if adjusted_exponent64(operand) >> 1 <= etiny(ctx).to_int64() - 2L {
    Some(decimal_power_tiny_result(false, ctx))
  } else {
    None
  }
}

///|
fn Decimal::sqrt_ctx(
  self : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  self.sqrt_ctx_impl(ctx, plain=true)
}

///|
/// `sqrt_ctx`; with `plain=false` the plain case is not taken and the general
/// route runs, the reference of the differential tests.
fn Decimal::sqrt_ctx_impl(
  self : Decimal,
  ctx : DecimalContext,
  plain~ : Bool,
  normal_checked~ : Bool = false,
) -> (Decimal, DecimalFlags) {
  let precision = finite_precision_for_default(ctx)
  let (operand, operand_flags) = prepare_operand_for_context(self, ctx)
  let result = match operand.classify() {
    FpClass::NaN => quiet_nan_operand(operand, ctx)
    FpClass::Infinity =>
      if operand.is_signed() {
        (Decimal::nan_raw(precision~), invalid_flags())
      } else {
        (
          Decimal::inf_with_sign(Sign::Positive, precision~),
          DecimalFlags::new(),
        )
      }
    FpClass::Finite =>
      if operand.coefficient_repr().is_zero() {
        // GDA 1.70, square-root: the zero with the sign of the operand and the
        // ideal exponent
        finalize_finite_ctx(
          finite_with_exponent_repr(
            operand.is_signed(),
            dec_coeff_zero(),
            operand.exponent10() >> 1,
            precision,
          ),
          DecimalFlags::new(),
          ctx,
        )
      } else if operand.is_signed() {
        (Decimal::nan_raw(precision~), invalid_flags())
      } else if decimal_sqrt_tiny_result(operand, ctx) is Some(tiny) {
        tiny
      } else if adjusted_exponent64(operand) >> 1 > ctx.e_max.to_int64() {
        // The root already exceeds the range before rounding. Scaling
        // the radicand to twice the precision cannot change that decision.
        decimal_overflow_result(false, ctx)
      } else if plain &&
        !normal_checked &&
        decimal_sqrt_plain(operand, ctx, precision) is Some(result) {
        result
      } else if plain &&
        operand.coefficient_repr().digits10() <= precision / 2 &&
        decimal_sqrt_short_exact(operand, ctx) is Some(result) {
        result
      } else {
        decimal_sqrt_general(operand, ctx, precision)
      }
  }
  let flags = operand_flags.combine(result.1)
  if !ctx.extended && result.0.is_zero() {
    (Decimal::zero_raw(precision~), flags)
  } else {
    (result.0, flags)
  }
}

///|
