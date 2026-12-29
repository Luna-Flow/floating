///|
// Public arithmetic and sqrt APIs.

///|
/// The largest adjusted exponent of a stored finite value: `exponent + digits -
/// 1 <= decimal_value_e_max` (a zero has one digit). It is the `e_max` of the
/// working context of the plain operators (S1), the largest the 32-bit exponent
/// field allows once `e_max`, `e_min` and `etiny = e_min - p + 1` have to be
/// representable in it. A context is narrower than what can be stored (see
/// `decimal_context_e_max_limit`): a value outside every context range can
/// still be stored and is rounded when a context operation reads it.
pub let decimal_value_e_max : Int32 = 2147483646

///|
/// The smallest exponent of a stored finite value, the `etiny` of the working
/// context of the plain operators: `exponent >= decimal_value_e_tiny` (the
/// least digit of a stored value; a context's `etiny` is higher).
pub let decimal_value_e_tiny : Int32 = -2147483645

///|
/// The private context of the plain operators `+ - * /` and `sqrt`: the format
/// of the larger precision label with the storage range of a value, round half
/// even, no fold (IEEE 754-2019 5.4.1). A plain operation is the `_ctx`
/// operation in this context with the flags dropped, so a sum beyond the range
/// is an infinity and a result below it rounds to a zero like any context
/// result.
fn decimal_plain_context(precision : Int32) -> DecimalContext {
  DecimalContext::raw(
    precision,
    decimal_value_e_tiny + precision - 1,
    decimal_value_e_max,
  )
}

///|
pub fn Decimal::add(self : Decimal, other : Decimal) -> Decimal {
  let ctx = decimal_plain_context(max_precision(self, other))
  if decimal_add_plain(self, other, ctx, false) is Some(result) {
    return result.0
  }
  if self.is_finite() && other.is_finite() {
    // the finite case of `add_ctx` without its operand and NaN preparation
    add_finite_values_ctx(self, other, ctx).0
  } else {
    self.add_ctx(other, ctx).0
  }
}

///|
pub fn Decimal::sub(self : Decimal, other : Decimal) -> Decimal {
  let ctx = decimal_plain_context(max_precision(self, other))
  if decimal_add_plain(self, other, ctx, true) is Some(result) {
    return result.0
  }
  if self.is_finite() && other.is_finite() {
    add_finite_values_ctx(self, other.neg(), ctx).0
  } else {
    self.sub_ctx(other, ctx).0
  }
}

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
    let negative = if ctx.decimal_rounding == DecimalRound::Floor {
      lhs_value.is_sign_minus() || rhs_value.is_sign_minus()
    } else {
      lhs_value.is_sign_minus() && rhs_value.is_sign_minus()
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
    return finalize_finite_ctx(zero, DecimalFlags::new(), ctx)
  }
  if lhs_value.is_zero() || rhs_value.is_zero() {
    let zero = if lhs_value.is_zero() { lhs_value } else { rhs_value }
    let nonzero = if lhs_value.is_zero() { rhs_value } else { lhs_value }
    if ctx.precision > 0 {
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
        nonzero.is_sign_minus(),
        dec_coeff_shift_power10_repr(nonzero.coefficient_repr(), shift),
        nonzero.exponent10() - shift,
        ctx,
      )
    }
    // Unlimited precision (`ctx.precision == 0`, reachable only through an
    // internal context: public contexts have `p >= 1`): the nonzero operand is
    // returned as the exact sum, with its own exponent, after the range check of
    // `apply_finite_ctx`. The exponent is not moved to `min(q_a, q_b)` here, as
    // it is for `p > 0` above; this is the behaviour this route has always had.
    return apply_finite_ctx(nonzero, ctx)
  }
  // The shortcut forms these exponents in `Int`, with `p` the precision and
  // `A` the larger adjusted exponent of the operands: `target_exponent =
  // A - p + 1`, `target_exponent - 1` (`compare_magnitude_to_half_ulp`,
  // decimal.mbt:776), `target_exponent - 2` and `sticky_limit - 1`
  // (`sticky_limit` is at most `target_exponent - 2`, and at least the stored
  // exponent of `high`, which does not wrap), and the lowest, `target_exponent
  // - p = A - 2p + 1` (`can_absorb`). `exact_base_small_addend_result`
  // (decimal.mbt:818) forms only `target_exponent` and `target_exponent - 1`
  // from its argument, and `exact_units_at_quantum_repr` the shift
  // `exponent10 - target_exponent`, which is a stored exponent minus a value
  // not below `A - 2p + 1`. So `A - 2p - 4 >= -2^31` keeps every one of them
  // inside `Int` with a margin of 5; otherwise the exact path runs (issue 676).
  let shortcut_exponents_fit = ctx.precision > 0 &&
    Int64::max(
      adjusted_exponent(lhs_value).to_int64(),
      adjusted_exponent(rhs_value).to_int64(),
    ) -
    2L * ctx.precision.to_int64() -
    4L >=
    -2147483648L
  if allow_shortcuts && shortcut_exponents_fit {
    let self_adjusted = adjusted_exponent(lhs_value)
    let other_adjusted = adjusted_exponent(rhs_value)
    let precision = finite_precision_for_default(ctx)
    let (high, high_adjusted, low_adjusted) = if self_adjusted >= other_adjusted {
      (lhs_value, self_adjusted, other_adjusted)
    } else {
      (rhs_value, other_adjusted, self_adjusted)
    }
    let target_exponent = high_adjusted - precision + 1
    let low = if high == lhs_value { rhs_value } else { lhs_value }
    if low_adjusted < target_exponent &&
      ctx.decimal_rounding != DecimalRound::ZeroFiveUp {
      let (base, base_flags) = apply_finite_ctx(high, ctx)
      // IEEE 754-2019 7.4: overflow is signaled for the rounded result of the
      // operation, here the sum, not for `high` alone. An addend of the same
      // sign only moves the sum away from zero, so the sum overflows whenever
      // `high` does. An addend of the opposite sign can pull the sum back below
      // Nmax, and only when precision >= 2 and `high` is at least two decades
      // beyond e_max is the sum (more than 0.9 * 10^adj(high)) certain to stay
      // beyond it. Every other extended case takes the exact path below. A
      // non-extended context rounds each operand to the precision first, so an
      // operand cannot round past e_max inside the operation.
      let overflow_is_certain = low.is_sign_minus() == high.is_sign_minus() ||
        (
          precision >= 2 &&
          high_adjusted.to_int64() >= ctx.e_max.to_int64() + 2L
        )

      if base_flags.overflow && overflow_is_certain {
        return (base, base_flags)
      }
      // `high` is used as it is when applying the context left no trace: no
      // flag, no rounded or clamped digit (the representation is unchanged, so
      // `base` is finite and nonzero like `high`) and no tiny value (a tiny sum
      // raises underflow, which this path does not).
      if base_flags == DecimalFlags::new() &&
        decimal_same_representation(base, high) &&
        !base.is_subnormal(ctx) &&
        !(low.is_sign_minus() != base.is_sign_minus() &&
        dec_coeff_compare_repr(
          remove_factor10_repr(base.coefficient_repr(), 0).0,
          dec_coeff_from_int(1),
        ) ==
        0) {
        return exact_base_small_addend_result(base, target_exponent, low, ctx)
      }
    }
    let can_absorb = low_adjusted < target_exponent - precision
    // Absorb the low operand as a sticky unit. Every rounding boundary of the
    // sum (the result grid, its midpoints, and those of the grid one digit
    // finer that a cancellation can reach) and every digit of `high` lies on
    // the grid of 10^sticky_limit. A nonzero `low` below that grid therefore
    // places the sum strictly between the same two neighbours as
    // `high + sign(low) * 10^(sticky_limit - 1)`, so rounding the latter
    // rounds the sum correctly in every mode.
    let sticky_limit = Int32::min(high.exponent10(), target_exponent - 2)
    if can_absorb && low_adjusted < sticky_limit {
      let sticky_exponent = sticky_limit - 1
      let units = dec_coeff_shift_power10_repr(
        high.coefficient_repr(),
        high.exponent10() - sticky_exponent,
      )
      let magnitude = if low.is_sign_minus() == high.is_sign_minus() {
        dec_coeff_magnitude_add_unit(units, 1)
      } else {
        dec_coeff_magnitude_sub_unit(units, 1)
      }
      let (value, flags) = normalize_decimal_parts_ctx_repr(
        high.is_sign_minus(),
        magnitude,
        sticky_exponent,
        ctx,
      )
      let sticky_adjusted = sticky_exponent.to_int64() +
        magnitude.digits10().to_int64() -
        1L
      return if sticky_adjusted < ctx.e_min.to_int64() && flags.inexact {
        (value, { ..flags, underflow: true, })
      } else {
        (value, flags)
      }
    }
  }
  if exact_aligned_gap_too_large(lhs_value, rhs_value) {
    return not_computed_result(ctx)
  }
  let target = Int32::min(lhs_value.exponent10(), rhs_value.exponent10())
  let (exact_negative, exact_magnitude) = decimal_exact_aligned_sum_result(
    lhs_value, rhs_value, target,
  )
  let exact_digits = exact_magnitude.digits10()
  let exact_adjusted = if exact_magnitude.is_zero() {
    0
  } else {
    decimal_int_from_int64_clamped(
      target.to_int64() + exact_digits.to_int64() - 1L,
    )
  }
  let negative = if exact_magnitude.is_zero() {
    ctx.decimal_rounding == DecimalRound::Floor &&
    (lhs_value.is_sign_minus() || rhs_value.is_sign_minus())
  } else {
    exact_negative
  }

  let tiny_limit = etiny(ctx)
  let zero_below_tiny = exact_magnitude.is_zero() &&
    ctx.precision > 0 &&
    target < tiny_limit
  let zero_target = if zero_below_tiny { tiny_limit } else { target }
  let (value, flags) = normalize_decimal_parts_ctx_repr(
    negative, exact_magnitude, zero_target, ctx,
  )
  if exact_adjusted.to_int64() < ctx.e_min.to_int64() && flags.inexact {
    (value, { ..flags, underflow: true, })
  } else {
    (value, flags)
  }
}

///|
pub fn Decimal::mul(self : Decimal, other : Decimal) -> Decimal {
  self.decimal_mul_ctx_impl(
    other,
    decimal_plain_context(max_precision(self, other)),
  ).0
}

///|
/// Adds `self` and `other` and rounds the exact sum once to the precision and
/// exponent range of `ctx`, in its rounding direction. Returns the result and
/// the flags it raised.
///
/// An exact sum takes the cohort member closest to the preferred exponent
/// `min(q_a, q_b)`. An exact zero sum of operands of opposite signs is +0, or
/// -0 under `RoundTowardNegative`; two zeros of the same sign keep that sign
/// (`+0 + +0` is +0 and `-0 + -0` is -0 in every direction). The sum of opposite
/// infinities is NaN with `invalid_operation`. A NaN operand gives a quiet NaN
/// with the sign and payload of the first NaN; a signaling NaN also raises
/// `invalid_operation`.
pub fn Decimal::add_ctx(
  self : Decimal,
  other : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  if decimal_add_plain(self, other, ctx, false) is Some(result) {
    return result
  }
  match quiet_nan_pair(self, other, ctx) {
    Some(result) => return result
    None => ()
  }
  decimal_add_non_nan_ctx(self, other, ctx)
}

///|
/// The sum of two operands of which neither is a NaN, after the plain route
/// declined: the infinity table, then the finite sum.
fn decimal_add_non_nan_ctx(
  lhs : Decimal,
  rhs : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  match (lhs.classify(), rhs.classify()) {
    (FpClass::Infinity, FpClass::Infinity) if lhs.is_sign_minus() !=
      rhs.is_sign_minus() =>
      (
        Decimal::nan(precision=finite_precision_for_default(ctx)),
        invalid_flags(),
      )
    (FpClass::Infinity, _) =>
      (
        lhs.with_precision_round(
          finite_precision_for_default(ctx),
          ctx.decimal_rounding,
        ),
        DecimalFlags::new(),
      )
    (_, FpClass::Infinity) =>
      (
        rhs.with_precision_round(
          finite_precision_for_default(ctx),
          ctx.decimal_rounding,
        ),
        DecimalFlags::new(),
      )
    (FpClass::Finite, FpClass::Finite) => add_finite_values_ctx(lhs, rhs, ctx)
    (FpClass::NaN, _) | (_, FpClass::NaN) =>
      abort("decimal_add_non_nan_ctx expects operands that are not NaN")
  }
}

///|
/// Subtracts `other` from `self` and rounds the exact difference once to the
/// precision and exponent range of `ctx`, in its rounding direction. Returns the
/// result and the flags it raised.
///
/// The preferred exponent, the sign of a zero difference and the special values
/// are those of `add_ctx` applied to `self` and `other` negated: a difference
/// of two infinities of the same sign is NaN with `invalid_operation`, and an
/// exact zero difference of two values of the same sign is +0, or -0 under
/// `RoundTowardNegative`, while `+0 - -0` is +0 and `-0 - +0` is -0 in every
/// direction.
pub fn Decimal::sub_ctx(
  self : Decimal,
  other : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  if decimal_add_plain(self, other, ctx, true) is Some(result) {
    return result
  }
  match quiet_nan_pair(self, other, ctx) {
    Some(result) => return result
    None => ()
  }
  decimal_add_non_nan_ctx(self, other.neg(), ctx)
}

///|
/// Multiplies `self` by `other` and rounds the exact product once to the
/// precision and exponent range of `ctx`, in its rounding direction. Returns the
/// result and the flags it raised.
///
/// An exact product takes the cohort member closest to the preferred exponent
/// `q_a + q_b`. A zero product has the sign of the exclusive or of the operand
/// signs. Zero times infinity is NaN with `invalid_operation`. A NaN operand
/// gives a quiet NaN with the sign and payload of the first NaN; a signaling NaN
/// also raises `invalid_operation`.
pub fn Decimal::mul_ctx(
  self : Decimal,
  other : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  self.decimal_mul_ctx_impl(other, ctx)
}

///|
fn Decimal::decimal_mul_ctx_impl(
  self : Decimal,
  other : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  match decimal_mul_plain(self, other, ctx) {
    Some(result) => result
    None => self.decimal_mul_ctx_general(other, ctx)
  }
}

///|
/// The general route of `mul_ctx`: the definition of its behavior, which the
/// plain case must agree with.
fn Decimal::decimal_mul_ctx_general(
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
        Decimal::nan(precision=finite_precision_for_default(ctx)),
        nan_operand_flags(self, other),
      )
    (FpClass::Infinity, FpClass::Finite)
    | (FpClass::Finite, FpClass::Infinity) =>
      if self.is_zero() || other.is_zero() {
        (
          Decimal::nan(precision=finite_precision_for_default(ctx)),
          invalid_flags(),
        )
      } else {
        (
          Decimal::inf(
            negative=!(self.is_sign_minus() == other.is_sign_minus()),
            precision=finite_precision_for_default(ctx),
          ),
          DecimalFlags::new(),
        )
      }
    (FpClass::Infinity, FpClass::Infinity) =>
      (
        Decimal::inf(
          negative=!(self.is_sign_minus() == other.is_sign_minus()),
          precision=finite_precision_for_default(ctx),
        ),
        DecimalFlags::new(),
      )
    (FpClass::Finite, FpClass::Finite) if self.is_zero() || other.is_zero() =>
      finalize_finite_ctx(
        finite_with_exponent(
          self.is_sign_minus() != other.is_sign_minus(),
          bigint_zero(),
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
        self.is_sign_minus() != other.is_sign_minus(),
        exact,
        self.exponent10().to_int64() + other.exponent10().to_int64(),
        ctx,
      )
    }
  }
}

///|
/// Divides `self` by `other` and rounds the exact quotient once to the precision
/// and exponent range of `ctx`, in its rounding direction. Returns the result
/// and the flags it raised.
///
/// An exact quotient takes the cohort member closest to the preferred exponent
/// `q_a - q_b`. An inexact quotient has `precision` digits, except a subnormal
/// one, whose exponent is the smallest of the context. `0 / 0` and
/// `inf / inf` are NaN with `invalid_operation`. A finite non-zero value divided
/// by a zero is an infinity with the sign of the exact quotient and
/// `division_by_zero`; a finite value divided by an infinity is a signed zero.
pub fn Decimal::div_ctx(
  self : Decimal,
  other : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  self.decimal_div_ctx_impl(other, ctx)
}

///|
// Check the range before scaling a dividend to the precision. The adjusted exponent
// of a / b is adj(a) - adj(b) or one less, so a quotient above e_max always
// overflows, and one below 10^(etiny - 1) rounds like 10^(etiny - 2).
fn division_beyond_exponent_range(
  dividend : Decimal,
  divisor : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags)? {
  let difference = dividend.exponent10().to_int64() -
    divisor.exponent10().to_int64()
  let negative = dividend.is_sign_minus() != divisor.is_sign_minus()
  let adjusted = difference +
    (dividend.coefficient_repr().digits10() -
    divisor.coefficient_repr().digits10()).to_int64()
  if adjusted - 1L > ctx.e_max.to_int64() {
    return Some(decimal_overflow_result(negative, ctx))
  }
  let tiny = etiny(ctx).to_int64()
  // Only a bounded context rounds to Etiny here. A precision-zero
  // context would return the surrogate itself as an exact result.
  if ctx.precision > 0 && adjusted <= tiny - 2L {
    return Some(
      normalize_decimal_parts_ctx_wide_repr(
        negative,
        dec_coeff_from_int(1),
        tiny - 2L,
        ctx,
      ),
    )
  }
  None
}

///|
/// For a and b coefficient digits, A*10^k/B > 10^(a-1+k-b).
/// A scaled width of at least p+1+b leaves at least one digit below
/// the p-digit grid. Check the width before allocating the coefficient.
#inline
fn decimal_quotient_padding(a : Int32, b : Int32, precision : Int32) -> Int32? {
  let width = precision.to_int64() + 1L + b.to_int64()
  guard width <= 2147483647L else { return None }
  Some(Int32::max(0, width.to_int() - a))
}

///|
fn Decimal::decimal_div_ctx_impl(
  self : Decimal,
  other : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  match decimal_div_plain(self, other, ctx) {
    Some(result) => result
    None => self.decimal_div_ctx_general(other, ctx)
  }
}

///|
/// The general route of `div_ctx`: the definition of its behavior, which the
/// plain case must agree with.
fn Decimal::decimal_div_ctx_general(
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
      abort("decimal_div_ctx_general: quiet_nan_pair handles every NaN operand")
    (_, FpClass::Finite) if other.is_zero() =>
      if self.is_infinite() {
        (
          Decimal::inf(
            negative=!(self.is_sign_minus() == other.is_sign_minus()),
            precision~,
          ),
          DecimalFlags::new(),
        )
      } else if self.is_zero() {
        (Decimal::nan(precision~), div_zero_flags(true))
      } else {
        (
          Decimal::inf(
            negative=!(self.is_sign_minus() == other.is_sign_minus()),
            precision~,
          ),
          div_zero_flags(false),
        )
      }
    (FpClass::Infinity, FpClass::Infinity) =>
      (Decimal::nan(precision~), invalid_flags())
    (FpClass::Infinity, _) =>
      (
        Decimal::inf(
          negative=!(self.is_sign_minus() == other.is_sign_minus()),
          precision~,
        ),
        DecimalFlags::new(),
      )
    (_, FpClass::Infinity) =>
      (
        finite_with_exponent(
          self.is_sign_minus() != other.is_sign_minus(),
          bigint_zero(),
          etiny(ctx),
          precision,
        ),
        DecimalFlags::new(),
      )
    (FpClass::Finite, FpClass::Finite) if self.is_zero() =>
      finalize_finite_ctx(
        finite_with_exponent(
          self.is_sign_minus() != other.is_sign_minus(),
          bigint_zero(),
          // Zero is exact even if its preferred exponent leaves storage.
          // A bounded context can narrow the range further in finalize.
          Int64::max(
            decimal_value_e_tiny.to_int64(),
            Int64::min(
              decimal_value_e_max.to_int64(),
              self.exponent10().to_int64() - other.exponent10().to_int64(),
            ),
          ).to_int(),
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
      match exact_division_by_power_of_ten_result(self, other, ctx) {
        Some(result) => return result
        None => ()
      }
      match exact_decimal_division_result(self, other, ctx) {
        Some(result) => return result
        None => ()
      }
      match bounded_inexact_decimal_division_result(self, other, ctx) {
        Some(result) => return result
        None => ()
      }
      let dividend = self.coefficient_repr()
      let denominator = other.coefficient_repr()
      guard decimal_quotient_padding(
          dividend.digits10(),
          denominator.digits10(),
          precision,
        )
        is Some(extra) else {
        return not_computed_result(ctx)
      }
      let numerator = dec_coeff_shift_power10_repr(dividend, extra)
      let negative = self.is_sign_minus() != other.is_sign_minus()
      // With a remainder, ZeroFiveUp changes a last 0 to 1 and a last
      // 5 to 6, leaving all other digits alone. Even a single discarded
      // digit then distinguishes on-grid values and half-grid ties from
      // values just above them. No carry can change the adjusted exponent.
      let q = round_positive_decimal_div_repr(
        numerator,
        denominator,
        negative,
        DecimalRound::ZeroFiveUp,
      )
      // Both a difference of stored exponents and a guard exponent can
      // exceed the Int32 range even when the rounded answer is in range.
      let exponent = self.exponent10().to_int64() -
        other.exponent10().to_int64() -
        extra.to_int64()
      // Round once on the final grid. An internal exact context has no
      // finite precision for a repeating quotient. Retain its one-digit
      // fallback and use the storage floor as the lowest representable grid.
      let target = if ctx.precision > 0 {
        ctx
      } else {
        { ..ctx, precision, e_min: decimal_value_e_tiny, }
      }
      let (value, flags) = normalize_decimal_parts_ctx_wide_repr(
        negative, q, exponent, target,
      )
      // A tiny quotient can round up to the least normal value. Test
      // tininess on the guarded coefficient before rounding.
      let tiny = ctx.precision == 0 &&
        tiny_for_underflow(ctx, exponent + q.digits10().to_int64() - 1L)
      let flags = {
        ..flags,
        inexact: true,
        underflow: flags.underflow || tiny,
      }
      (expand_inexact_division_cohort(value, ctx, pad_precision=true), flags)
    }
  }
}

///|
/// Computes `self * multiplier + addend` with a single rounding under `ctx`: the
/// product is formed exactly and only the sum is rounded. Returns the result and
/// the flags it raised.
///
/// Zero times infinity plus a number or an infinity is NaN with
/// `invalid_operation`; with a quiet NaN as the addend the result is that NaN
/// without the flag. An infinite product plus an infinity of the opposite sign
/// is also invalid.
pub fn Decimal::fma_ctx(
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
) -> (Decimal, DecimalFlags) {
  let precision = finite_precision_for_default(ctx)

  let invalid_product = (
      self.is_infinite() && multiplier.is_finite() && multiplier.is_zero()
    ) ||
    (multiplier.is_infinite() && self.is_finite() && self.is_zero())
  match quiet_nan_triplet(self, multiplier, addend, ctx) {
    Some(result) => return result
    None => ()
  }
  if invalid_product {
    return (Decimal::nan(precision~), invalid_flags())
  }
  match (self.classify(), multiplier.classify(), addend.classify()) {
    (FpClass::NaN, _, _) | (_, FpClass::NaN, _) | (_, _, FpClass::NaN) =>
      (
        Decimal::nan(precision~),
        nan_operand_flags(self, multiplier).combine(
          nan_operand_flags(self, addend),
        ),
      )
    (FpClass::Infinity, FpClass::Finite, _)
    | (FpClass::Finite, FpClass::Infinity, _) =>
      if self.is_zero() || multiplier.is_zero() {
        (Decimal::nan(precision~), invalid_flags())
      } else {
        let product = Decimal::inf(
          negative=self.is_sign_minus() != multiplier.is_sign_minus(),
          precision~,
        )
        match addend.classify() {
          FpClass::Finite => (product, DecimalFlags::new())
          FpClass::Infinity =>
            if product.is_sign_minus() == addend.is_sign_minus() {
              (product, DecimalFlags::new())
            } else {
              (Decimal::nan(precision~), invalid_flags())
            }
          FpClass::NaN =>
            (Decimal::nan(precision~), nan_operand_flags(self, addend))
        }
      }
    (FpClass::Infinity, FpClass::Infinity, _) => {
      let product = Decimal::inf(
        negative=self.is_sign_minus() != multiplier.is_sign_minus(),
        precision~,
      )
      match addend.classify() {
        FpClass::Finite => (product, DecimalFlags::new())
        FpClass::Infinity =>
          if product.is_sign_minus() == addend.is_sign_minus() {
            (product, DecimalFlags::new())
          } else {
            (Decimal::nan(precision~), invalid_flags())
          }
        FpClass::NaN =>
          (Decimal::nan(precision~), nan_operand_flags(self, addend))
      }
    }
    (FpClass::Finite, FpClass::Finite, _) => {
      let product_coeff = dec_coeff_multiply_repr(
        self.coefficient_repr(),
        multiplier.coefficient_repr(),
      )
      let product_negative = self.is_sign_minus() != multiplier.is_sign_minus()
      let product_exponent = self.exponent10().to_int64() +
        multiplier.exponent10().to_int64()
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
                addend.is_sign_minus()
              },
              ctx,
            )
          } else if product_negative == addend.is_sign_minus() {
            return decimal_power_tiny_result(addend.is_sign_minus(), ctx)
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
            addend.with_precision_round(precision, ctx.decimal_rounding),
            DecimalFlags::new(),
          )
        FpClass::NaN =>
          (Decimal::nan(precision~), nan_operand_flags(self, addend))
      }
    }
  }
}

///|
pub fn Decimal::div(self : Decimal, other : Decimal) -> Decimal {
  self.decimal_div_ctx_impl(
    other,
    decimal_plain_context(max_precision(self, other)),
  ).0
}

///|
/// The square root under the format of the operand (`sqrt_ctx` in the context
/// of its precision label): a negative non-zero operand gives NaN (IEEE
/// 754-2019 7.2), no flags are returned. `sqrt_checked` reports it as `Err`.
pub fn Decimal::sqrt(self : Decimal) -> Decimal {
  self.sqrt_ctx(decimal_plain_context(self.precision())).0
}

///|
fn decimal_sqrt_should_increment(
  quotient : DecCoeff,
  midpoint_cmp : Int32,
  inexact : Bool,
  mode : DecimalRound,
) -> Bool {
  dec_coeff_sqrt_should_increment(
    quotient,
    midpoint_cmp,
    inexact,
    mode.kernel(),
  )
}

///|
fn decimal_sqrt_fixed_result(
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
    // The remainder comparison is sufficient for both exactness
    // and rounding. No remainder coefficient needs to escape.
    let (root, state) = dec_coeff_sqrt_rounding(radicand)
    (
      root,
      state != DecSqrtRemainder::Zero,
      match state {
        DecSqrtRemainder::Zero => 0
        DecSqrtRemainder::AboveRoot => 1
        DecSqrtRemainder::UpToRoot => -1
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
    let (root, state) = dec_coeff_sqrt_rounding(normalized_radicand)
    let parity_adjustment = if odd_scale { 1 } else { 0 }
    let root_divisor = dec_coeff_power10_repr(
      (denominator_digits + parity_adjustment) / 2,
    )
    let (quotient, discarded) = dec_coeff_div_rem_repr(root, root_divisor)
    let denominator = dec_coeff_power10_repr(denominator_digits)
    let inexact = state != DecSqrtRemainder::Zero || !discarded.is_zero()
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
    inexact: normalized_flags.inexact || inexact,
  }
  // An inexact root below 10^e_min is tiny, detected before rounding (IEEE
  // 754-2019 7.5: for decimal formats tininess is detected before rounding).
  let tiny = inexact && root_adjusted < ctx.e_min
  let flags = if tiny {
    { ..flags, underflow: true, }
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
  guard ctx.precision > 0 &&
    operand.is_finite() &&
    !operand.is_sign_minus() &&
    !operand.coefficient_repr().is_zero() else {
    return None
  }
  if adjusted_exponent64(operand) >> 1 <= etiny(ctx).to_int64() - 2L {
    Some(decimal_power_tiny_result(false, ctx))
  } else {
    None
  }
}

///|
/// Returns the square root of `self`, correctly rounded under `ctx`, with the
/// flags it raised. An exact root takes the cohort member closest to the
/// preferred exponent `floor(q / 2)`: the square root of `0.0400` is `0.20`.
///
/// The square roots of `-0` and `+inf` are `-0` and `+inf`. A negative non-zero
/// operand and `-inf` give NaN with `invalid_operation` (IEEE 754-2019 7.2).
pub fn Decimal::sqrt_ctx(
  self : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  if decimal_sqrt_plain(self, ctx) is Some(result) {
    return result
  }
  let precision = finite_precision_for_default(ctx)
  match self.classify() {
    FpClass::NaN => quiet_nan_operand(self, ctx)
    FpClass::Infinity =>
      if self.is_sign_minus() {
        (Decimal::nan(precision~), invalid_flags())
      } else {
        (Decimal::inf(precision~), DecimalFlags::new())
      }
    FpClass::Finite =>
      if self.is_sign_minus() && !self.coefficient_repr().is_zero() {
        (Decimal::nan(precision~), invalid_flags())
      } else if decimal_sqrt_tiny_result(self, ctx) is Some(tiny) {
        tiny
      } else if !self.coefficient_repr().is_zero() &&
        adjusted_exponent64(self) >> 1 > ctx.e_max.to_int64() {
        // The root already exceeds the range before rounding. Scaling
        // the radicand to twice the precision cannot change that decision.
        decimal_overflow_result(false, ctx)
      } else {
        match exact_finite_sqrt(self, precision) {
          Some(root) =>
            if root.coefficient_repr().is_zero() {
              finalize_finite_ctx(root, DecimalFlags::new(), ctx)
            } else {
              normalize_decimal_parts_ctx_repr(
                root.is_sign_minus(),
                root.coefficient_repr(),
                root.exponent10(),
                ctx,
              )
            }
          None => decimal_sqrt_fixed_result(self, ctx, precision)
        }
      }
  }
}

///|
