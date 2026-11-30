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
/// The length of the coefficient in 64-bit words as the representation says (a
/// heap coefficient has at least three): the routes below are chosen on it
/// because reading it costs a few instructions, a bit length a call.
fn binary_ctx_coeff_words(value : Binary) -> Int32 {
  match value.0 {
    FinBig(coefficient~, ..) =>
      match coefficient.0 {
        Inline64(_) => 1
        Inline128(_, _) => 2
        Heap(_, length) => length
      }
    _ => 1
  }
}

///|
/// `left + right` (`right` negated when `flip`) of two finite operands in
/// `context`, for an operand of more than 128 bits (more than two words; below
/// that the general route on inline coefficients is as fast) or, with `far`, for
/// operands whose exponents are further apart than the precision plus 3 (the
/// caller has measured the gap: the sum is the larger operand and a sticky bit).
/// The window of the sum starts at `top - (precision + 3)`, so an operand wider
/// than the context is left to the general route.
fn binary_ctx_add_coeff(
  left : Binary,
  right : Binary,
  flip : Bool,
  context : BinaryContext,
  far~ : Bool = false,
) -> (Binary, BinaryFlags)? {
  guard binary_ctx_coeff_route_enabled.val &&
    (
      far ||
      binary_ctx_coeff_words(left) > 2 ||
      binary_ctx_coeff_words(right) > 2
    ) &&
    binary_ctx_range_default(context) &&
    context.precision <= binary_coeff_fast_bits_limit &&
    left.coefficient_bits() <= context.precision &&
    right.coefficient_bits() <= context.precision else {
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
/// `left * right` of two finite operands in `context`, for a product of more than
/// 128 bits (two operands of two words or more).
fn binary_ctx_mul_coeff(
  left : Binary,
  right : Binary,
  context : BinaryContext,
) -> (Binary, BinaryFlags)? {
  guard binary_ctx_coeff_route_enabled.val &&
    binary_ctx_range_default(context) &&
    context.precision <= binary_coeff_fast_bits_limit &&
    binary_ctx_coeff_words(left) + binary_ctx_coeff_words(right) >= 4 else {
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
  guard binary_ctx_coeff_route_enabled.val &&
    binary_ctx_range_default(context) &&
    context.precision <= binary_coeff_fast_bits_limit else {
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
