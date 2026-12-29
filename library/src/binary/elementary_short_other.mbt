///|
/// Direct rounding from a fixed-point center uses the native tables.
#inline
fn binary_short_exp_ln(
  _value : Binary,
  _context : BinaryContext,
  _is_exp : Bool,
) -> (Binary, BinaryFlags)? {
  None
}

///|
#inline
fn binary_short_directed_pair(
  _value : Binary,
  _context : BinaryContext,
  _is_exp : Bool,
) -> (Binary, Binary)? {
  None
}

///|
#inline
fn binary_short_trig(
  _value : Binary,
  _context : BinaryContext,
  _cosine : Bool,
  _initial : Int32,
) -> (Binary, BinaryFlags)? {
  None
}
