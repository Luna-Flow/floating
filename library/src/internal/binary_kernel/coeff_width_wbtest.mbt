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

///|
// oracle: A
// source: (2^64 + m) * 2^s + r has the same 64 bits at offset s
//   as m * 2^s + r for 0 <= r < 2^s. The bit at s+64 is excluded.
// shares: coefficient construction, shifts and addition build the inputs.
test "a 64-bit window clips both ends across every word alignment" {
  let m = 0xfedcba9876543211UL
  assert_eq(bin_coeff_window(Coeff::zero(), 0), 0UL)
  for s in 0..<=192 {
    let r = if s == 0 { Coeff::zero() } else { Coeff::one() }
    let n = Coeff::from_uint64(m).shift_left(s).add(r)
    let wider = n.add(Coeff::one().shift_left(s + 64))
    assert_eq(bin_coeff_window(n, s), m)
    assert_eq(bin_coeff_window(wider, s), m)
    assert_eq(bin_coeff_window(n, s + 63), 1UL)
    assert_eq(bin_coeff_window(n, s + 64), 0UL)
  }
}
