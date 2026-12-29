///|
// The plain case of `add` and `subtract`, without the allocations of the
// general route (`add_ctx`, `add_finite_values_ctx`, `normalize_decimal_parts_ctx_repr`,
// `complete_decimal_gda`).
//
// It covers an extended context without clamping and two finite nonzero
// operands whose exponent gap fits one decimal word or whose adjusted
// exponents differ by less than the precision. The nonzero exact sum has an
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
/// The dispatcher has proved finite nonzero inputs, positive precision,
/// no clamping, and the subset operand requirements when applicable.
fn gda_add_plain(
  lhs : Decimal,
  rhs : Decimal,
  ctx : GdaContext,
  subtract_rhs : Bool,
  subset~ : Bool,
  min_digits~ : Int32,
) -> GdaOutcome[Decimal]? {
  guard lhs.payload is Some(lhs_coefficient) &&
    rhs.payload is Some(rhs_coefficient) else {
    return None
  }
  let precision = ctx.precision()
  // A gap of at most one decimal word adds at most two limbs.
  // Exact alignment is cheap even if the smaller operand is absorbed.
  // Wider gaps still use the adjusted exponents to limit storage.
  let gap = lhs.exponent10().to_int64() - rhs.exponent10().to_int64()
  if subset || gap < -18L || gap > 18L {
    let adjusted_gap = gap +
      lhs_coefficient.digits10().to_int64() -
      rhs_coefficient.digits10().to_int64()
    guard adjusted_gap > -precision.to_int64() &&
      adjusted_gap < precision.to_int64() &&
      !exact_aligned_gap_too_large(lhs, rhs) else {
      return None
    }
  }
  let target = Int32::min(lhs.exponent10(), rhs.exponent10())
  let { magnitude, negative, digits: exact_digits, inexact, } = dec_coeff_sum_rounded(
    lhs_coefficient,
    lhs.is_signed(),
    rhs_coefficient,
    rhs.is_signed() != subtract_rhs,
    gap.to_int(),
    precision,
    ctx.decimal_context().decimal_rounding.kernel(),
  )
  // A subset sum that lost leading digits is rounded from the virtual digit.
  guard exact_digits >= min_digits else { return None }
  let discard = Int32::max(0, exact_digits - precision)
  if magnitude.is_zero() {
    return None
  }
  let exact_adjusted = target.to_int64() + exact_digits.to_int64() - 1L
  guard exact_adjusted >= ctx.e_min().to_int64() &&
    exact_adjusted < ctx.e_max().to_int64() else {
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
