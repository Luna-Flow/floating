///|
/// Simulate an engine refusing the operation when the left operand is
/// converted to a BigInt. This avoids allocating a host-sized integer.
extern "js" fn binary_rootn_check_shift_errors(
  shift : (Coeff, Int32) -> Coeff,
) -> Bool =
  #|(shift) => {
  #|  const refusing = (error) => ({ [Symbol.toPrimitive]() { throw error; } });
  #|  if (shift(refusing(new RangeError()), 2) !== 0n) return false;
  #|  const unrelated = new TypeError();
  #|  try {
  #|    shift(refusing(unrelated), 2);
  #|    return false;
  #|  } catch (error) {
  #|    return error === unrelated;
  #|  }
  #|}

///|
// oracle: A
// source: A positive integer shifted left cannot become zero. A rejected shift signals capacity by zero. An unrelated exception must propagate unchanged. The control case is 3 times 2^5 = 96.
// shares: Coeff::from_uint64 builds the control input and its expected result
test "rootn converts only host shift capacity errors into zero" {
  assert_true(binary_rootn_check_shift_errors(binary_rootn_shift_left))
  assert_eq(
    binary_rootn_shift_left(Coeff::from_uint64(3UL), 5),
    Coeff::from_uint64(96UL),
  )
}
