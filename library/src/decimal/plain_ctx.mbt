///|
// The plain cases of `add_ctx`, `sub_ctx`, `mul_ctx`, `div_ctx` and `sqrt_ctx`:
// finite nonzero operands, a context with a precision, and a result that is neither
// subnormal, nor beyond the range, nor folded down by the clamp. They compute
// the result straight from the coefficients and return `None` for everything
// else, which takes the general route unchanged; that route stays the
// definition of the behavior (the differential tests keep the general route
// as the reference).
//
// The exponent of the result. IEEE 754-2019 5.2: if the result is inexact the
// cohort member of least possible exponent is used (`p` digits); if it is
// exact the member with the preferred exponent, or the nearest one when the
// cohort has none. 5.4.1 gives the preferred exponent: `min(Q(x), Q(y))` for
// addition and subtraction, `Q(x) + Q(y)` for multiplication and
// `Q(x) - Q(y)` for division. An exact sum or product of at most `p` digits
// therefore keeps the exponent `min(Q(x), Q(y))`, resp. `Q(x) + Q(y)`; one of
// more digits (which cannot have the preferred exponent in `p` digits) has
// `p` digits and the exponent of the discarded digits, as an inexact one has.
// A quotient with an exact result is left to the general route, which applies
// the preferred exponent `Q(x) - Q(y)` to it.
//
// For such an operation the general route rounds the exact result once to the
// precision (a trimmed run of zero digits and a rounded remainder give the same
// value and exponent), raises `inexact` when a nonzero digit was discarded and
// divides by ten exactly when the rounding carried into a digit beyond the
// precision. It raises no other flag: the result is not tiny (its adjusted
// exponent before rounding is at least `e_min`) and cannot overflow (it is
// below `e_max`, so a carry stays within it).

///|
/// The flag set of an inexact plain result, built once. Invariant: like the
/// empty set (`decimal_flags_none_value`) it is never written; every update of
/// a flag set is a copy.
let decimal_flags_inexact_value : DecimalFlags = {
  inexact: true,
  underflow: false,
  overflow: false,
  division_by_zero: false,
  invalid_operation: false,
  not_computed: false,
}

///|
/// The result of a plain operation: the value rounded to `precision` digits.
/// `None` when the clamp of the context would fold the exponent down.
fn decimal_plain_finish(
  negative : Bool,
  magnitude : DecCoeff,
  exponent : Int32,
  inexact : Bool,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags)? {
  let precision = ctx.precision
  let mut magnitude = magnitude
  let mut exponent = exponent
  if magnitude.exceeds_width(precision) {
    // the rounding carried into 10^precision
    exponent += 1
    magnitude = match exact_divide_by_power_of_ten_repr(magnitude, 1) {
      Some(value) => value
      None => abort("decimal_plain_finish expected an exact divide by 10")
    }
  }
  if ctx.clamp && exponent > etop(ctx, precision) {
    return None
  }
  let value = finite_with_exponent_repr(
    negative, magnitude, exponent, precision,
  )
  Some(
    (
      value,
      if inexact {
        decimal_flags_inexact_value
      } else {
        decimal_flags_none_value
      },
    ),
  )
}

///|
fn decimal_plain_adjusted_in_range(
  adjusted : Int64,
  ctx : DecimalContext,
) -> Bool {
  adjusted >= ctx.e_min.to_int64() && adjusted < ctx.e_max.to_int64()
}

///|
/// For a p-digit coefficient c, write a = q + p - 1 and
/// E = floor(a/2) - p + 1. Then s = q - 2E = p - 1 + (a mod 2).
/// The integer radicand c*10^s has 2p-1 or 2p digits, so its floor
/// root has p digits. Keeping the adjusted exponent in range leaves
/// room for a rounding carry even when the context clamps exponents.
///
/// Only take this path when the root cannot be exact. For even q
/// a decimal root requires c to be a square. For odd q it requires
/// 10c to be a square, hence 100 divides 10c. All possible squares
/// retain the general route and its preferred exponent.
fn decimal_sqrt_plain(
  operand : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags)? {
  let p = ctx.precision
  guard p > 0 &&
    p <= decimal_precision_max &&
    operand.is_finite() &&
    !operand.is_sign_minus() &&
    operand.payload is Some(magnitude) &&
    !magnitude.is_zero() &&
    magnitude.digits10() == p else {
    return None
  }
  let q = operand.exponent10()
  let adjusted = q.to_int64() + p.to_int64() - 1L
  let root_adjusted = adjusted >> 1
  guard decimal_plain_adjusted_in_range(root_adjusted, ctx) else { return None }
  if (q & 1) == 0 {
    guard !dec_coeff_may_be_square(magnitude) else { return None }
  } else if dec_coeff_limb_at(magnitude, 0) % 10U == 0U {
    return None
  }
  let scale = p - 1 + (adjusted & 1L).to_int()
  let radicand = dec_coeff_shift_power10_repr(magnitude, scale)
  let (root, state) = dec_coeff_sqrt_rounding(radicand)
  guard state != DecSqrtRemainder::Zero else { return None }
  // With an integer radicand the midpoint cannot be exact. The same
  // strict remainder > root comparison is used by the GDA kernel.
  let increment = decimal_sqrt_should_increment(
    root,
    if state == DecSqrtRemainder::AboveRoot {
      1
    } else {
      -1
    },
    true,
    ctx.decimal_rounding,
  )
  let coefficient = if increment {
    dec_coeff_magnitude_add_unit(root, 1)
  } else {
    root
  }
  let exponent = (root_adjusted - p.to_int64() + 1L).to_int()
  decimal_plain_finish(false, coefficient, exponent, true, ctx)
}

///|
/// `lhs + rhs`, or `lhs - rhs` when `subtract_rhs`, in the plain case: the
/// sum is nonzero and the alignment is bounded by one decimal word or
/// by the rounding position of the larger operand.
fn decimal_add_plain(
  lhs : Decimal,
  rhs : Decimal,
  ctx : DecimalContext,
  subtract_rhs : Bool,
) -> (Decimal, DecimalFlags)? {
  guard ctx.precision >= 1 &&
    lhs.is_finite() &&
    rhs.is_finite() &&
    lhs.payload is Some(lhs_coefficient) &&
    rhs.payload is Some(rhs_coefficient) &&
    !lhs_coefficient.is_zero() &&
    !rhs_coefficient.is_zero() else {
    return None
  }
  let precision = ctx.precision
  // A gap of at most one decimal word adds at most two limbs.
  // Exact alignment is cheap even if the smaller operand is absorbed.
  // Wider gaps still use the adjusted exponents to limit storage.
  let gap = lhs.exponent10().to_int64() - rhs.exponent10().to_int64()
  if gap < -18L || gap > 18L {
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
    lhs.is_sign_minus(),
    rhs_coefficient,
    rhs.is_sign_minus() != subtract_rhs,
    gap.to_int(),
    precision,
    ctx.decimal_rounding.kernel(),
  )
  let discard = Int32::max(0, exact_digits - precision)
  if magnitude.is_zero() {
    return None
  }
  let exact_adjusted = target.to_int64() + exact_digits.to_int64() - 1L
  guard decimal_plain_adjusted_in_range(exact_adjusted, ctx) else {
    return None
  }
  decimal_plain_finish(negative, magnitude, target + discard, inexact, ctx)
}

///|
#cfg(target="native")
const DECIMAL_WORD_PRODUCT = true

///|
#cfg(not(target="native"))
const DECIMAL_WORD_PRODUCT = false

///|
fn decimal_mul_plain(
  lhs : Decimal,
  rhs : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags)? {
  guard ctx.precision >= 1 &&
    lhs.is_finite() &&
    rhs.is_finite() &&
    lhs.payload is Some(lhs_coefficient) &&
    rhs.payload is Some(rhs_coefficient) &&
    !lhs_coefficient.is_zero() &&
    !rhs_coefficient.is_zero() else {
    return None
  }
  let exponent64 = lhs.exponent10().to_int64() + rhs.exponent10().to_int64()
  guard exponent64 >= -2147483648L && exponent64 <= 2147483647L else {
    return None
  }
  let precision = ctx.precision
  let negative = lhs.is_sign_minus() != rhs.is_sign_minus()
  if DECIMAL_WORD_PRODUCT &&
    precision <= 18 &&
    ctx.decimal_rounding is HalfEven &&
    lhs_coefficient is DecCoeff::Small(x) &&
    rhs_coefficient is DecCoeff::Small(y) {
    let product = @decimal_kernel.dec_coeff_product_nearest(x, y, precision)
    if product.digits > 0 {
      let adjusted = exponent64 + product.digits.to_int64() - 1L
      guard decimal_plain_adjusted_in_range(adjusted, ctx) else { return None }
      let exponent = exponent64.to_int() +
        Int32::max(0, product.digits - precision)
      guard !ctx.clamp || exponent <= etop(ctx, precision) else { return None }
      let value = finite_with_exponent_repr(
        negative,
        DecCoeff::Small(product.coefficient),
        exponent,
        precision,
      )
      return Some(
        (
          value,
          if product.inexact {
            decimal_flags_inexact_value
          } else {
            decimal_flags_none_value
          },
        ),
      )
    }
  }
  let { magnitude, digits, inexact, } = dec_coeff_product_rounded(
    lhs_coefficient,
    rhs_coefficient,
    precision,
    negative,
    ctx.decimal_rounding.kernel(),
  )
  let adjusted = exponent64 + digits.to_int64() - 1L
  guard decimal_plain_adjusted_in_range(adjusted, ctx) else { return None }
  let discard = Int32::max(0, digits - precision)
  decimal_plain_finish(
    negative,
    magnitude,
    (exponent64 + discard.to_int64()).to_int(),
    inexact,
    ctx,
  )
}

///|
/// Let `k = max(0, p + 2 + digits(b) - digits(a))`. For compact
/// coefficients and `p <= 18`, if `k >= 2` the kernel divides
/// `a * 10^(k - 2)` by `b` and rounds from the exact remainder.
/// Otherwise it divides `a * 10^k` by `b`, uses `ZeroFiveUp` to
/// preserve the side of every midpoint, then rounds to `p` digits.
/// A terminating quotient returns `None` so that the general route
/// can apply the ideal-exponent rules.
fn decimal_div_plain(
  lhs : Decimal,
  rhs : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags)? {
  guard ctx.precision >= 1 &&
    lhs.is_finite() &&
    rhs.is_finite() &&
    lhs.payload is Some(lhs_coefficient) &&
    rhs.payload is Some(rhs_coefficient) &&
    !lhs_coefficient.is_zero() &&
    !rhs_coefficient.is_zero() else {
    return None
  }
  let difference = lhs.exponent10().to_int64() - rhs.exponent10().to_int64()
  guard difference > -1000000000L && difference < 1000000000L else {
    return None
  }
  // Equality needs no factorization. Both decimal packages check
  // compact divisors in the shared quotient kernel.
  if dec_coeff_compare_repr(lhs_coefficient, rhs_coefficient) == 0 {
    return None
  }
  let precision = ctx.precision
  let lhs_digits = lhs_coefficient.digits10()
  let rhs_digits = rhs_coefficient.digits10()
  // The adjusted exponent is upper or upper - 1. The plain path only
  // takes normal results strictly below Emax, so decline before padding.
  let upper = difference + (lhs_digits - rhs_digits).to_int64()
  guard upper >= ctx.e_min.to_int64() && upper <= ctx.e_max.to_int64() else {
    return None
  }
  // At a precision much larger than both operands, check for a short
  // exact expansion before allocating the scaled numerator. The general
  // route builds it with the factors of the reduced denominator.
  if precision >= 128 &&
    rhs_digits > 9 &&
    rhs_digits <= (precision / 4 - lhs_digits) / 4 &&
    has_finite_decimal_expansion_repr(lhs_coefficient, rhs_coefficient) {
    return None
  }
  let extra = Int32::max(0, precision + 2 + rhs_digits - lhs_digits)
  let negative = lhs.is_sign_minus() != rhs.is_sign_minus()
  // zero stands for a quotient with a finite decimal expansion
  let { magnitude, digits, .. } = dec_coeff_quotient_rounded(
    lhs_coefficient,
    extra,
    rhs_coefficient,
    precision,
    negative,
    ctx.decimal_rounding.kernel(),
  )
  if magnitude.is_zero() {
    return None
  }
  let exponent64 = difference - extra.to_int64()
  let adjusted = exponent64 + digits.to_int64() - 1L
  guard decimal_plain_adjusted_in_range(adjusted, ctx) else { return None }
  let discard = digits - precision
  decimal_plain_finish(
    negative,
    magnitude,
    (exponent64 + discard.to_int64()).to_int(),
    true,
    ctx,
  )
}
