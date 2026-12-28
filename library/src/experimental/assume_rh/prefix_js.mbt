///|
fn leading_word(n : Coeff, bits : Int32) -> UInt64 {
  n.shift_right(bits - 64).to_uint64().unwrap()
}

///|
fn word_at(n : Coeff, shift : Int32) -> UInt64 {
  n
  .shift_right(shift)
  .bit_and(Coeff::from_uint64(0xffff_ffff_ffff_ffffUL))
  .to_uint64()
  .unwrap()
}

///|
/// JavaScript uses host BigInt division instead of the word kernels.
fn prefix_quotient(
  _left : Binary,
  _right : Binary,
  _context : @binary.BinaryContext,
) -> Binary? {
  None
}
