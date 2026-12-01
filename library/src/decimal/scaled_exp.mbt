///|
/// Exponentials of a large argument, with the power of ten split off in decimal
/// (#967).
///
/// The binary ball kernel holds binary exponents of about +-2^30. `exp(z)` of
/// an argument with `|z|` near `2.3 * 10^9` (the largest an overflow or
/// underflow decision leaves undecided in a context with `e_max` or `-etiny`
/// near 10^9) has a binary exponent of about 3.3 * 10^9 and could not be
/// enclosed. So the result is never formed as one binary interval.
///
/// With the integer `k = round(z / ln 10)` and `r = z - k ln 10`,
///
///   exp(z) = 10^k * exp(r),   |r| <= ln(10) / 2 + (width of the enclosure),
///
/// the enclosure of `exp(r)` lies in about `[0.1, 10]` and is a binary
/// interval of ordinary exponent. `k` is only a choice: whatever integer is
/// used, the identity above is exact, so the rounding of `k` (from a midpoint
/// of an enclosure, in 64-bit arithmetic) never affects soundness, only the
/// size of `r`. The enclosure of `r` is `z - k ln 10` in ball arithmetic, which
/// loses at most 32 bits to cancellation (the absolute error of `z` is about `|z| 2^-w`, and `|z| <= 3 (e_max + 3) < 2^32` once the callers' coarse decisions have run); the first working
/// precision carries `decimal_scaled_exp_guard_bits` extra bits and the Ziv
/// loop refines further as usual.
///
/// The endpoints of the enclosure of `exp(r)` are converted to decimals
/// (outward, as for every certified result) in a context whose exponent range
/// holds them, and `k` is added to their decimal exponents: an exact
/// operation, `10^k * x` is `x` with the exponent increased by `k`. The
/// scaled endpoints are then rounded to the context as any result is, with
/// the overflow, underflow and subnormal rules of the context deciding on the
/// exact exponent `k + e`; the two endpoints must agree in value and flags
/// exactly as in `decimal_certified_target`. Overflow and underflow are thus
/// decided from `k` and the enclosure of `exp(r)`, never from a binary
/// exponent, and the context range enters only there: `|k|` is below `2^31`
/// for every argument that the callers' coarse range decisions leave
/// (`|z| <= 4 * (10^9 + 10^6 + 2)`, `|k| <= 1.8 * 10^9`), so the decimal
/// exponent `k + e` of a scaled endpoint (`|e|` below `10^6` plus the
/// precision) stays an Int32.
///
/// The functions `expm1`, `sinh`, `cosh`, `exp2m1` and `exp10m1` of an
/// argument `x >= 1` are `exp(z) * f` with `z = x ln b` and a factor `f` in
/// `[1 - d, 1]` (`b^x - 1`, `sinh`: also times 1/2) or `[1, 1 + d]` (`cosh`,
/// times 1/2), where `d` bounds `b^-x` (`b^-2x` for `sinh` and `cosh`). With
/// `x ln b / ln 10 >= k - 1` (`k` rounds it), `b^-x < 10^-(k - 1)`; the
/// factor uses `10^-M` for `M = min(k - 1, working digits + 12)`, which is
/// still an upper bound of `d`, and is formed in ball arithmetic of ordinary
/// exponent (`M` is at most about twice the working precision).
priv enum DecimalScaledShape {
  Plain
  // exp(z) (1 - d)
  Minus1
  // exp(z) (1 - d) / 2
  HalfMinus
  // exp(z) (1 + d) / 2
  HalfPlus
}

///|
/// Extra working bits of the first precision: the cancellation of `z - k ln 10`
/// (at most 32 bits: `|z| <= 3 (e_max + 3) < 2^32` after the coarse decisions) and the width of `z` itself, which for a
/// product `y ln x` or `x ln b` grows with `|z|`.
let decimal_scaled_exp_guard_bits : Int64 = 96L

///|
/// The operand magnitude from which the exponentials split off the power of
/// ten: `|x| >= 10^6`. Below it the ordinary enclosure is used (a binary
/// exponent below 3.4 * 10^6 bits), so ordinary contexts and arguments keep
/// their results, their cost and their code path.
let decimal_scaled_exp_adjusted_threshold : Int64 = 6L

///|
/// True when `exp`-like evaluation of `value` takes the split path.
fn decimal_scaled_exp_applies(value : Decimal) -> Bool {
  value.class == FpClass::Finite &&
  !value.coefficient.is_zero() &&
  adjusted_exponent64(value) >= decimal_scaled_exp_adjusted_threshold
}

///|
fn decimal_scaled_exp_failure(
  operation : String,
  ctx : DecimalContext,
  precision : Int32,
) -> @def.ArithmeticError {
  @internal.certified_bound_failure(
    operation,
    decimal_math_target_precision(ctx),
    precision,
    0,
  )
}

///|
/// `10^-m` as an interval `[0, 10^-m]` of `precision` bits.
fn decimal_scaled_exp_delta(
  m : Int32,
  precision : Int32,
) -> Result[@interval.Interval, @def.ArithmeticError] {
  let unit = finite_with_exponent_repr(false, dec_coeff_from_int(1), -m, 1)
  decimal_try_certified_ball(unit, precision).bind(fn(ball) {
    @interval.Interval::try_from_bounds(
      @binary.Binary::zero(precision~),
      ball.upper_bound(),
      precision~,
    )
  })
}

///|
/// The enclosure of `exp(z) f` as `(enclosure of exp(r) f, k)` at `precision`
/// bits, see the header of this file.
fn decimal_scaled_exp_enclosure(
  argument : (Int32) -> Result[@interval.Interval, @def.ArithmeticError],
  shape : DecimalScaledShape,
  operation : String,
  ctx : DecimalContext,
  precision : Int32,
) -> Result[(@interval.Interval, Int64), @def.ArithmeticError] {
  match argument(precision) {
    Err(error) => Err(error)
    Ok(z) =>
      match decimal_pm1_ln_base(10, precision) {
        Err(error) => Err(error)
        Ok(ln10) => {
          let q = z.div(ln10)
          if q.is_empty() {
            return Err(decimal_scaled_exp_failure(operation, ctx, precision))
          }
          let (k, _) = q
            .midpoint()
            .to_int64_ctx(
              @binary.BinaryContext::new(
                precision=64,
                rounding=@binary.BinaryRoundingMode::RoundTiesToEven,
              ),
            )
          guard k is Some(k) && k >= -2_000_000_000L && k <= 2_000_000_000L else {
            return Err(decimal_scaled_exp_failure(operation, ctx, precision))
          }
          let r = z.sub(
            ln10.mul(@interval.Interval::from_int(k.to_int(), precision~)),
          )
          let exp_r = match r.try_exp() {
            Ok(value) => value
            Err(error) => return Err(error)
          }
          match shape {
            Plain => Ok((exp_r, k))
            _ => {
              // The shapes are used for arguments of at least 10^6 in
              // magnitude, so k >= 4 * 10^5.
              let digits = (precision.to_int64() * 3_011L / 10_000L + 12L).to_int()
              let m = Int32::min((k - 1L).to_int(), digits)
              guard m >= 1 else {
                return Err(
                  decimal_scaled_exp_failure(operation, ctx, precision),
                )
              }
              let delta = match decimal_scaled_exp_delta(m, precision) {
                Ok(value) => value
                Err(error) => return Err(error)
              }
              let one = @interval.Interval::from_int(1, precision~)
              let two = @interval.Interval::from_int(2, precision~)
              let shaped = match shape {
                Minus1 => exp_r.mul(one.sub(delta))
                HalfMinus => exp_r.mul(one.sub(delta)).div(two)
                _ => exp_r.mul(one.add(delta)).div(two)
              }
              Ok((shaped, k))
            }
          }
        }
      }
  }
}

///|
/// Rounds the enclosure `10^k * interval` to the context, or `None` when the
/// two endpoints do not round alike (the loop then refines).
fn decimal_scaled_exp_target(
  interval : @interval.Interval,
  k : Int64,
  negate : Bool,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags)? {
  guard !interval.is_empty() else { return None }
  let target_ctx = decimal_math_result_ctx(ctx)
  // The unscaled endpoints are about 0.01 to 100: convert them in a context
  // that holds them, so that no range representative replaces them.
  let wide = DecimalContext::raw(
    Int32::max(ctx.precision, 1),
    -999_999_999,
    999_999_999,
  )
  let (lower, upper) = decimal_certified_endpoints(interval, wide)
  guard lower is Some(lower) && upper is Some(upper) else { return None }
  guard lower.class == FpClass::Finite && upper.class == FpClass::Finite else {
    return None
  }
  let shift = fn(endpoint : Decimal) -> Decimal? {
    let exponent = endpoint.exponent10.to_int64() + k
    if exponent < -2_147_483_647L || exponent > 2_147_483_647L {
      None
    } else {
      Some({
        ..endpoint,
        exponent10: exponent.to_int(),
        negative: endpoint.negative != negate,
      })
    }
  }
  guard shift(lower) is Some(lower_scaled) && shift(upper) is Some(upper_scaled) else {
    return None
  }
  let (first, second) = if negate {
    (upper_scaled, lower_scaled)
  } else {
    (lower_scaled, upper_scaled)
  }
  let lower_result = decimal_apply_finite_ctx(first, target_ctx)
  let upper_result = decimal_apply_finite_ctx(second, target_ctx)
  if lower_result.0.total_order_compare(upper_result.0) == 0 &&
    lower_result.1 == upper_result.1 {
    Some(lower_result)
  } else {
    None
  }
}

///|
/// The Ziv loop of `decimal_certified_unary_result` for an exponential of the
/// natural-log argument `argument(precision)` (an enclosure of `z`, with
/// `exp(z)` the unshaped result), through the split of the power of ten.
/// `initial_bits` is the first working precision of the operands.
fn decimal_scaled_exp_result(
  ctx : DecimalContext,
  operation : String,
  initial_bits : Int64,
  argument : (Int32) -> Result[@interval.Interval, @def.ArithmeticError],
  shape~ : DecimalScaledShape = Plain,
  negate~ : Bool = false,
) -> Result[(Decimal, DecimalFlags), @def.ArithmeticError] {
  let initial = initial_bits + decimal_scaled_exp_guard_bits
  if decimal_certified_work_refusal(initial, operation, ctx) is Some(error) {
    return Err(error)
  }
  let mut budget = decimal_certified_budget(initial.to_int(), ctx)
  while budget.available() {
    match
      decimal_scaled_exp_enclosure(
        argument,
        shape,
        operation,
        ctx,
        budget.precision(),
      ) {
      Ok((interval, k)) =>
        match decimal_scaled_exp_target(interval, k, negate, ctx) {
          Some(result) => return Ok(result)
          None => budget = budget.next()
        }
      Err(error) =>
        if error.certification_failure_detail() is Some(_) {
          budget = budget.next()
        } else {
          return Err(error)
        }
    }
  }
  Err(decimal_certified_failure(operation, ctx, budget))
}

///|
/// `exp`-like function of one decimal operand through the split: the argument
/// is `scale(ball(value))` (`scale` multiplies by `ln b`, or is the identity).
fn decimal_scaled_exp_unary(
  value : Decimal,
  ctx : DecimalContext,
  operation : String,
  base : Int32,
  shape~ : DecimalScaledShape = Plain,
  negate~ : Bool = false,
) -> Result[(Decimal, DecimalFlags), @def.ArithmeticError] {
  decimal_scaled_exp_result(
    ctx,
    operation,
    decimal_certified_work_bits(value, ctx),
    fn(precision) {
      decimal_try_certified_ball(value, precision).bind(fn(ball) {
        if base == 0 {
          Ok(ball)
        } else {
          decimal_pm1_ln_base(base, precision).map(fn(ln_base) {
            ball.mul(ln_base)
          })
        }
      })
    },
    shape~,
    negate~,
  )
}

///|
/// Certain overflow of `expm1`, `sinh` and `cosh` (`exp2m1` and `exp10m1`
/// have their own guard): for `x >= 3 (e_max + 3)`, `e^x >= 10^(1.3 (e_max +
/// 3))`, so `e^x / 4 >= 10^(e_max + 2)`, below every one of `expm1(x) >=
/// e^x / 2`, `sinh(x) >= e^x / 4` and `cosh(x) >= e^x / 2` (`x >= 1`), and
/// `10^(e_max + 2)` is above the largest finite number in every rounding
/// direction. `sinh` is odd, so a negative `x` gives the negative overflow;
/// `expm1` of a negative `x` is above -1 and never overflows.
fn decimal_exp_family_coarse_overflow(
  operation : DecimalUnaryElementary,
  value : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags)? {
  guard value.class == FpClass::Finite && !value.coefficient.is_zero() else {
    return None
  }
  match operation {
    Expm1 => if value.negative { return None }
    Sinh | Cosh => ()
    _ => return None
  }
  guard ctx.e_max >= 0 else { return None }
  let limit = 3L * (ctx.e_max.to_int64() + 3L)
  let magnitude = { ..value, negative: false, }
  if magnitude.compare(decimal_pm1_integer(limit)) >= 0 {
    Some(decimal_overflow_result(operation == Sinh && value.negative, ctx))
  } else {
    None
  }
}
