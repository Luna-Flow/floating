///|
// oracle: A
// source: zero has width 0. For positive k, 2^(k-1) has width k,
// including the transitions from one to two words and to a heap.
// shares: Coeff::one and shift_left build the powers of two.
test "coefficient width uses an inclusive bit limit" {
  assert_eq(Coeff::zero().bit_length_within(0), Some(0))
  assert_eq(Coeff::zero().bit_length_within(-1), None)
  for k in [1, 32, 63, 64, 65, 127, 128, 129, 192, 1025, 4096] {
    let n = Coeff::one().shift_left(k - 1)
    assert_eq(n.bit_length_within(k - 1), None)
    assert_eq(n.bit_length_within(k), Some(k))
    assert_eq(n.bit_length_within(1073741824), Some(k))
  }
}
