///|
/// The finite count of scaleB. The span from the least subnormal to the
/// highest binade can exceed 2^31, but even at the maximum precision it is
/// less than 2^31 + 2^28. A count of magnitude 2^32 therefore suffices to
/// represent every larger integer count, including for directed rounding.
fn scaleb_count(n : Binary) -> Int64? {
  if n.coefficient_is_zero() {
    return Some(0L)
  }
  // The nonzero coefficient is odd, so a negative exponent means a fraction.
  guard n.exponent2_() >= 0 else { return None }
  let magnitude = if n.exact_top() >= 32 {
    4294967296L
  } else {
    let coefficient = n.coefficient_().to_uint64().unwrap()
    coefficient.reinterpret_as_int64() << n.exponent2_()
  }
  Some(if n.negative() { -magnitude } else { magnitude })
}

///|
/// IEEE 754 scaleB: `self * 2^n` rounded once under `context`, with the usual
/// overflow, underflow, and subnormal handling. `n` is the same floating-point
/// kind as `logb_ctx` returns (the `logBFormat` of this library) and must be an
/// integer: a NaN `n` propagates, an infinite or non-integer `n` gives a NaN
/// with `invalid_operation`, as `Decimal::scaleb_ctx` does. IEEE 754-2019 5.3.3
/// defines scaleB for integral `n` only and leaves the behavior for a
/// non-integral second operand (an infinity is not integral) to the language;
/// this library returns NaN with `invalid_operation`, except that an infinite
/// receiver with a finite count is returned as it is (`scaleB(+-inf, N)` is
/// `+-inf` for non-zero `N`).
pub fn Binary::scaleb_ctx(
  self : Binary,
  n : Binary,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  match binary_nan_pair(self, n, context.precision) {
    Some(result) => return result
    None => ()
  }
  if n.class() == FpClass::Infinity {
    return (
      Binary::nan_raw(precision=context.precision),
      binary_invalid_flags(),
    )
  }
  if self.class() == FpClass::Infinity {
    return (self, BinaryFlags::new())
  }
  let count = match scaleb_count(n) {
    Some(count) => count
    None =>
      return (
        Binary::nan_raw(precision=context.precision),
        binary_invalid_flags(),
      )
  }
  if self.coefficient_is_zero() {
    return (finite_zero(self.negative(), context.precision), BinaryFlags::new())
  }
  let exponent = self.exponent2_().to_int64() + count
  if exponent > context.range_e_max().to_int64() {
    return binary_overflow_result(self.negative(), context)
  }
  // Below Int32::MIN the leading exponent is at most -2^31 - 1 +
  // (2^28 - 1), strictly below even binary_value_e_min - 2^28.
  // Otherwise the dyadic finalizer handles both range boundaries.
  if exponent < -2147483648L {
    return binary_tiny_nonzero_result(self.negative(), context)
  }
  binary_round_dyadic(
    self.negative(),
    self.coefficient_(),
    exponent.to_int(),
    context,
  )
}

///|
/// IEEE 754 logB: the exponent of the leading bit, `floor(log2 |self|)`, as an
/// integral value. logB(0) is -inf with division-by-zero, logB(inf) is +inf,
/// and NaN propagates.
pub fn Binary::logb_ctx(
  self : Binary,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  match self.class() {
    FpClass::NaN =>
      (
        binary_quiet_nan(self, context.precision),
        if self.signaling() {
          binary_invalid_flags()
        } else {
          BinaryFlags::new()
        },
      )
    FpClass::Infinity =>
      (
        Binary::inf_raw(Sign::Positive, precision=context.precision),
        BinaryFlags::new(),
      )
    FpClass::Finite =>
      if self.coefficient_is_zero() {
        (
          Binary::inf_raw(Sign::Negative, precision=context.precision),
          binary_division_by_zero_flags(),
        )
      } else {
        // An Int needs at most 32 bits, so the result is exact.
        (
          Binary::from_int_raw(
            self.exact_top(),
            precision=Int32::max(context.precision, 32),
          ),
          BinaryFlags::new(),
        )
      }
  }
}
