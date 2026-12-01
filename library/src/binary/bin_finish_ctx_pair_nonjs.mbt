// The two-word route of the contextual operations: `add_ctx`, `sub_ctx`, `mul_ctx`
// and `div_ctx` of finite nonzero operands of at most two words (a `Fin64` or a
// `Fin128` coefficient, up to 128 bits) in a context of the default exponent
// range and of at most 128 bits. It takes what the one-word route of
// `bin_finish_ctx_nonjs.mbt` does not take: a context of 63 to 128 bits (61 to
// 128 for `div_ctx`) or an operand of 65 to 128 bits.
//
// It runs the kernels of the plain operations (`binary_fast_pair_nonjs.mbt`)
// with the precision and the direction of the context and asks them for the
// value with its `inexact` flag: the exact sum, product or truncated quotient
// with one sticky bit is rounded once, by the one rounding decision of the
// finishers (`bin_finish_round_up`). The only flag of the route is `inexact`:
// the kernels decline the exponents outside `binary_fast_exponent_limit`, so the
// result can neither overflow nor underflow. A decline (`None`: a zero or a wide
// operand, a far gap, an aligned sum of more than 191 bits, an exact
// cancellation, a quotient of too many words) leaves the call to the coefficient
// route and then the general route, which answer as before.

///|
/// Whether the two-word route is tried for operands `left`, `right` and a
/// context of `precision` bits whose one-word route takes at most `words_limit`
/// bits: the context is at most 128 bits wide, and the pair is not two one-word
/// operands in a context the one-word route has already decided (it declined
/// them for a reason the two-word kernels share: zero, exponent, gap).
fn binary_ctx_pair_band(
  left : Binary,
  right : Binary,
  precision : Int32,
  words_limit : Int32,
) -> Bool {
  precision <= binary_pair_precision_limit &&
  !(precision <= words_limit && left.is_word() && right.is_word())
}

///|
/// `left + right` (`right` negated when `flip`) in `context`, or `None`.
fn binary_ctx_add_pair(
  left : Binary,
  right : Binary,
  flip : Bool,
  context : BinaryContext,
) -> (Binary, BinaryFlags)? {
  guard binary_ctx_pair_band(left, right, context.precision, 62) &&
    binary_ctx_range_default(context) else {
    return None
  }
  binary_pair_add_signed_with(
    left,
    right,
    flip,
    context.precision,
    context.rounding,
  )
}

///|
/// `left * right` in `context`, or `None`.
fn binary_ctx_mul_pair(
  left : Binary,
  right : Binary,
  context : BinaryContext,
) -> (Binary, BinaryFlags)? {
  guard binary_ctx_pair_band(left, right, context.precision, 62) &&
    binary_ctx_range_default(context) else {
    return None
  }
  binary_pair_mul_with(left, right, context.precision, context.rounding)
}

///|
/// `left / right` of two finite nonzero operands in `context`, or `None`.
fn binary_ctx_div_pair(
  left : Binary,
  right : Binary,
  context : BinaryContext,
) -> (Binary, BinaryFlags)? {
  guard binary_ctx_pair_band(left, right, context.precision, 60) &&
    binary_ctx_range_default(context) else {
    return None
  }
  binary_pair_div_with(left, right, context.precision, context.rounding)
}
