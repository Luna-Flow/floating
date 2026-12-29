///|
/// Only C native uses the logarithm tables.
#inline
fn binary_ln_unit_table_bounds(
  _value : Binary,
  _work_precision : Int32,
) -> (Binary, Binary)? {
  None
}

///|
#inline
fn binary_exp_dyadic_bounds(
  _value : Binary,
  _work_precision : Int32,
) -> (Binary, Binary)? {
  None
}
