///|
// oracle: A
// source: for t = 2^-1000000, 0 < t - sin(t) < t^3, 0 < tan(t) - t < t^3, and 0 < 1 - cos(t) < t^2. Each difference is smaller than one spacing at precision 53, so outward rounding and symmetry give the written endpoints.
// shares: Binary::make, Binary::neg and Interval::from_bounds build the input and expected intervals; Interval::identical compares them
test "interval and checked trig: directed bounds near zero" {
  let t = @binary.Binary::make(@binary.BinCoeff::one(), -1_000_000, 53)
  let next = @binary.Binary::make(
    @binary.BinCoeff::from_uint64((1UL << 52) + 1UL),
    -1_000_052,
    53,
  )
  let below_one = @binary.Binary::make(
    @binary.BinCoeff::from_uint64((1UL << 53) - 1UL),
    -53,
    53,
  )
  let x = @interval.Interval::from_bounds(t.neg(), t)
  let y = @interval_checked.IntervalChecked::ok(x)
  let cos = @interval.Interval::from_bounds(
    below_one,
    @binary.Binary::one(precision=53),
  )
  let tan = @interval.Interval::from_bounds(next.neg(), next)
  assert_true(x.sin().identical(x))
  assert_true(y.sin().result().unwrap().identical(x))
  assert_true(x.cos().identical(cos))
  assert_true(y.cos().result().unwrap().identical(cos))
  assert_true(x.tan().identical(tan))
  assert_true(y.tan().result().unwrap().identical(tan))
}
