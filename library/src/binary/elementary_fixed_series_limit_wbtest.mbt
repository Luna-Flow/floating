///|
// oracle: A
// source: t0 = 8, d(1) = 1. The first term floor(8 * M / 2^s) is 0 for M = 1 and s = 2^30, and 7 or 8 for M = 7 or 8 and s = 3. The recurrence requires M <= 2^s, so 9 and 16 at s = 3 must be rejected.
// shares: Coeff::from_uint64 and Coeff::compare represent and compare small integers
test "fixed_series_run: huge shift and the exact multiplier limit" {
  let run = fn(multiplier : UInt64, shift : Int32) {
    fixed_series_run(
      Coeff::from_uint64(8UL),
      Coeff::from_uint64(multiplier),
      shift,
      1,
      4,
      true,
      1,
      fn(_) { 1UL },
    )
  }
  for row in [(1UL, 1 << 30, 0UL), (7UL, 3, 7UL), (8UL, 3, 8UL)] {
    let (m, shift, expected) = row
    let result = run(m, shift).unwrap()
    assert_eq(result.term.compare(Coeff::from_uint64(expected)), 0)
    assert_eq(result.sums[0].compare(Coeff::from_uint64(8UL + expected)), 0)
  }
  assert_true(run(9UL, 3) is None)
  assert_true(run(16UL, 3) is None)
}
