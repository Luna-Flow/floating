///|
/// Only the native C backend carries the prefix table.
#inline
fn burst_trig_prefix(
  _numerator : Coeff,
  _f : Int32,
  _mutation : BurstTrigMutation,
) -> BurstRotation? {
  None
}

///|
#inline
fn binary_trig_tapered_bounds(
  _value : Binary,
  _cosine : Bool,
  _work_precision : Int32,
) -> (Binary, Binary)? {
  None
}
