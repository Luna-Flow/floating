// Classes of `Interval::sqrt` (the graph interval-sqrt.md of loop round 2a): the empty interval, an
// upper end below zero, the clipped negative part, a zero end, an infinite upper end, exact roots.
// Every expected interval is written out by hand from the set {sqrt x : x in a, x >= 0}
// (IEEE 1788-2015 10.4, 12.10.1 (27) and 12.10.2; Table 9.1 gives the point domain only); the ends are perfect squares, so no rounding is involved.

///|
fn sq_iv(lo : Double, hi : Double) -> Interval {
  let bound = fn(x : Double) {
    if x >= 1.0e300 {
      @binary.Binary::inf(precision=53)
    } else if x <= -1.0e300 {
      @binary.Binary::inf(negative=true, precision=53)
    } else {
      @binary.Binary::from_double(x)
    }
  }
  Interval::from_bounds(bound(lo), bound(hi), precision=53)
}

///|
let sq_inf : Double = 1.0e308 * 10.0

///|
// oracle: A
// source: IEEE 1788-2015 10.4 and 12.10.1 (27) / 12.10.2 (tightest): the hull of {sqrt x : x in a, x >= 0} by hand for every class of the partition of interval-sqrt.md: empty and an upper end below zero are empty, the part below zero is clipped, [-1, 0] is [0, 0] (the point 0 is in the domain), an infinite upper end gives +inf, perfect squares give exact roots
// shares: Interval::from_bounds and Binary::from_double build the operands and the expected values; Interval::identical and is_empty read the result
test "sqrt: every class of the partition, with exact roots" {
  assert_true(Interval::empty(precision=53).sqrt().is_empty())
  assert_true(sq_iv(-4.0, -1.0).sqrt().is_empty())
  assert_true(sq_iv(-sq_inf, -1.0).sqrt().is_empty())
  assert_true(sq_iv(-4.0, 9.0).sqrt().identical(sq_iv(0.0, 3.0)))
  assert_true(sq_iv(-1.0, 0.0).sqrt().identical(sq_iv(0.0, 0.0)))
  assert_true(sq_iv(0.0, 0.0).sqrt().identical(sq_iv(0.0, 0.0)))
  assert_true(sq_iv(0.0, 4.0).sqrt().identical(sq_iv(0.0, 2.0)))
  assert_true(sq_iv(4.0, 9.0).sqrt().identical(sq_iv(2.0, 3.0)))
  assert_true(sq_iv(1.0, sq_inf).sqrt().identical(sq_iv(1.0, sq_inf)))
  assert_true(sq_iv(0.0, sq_inf).sqrt().identical(sq_iv(0.0, sq_inf)))
  assert_true(sq_iv(-4.0, sq_inf).sqrt().identical(sq_iv(0.0, sq_inf)))
  assert_true(sq_iv(-sq_inf, sq_inf).sqrt().identical(sq_iv(0.0, sq_inf)))
  assert_true(sq_iv(-sq_inf, 16.0).sqrt().identical(sq_iv(0.0, 4.0)))
}
