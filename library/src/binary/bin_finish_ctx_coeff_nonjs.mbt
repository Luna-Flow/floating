// The coefficient route of the contextual operations: `add_ctx`, `sub_ctx`,
// `mul_ctx` and `div_ctx` of operands wider than one word, or of a context wider
// than 62 bits, in a context of the default exponent range. It is the route the
// plain operations take (`binary_coeff_fast_*`): the exact result, or a truncated
// one that carries the sticky information, is rounded ONCE in place in the
// direction of the context (`bin_finish_words`), with the precision of the
// context as the result precision. The only flag of this route is `inexact`:
// the exponents of the operands lie within `binary_fast_exponent_limit`, a
// quarter of the exponent range, so the result can neither overflow nor underflow.
// A zero, an infinity, a NaN, an exact zero sum and an operand outside the
// limits are left to the general route (`None`), which answers as before.
// `binary_ctx_coeff_route_enabled` switches the route off for the reference run
// of `bin_finish_ctx_coeff_nonjs_wbtest.mbt`.

///|
let binary_ctx_coeff_route_enabled : Ref[Bool] = Ref(true)

///|
fn binary_ctx_range_default(context : BinaryContext) -> Bool {
  context.range_e_max() == binary_value_e_max &&
  context.range_e_min() == binary_value_e_min
}

///|
/// The value with the flag the finisher recorded (set on entry of the route by
/// `binary_ctx_coeff_begin`).
fn binary_ctx_coeff_result(result : Binary?) -> (Binary, BinaryFlags)? {
  binary_finish_track.val = false
  match result {
    Some(value) =>
      Some(
        (
          value,
          if binary_finish_inexact.val {
            binary_inexact_flags(false)
          } else {
            BinaryFlags::new()
          },
        ),
      )
    None => None
  }
}

///|
fn binary_ctx_coeff_begin() -> Unit {
  binary_finish_inexact.val = false
  binary_finish_track.val = true
}

///|
/// Below this many bits of a coefficient the general route (inline coefficients,
/// no window array) is as fast or faster: measured on `add_ctx`, `mul_ctx` at 113
/// bits and `fma` of small integers.
let binary_ctx_coeff_min_bits : Int32 = 128

///|
/// `left + right` (`right` negated when `flip`) of two finite operands in `context`.
fn binary_ctx_add_coeff(
  left : Binary,
  right : Binary,
  flip : Bool,
  context : BinaryContext,
) -> (Binary, BinaryFlags)? {
  // the window of the sum starts at `top - (precision + 3)`: a wider operand
  // (narrower context) is left to the general route
  guard binary_ctx_coeff_route_enabled.val && binary_ctx_range_default(context) else {
    return None
  }
  let left_bits = left.coefficient_bits()
  let right_bits = right.coefficient_bits()
  guard left_bits <= context.precision && right_bits <= context.precision else {
    return None
  }
  // wide operands, or exponents so far apart that the sum is the larger operand
  // and a sticky bit
  let gap = (left.exponent2_() + left_bits - right.exponent2_() - right_bits).to_int64()
  let far = (context.precision + 3).to_int64()
  guard Int32::max(left_bits, right_bits) > binary_ctx_coeff_min_bits ||
    gap > far ||
    gap < -far else {
    return None
  }
  binary_ctx_coeff_begin()
  binary_ctx_coeff_result(
    binary_coeff_fast_add_signed(
      left,
      right,
      flip,
      result_precision=context.precision,
      mode=context.rounding,
    ),
  )
}

///|
/// `left * right` of two finite operands in `context`.
fn binary_ctx_mul_coeff(
  left : Binary,
  right : Binary,
  context : BinaryContext,
) -> (Binary, BinaryFlags)? {
  guard binary_ctx_coeff_route_enabled.val &&
    binary_ctx_range_default(context) &&
    left.coefficient_bits() + right.coefficient_bits() >
    binary_ctx_coeff_min_bits else {
    return None
  }
  binary_ctx_coeff_begin()
  binary_ctx_coeff_result(
    binary_coeff_fast_mul(
      left,
      right,
      result_precision=context.precision,
      mode=context.rounding,
    ),
  )
}

///|
/// `left / right` of two finite non-zero operands in `context`.
fn binary_ctx_div_coeff(
  left : Binary,
  right : Binary,
  context : BinaryContext,
) -> (Binary, BinaryFlags)? {
  guard binary_ctx_coeff_route_enabled.val && binary_ctx_range_default(context) else {
    return None
  }
  binary_ctx_coeff_begin()
  binary_ctx_coeff_result(
    binary_coeff_fast_div(
      left,
      right,
      result_precision=context.precision,
      mode=context.rounding,
    ),
  )
}
