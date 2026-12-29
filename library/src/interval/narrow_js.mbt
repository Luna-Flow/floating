///|
/// JavaScript uses host bigints and the usual two directed square roots.
fn Interval::try_narrow_sqrt(_self : Interval) -> Interval? {
  None
}

///|
/// JavaScript keeps the two native bigint multiplications.
fn try_narrow_product(
  _a : Interval,
  _b : Interval,
  _p : Int32,
  _negative_a : Bool,
  _negative_b : Bool,
) -> Interval? {
  None
}

///|
fn try_narrow_div(
  _numerator : Interval,
  _denominator : Interval,
  _precision : Int32,
) -> Interval? {
  None
}
