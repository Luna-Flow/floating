///|
// oracle: A
// source: Write t = 2^-53. Between 1 and 2 the representable values
//   have spacing 2t. The two midpoints 1+t and 1+3t round to 1 and
//   1+4t respectively. In either case rounding outward needs both
//   adjacent values. Negation exchanges the lower and upper ends.
// shares: grid_point uses from_double and next_up_ctx to build the
//   neighbours. Binary::neg, Interval::from_bounds and identical are
//   shared with the assertions.
test "53-bit midpoint sums agree with context and interval arithmetic" {
  let ctx = @binary.BinaryContext::new(precision=53)
  let a = grid_point(1.0, 53, 0)
  let b = grid_point(1.0, 53, 1)
  let c = grid_point(1.0, 53, 2)
  let half = @binary.Binary::from_double(
    0x3ca0_0000_0000_0000UL.reinterpret_as_double(),
    precision=53,
  )
  let step = @interval.Interval::from_bounds(half, half)
  for (x, y, expected) in [(a, b, a), (b, c, c)] {
    let (sum, flags) = x.add_ctx(half, ctx)
    let (diff, other) = y.sub_ctx(half, ctx)
    assert_true(sum.identical(expected))
    assert_true(diff.identical(expected))
    assert_true(flags.inexact() && other.inexact())
    assert_true(x.add(half).identical(expected))
    assert_true(y.sub(half).identical(expected))
    assert_true(x.neg().sub(half).identical(expected.neg()))
    assert_true(y.neg().add(half).identical(expected.neg()))
    let hull = @interval.Interval::from_bounds(x, y)
    let left = @interval.Interval::from_bounds(x, x)
    let right = @interval.Interval::from_bounds(y, y)
    assert_true(left.add(step).identical(hull))
    assert_true(right.sub(step).identical(hull))
    assert_true(left.neg().sub(step).identical(hull.neg()))
    assert_true(right.neg().add(step).identical(hull.neg()))
  }
}
