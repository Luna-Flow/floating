///|
/// JavaScript keeps its coefficients in a host `bigint`; the one-word fast
/// paths of the other targets do not apply there.

///|
/// A root workspace shifts a positive coefficient by a nonnegative
/// amount. Zero is therefore an unambiguous capacity failure. The host
/// may limit BigInt widths more strictly than our Int32 shift count.
extern "js" fn binary_rootn_shift_left(value : Coeff, shift : Int32) -> Coeff =
  #|(value, shift) => {
  #|  const count = BigInt(shift);
  #|  try {
  #|    return value << count;
  #|  } catch (error) {
  #|    if (error instanceof RangeError) return 0n;
  #|    throw error;
  #|  }
  #|}

///|
fn binary_fast_endpoint(
  _left : Binary,
  _right : Binary,
  _flip : Bool,
  _precision : Int32,
  _mode : BinaryRoundingMode,
) -> Binary? {
  None
}

///|
fn binary_fast_mul_endpoint(
  _left : Binary,
  _right : Binary,
  _precision : Int32,
  _mode : BinaryRoundingMode,
) -> Binary? {
  None
}

///|
fn binary_fast_div_endpoint(
  _left : Binary,
  _right : Binary,
  _precision : Int32,
  _mode : BinaryRoundingMode,
) -> Binary? {
  None
}

///|
fn binary_word_add_with(
  _left : Binary,
  _right : Binary,
  _flip : Bool,
  _precision : Int32,
  _mode : Unit,
) -> Binary? {
  None
}

///|
fn binary_fast_mul(_left : Binary, _right : Binary) -> Binary? {
  None
}

///|
fn binary_fast_div(_left : Binary, _right : Binary) -> Binary? {
  None
}

///|
fn binary_sqrt_ctx_words_ok(_value : Binary, _context : BinaryContext) -> Bool {
  false
}

///|
fn binary_sqrt_ctx_words(
  _value : Binary,
  _context : BinaryContext,
) -> (Binary, BinaryFlags) {
  abort("binary_sqrt_ctx_words is not available on js")
}

///|
fn binary_fast_sqrt(_value : Binary) -> Binary? {
  None
}

///|
fn binary_coeff_fast_add_signed(
  _left : Binary,
  _right : Binary,
  _flip : Bool,
  _precision : Int32,
) -> Binary? {
  None
}

///|
fn binary_coeff_fast_mul(_left : Binary, _right : Binary) -> Binary? {
  None
}

///|
fn binary_coeff_fast_div(_left : Binary, _right : Binary) -> Binary? {
  None
}

///|
/// `(root, remainder)` of `magnitude * 2^scale` (`scale >= 0`): the shifted
/// radicand through the host-bigint kernel, as the split did before the
/// scaled kernel existed.
fn binary_sqrt_rem_scaled(magnitude : Coeff, scale : Int32) -> (Coeff, Coeff) {
  bin_coeff_sqrt_rem_kernel(magnitude.shift_left(scale))
}

///|
fn binary_coeff_fast_sqrt(_value : Binary) -> Binary? {
  None
}

///|
fn binary_pair_add_signed(
  _left : Binary,
  _right : Binary,
  _flip : Bool,
  precision~ : Int32,
) -> Binary? {
  ignore(precision)
  None
}

///|
fn binary_pair_div(_left : Binary, _right : Binary) -> Binary? {
  None
}

///|
fn binary_pair_mul(_left : Binary, _right : Binary) -> Binary? {
  None
}

///|
/// Use the host's integer shift and comparison on JS.
fn binary_compare_aligned(left : Coeff, shift : Int32, right : Coeff) -> Int32 {
  left.shift_left(shift).compare(right)
}

///|
/// No word comparison on this target: 2 sends the caller to the general path.
fn binary_compare_pair(_left : Binary, _right : Binary) -> Int32 {
  2
}

///|
fn binary_compare_pair_magnitude(_left : Binary, _right : Binary) -> Int32 {
  2
}

///|
/// The two-word paths do not exist on this target; the limit is only read by the
/// dispatch of the plain operations.
let binary_pair_precision_limit : Int32 = 128

///|
/// No word route on this target: the general route of the contextual operations.
fn binary_ctx_add_words(
  _left : Binary,
  _right : Binary,
  _flip : Bool,
  _context : BinaryContext,
) -> (Binary, BinaryFlags)? {
  None
}

///|
fn binary_ctx_mul_words(
  _left : Binary,
  _right : Binary,
  _context : BinaryContext,
) -> (Binary, BinaryFlags)? {
  None
}

///|
fn binary_ctx_div_words(
  _left : Binary,
  _right : Binary,
  _context : BinaryContext,
) -> (Binary, BinaryFlags)? {
  None
}

///|
/// No two-word route on this target.
fn binary_ctx_add_pair(
  _left : Binary,
  _right : Binary,
  _flip : Bool,
  _context : BinaryContext,
) -> (Binary, BinaryFlags)? {
  None
}

///|
fn binary_ctx_mul_pair(
  _left : Binary,
  _right : Binary,
  _context : BinaryContext,
) -> (Binary, BinaryFlags)? {
  None
}

///|
fn binary_ctx_div_pair(
  _left : Binary,
  _right : Binary,
  _context : BinaryContext,
) -> (Binary, BinaryFlags)? {
  None
}

///|
/// No coefficient route on this target: the general route of the contextual
/// operations.
fn binary_ctx_add_coeff(
  _left : Binary,
  _right : Binary,
  _flip : Bool,
  _context : BinaryContext,
  far~ : Bool = false,
) -> (Binary, BinaryFlags)? {
  ignore(far)
  None
}

///|
fn binary_ctx_mul_coeff(
  _left : Binary,
  _right : Binary,
  _context : BinaryContext,
) -> (Binary, BinaryFlags)? {
  None
}

///|
fn binary_ctx_div_coeff(
  _left : Binary,
  _right : Binary,
  _context : BinaryContext,
) -> (Binary, BinaryFlags)? {
  None
}

///|
fn binary_fast_sqrt_endpoint(
  _value : Binary,
  _precision : Int32,
  _mode : BinaryRoundingMode,
) -> Binary? {
  None
}
