///|
// oracle: A
// source: atan2 ranges over (-pi,pi]. Its values on the four axes are 0, pi, pi/2 and -pi/2, with no value at the origin. 3 < pi < 4 and 1 < pi/2 < 2. The negative horizontal axis never has angle -pi.
// shares: Interval::from_int, exact, from_bounds, Binary::from_int and negative_zero build the inputs. Interval::identical, is_empty and the checked and decoration accessors compare.
test "atan2 reverse: angle zones and a zero prior at maximum precision" {
  let precision = @binary.binary_precision_max
  let point = fn(n) { @interval.Interval::from_int(n, precision~) }
  let x = @interval.Interval::exact(@binary.Binary::negative_zero(precision~))
  let pi = @interval.Interval::from_bounds(
    @binary.Binary::from_int(3, precision~),
    @binary.Binary::from_int(4, precision~),
  )
  let half = @interval.Interval::from_bounds(
    @binary.Binary::from_int(1, precision~),
    @binary.Binary::from_int(2, precision~),
  )
  assert_true(point(1).atan2_rev1(point(4)).is_empty())
  assert_true(point(1).atan2_rev2(point(-4)).is_empty())
  assert_true(point(1).atan2_rev1(x, x~).identical(x))
  assert_true(point(-1).atan2_rev1(pi, x~).identical(x))
  assert_true(point(-1).atan2_rev1(pi.neg(), x~).is_empty())
  assert_true(point(1).atan2_rev2(half, x~).identical(x))
  assert_true(point(-1).atan2_rev2(half.neg(), x~).identical(x))
  assert_true(point(-1).atan2_rev2(half, x~).is_empty())
  assert_true(x.atan2_rev1(half, x~).is_empty())
  assert_true(x.atan2_rev2(pi, x~).is_empty())
  let dec = @interval.DecoratedInterval::new(point(-1)).atan2_rev1(
    @interval.DecoratedInterval::new(pi),
    x=@interval.DecoratedInterval::new(x),
  )
  assert_true(dec.interval().identical(x))
  assert_eq(dec.decoration(), @interval.Decoration::Trv)
  let checked = @interval_checked.IntervalChecked::ok(point(1)).atan2_rev2(
    @interval_checked.IntervalChecked::ok(half),
    x=@interval_checked.IntervalChecked::ok(x),
  )
  assert_true(checked.result().unwrap().identical(x))
}

///|
// oracle: A
// source: 1 < sqrt(2) < 2, 1 < log_2(3) < 2, 1 < tan(1) < 2 and 1/2 < cot(1) < 1 (alternating Taylor bounds at one give 5/6 < sin(1) < 1 and 1/2 < cos(1) < 13/24). The unresolved endpoints keep the prior when the first enclosure exceeds the precision limit. Exact powers 2^2 = 4 require no enclosure.
// shares: Interval::from_int, from_bounds, entire, Binary::from_int, inf, zero and from_double construct inputs and expected values. Interval::identical and the checked and decoration accessors compare.
test "reverse: a prior at the precision ceiling keeps unresolved ends" {
  let precision = @binary.binary_precision_max
  let one = @interval.Interval::from_int(1, precision=53)
  let two = @interval.Interval::from_int(2, precision=53)
  let three = @interval.Interval::from_int(3, precision=53)
  let four = @interval.Interval::from_int(4, precision=53)
  let x = @interval.Interval::from_bounds(
    @binary.Binary::from_double(0.5, precision~),
    @binary.Binary::from_int(2, precision~),
  )
  let entire = @interval.Interval::entire(precision~)
  let nonnegative = @interval.Interval::from_bounds(
    @binary.Binary::zero(precision~),
    @binary.Binary::inf(precision~),
  )
  assert_true(two.pow_rev1(two, x~).identical(x))
  assert_true(two.pow_rev2(three, x~).identical(x))
  assert_true(one.atan2_rev1(one, x~).identical(x))
  assert_true(one.atan2_rev2(one, x~).identical(x))
  assert_true(two.pow_rev1(two, x=entire).identical(nonnegative))
  assert_true(two.pow_rev2(three, x=entire).identical(entire))
  assert_true(one.atan2_rev1(one, x=entire).identical(entire))
  assert_true(one.atan2_rev2(one, x=entire).identical(entire))
  let exact = @interval.Interval::from_int(2, precision~)
  assert_true(two.pow_rev1(four, x~).identical(exact))
  assert_true(two.pow_rev2(four, x~).identical(exact))
  let dec = @interval.DecoratedInterval::new(two).pow_rev1(
    @interval.DecoratedInterval::new(two),
    x=@interval.DecoratedInterval::new(x),
  )
  assert_true(dec.interval().identical(x))
  assert_eq(dec.decoration(), @interval.Decoration::Trv)
  let checked = @interval_checked.IntervalChecked::ok(two).pow_rev2(
    @interval_checked.IntervalChecked::ok(three),
    x=@interval_checked.IntervalChecked::ok(x),
  )
  assert_true(checked.result().unwrap().identical(x))
}

///|
// oracle: A
// source: IEEE 1788 pow permits zero as a base precisely when the exponent is positive and the result is zero. Exponent zero yields one exactly for positive bases, while 0^0 is outside the domain.
// shares: Interval::from_int and exact and Binary::negative_zero build the operands. Interval::identical and is_empty compare.
test "reverse power: zero base and zero exponent at the precision ceiling" {
  let precision = @binary.binary_precision_max
  let z = @interval.Interval::exact(@binary.Binary::negative_zero(precision~))
  let one = @interval.Interval::from_int(1, precision~)
  let two = @interval.Interval::from_int(2, precision~)
  assert_true(two.pow_rev1(two, x=z).is_empty())
  assert_true(two.pow_rev1(z, x=z).identical(z))
  assert_true(two.neg().pow_rev1(z, x=z).is_empty())
  assert_true(two.pow_rev2(two, x=z).is_empty())
  assert_true(two.pow_rev2(one, x=z).identical(z))
  assert_true(z.pow_rev2(one, x=z).is_empty())
  assert_true(z.pow_rev1(one, x=z).is_empty())
}
