///|
// Public unary context application operations.

fn Decimal::plus_ctx(
  self : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  let (operand, operand_flags) = prepare_operand_for_context(self, ctx)
  let result = match operand.classify() {
    FpClass::NaN => quiet_nan_operand(operand, ctx)
    FpClass::Infinity =>
      (
        operand.with_precision_raw(
          finite_precision_for_default(ctx),
          ctx.rounding,
        ),
        DecimalFlags::new(),
      )
    FpClass::Finite =>
      if operand.coefficient_repr().is_zero() {
        if !ctx.extended {
          (
            Decimal::zero_raw(precision=finite_precision_for_default(ctx)),
            DecimalFlags::new(),
          )
        } else {
          // plus(x) is add(0, x) with the zero taking x's exponent, so
          // plus(-0) adds zeros of opposite signs: -0 under Floor, else +0.
          normalize_decimal_parts_ctx_repr(
            operand.is_signed() && ctx.rounding == TowardNegative,
            operand.coefficient_repr(),
            operand.exponent10(),
            ctx,
          )
        }
      } else {
        let (value, flags) = normalize_decimal_parts_ctx_repr(
          operand.is_signed(),
          operand.coefficient_repr(),
          operand.exponent10(),
          ctx,
        )
        finish_context_result(value, flags, ctx, false)
      }
  }
  (result.0, operand_flags.combine(result.1))
}

///|
fn Decimal::apply_ctx(
  self : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  match self.classify() {
    FpClass::NaN => quiet_nan_operand(self, ctx)
    FpClass::Infinity =>
      (
        self.with_precision_raw(finite_precision_for_default(ctx), ctx.rounding),
        DecimalFlags::new(),
      )
    FpClass::Finite => {
      if self.coefficient_repr().is_zero() {
        if !ctx.extended {
          return (
            Decimal::zero_raw(precision=finite_precision_for_default(ctx)),
            DecimalFlags::new(),
          )
        }
        return normalize_decimal_parts_ctx_repr(
          self.is_signed(),
          self.coefficient_repr(),
          self.exponent10(),
          ctx,
        )
      }
      let (value, flags) = normalize_decimal_parts_ctx_repr(
        self.is_signed(),
        self.coefficient_repr(),
        self.exponent10(),
        ctx,
      )
      (value, flags)
    }
  }
}

///|
fn Decimal::minus_ctx(
  self : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  let (operand, operand_flags) = prepare_operand_for_context(self, ctx)
  let result = match operand.classify() {
    FpClass::NaN => quiet_nan_operand(operand, ctx)
    FpClass::Finite if operand.coefficient_repr().is_zero() =>
      if !ctx.extended {
        (
          Decimal::zero_raw(precision=finite_precision_for_default(ctx)),
          DecimalFlags::new(),
        )
      } else {
        // minus(x) is subtract(0, x) with the zero taking x's exponent, so
        // minus(+0) subtracts zeros of the same sign: -0 under Floor, else
        // +0; minus(-0) is 0 + 0 = +0.
        normalize_decimal_parts_ctx_repr(
          !operand.is_signed() && ctx.rounding == TowardNegative,
          operand.coefficient_repr(),
          operand.exponent10(),
          ctx,
        )
      }
    _ => operand.neg().plus_ctx(ctx)
  }
  (result.0, operand_flags.combine(result.1))
}

///|
fn Decimal::abs_ctx(
  self : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  let (operand, operand_flags) = prepare_operand_for_context(self, ctx)
  let result = match operand.classify() {
    FpClass::NaN => quiet_nan_operand(operand, ctx)
    _ => operand.copy_abs().plus_ctx(ctx)
  }
  (result.0, operand_flags.combine(result.1))
}
