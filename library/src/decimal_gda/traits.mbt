///|
// Trait implementations for Decimal.

fn contextual_diagnostics(
  flags : DecimalFlags,
) -> @lf_arith.ArithmeticDiagnostics {
  @lf_arith.ArithmeticDiagnostics::new(
    inexact=flags.inexact,
    rounded=flags.rounded,
    overflow=flags.overflow,
    underflow=flags.underflow,
    subnormal=flags.subnormal,
    clamped=flags.clamped,
  )
}

///|
/// The error for a GDA `Invalid_context` condition raised under a context
/// translated from `context` (#111). The mathematical functions (`exp`, and
/// `power` with a non-integral or very large exponent) are only defined for
/// precision, `e_max` and `-e_min` of at most 999,999 (decNumber's
/// `DEC_MAX_MATH`, an implementation limit that decTest requires; not a rule of
/// the GDA operation text); every other operation
/// for at most 999,999,999. `from_arithmetic_context` keeps the default
/// decNumber-limit range
/// (±999,999,999) when the `ArithmeticContext` sets no exponent bounds, so the
/// mathematical functions need the caller to set them. The bounds are never
/// chosen silently: the error says which ones are missing.
fn contextual_invalid_context_error(
  operation : String,
  context : @lf_arith.ArithmeticContext,
) -> @lf_arith.ArithmeticError {
  let mathematical = operation == "exp" || operation == "power"
  let missing = match (context.e_min, context.e_max) {
    _ if !mathematical => ""
    (None, None) => "e_min and e_max"
    (None, Some(_)) => "e_min"
    (Some(_), None) => "e_max"
    (Some(_), Some(_)) => ""
  }
  let limit = if mathematical { "999999" } else { "999999999" }
  let requirement = "\{operation} requires precision, e_max and -e_min of at most \{limit}"
  if missing == "" {
    @lf_arith.ArithmeticError::unsupported("invalid context: \{requirement}")
  } else {
    @lf_arith.ArithmeticError::unsupported(
      "invalid context: \{requirement}; the ArithmeticContext sets no \{missing}",
    )
  }
}

///|
fn contextual_outcome(
  value : Decimal,
  flags : DecimalFlags,
  operation : String,
  context : @lf_arith.ArithmeticContext,
) -> Result[@lf_arith.ArithmeticOutcome[Decimal], @lf_arith.ArithmeticError] {
  if flags.invalid_context {
    Err(contextual_invalid_context_error(operation, context))
  } else if flags.division_by_zero {
    Err(@lf_arith.ArithmeticError::division_by_zero("division by zero"))
  } else if flags.has_error() {
    Err(@lf_arith.ArithmeticError::domain_error("invalid decimal operation"))
  } else {
    Ok(
      @lf_arith.ArithmeticOutcome::with_diagnostics(
        value,
        contextual_diagnostics(flags),
      ),
    )
  }
}

///|
pub impl @lf_arith.AddContextual for Decimal with fn add_contextual(
  self,
  other,
  context,
) {
  let dctx = match DecimalContext::from_arithmetic_context(context) {
    Err(error) => return Err(error)
    Ok(dctx) => dctx
  }
  let (value, flags) = self.add_ctx(other, dctx)
  contextual_outcome(value, flags, "add", context)
}

///|
pub impl @lf_arith.SubContextual for Decimal with fn sub_contextual(
  self,
  other,
  context,
) {
  let dctx = match DecimalContext::from_arithmetic_context(context) {
    Err(error) => return Err(error)
    Ok(dctx) => dctx
  }
  let (value, flags) = self.sub_ctx(other, dctx)
  contextual_outcome(value, flags, "sub", context)
}

///|
pub impl @lf_arith.MulContextual for Decimal with fn mul_contextual(
  self,
  other,
  context,
) {
  let dctx = match DecimalContext::from_arithmetic_context(context) {
    Err(error) => return Err(error)
    Ok(dctx) => dctx
  }
  let (value, flags) = self.mul_ctx(other, dctx)
  contextual_outcome(value, flags, "mul", context)
}

///|
pub impl @lf_arith.DivContextual for Decimal with fn div_contextual(
  self,
  other,
  context,
) {
  let dctx = match DecimalContext::from_arithmetic_context(context) {
    Err(error) => return Err(error)
    Ok(dctx) => dctx
  }
  let (value, flags) = self.div_ctx(other, dctx)
  contextual_outcome(value, flags, "div", context)
}

///|
pub impl @lf_arith.AbsContextual for Decimal with fn abs_contextual(
  self,
  context,
) {
  let dctx = match DecimalContext::from_arithmetic_context(context) {
    Err(error) => return Err(error)
    Ok(dctx) => dctx
  }
  let (value, flags) = self.abs_ctx(dctx)
  contextual_outcome(value, flags, "abs", context)
}

///|
pub impl @lf_arith.SqrtContextual for Decimal with fn sqrt_contextual(
  self,
  context,
) {
  let dctx = match DecimalContext::from_arithmetic_context(context) {
    Err(error) => return Err(error)
    Ok(dctx) => dctx
  }
  let (value, flags) = self.sqrt_ctx(dctx)
  contextual_outcome(value, flags, "sqrt", context)
}

///|
pub impl @lf_arith.ExpContextual for Decimal with fn exp_contextual(
  self,
  context,
) {
  let dctx = match DecimalContext::from_arithmetic_context(context) {
    Err(error) => return Err(error)
    Ok(dctx) => dctx
  }
  let (value, flags) = self.exp_ctx(dctx)
  contextual_outcome(value, flags, "exp", context)
}

///|
pub impl @lf_arith.NumericFormatContextual for Decimal with fn zero_contextual(
  context,
) {
  Decimal::zero_raw(precision=context.precision)
}

///|
pub impl @lf_arith.NumericFormatContextual for Decimal with fn one_contextual(
  context,
) {
  Decimal::one_raw(precision=context.precision)
}

///|
pub impl @lf_arith.NumericFormatContextual for Decimal with fn epsilon_contextual(
  context,
) {
  let decimal_context = match DecimalContext::from_arithmetic_context(context) {
    Err(_) =>
      return Decimal::zero_raw(
        precision=Int32::max(1, Int32::min(context.precision, 999_999_999)),
      )
    Ok(dctx) => dctx
  }
  let one = Decimal::one_raw(precision=context.precision)
  one.next_plus(decimal_context).0.sub_ctx(one, decimal_context).0
}

///|
pub impl @lf_arith.NumericFormatContextual for Decimal with fn min_normal_contextual(
  context,
) {
  let decimal_context = match DecimalContext::from_arithmetic_context(context) {
    Err(_) =>
      return Decimal::zero_raw(
        precision=Int32::max(1, Int32::min(context.precision, 999_999_999)),
      )
    Ok(dctx) => dctx
  }
  let exponent = decimal_context.e_min()
  Decimal::from_string("1E" + exponent.to_string(), precision=context.precision).unwrap()
}

///|
pub impl @lf_arith.NumericFormatContextual for Decimal with fn max_finite_contextual(
  context,
) {
  let decimal_context = match DecimalContext::from_arithmetic_context(context) {
    Err(_) =>
      return Decimal::zero_raw(
        precision=Int32::max(1, Int32::min(context.precision, 999_999_999)),
      )
    Ok(dctx) => dctx
  }
  Decimal::inf_with_sign(Sign::Positive, precision=context.precision).next_minus(
    decimal_context,
  ).0
}

///|
pub impl @lf_arith.NumericFormatContextual for Decimal with fn classify_contextual(
  self,
) {
  self.classify()
}

///|
pub impl @lf_arith.ParseChecked for Decimal with fn parse_checked(src, ctx) {
  let dctx = match DecimalContext::from_arithmetic_context(ctx) {
    Err(error) => return Err(error)
    Ok(dctx) => dctx
  }
  let (value, flags) = Decimal::from_string_ctx(src, dctx)
  if flags.conversion_syntax {
    Err(
      @lf_arith.ArithmeticError::parse_error("invalid decimal literal: " + src),
    )
  } else {
    Ok(value)
  }
}

///|
pub impl @lf_arith.DivChecked for Decimal with fn div_checked(self, other, ctx) {
  let dctx = match DecimalContext::from_arithmetic_context(ctx) {
    Err(error) => return Err(error)
    Ok(dctx) => dctx
  }
  let (value, flags) = self.div_ctx(other, dctx)
  if flags.division_by_zero {
    Err(@def.ArithmeticError::division_by_zero("division by zero"))
  } else if flags.division_undefined || flags.invalid_operation {
    Err(@def.ArithmeticError::domain_error("invalid decimal division"))
  } else {
    Ok(value)
  }
}

///|
pub impl @lf_arith.CompareChecked for Decimal with fn compare_checked(
  self,
  other,
) {
  self.compare_checked(other)
}

///|
pub impl @lf_arith.SqrtChecked for Decimal with fn sqrt_checked(self, ctx) {
  let dctx = match DecimalContext::from_arithmetic_context(ctx) {
    Err(error) => return Err(error)
    Ok(dctx) => dctx
  }
  let (value, flags) = self.sqrt_ctx(dctx)
  if flags.invalid_operation {
    Err(
      @def.ArithmeticError::domain_error("sqrt requires a non-negative value"),
    )
  } else {
    Ok(value)
  }
}

///|
/// The precision at which the checked powers build their integer exponent.
/// Ten digits hold every `Int` and every accepted `UInt` exponent, so the
/// exponent is never rounded to the context precision, which could change its
/// value and parity (#123).
fn checked_power_exponent_precision(ctx : @lf_arith.ArithmeticContext) -> Int32 {
  Int32::max(ctx.precision, 10)
}

///|
pub impl @lf_arith.PowNatChecked for Decimal with fn pow_nat_checked(
  self,
  exponent,
  ctx,
) {
  guard exponent <= 999_999_999U else {
    return Err(
      @def.ArithmeticError::unsupported(
        "natural exponent exceeds Decimal power range",
      ),
    )
  }
  let dctx = match DecimalContext::from_arithmetic_context(ctx) {
    Err(error) => return Err(error)
    Ok(dctx) => dctx
  }
  let exponent_decimal = Decimal::from_bigint_raw(
    BigInt::from_uint(exponent),
    precision=checked_power_exponent_precision(ctx),
  )
  let (value, flags) = self.power_ctx(exponent_decimal, dctx)
  if flags.division_by_zero {
    Err(
      @def.ArithmeticError::division_by_zero(
        "negative exponent requires a non-zero base",
      ),
    )
  } else if flags.invalid_context {
    Err(contextual_invalid_context_error("power", ctx))
  } else if flags.invalid_operation {
    Err(@def.ArithmeticError::domain_error("invalid decimal power"))
  } else {
    Ok(value)
  }
}

///|
pub impl @lf_arith.PowIntChecked for Decimal with fn pow_int_checked(
  self,
  exponent,
  ctx,
) {
  if exponent < 0 && self.is_finite() && self.is_zero() {
    return Err(
      @def.ArithmeticError::division_by_zero(
        "negative exponent requires a non-zero base",
      ),
    )
  }
  let dctx = match DecimalContext::from_arithmetic_context(ctx) {
    Err(error) => return Err(error)
    Ok(dctx) => dctx
  }
  let exponent_decimal = Decimal::from_int_raw(
    exponent,
    precision=checked_power_exponent_precision(ctx),
  )
  let (value, flags) = self.power_ctx(exponent_decimal, dctx)
  if flags.division_by_zero {
    Err(
      @def.ArithmeticError::division_by_zero(
        "negative exponent requires a non-zero base",
      ),
    )
  } else if flags.invalid_context {
    Err(contextual_invalid_context_error("power", ctx))
  } else if flags.invalid_operation {
    Err(@def.ArithmeticError::domain_error("invalid decimal power"))
  } else {
    Ok(value)
  }
}

///|
/// The unique homomorphism out of the naturals. `luna-generic` 0.4.0 replaced
/// `NatHomomorphism` with `FromNat`, which takes the `BigInt` representative
/// directly instead of a generic source plus `normalize`.
pub impl FromNat for Decimal with fn from_natural(value : BigInt) -> Decimal {
  Decimal::from_bigint_raw(value).normalized()
}

///|
/// The unique homomorphism out of the integers; see `FromNat` above.
pub impl FromInteger for Decimal with fn from_integer(value : BigInt) -> Decimal {
  Decimal::from_bigint_raw(value).normalized()
}

///|
pub impl Eq for Decimal with fn equal(self, other) {
  match (self.classify(), other.classify()) {
    (FpClass::NaN, FpClass::NaN) => true
    (FpClass::NaN, _) | (_, FpClass::NaN) => false
    (FpClass::Infinity, FpClass::Infinity) =>
      self.is_signed() == other.is_signed()
    (FpClass::Infinity, _) | (_, FpClass::Infinity) => false
    (FpClass::Finite, FpClass::Finite) => compare_finite(self, other) == 0
  }
}

///|
pub impl Zero for Decimal with fn zero() {
  Decimal::zero_raw()
}

///|
pub impl One for Decimal with fn one() {
  Decimal::one_raw()
}

///|
pub impl AddMonoid for Decimal

///|
pub impl MulMonoid for Decimal

///|
pub impl AddGroup for Decimal

///|
pub impl Semiring for Decimal

///|
pub impl Ring for Decimal

///|
pub impl Add for Decimal with fn add(self, other) {
  Decimal::add(self, other)
}

///|
pub impl Sub for Decimal with fn sub(self, other) {
  Decimal::sub(self, other)
}

///|
pub impl Mul for Decimal with fn mul(self, other) {
  Decimal::mul(self, other)
}

///|
pub impl Div for Decimal with fn div(self, other) {
  Decimal::div(self, other)
}

///|
pub impl Neg for Decimal with fn neg(self) {
  self.neg()
}

///|
pub impl Compare for Decimal with fn compare(self, other) {
  self.compare(other)
}

///|
pub impl @def.Floating for Decimal with fn classify(self) {
  self.classify()
}

///|
pub impl @def.Floating for Decimal with fn signum(self) {
  self.signum()
}

///|
pub impl @def.Floating for Decimal with fn precision(self) {
  self.precision()
}

///|
pub impl @def.Floating for Decimal with fn with_precision(self, precision) {
  Decimal::with_precision_raw(self, precision, RoundingMode::ToNearestEven)
}

///|
pub impl @def.Floating for Decimal with fn normalized(self) {
  self.normalized()
}

///|

///|
pub extend Decimal with @Luna-Flow/arithmetic.AddContextual::{add_contextual}

///|
pub extend Decimal with @Luna-Flow/arithmetic.SubContextual::{sub_contextual}

///|
pub extend Decimal with @Luna-Flow/arithmetic.MulContextual::{mul_contextual}

///|
pub extend Decimal with @Luna-Flow/arithmetic.DivContextual::{div_contextual}

///|
pub extend Decimal with @Luna-Flow/arithmetic.AbsContextual::{abs_contextual}

///|
pub extend Decimal with @Luna-Flow/arithmetic.SqrtContextual::{sqrt_contextual}

///|
pub extend Decimal with @Luna-Flow/arithmetic.ExpContextual::{exp_contextual}

///|
pub extend Decimal with @Luna-Flow/arithmetic.NumericFormatContextual::{
  classify_contextual,
  min_normal_contextual,
  one_contextual,
  epsilon_contextual,
  zero_contextual,
  max_finite_contextual,
}

///|
pub extend Decimal with @Luna-Flow/arithmetic.ParseChecked::{parse_checked}

///|
pub extend Decimal with @Luna-Flow/arithmetic.SqrtChecked::{sqrt_checked}

///|
pub extend Decimal with @Luna-Flow/arithmetic.PowNatChecked::{pow_nat_checked}

///|
pub extend Decimal with @Luna-Flow/arithmetic.PowIntChecked::{pow_int_checked}

///|
pub extend Decimal with Eq::{not_equal, equal}

///|
// Keep dot calls available on both sides of the Compare method rename.
pub fn Decimal::op_lt(self : Decimal, other : Decimal) -> Bool {
  self < other
}

///|
pub fn Decimal::op_le(self : Decimal, other : Decimal) -> Bool {
  self <= other
}

///|
pub fn Decimal::op_ge(self : Decimal, other : Decimal) -> Bool {
  self >= other
}

///|
pub fn Decimal::op_gt(self : Decimal, other : Decimal) -> Bool {
  self > other
}
