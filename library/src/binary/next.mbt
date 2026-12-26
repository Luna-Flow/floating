///|
/// For a nonzero input, stepping upward increases its magnitude exactly
/// when it is positive. The same calculation serves both directions.
fn binary_neighbor(
  value : Binary,
  upward : Bool,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  let precision = context.precision
  if value.class() == FpClass::NaN {
    return (
      binary_quiet_nan(value, precision),
      if value.signaling() {
        binary_invalid_flags()
      } else {
        BinaryFlags::new()
      },
    )
  }
  let negative = value.negative()
  let away = upward != negative
  let tiny = context.range_e_min() - precision + 1
  if value.coefficient_is_zero() {
    return (
      finite_normalized(!upward, Coeff::one(), tiny, precision),
      BinaryFlags::new(),
    )
  }
  let top = value.exact_top()
  if value.class() == FpClass::Infinity || top > context.range_e_max() {
    let endpoint = if away {
      bin_repr_inf(negative, precision)
    } else {
      binary_max_finite(negative, context)
    }
    return (endpoint, BinaryFlags::new())
  }
  if top < tiny {
    let endpoint = if away {
      finite_normalized(negative, Coeff::one(), tiny, precision)
    } else {
      finite_zero(negative, precision)
    }
    return (endpoint, BinaryFlags::new())
  }
  // Immediately below a power of two the spacing is half as large, down
  // to the fixed subnormal spacing. A stored power of two has coefficient 1.
  let lower_binade = !away && top == value.exponent2_()
  let quantum = Int32::max(
    tiny,
    top - precision + (if lower_binade { 0 } else { 1 }),
  )
  let shift = value.exponent2_() - quantum
  let coefficient = value.coefficient_()
  // A right shift of the odd coefficient always drops a nonzero part.
  // Its floor is already strictly below the operand.
  let units = if shift < 0 {
    coefficient.shift_right(-shift)
  } else {
    coefficient.shift_left(shift)
  }
  let magnitude = if away {
    units.add(Coeff::one())
  } else if shift < 0 {
    units
  } else {
    units.sub_checked(Coeff::one()).unwrap()
  }
  let result = if magnitude.is_zero() {
    finite_zero(negative, precision)
  } else if top == context.range_e_max() && magnitude.bit_length() > precision {
    bin_repr_inf(negative, precision)
  } else {
    binary_finite_in_range(negative, magnitude, quantum, precision)
  }
  (result, BinaryFlags::new())
}

///|
/// IEEE 754 nextUp in `context`: the least value representable at the
/// context precision and exponent range that compares greater than `self`.
/// The operation is quiet; only a signaling NaN raises invalid. Operands with
/// more bits than the context precision are accepted.
pub fn Binary::next_up_ctx(
  self : Binary,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  binary_neighbor(self, true, context)
}

///|
/// IEEE 754 nextDown: `-next_up(-self)`.
pub fn Binary::next_down_ctx(
  self : Binary,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  binary_neighbor(self, false, context)
}
