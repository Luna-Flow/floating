///|
// The plain case of `add` and `subtract`, without the allocations of the
// general route (`add_ctx`, `add_finite_values_ctx`, `normalize_decimal_parts_ctx_repr`,
// `complete_decimal_gda`).
//
// It covers an extended context without clamping and two finite nonzero
// operands whose smaller adjusted exponent is not below the rounding position
// of the larger (so no operand is absorbed), whose nonzero exact sum has an
// adjusted exponent in `[e_min, e_max - 1]` (so the result can neither
// overflow, nor be subnormal, nor change exponent for the exponent range).
// Everything else returns `None` and takes the general route, which stays the
// definition of the behavior: for these operands that route forms the exact
// aligned sum (`decimal_exact_aligned_sum_result`), rounds it once to the
// precision (a trimmed run of zero digits and a rounded remainder give the
// same value, exponent and `rounded` and `inexact` flags), and divides by ten
// exactly when the rounding carried into a digit beyond the precision.

///|
let gda_flags_rounded_only : GdaFlags = {
  conversion_syntax: false,
  division_by_zero: false,
  division_impossible: false,
  division_undefined: false,
  invalid_context: false,
  invalid_operation: false,
  overflow: false,
  underflow: false,
  subnormal: false,
  inexact: false,
  rounded: true,
  clamped: false,
  lost_digits: false,
}

///|
let gda_flags_rounded_inexact : GdaFlags = {
  conversion_syntax: false,
  division_by_zero: false,
  division_impossible: false,
  division_undefined: false,
  invalid_context: false,
  invalid_operation: false,
  overflow: false,
  underflow: false,
  subnormal: false,
  inexact: true,
  rounded: true,
  clamped: false,
  lost_digits: false,
}

///|
fn gda_add_plain(
  lhs : Decimal,
  rhs : Decimal,
  ctx : GdaContext,
  subtract_rhs : Bool,
  subset~ : Bool = false,
  min_digits~ : Int32 = 0,
) -> GdaOutcome[Decimal]? {
  guard (ctx.extended_ || subset) &&
    ctx.precision_ >= 1 &&
    !ctx.clamp_ &&
    lhs.class == FpClass::Finite &&
    rhs.class == FpClass::Finite else {
    return None
  }
  let lhs_coefficient = lhs.coefficient
  let rhs_coefficient = rhs.coefficient
  guard !lhs_coefficient.is_zero() && !rhs_coefficient.is_zero() else {
    return None
  }
  let precision = ctx.precision_
  let lhs_digits = lhs_coefficient.digits10()
  let rhs_digits = rhs_coefficient.digits10()
  let lhs_adjusted = lhs.exponent10.to_int64() + lhs_digits.to_int64() - 1L
  let rhs_adjusted = rhs.exponent10.to_int64() + rhs_digits.to_int64() - 1L
  let high_adjusted = if lhs_adjusted >= rhs_adjusted {
    lhs_adjusted
  } else {
    rhs_adjusted
  }
  let low_adjusted = if lhs_adjusted >= rhs_adjusted {
    rhs_adjusted
  } else {
    lhs_adjusted
  }
  guard low_adjusted >= high_adjusted - precision.to_int64() + 1L else {
    return None
  }
  guard !exact_aligned_gap_too_large(lhs, rhs) else { return None }
  let target = Int32::min(lhs.exponent10, rhs.exponent10)
  let { magnitude, negative, digits: exact_digits, inexact, } = dec_coeff_sum_rounded(
    lhs_coefficient,
    lhs.negative,
    rhs_coefficient,
    rhs.negative != subtract_rhs,
    lhs.exponent10 - rhs.exponent10,
    precision,
    ctx.decimal_.decimal_rounding.kernel(),
  )
  // A subset sum that lost leading digits is rounded from the virtual digit.
  guard exact_digits >= min_digits else { return None }
  let discard = Int32::max(0, exact_digits - precision)
  if magnitude.is_zero() {
    return None
  }
  let exact_adjusted = target.to_int64() + exact_digits.to_int64() - 1L
  guard exact_adjusted >= ctx.e_min_.to_int64() &&
    exact_adjusted < ctx.e_max_.to_int64() else {
    return None
  }
  Some(
    gda_plain_finish(
      negative,
      magnitude,
      target + discard,
      discard > 0,
      inexact,
      ctx,
    ),
  )
}
