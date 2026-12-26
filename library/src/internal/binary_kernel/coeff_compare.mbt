///|
// Keep dot calls available on both sides of the Compare method rename.
pub fn Coeff::op_lt(self : Coeff, other : Coeff) -> Bool {
  self < other
}

///|
pub fn Coeff::op_le(self : Coeff, other : Coeff) -> Bool {
  self <= other
}

///|
pub fn Coeff::op_ge(self : Coeff, other : Coeff) -> Bool {
  self >= other
}

///|
pub fn Coeff::op_gt(self : Coeff, other : Coeff) -> Bool {
  self > other
}
