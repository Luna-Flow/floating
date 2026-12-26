///|
// oracle: A
// source: on [-8,0) and (0,8] the reciprocal cube root ranges over (-infinity,-1/2] and [1/2,infinity), respectively. At the singleton zero its domain is empty. Degree zero is the checked API's domain error.
// shares: Binary::zero, negative_zero, inf, from_int and from_double construct the endpoints; Interval::from_bounds and IntervalChecked::from_bounds build the boxes; Interval::identical compares
test "checked rootn: a missing domain point gives Empty, a zero degree gives an error" {
  let eight = @binary.Binary::from_int(8, precision=53)
  let half = @binary.Binary::from_double(0.5, precision=53)
  let inf = @binary.Binary::inf(precision=53)
  for
    z in [
      @binary.Binary::zero(precision=53),
      @binary.Binary::negative_zero(precision=53),
    ] {
    for
      row in [
        (z, z, @interval.Interval::empty(precision=53)),
        (z, eight, @interval.Interval::from_bounds(half, inf)),
        (eight.neg(), z, @interval.Interval::from_bounds(inf.neg(), half.neg())),
        (eight.neg(), eight, @interval.Interval::entire(precision=53)),
      ] {
      let (lo, hi, want) = row
      let value = @interval_checked.IntervalChecked::from_bounds(lo, hi)
      assert_true(value.rootn(-3).result().unwrap().identical(want))
      assert_true(value.rootn(0).is_err())
    }
  }
}

///|
// oracle: A
// source: at p = 2^28 the half-ulp grid of 2^(-1/n) is -p-1. For n = 9 or 10, the numerator exponent n*(p+1)-1 exceeds Int32. The checked API reports the resource limit, and the total API falls back to the hull of the range over the full domain (Entire for odd n, [0,+inf) for even n).
// shares: Binary::from_int, zero and inf and Interval::from_bounds construct operands and expected ranges; identical and the error and decoration accessors observe the results
test "interval rootn: uncertified finite bound at a pole keeps the safe fallback" {
  let precision = @binary.binary_precision_max
  let zero = @binary.Binary::zero(precision~)
  let two = @binary.Binary::from_int(2, precision~)
  let full = @interval.Interval::entire(precision~)
  let nonnegative = @interval.Interval::from_bounds(
    zero,
    @binary.Binary::inf(precision~),
  )
  for
    row in [
      (zero, two, -9, full),
      (two.neg(), zero, -9, full),
      (two.neg(), two, -10, nonnegative),
    ] {
    let (a, b, degree, expected) = row
    let x = @interval.Interval::from_bounds(a, b)
    let checked = @interval_checked.IntervalChecked::ok(x).rootn(degree)
    let detail = checked
      .error()
      .unwrap()
      .certification_failure_detail()
      .unwrap()
    assert_true(
      detail.reason() == @def.CertificationFailureReason::ResourceLimit,
    )
    assert_true(x.rootn(degree).identical(expected))
    let dec = @interval.DecoratedInterval::new(x).rootn(degree)
    assert_true(dec.interval().identical(expected))
    assert_eq(dec.decoration(), @interval.Decoration::Trv)
  }
}
