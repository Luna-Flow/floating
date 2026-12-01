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
// A context wider than `binary_coeff_fast_bits_limit` bits is declined by
// `binary_coeff_fast_scalars_ok`, the first test of every part function, so the
// route needs no test of its own for it (`bin_finish_ctx_coeff_nonjs_wbtest.mbt`
// runs the limit and the width above it).
//
// The rounding evidence is a result, not a record: the part functions of
// `binary_fast_coeff_nonjs.mbt` are generic in the result type of the finisher
// (`BinaryFinishResult`), and this route asks for `(Binary, BinaryFlags)`, the
// value with the flag the finisher raised, where the plain operations ask for
// `Binary`. The one remaining global is `binary_ctx_coeff_route_enabled`, a
// switch for the reference run of the white-box test (true in production; the
// tests are the only writer).

///|
let binary_ctx_coeff_route_enabled : Ref[Bool] = Ref(true)

///|
/// The gap `dividend_bits - divisor_bits` (the width of the quotient if it is
/// exact) from which `div_ctx` tries one exact division at scale 0 before the
/// short division; below it (gap 0 to 62) a Hensel test of the low word decides
/// an exact quotient of at most 63 bits without an allocation
/// (`binary_coeff_fast_div_parts`). The attempt at scale 0 costs about 1,400
/// instructions at 512 bits whether it succeeds or not, so it is made only
/// where the quotient is wide enough that the Hensel word no longer filters
/// (an inexact quotient of gap 63 passes it half of the time or more). Measured
/// as instructions and cycles per call at 512-bit divisors, gaps 0 to 128,
/// exact and inexact, for c7edb734, 57ba4187 and the heads: `.tmp/fix-964/cross.md`
/// (table also in the body of pull request 971).
let binary_ctx_div_exact_first_bits : Int32 = 63

///|
fn binary_ctx_range_default(context : BinaryContext) -> Bool {
  context.range_e_max() == binary_value_e_max &&
  context.range_e_min() == binary_value_e_min
}

///|
/// The size class of the coefficient from the representation alone: 1 and 2 words
/// for `Fin64` and `Fin128`, 3 for a wide coefficient (`FinBig`: more than 128
/// bits). The routes below are chosen on it because a tag test costs a few
/// instructions where a bit length costs a call.
fn binary_ctx_coeff_words(value : Binary) -> Int32 {
  match value.0 {
    Fin128(..) => 2
    FinBig(..) => 3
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
    left.coefficient_bits() <= context.precision &&
    right.coefficient_bits() <= context.precision else {
    return None
  }
  binary_coeff_fast_add_signed(
    left,
    right,
    flip,
    result_precision=context.precision,
    mode=context.rounding,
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
    binary_ctx_coeff_words(left) + binary_ctx_coeff_words(right) >= 4 else {
    return None
  }
  binary_coeff_fast_mul(
    left,
    right,
    result_precision=context.precision,
    mode=context.rounding,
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
  binary_coeff_fast_div(
    left,
    right,
    result_precision=context.precision,
    mode=context.rounding,
    exact_first=true,
  )
}
