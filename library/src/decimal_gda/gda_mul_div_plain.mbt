///|
// The plain cases of `multiply` and `divide`, in the style of `gda_add_plain`:
// an extended, non-clamping context, finite nonzero operands, and a result
// whose adjusted exponent lies in `[e_min, e_max - 1]` (so it can neither
// overflow, nor be subnormal, nor change exponent for the exponent range, even
// after a carry into a digit beyond the precision). Everything else returns
// `None` and takes the general route, which stays the definition of the
// behavior.
//
// multiply: the exact product rounded once to the precision at the exponent
// `e1 + e2` (plus the digits discarded); `rounded` when digits were discarded,
// `inexact` when a nonzero one was.
//
// divide: the quotient is formed to at least `p + 2` digits by one division of
// `a * 10^k`, `k = max(0, p + 2 + digits(b) - digits(a))`, rounded with
// `ZeroFiveUp` (a nonzero remainder leaves the last digit off 0 and 5, so the
// final rounding sees the right side of every midpoint, as in the general
// route), and rounded once to `p` digits. A quotient whose decimal expansion is
// finite (the remainder test of `dec_coeff_round_div_expansion`) returns `None`:
// its exponent and flags follow the ideal-exponent rules of the general route.
// For an inexact quotient the result has exactly `p` digits at the exponent
// `e1 - e2 - k` plus the digits discarded, `rounded` and `inexact` are raised.
// The general route divides by `10^(p + digits(b) + 2)` independent of
// `digits(a)`, which doubles the quotient; the value, the exponent and the
// flags do not depend on the number of guard digits beyond `p + 2`.

///|
fn gda_plain_context_ok(ctx : GdaContext, subset~ : Bool = false) -> Bool {
  (ctx.extended_ || subset) && ctx.precision_ >= 1 && !ctx.clamp_
}

///|
fn gda_plain_finish(
  negative : Bool,
  magnitude : DecCoeff,
  exponent : Int32,
  discarded : Bool,
  inexact : Bool,
  ctx : GdaContext,
) -> GdaOutcome[Decimal] {
  let precision = ctx.precision_
  let mut magnitude = magnitude
  let mut exponent = exponent
  if magnitude.digits10() > precision {
    // the rounding carried into 10^precision
    exponent += 1
    magnitude = match exact_divide_by_power_of_ten_repr(magnitude, 1) {
      Some(value) => value
      None => abort("gda_plain_finish expected an exact divide by 10")
    }
  }
  let value = finite_with_exponent_repr(
    negative, magnitude, exponent, precision,
  )
  if !discarded {
    return Completed(value, ctx, GdaFlags::new())
  }
  complete_gda_raised(
    value,
    ctx,
    if inexact {
      gda_flags_rounded_inexact
    } else {
      gda_flags_rounded_only
    },
  )
}

///|
fn gda_mul_plain(
  lhs : Decimal,
  rhs : Decimal,
  ctx : GdaContext,
  subset~ : Bool = false,
) -> GdaOutcome[Decimal]? {
  guard gda_plain_context_ok(ctx, subset~) &&
    lhs.class == FpClass::Finite &&
    rhs.class == FpClass::Finite &&
    !lhs.coefficient.is_zero() &&
    !rhs.coefficient.is_zero() else {
    return None
  }
  let exponent64 = lhs.exponent10.to_int64() + rhs.exponent10.to_int64()
  guard exponent64 >= -2147483648L && exponent64 <= 2147483647L else {
    return None
  }
  let precision = ctx.precision_
  let exact = dec_coeff_multiply_repr(lhs.coefficient, rhs.coefficient)
  let digits = exact.digits10()
  let adjusted = exponent64 + digits.to_int64() - 1L
  guard adjusted >= ctx.e_min_.to_int64() && adjusted < ctx.e_max_.to_int64() else {
    return None
  }
  let negative = lhs.negative != rhs.negative
  if digits <= precision {
    return Some(
      gda_plain_finish(negative, exact, exponent64.to_int(), false, false, ctx),
    )
  }
  let discard = digits - precision
  let inexact = dec_coeff_discards_nonzero(exact, discard)
  let magnitude = dec_coeff_round_pow10_coeff(
    exact,
    discard,
    negative,
    ctx.decimal_.decimal_rounding.kernel(),
  )
  Some(
    gda_plain_finish(
      negative,
      magnitude,
      exponent64.to_int() + discard,
      true,
      inexact,
      ctx,
    ),
  )
}

///|
// For a d-digit divisor, a terminating quotient needs at most 4d places:
// its reduced denominator is 2^a * 5^b < 10^d < 2^(4d). Probe at that
// scale only when the numerator fits in a quarter of the requested width.
// A nonzero remainder leaves the ordinary inexact path unchanged.
fn gda_short_exact_quotient(
  lhs : Decimal,
  rhs : Decimal,
  ctx : GdaContext,
) -> GdaOutcome[Decimal]? {
  guard ctx.extended_ &&
    lhs.class == FpClass::Finite &&
    rhs.class == FpClass::Finite &&
    !lhs.coefficient.is_zero() &&
    !rhs.coefficient.is_zero() else {
    return None
  }
  let digits = rhs.coefficient.digits10()
  guard digits <= (ctx.precision_ / 4 - lhs.coefficient.digits10()) / 4 else {
    return None
  }
  // Reject a repeating expansion by a small divisor without allocating
  // a scaled numerator (for example, 1 / 3).
  if rhs.coefficient is DecCoeff::Small(_) &&
    !has_finite_decimal_expansion_repr(lhs.coefficient, rhs.coefficient) {
    return None
  }
  let shift = 4 * digits
  let (quotient, remainder) = dec_coeff_div_rem_repr(
    dec_coeff_shift_power10_repr(lhs.coefficient, shift),
    rhs.coefficient,
  )
  guard remainder.is_zero() else { return None }
  // Remove only guard zeros. Zeros already at the ideal exponent belong
  // to the result, as in 1.00 / 2 = 0.50.
  let (coefficient, exponent, _) = trim_trailing_decimal_zeros_repr(
    quotient,
    -shift,
    max_drop=shift,
  )
  let (value, flags) = normalize_decimal_parts_ctx_wide_repr(
    lhs.negative != rhs.negative,
    coefficient,
    lhs.exponent10.to_int64() - rhs.exponent10.to_int64() + exponent.to_int64(),
    ctx.decimal_context(),
  )
  Some(complete_decimal_gda(value, ctx, flags))
}

///|
fn gda_div_plain(
  lhs : Decimal,
  rhs : Decimal,
  ctx : GdaContext,
) -> GdaOutcome[Decimal]? {
  guard gda_plain_context_ok(ctx) &&
    lhs.class == FpClass::Finite &&
    rhs.class == FpClass::Finite &&
    !lhs.coefficient.is_zero() &&
    !rhs.coefficient.is_zero() else {
    return None
  }
  let difference = lhs.exponent10.to_int64() - rhs.exponent10.to_int64()
  guard difference > -1000000000L && difference < 1000000000L else {
    return None
  }
  let precision = ctx.precision_
  let lhs_digits = lhs.coefficient.digits10()
  let rhs_digits = rhs.coefficient.digits10()
  // The adjusted exponent is upper or upper - 1. The plain path only
  // takes normal results strictly below Emax, so decline before padding.
  let upper = difference + (lhs_digits - rhs_digits).to_int64()
  guard upper >= ctx.e_min_.to_int64() && upper <= ctx.e_max_.to_int64() else {
    return None
  }
  let extra = Int32::max(0, precision + 2 + rhs_digits - lhs_digits)
  let negative = lhs.negative != rhs.negative
  // zero stands for a quotient with a finite decimal expansion
  let quotient = dec_coeff_div_scaled_inexact(
    lhs.coefficient,
    extra,
    rhs.coefficient,
  )
  if quotient.is_zero() {
    return None
  }
  let digits = quotient.digits10()
  guard digits > precision else { return None }
  let exponent64 = difference - extra.to_int64()
  let adjusted = exponent64 + digits.to_int64() - 1L
  guard adjusted >= ctx.e_min_.to_int64() && adjusted < ctx.e_max_.to_int64() else {
    return None
  }
  let discard = digits - precision
  let magnitude = dec_coeff_round_pow10_coeff(
    quotient,
    discard,
    negative,
    ctx.decimal_.decimal_rounding.kernel(),
  )
  Some(
    gda_plain_finish(
      negative,
      magnitude,
      exponent64.to_int() + discard,
      true,
      true,
      ctx,
    ),
  )
}
