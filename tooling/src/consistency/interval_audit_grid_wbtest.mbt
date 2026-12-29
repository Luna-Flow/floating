///|
/// Move from an exactly representable dyadic to a nearby point on
/// its own precision grid. All calls stay in the same binade.
fn grid_point(
  value : Double,
  precision : Int32,
  steps : Int32,
) -> @binary.Binary {
  let ctx = @binary.BinaryContext::new(precision~)
  let mut point = @binary.Binary::from_double(value, precision~)
  for _ in 0..<steps {
    point = point.next_up_ctx(ctx).0
  }
  point
}

///|
fn grid_range(
  value : Double,
  precision : Int32,
  first : Int32,
  last : Int32,
) -> @interval.Interval {
  @interval.Interval::from_bounds(
    grid_point(value, precision, first),
    grid_point(value, precision, last),
  )
}

///|
// oracle: A
// source: Set t = 2^(1-p). X = 3/2 + [t,2t] and Y = 5/4 + [t,2t].
//   Their sum is 11/4 + [2t,4t] on a 2t grid. Their difference is
//   1/4 + [-t,t], exact on either side of the binade boundary.
//   XY = 15/8 + [11t/4+t^2,11t/2+4t^2] rounds out to offsets 2t,6t.
//   Y/Y has offsets -t/(5/4+2t) and t/(5/4+t) from 1. The grid below
//   1 has step t/2 and the one above it step t, so the hull is 1+[-t,t].
//   Squaring 5/4 and 5/4+t brackets both 25/16+t and 25/16+2t.
// shares: Binary::from_double and its two neighbor operations construct
//   the grid points. Interval::from_bounds, neg and identical are shared.
test "adjacent dyadics give exact outer endpoints on each precision grid" {
  for p in [53, 128, 129, 511, 512, 1023, 1024, 2048, 8192] {
    let ctx = @binary.BinaryContext::new(precision=p)
    let x = grid_range(1.5, p, 1, 2)
    let y = grid_range(1.25, p, 1, 2)
    let sum = grid_range(2.75, p, 1, 2)
    let mut below = @binary.Binary::from_double(0.25, precision=p)
    for _ in 0..<8 {
      below = below.next_down_ctx(ctx).0
    }
    let diff = @interval.Interval::from_bounds(below, grid_point(0.25, p, 4))
    let product = grid_range(1.875, p, 2, 6)
    let one = @binary.Binary::from_int(1, precision=p)
    let quotient = @interval.Interval::from_bounds(
      one.next_down_ctx(ctx).0.next_down_ctx(ctx).0,
      one.next_up_ctx(ctx).0,
    )
    assert_true(x.add(y).identical(sum))
    assert_true(x.neg().sub(y).identical(sum.neg()))
    assert_true(x.add(y.neg()).identical(diff))
    assert_true(y.sub(x).identical(diff.neg()))
    assert_true(x.mul(y).identical(product))
    assert_true(x.neg().mul(y).identical(product.neg()))
    assert_true(y.neg().mul(x.neg()).identical(product))
    assert_true(y.div(y).identical(quotient))
    assert_true(y.div(y.neg()).identical(quotient.neg()))
    assert_true(y.neg().div(y.neg()).identical(quotient))
    assert_true(
      grid_range(1.5625, p, 1, 2).sqrt().identical(grid_range(1.25, p, 0, 1)),
    )
  }
}
