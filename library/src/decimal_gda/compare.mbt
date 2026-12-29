///|
// Public comparison and ordering APIs.

///|
fn compare_same_adjusted_magnitude(
  a : Decimal,
  b : Decimal,
  a_digits : Int32,
  b_digits : Int32,
) -> Int32 {
  if a_digits == b_digits {
    return dec_coeff_compare_repr(a.coefficient_repr(), b.coefficient_repr())
  }
  if a_digits > b_digits &&
    dec_coeff_compare_repr(
      a.coefficient_repr(),
      dec_coeff_power10_repr(a_digits - 1),
    ) ==
    0 {
    return dec_coeff_compare_repr(
      dec_coeff_power10_repr(b_digits - 1),
      b.coefficient_repr(),
    )
  }
  if b_digits > a_digits &&
    dec_coeff_compare_repr(
      b.coefficient_repr(),
      dec_coeff_power10_repr(b_digits - 1),
    ) ==
    0 {
    return dec_coeff_compare_repr(
      a.coefficient_repr(),
      dec_coeff_power10_repr(a_digits - 1),
    )
  }
  if a_digits > b_digits {
    dec_coeff_compare_scaled_repr(
      a.coefficient_repr(),
      b.coefficient_repr(),
      a_digits - b_digits,
    )
  } else {
    -dec_coeff_compare_scaled_repr(
      b.coefficient_repr(),
      a.coefficient_repr(),
      b_digits - a_digits,
    )
  }
}

///|
fn compare_finite(a : Decimal, b : Decimal) -> Int32 {
  if a.coefficient_repr().is_zero() {
    if b.coefficient_repr().is_zero() {
      return 0
    }
    return if b.is_signed() { 1 } else { -1 }
  }
  if b.coefficient_repr().is_zero() {
    return if a.is_signed() { -1 } else { 1 }
  }
  if a.is_signed() != b.is_signed() {
    return if a.is_signed() { -1 } else { 1 }
  }
  let direction = if a.is_signed() { -1 } else { 1 }
  let adjusted_cmp = compare_int(adjusted_exponent(a), adjusted_exponent(b))
  if adjusted_cmp != 0 {
    return direction * adjusted_cmp
  }
  let a_digits = a.coefficient_repr().digits10()
  let b_digits = b.coefficient_repr().digits10()
  let magnitude_cmp = compare_same_adjusted_magnitude(a, b, a_digits, b_digits)
  direction * magnitude_cmp
}

///|
pub fn Decimal::compare_checked(
  self : Decimal,
  other : Decimal,
) -> Result[Int32, @def.ArithmeticError] {
  guard self.classify() != FpClass::NaN && other.classify() != FpClass::NaN else {
    return Err(@def.ArithmeticError::unordered_comparison("NaN is unordered"))
  }
  Ok(
    match (self.classify(), other.classify()) {
      (FpClass::Infinity, FpClass::Infinity) =>
        if self.is_signed() == other.is_signed() {
          0
        } else if self.is_signed() {
          -1
        } else {
          1
        }
      (FpClass::Infinity, _) =>
        if self.signum() == Sign::Negative {
          -1
        } else {
          1
        }
      (_, FpClass::Infinity) =>
        if other.signum() == Sign::Negative {
          1
        } else {
          -1
        }
      (FpClass::Finite, FpClass::Finite) => compare_finite(self, other)
      _ => 0
    },
  )
}

///|
fn Decimal::compare_ctx(
  self : Decimal,
  other : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  let (lhs, rhs, operand_flags) = prepare_binary_operands_for_context(
    self, other, ctx,
  )
  match quiet_nan_pair(lhs, rhs, ctx) {
    Some((value, flags)) => return (value, operand_flags.combine(flags))
    None => ()
  }
  (decimal_compare_result(lhs.compare(rhs), ctx), operand_flags)
}

///|
fn Decimal::compare_signal_ctx(
  self : Decimal,
  other : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags) {
  let (lhs, rhs, operand_flags) = prepare_binary_operands_for_context(
    self, other, ctx,
  )
  match quiet_nan_pair(lhs, rhs, ctx) {
    Some((value, flags)) =>
      return (
        value,
        operand_flags.combine({ ..flags, invalid_operation: true, }),
      )
    None => ()
  }
  (decimal_compare_result(lhs.compare(rhs), ctx), operand_flags)
}

///|
/// Numeric three-way comparison with `-0 == +0`. NaN has no numeric order;
/// so that `Compare` stays a total preorder (and sorting never aborts), every
/// NaN compares equal to every other NaN and greater than every non-NaN.
/// Use the quiet/signaling predicates or `compare_checked` for IEEE semantics.
pub fn Decimal::compare(self : Decimal, other : Decimal) -> Int32 {
  match (self.is_nan(), other.is_nan()) {
    (true, true) => return 0
    (true, false) => return 1
    (false, true) => return -1
    (false, false) => ()
  }
  match (self.classify(), other.classify()) {
    (FpClass::Infinity, FpClass::Infinity) =>
      if self.is_signed() == other.is_signed() {
        0
      } else if self.is_signed() {
        -1
      } else {
        1
      }
    (FpClass::Infinity, _) =>
      if self.signum() == Sign::Negative {
        -1
      } else {
        1
      }
    (_, FpClass::Infinity) =>
      if other.signum() == Sign::Negative {
        1
      } else {
        -1
      }
    (FpClass::Finite, FpClass::Finite) => compare_finite(self, other)
    _ => 0
  }
}

///|
pub fn Decimal::compare_total(self : Decimal, other : Decimal) -> Int32 {
  if self.is_signed() != other.is_signed() {
    return if self.is_signed() { -1 } else { 1 }
  }
  let direction = decimal_order_sign(self)
  match (self.classify(), other.classify()) {
    (FpClass::NaN, FpClass::NaN) => {
      let signal_cmp = compare_int(
        if self.is_snan() {
          0
        } else {
          1
        },
        if other.is_snan() {
          0
        } else {
          1
        },
      )
      if signal_cmp != 0 {
        return direction * signal_cmp
      }
      let payload_cmp = dec_coeff_compare_repr(
        self.coefficient_repr(),
        other.coefficient_repr(),
      )
      if payload_cmp != 0 {
        return direction * payload_cmp
      }
      0
    }
    (FpClass::NaN, _) => direction
    (_, FpClass::NaN) => -direction
    (FpClass::Infinity, FpClass::Infinity) => 0
    (FpClass::Infinity, _) => direction
    (_, FpClass::Infinity) => -direction
    (FpClass::Finite, FpClass::Finite) => {
      let numeric = compare_finite(self, other)
      if numeric != 0 {
        return numeric
      }
      let exponent_cmp = compare_int(self.exponent10(), other.exponent10())
      if exponent_cmp != 0 {
        return direction * exponent_cmp
      }
      dec_coeff_compare_repr(self.coefficient_repr(), other.coefficient_repr()) *
      direction
    }
  }
}

///|
pub fn Decimal::compare_total_magnitude(
  self : Decimal,
  other : Decimal,
) -> Int32 {
  self.with_sign_bit(false).compare_total(other.with_sign_bit(false))
}

///|
pub fn Decimal::clamp(
  self : Decimal,
  min~ : Decimal,
  max~ : Decimal,
) -> Decimal {
  guard min.classify() != FpClass::NaN && max.classify() != FpClass::NaN else {
    abort("clamp bounds must be ordered values")
  }
  guard min.compare(max) <= 0 else { abort("min must not exceed max") }
  if self.is_nan() {
    self
  } else if self.compare(min) < 0 {
    min
  } else if self.compare(max) > 0 {
    max
  } else {
    self
  }
}

///|
pub fn Decimal::clamp_checked(
  self : Decimal,
  min~ : Decimal,
  max~ : Decimal,
) -> Result[Decimal, @def.ArithmeticError] {
  guard min.classify() != FpClass::NaN && max.classify() != FpClass::NaN else {
    return Err(
      @def.ArithmeticError::domain_error("clamp bounds must be ordered values"),
    )
  }
  guard min.compare(max) <= 0 else {
    return Err(@def.ArithmeticError::domain_error("min must not exceed max"))
  }
  Ok(self.clamp(min~, max~))
}

///|
fn Decimal::compare_total_ctx(
  self : Decimal,
  other : Decimal,
  ctx : DecimalContext,
) -> (Int32, DecimalFlags) {
  let (lhs, rhs, operand_flags) = prepare_binary_operands_for_context(
    self, other, ctx,
  )
  (lhs.compare_total(rhs), operand_flags)
}

///|
fn Decimal::compare_total_magnitude_ctx(
  self : Decimal,
  other : Decimal,
  ctx : DecimalContext,
) -> (Int32, DecimalFlags) {
  // compare-total-magnitude(x, y) is compare-total(copy-abs(x), copy-abs(y))
  // (GDA 1.70, page 43): the sign goes before the operands are rounded, which
  // matters in Floor and Ceiling.
  // Only Floor and Ceiling in a subset context round a negative operand
  // differently from its absolute value.
  if !ctx.extended &&
    (
      ctx.decimal_rounding == DecimalRoundingMode::Floor ||
      ctx.decimal_rounding == DecimalRoundingMode::Ceiling
    ) {
    let (lhs, rhs, operand_flags) = prepare_binary_operands_for_context(
      self.abs(),
      other.abs(),
      ctx,
    )
    return (lhs.compare_total_magnitude(rhs), operand_flags)
  }
  let (lhs, rhs, operand_flags) = prepare_binary_operands_for_context(
    self, other, ctx,
  )
  (lhs.compare_total_magnitude(rhs), operand_flags)
}
