///|
// Public scale-by-power-of-ten context operation.

#inline
fn scaleb_count(rhs : Decimal, ctx : DecimalContext) -> Int64? {
  // The limit can reach 3,999,999,996. Every legal magnitude therefore
  // has the Small representation (below 10^18), but may exceed Int32.
  guard rhs.is_finite() &&
    rhs.exponent10() == 0 &&
    rhs.coefficient_repr() is DecCoeff::Small(magnitude) else {
    return None
  }
  let limit = 2L *
    (ctx.e_max.to_int64() + finite_precision_for_default(ctx).to_int64())
  let value = magnitude.reinterpret_as_int64()
  guard value <= limit else { return None }
  Some(if rhs.is_signed() { -value } else { value })
}

///|
fn huge_shift_rounded_unit_repr(
  coefficient : DecCoeff,
  negative : Bool,
  mode : DecimalRoundingMode,
) -> DecCoeff {
  dec_coeff_huge_shift_rounded_unit(coefficient, negative, mode.kernel())
}

///|
fn scaleb_int64_to_int(value : Int64) -> Int32 {
  if value > 2147483647L {
    2147483647
  } else if value < -2147483648L {
    -2147483647 - 1
  } else {
    value.to_int()
  }
}

///|
fn scaleb_finite_result_ctx(
  value : Decimal,
  count : Int64,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  let precision = finite_precision_for_coeff(value.coefficient_repr(), ctx)
  let target_exponent64 = value.exponent10().to_int64() + count
  if value.coefficient_repr().is_zero() {
    // A zero keeps its sign; its exponent is clamped into the range the
    // context can represent, as for every other finalized zero.
    let (lower64, upper64) = if ctx.precision > 0 {
      (
        etiny(ctx).to_int64(),
        (if ctx.clamp { etop(ctx, precision) } else { ctx.e_max }).to_int64(),
      )
    } else {
      (-2147483648L, 2147483647L)
    }
    let exponent64 = if target_exponent64 < lower64 {
      lower64
    } else if target_exponent64 > upper64 {
      upper64
    } else {
      target_exponent64
    }
    return (
      finite_with_exponent_repr(
        value.is_signed(),
        dec_coeff_zero(),
        scaleb_int64_to_int(exponent64),
        precision,
      ),
      {
        ..DecimalFlags::new(),
        clamped: ctx.precision > 0 && exponent64 != target_exponent64,
      },
    )
  }
  let adjusted64 = target_exponent64 +
    (value.coefficient_repr().digits10() - 1).to_int64()
  if adjusted64 > ctx.e_max.to_int64() {
    // Overflow honours the rounding direction (IEEE 754-2019 7.4).
    return decimal_overflow_result(value.is_signed(), ctx)
  }
  let tiny = etiny(ctx)
  let tiny64 = tiny.to_int64()
  if target_exponent64 < tiny64 {
    let shift64 = tiny64 - target_exponent64
    if shift64 > (value.coefficient_repr().digits10() + 2).to_int64() {
      let magnitude = huge_shift_rounded_unit_repr(
        value.coefficient_repr(),
        value.is_signed(),
        ctx.decimal_rounding,
      )
      let flags = {
        ..DecimalFlags::new(),
        rounded: true,
        inexact: !value.coefficient_repr().is_zero(),
        underflow: !value.coefficient_repr().is_zero(),
        subnormal: true,
        clamped: magnitude.is_zero(),
      }
      return (
        finite_with_exponent_repr(value.is_signed(), magnitude, tiny, precision),
        flags,
      )
    }
  }
  // Etiny - digits - 2 can still be below Int32 for a large coefficient.
  normalize_decimal_parts_ctx_wide_repr(
    value.is_signed(),
    value.coefficient_repr(),
    target_exponent64,
    ctx,
  )
}

///|
fn Decimal::scaleb_ctx(
  self : Decimal,
  other : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  if quiet_nan_pair(self, other, ctx) is Some(result) {
    return result
  }
  let precision = finite_precision_for_default(ctx)
  guard scaleb_count(other, ctx) is Some(count) else {
    return (Decimal::nan_raw(precision~), invalid_flags())
  }
  if self.is_infinite() {
    (self.with_precision_raw(precision, ctx.rounding), DecimalFlags::new())
  } else {
    scaleb_finite_result_ctx(self, count, ctx)
  }
}
