///|
fn binary_scaled_integer_mod4(value : Binary, shift : Int32) -> Int32? {
  guard value.classify() == FpClass::Finite else { return None }
  guard value.exponent2() + shift >= 0 else { return None }
  let exponent = value.exponent2() + shift
  let magnitude_residue = if value.is_zero() || exponent >= 2 {
    0
  } else if exponent == 1 {
    if value.coefficient_().test_bit(0) {
      2
    } else {
      0
    }
  } else {
    (if value.coefficient_().test_bit(0) { 1 } else { 0 }) +
    (if value.coefficient_().test_bit(1) { 2 } else { 0 })
  }
  Some(
    if value.is_sign_minus() && magnitude_residue != 0 {
      4 - magnitude_residue
    } else {
      magnitude_residue
    },
  )
}

///|
fn binary_pi_scaled_exact(
  value : Binary,
  operation : BinaryTrigonometricOperation,
  context : BinaryContext,
) -> (Binary, BinaryFlags)? {
  let integer = binary_scaled_integer_mod4(value, 0)
  let twice = binary_scaled_integer_mod4(value, 1)
  let four_times = binary_scaled_integer_mod4(value, 2)
  match (integer, twice) {
    (Some(n), _) => {
      let sine = if value.is_sign_minus() {
        Binary::negative_zero_raw(precision=context.precision)
      } else {
        Binary::zero_raw(precision=context.precision)
      }
      let cosine = if n % 2 == 0 {
        Binary::one_raw(precision=context.precision)
      } else {
        Binary::one_raw(precision=context.precision).neg()
      }
      // tanPi takes the sign of sinPi(n) / cosPi(n) (IEEE 754-2019 §9.2.1,
      // C23 Annex F): -0 for positive odd and +0 for negative odd n.
      let tangent = if value.is_sign_minus() != (n % 2 != 0) {
        Binary::negative_zero_raw(precision=context.precision)
      } else {
        Binary::zero_raw(precision=context.precision)
      }
      let result = match operation {
        BinaryTrigonometricOperation::Sin => sine
        BinaryTrigonometricOperation::Cos => cosine
        BinaryTrigonometricOperation::Tan => tangent
      }
      Some((result, BinaryFlags::new()))
    }
    (_, Some(n)) if n % 2 != 0 => {
      let residue = n
      let sine = match residue {
        1 => Binary::one_raw(precision=context.precision)
        3 => Binary::one_raw(precision=context.precision).neg()
        _ => Binary::zero_raw(precision=context.precision)
      }
      let cosine = Binary::zero_raw(precision=context.precision)
      let result = match operation {
        BinaryTrigonometricOperation::Sin => sine
        BinaryTrigonometricOperation::Cos => cosine
        BinaryTrigonometricOperation::Tan =>
          Binary::inf_raw(
            if sine.is_sign_minus() {
              Sign::Negative
            } else {
              Sign::Positive
            },
            precision=context.precision,
          )
      }
      Some(
        (
          result,
          if operation == BinaryTrigonometricOperation::Tan {
            binary_division_by_zero_flags()
          } else {
            BinaryFlags::new()
          },
        ),
      )
    }
    _ =>
      match (operation, four_times) {
        (BinaryTrigonometricOperation::Tan, Some(n)) if n % 2 != 0 =>
          Some(
            (
              if n == 1 {
                Binary::one_raw(precision=context.precision)
              } else {
                Binary::one_raw(precision=context.precision).neg()
              },
              BinaryFlags::new(),
            ),
          )
        _ => None
      }
  }
}

///|
/// Write x = sign * C * 2^e after the exact cases, with C odd and
/// e <= -2. Round 2*|x| = C / 2^shift to the nearest integer n.
/// The guard bit is an exact tie only for shift = 1. As in the
/// quarter-point comparisons, ties of 2*x go toward positive infinity.
/// Return x minus its signed half-integer, and the quadrant modulo four.
fn binary_pi_scaled_quadrant_reduction(value : Binary) -> (Binary, Int32) {
  let negative = value.is_sign_minus()
  let shift = -1 - value.exponent2()
  let magnitude = value.coefficient_()
  let up = magnitude.test_bit(shift - 1) && (shift > 1 || !negative)
  let whole = magnitude.shift_right(shift)
  let n = if up { whole.add(Coeff::one()) } else { whole }
  // If n != 0 then shift <= bits(C), even for subnormal inputs.
  let residue = if n.is_zero() {
    magnitude
  } else {
    let anchor = n.shift_left(shift)
    if up {
      anchor.sub_checked(magnitude).unwrap()
    } else {
      magnitude.sub_checked(anchor).unwrap()
    }
  }
  // Keep the input width so a tiny residual stays on the grid (#316).
  let reduced = Binary::make_coeff(
    residue,
    value.exponent2(),
    Int32::max(value.precision(), residue.bit_length()),
    negative=negative != up,
  )
  let quadrant = (if n.test_bit(0) { 1 } else { 0 }) +
    (if n.test_bit(1) { 2 } else { 0 })
  (reduced, if negative { (4 - quadrant) & 3 } else { quadrant })
}

///|
/// The residual is exact, so its sign selects both ends of r * pi.
fn binary_pi_scaled_bounds(
  residual : Binary,
  quadrant : Int32,
  operation : BinaryTrigonometricOperation,
  work_precision : Int32,
) -> (Binary, Binary)? {
  guard binary_pi_bounds(work_precision) is Some(pi) else { return None }
  let (low, high) = if residual.is_sign_minus() { (pi.1, pi.0) } else { pi }
  let down = binary_working_context(
    work_precision,
    rounding=RoundTowardNegative,
  )
  let up = binary_working_context(work_precision, rounding=RoundTowardPositive)
  binary_reduced_trigonometric_bounds(
    residual.mul_ctx(low, down).0,
    residual.mul_ctx(high, up).0,
    quadrant,
    operation,
    work_precision,
  )
}

///|
fn Binary::try_pi_scaled_ctx(
  self : Binary,
  operation : BinaryTrigonometricOperation,
  context : BinaryContext,
) -> Result[(Binary, BinaryFlags), @def.ArithmeticError] {
  match self.class() {
    FpClass::NaN =>
      Ok(
        (
          binary_quiet_nan(self, context.precision),
          if self.signaling() {
            binary_invalid_flags()
          } else {
            BinaryFlags::new()
          },
        ),
      )
    FpClass::Infinity => Ok(binary_invalid_value(context))
    FpClass::Finite => {
      match binary_pi_scaled_exact(self, operation, context) {
        Some(result) => return Ok(result)
        None => ()
      }
      let (r, quadrant) = binary_pi_scaled_quadrant_reduction(self)
      let stationary = match operation {
        Sin => quadrant % 2 == 1
        Cos => quadrant % 2 == 0
        Tan => false
      }
      // Here the magnitude is cos(pi*r) and r is nonzero.
      // 0 < 1 - cos(pi*r) < 8*r^2 < 2^(3 + 2*binary_top_bound(r)).
      if stationary &&
        2L * binary_top_bound(r) + context.precision.to_int64() <= -4L {
        return Ok(binary_saturated_unit(quadrant >= 2, context))
      }
      binary_ziv_round(
        operation.name() + "pi",
        context,
        fn(work) { binary_pi_scaled_bounds(r, quadrant, operation, work) },
        initial=Int32::max(context.precision + 96, self.precision() + 32),
      )
    }
  }
}

///|
pub fn Binary::try_sinpi_ctx(
  self : Binary,
  context : BinaryContext,
) -> Result[(Binary, BinaryFlags), @def.ArithmeticError] {
  self.try_pi_scaled_ctx(BinaryTrigonometricOperation::Sin, context)
}

///|
pub fn Binary::sinpi_ctx(
  self : Binary,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  binary_defined_or_nan(self.try_sinpi_ctx(context), context)
}

///|
pub fn Binary::sinpi(self : Binary) -> Binary {
  self.sinpi_ctx(binary_working_context(self.precision())).0
}

///|
pub fn Binary::try_cospi_ctx(
  self : Binary,
  context : BinaryContext,
) -> Result[(Binary, BinaryFlags), @def.ArithmeticError] {
  self.try_pi_scaled_ctx(BinaryTrigonometricOperation::Cos, context)
}

///|
pub fn Binary::cospi_ctx(
  self : Binary,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  binary_defined_or_nan(self.try_cospi_ctx(context), context)
}

///|
pub fn Binary::cospi(self : Binary) -> Binary {
  self.cospi_ctx(binary_working_context(self.precision())).0
}

///|
pub fn Binary::try_tanpi_ctx(
  self : Binary,
  context : BinaryContext,
) -> Result[(Binary, BinaryFlags), @def.ArithmeticError] {
  self.try_pi_scaled_ctx(BinaryTrigonometricOperation::Tan, context)
}

///|
pub fn Binary::tanpi_ctx(
  self : Binary,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  binary_defined_or_nan(self.try_tanpi_ctx(context), context)
}

///|
pub fn Binary::tanpi(self : Binary) -> Binary {
  self.tanpi_ctx(binary_working_context(self.precision())).0
}
