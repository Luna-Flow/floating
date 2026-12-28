///|
using @binary {type Binary}

///|
/// Experimental mixed-precision division. Returns the same rounded value
/// and flags as `left.div_ctx(right, context)`. On word-based backends a
/// leading-word test may resolve the quotient of two wide coefficients
/// at up to 53 bits. Otherwise the ordinary division handles the operands.
/// The test uses integer bounds and does not require the Riemann hypothesis.
pub fn div_ctx(
  left : Binary,
  right : Binary,
  context : @binary.BinaryContext,
) -> (Binary, @binary.BinaryFlags) {
  match prefix_quotient(left, right, context) {
    Some(value) => (value, prefix_inexact)
    None => left.div_ctx(right, context)
  }
}

///|
/// A certified quotient is normal and strictly inexact. Obtain the
/// immutable flag once through the public API by rounding 3 to one bit.
let prefix_inexact : @binary.BinaryFlags = Binary::from_int(3).apply_ctx(
    @binary.BinaryContext::new(precision=1),
  ).1
