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
// Let `k = max(0, p + 2 + digits(b) - digits(a))`. For compact
// coefficients and `p <= 18`, if `k >= 2` the kernel divides
// `a * 10^(k - 2)` by `b` and rounds from the exact remainder.
// Otherwise it divides `a * 10^k` by `b`, uses `ZeroFiveUp` to
// preserve the side of every midpoint, then rounds to `p` digits.
// A terminating quotient returns `None` so that the general route
// can apply the ideal-exponent rules.
// Both forms report the digit count at scale `k`. An inexact
// quotient raises `rounded` and `inexact`. Its exponent starts
// at `e1 - e2 - k` and increases by the number of digits discarded
// and by one more when rounding carries into a new digit.

///|
fn gda_plain_context_ok(ctx : GdaContext, subset~ : Bool = false) -> Bool {
  (ctx.extended() || subset) && ctx.precision() >= 1 && !ctx.clamp()
}

///|
#owned(magnitude)
fn gda_plain_finish(
  negative : Bool,
  magnitude : DecCoeff,
  exponent : Int32,
  discarded : Bool,
  inexact : Bool,
  ctx : GdaContext,
) -> GdaOutcome[Decimal] {
  let precision = ctx.precision()
  // Rounding at p digits starts with at most 10^p - 1 and increments
  // by at most one, only for a nonzero tail. An extra digit therefore
  // means exactly 10^p. The callers left room for the exponent to rise.
  // Borrow the coefficient for the width test, then move it unchanged
  // into the result on the common path.
  let value = if inexact && magnitude.exceeds_width(precision) {
    finite_with_exponent_repr(
      negative,
      dec_coeff_power10_repr(precision - 1),
      exponent + 1,
      precision,
    )
  } else {
    finite_with_exponent_repr(negative, magnitude, exponent, precision)
  }
  gda_complete_plain(value, ctx, discarded, inexact)
}

///|
/// The dispatcher has checked the context, finite operand classes
/// and any subset constraints. It passes the sum of both exponents.
fn gda_mul_plain(
  lhs : Decimal,
  rhs : Decimal,
  ctx : GdaContext,
  exponent64 : Int64,
) -> GdaOutcome[Decimal]? {
  // A nonzero product has at least one digit, so its adjusted exponent
  // is at least exponent64. At Emax or above this lane always declines.
  guard exponent64 >= -2147483648L &&
    exponent64 < ctx.e_max().to_int64() &&
    lhs.payload is Some(a) &&
    rhs.payload is Some(b) &&
    !a.is_zero() &&
    !b.is_zero() else {
    return None
  }
  let precision = ctx.precision()
  let negative = lhs.is_signed() != rhs.is_signed()
  let { magnitude, digits, inexact, } = dec_coeff_product_rounded(
    a,
    b,
    precision,
    negative,
    ctx.decimal_context().decimal_rounding.kernel(),
  )
  let adjusted = exponent64 + digits.to_int64() - 1L
  guard adjusted >= ctx.e_min().to_int64() && adjusted < ctx.e_max().to_int64() else {
    return None
  }
  let discard = Int32::max(0, digits - precision)
  Some(
    gda_plain_finish(
      negative,
      magnitude,
      exponent64.to_int() + discard,
      discard > 0,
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
  guard ctx.extended() &&
    lhs.is_finite() &&
    rhs.is_finite() &&
    !lhs.coefficient_repr().is_zero() &&
    !rhs.coefficient_repr().is_zero() else {
    return None
  }
  let digits = rhs.coefficient_repr().digits10()
  guard digits <= (ctx.precision() / 4 - lhs.coefficient_repr().digits10()) / 4 else {
    return None
  }
  // Reject a repeating expansion by a small divisor without allocating
  // a scaled numerator (for example, 1 / 3).
  if rhs.coefficient_repr() is DecCoeff::Small(_) &&
    !has_finite_decimal_expansion_repr(
      lhs.coefficient_repr(),
      rhs.coefficient_repr(),
    ) {
    return None
  }
  let shift = 4 * digits
  let (quotient, remainder) = dec_coeff_div_rem_repr(
    dec_coeff_shift_power10_repr(lhs.coefficient_repr(), shift),
    rhs.coefficient_repr(),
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
    lhs.is_signed() != rhs.is_signed(),
    coefficient,
    lhs.exponent10().to_int64() -
    rhs.exponent10().to_int64() +
    exponent.to_int64(),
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
    lhs.is_finite() &&
    rhs.is_finite() &&
    lhs.payload is Some(a) &&
    rhs.payload is Some(b) &&
    !a.is_zero() &&
    !b.is_zero() else {
    return None
  }
  let difference = lhs.exponent10().to_int64() - rhs.exponent10().to_int64()
  guard difference > -1000000000L && difference < 1000000000L else {
    return None
  }
  let precision = ctx.precision()
  let lhs_digits = a.digits10()
  let rhs_digits = b.digits10()
  // The adjusted exponent is upper or upper - 1. The plain path only
  // takes normal results strictly below Emax, so decline before padding.
  let upper = difference + (lhs_digits - rhs_digits).to_int64()
  guard upper >= ctx.e_min().to_int64() && upper <= ctx.e_max().to_int64() else {
    return None
  }
  let extra = Int32::max(0, precision + 2 + rhs_digits - lhs_digits)
  let negative = lhs.is_signed() != rhs.is_signed()
  // zero stands for a quotient with a finite decimal expansion
  let { magnitude, digits, .. } = dec_coeff_quotient_rounded(
    a,
    extra,
    b,
    precision,
    negative,
    ctx.decimal_context().decimal_rounding.kernel(),
  )
  if magnitude.is_zero() {
    return None
  }
  let exponent64 = difference - extra.to_int64()
  let adjusted = exponent64 + digits.to_int64() - 1L
  guard adjusted >= ctx.e_min().to_int64() && adjusted < ctx.e_max().to_int64() else {
    return None
  }
  let discard = digits - precision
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
