///|
// oracle: A
// source: The products of [-2,5] and [-7,3] are bounded by the four
// corner values 14, -6, -35 and 15. Two independent factors in [-7,3]
// give [-21,49]. The larger input precision holds every integer exactly.
// shares: Binary and Interval constructors build exact operands and
// answers. Binary::identical checks their values and labels.
test "ordered products select both extrema across zero" {
  let p = 129
  let a = Interval::from_bounds(
    @binary.Binary::from_int(-2, precision=3),
    @binary.Binary::from_int(5, precision=3),
  )
  let b = Interval::from_bounds(
    @binary.Binary::from_int(-7, precision=p),
    @binary.Binary::from_int(3, precision=p),
  )
  let low = @binary.Binary::from_int(-35, precision=p)
  let high = @binary.Binary::from_int(15, precision=p)
  for r in [a.mul(b), b.mul(a)] {
    assert_false(r.is_empty())
    assert_eq(r.precision(), p)
    assert_true(r.lo_.identical(low))
    assert_true(r.hi_.identical(high))
  }
  let same = b.mul(b)
  assert_true(same.lo_.identical(@binary.Binary::from_int(-21, precision=p)))
  assert_true(same.hi_.identical(@binary.Binary::from_int(49, precision=p)))
}

///|
// oracle: A
// source: A zero point times any nonempty real interval is {0}, even
// for an unbounded factor. Exact zero products are stored as +0.
// IEEE 1788-2015 12.12.8 gives -0 for inf and +0 for sup.
// An empty operand yields the empty set at the larger precision.
// shares: Interval constructors and Binary zero and infinity constructors
// supply operands and expected values. Binary::identical checks signs.
test "zero products distinguish stored signs from public endpoints" {
  let p = 129
  let zero = @binary.Binary::zero(precision=p)
  let minus = @binary.Binary::negative_zero(precision=p)
  let all = Interval::entire(precision=p)
  let tail = Interval::from_bounds(
    @binary.Binary::one(precision=p),
    @binary.Binary::inf(precision=p),
  )
  let finite = Interval::from_int(-1, precision=p)
  let empty = Interval::empty(precision=1)
  for factor in [finite, tail, all] {
    for
      z in [
        @binary.Binary::zero(precision=1),
        @binary.Binary::negative_zero(precision=1),
      ] {
      let point = Interval::exact(z)
      for r in [factor.mul(point), point.mul(factor)] {
        assert_false(r.is_empty())
        assert_eq(r.precision(), p)
        assert_true(r.lo_.identical(zero))
        assert_true(r.hi_.identical(zero))
        assert_true(r.lower_bound().identical(minus))
        assert_true(r.upper_bound().identical(zero))
      }
    }
    for r in [empty.mul(factor), factor.mul(empty)] {
      assert_true(r.is_empty())
      assert_eq(r.precision(), p)
    }
  }
}

///|
// oracle: A
// source: At two bits, 8 < 3 * 3 < 12. For t the least positive
// subnormal, -t < -t^2 < 0. The exact negative product rounds up to -0.
// An unbounded negative factor retains its unbounded lower end.
// shares: Binary constructors and negation supply expected endpoints.
// Binary::identical checks stored signs and precision.
test "ordered finite products round once and preserve negative underflow" {
  let three = @binary.Binary::from_int(3, precision=2)
  let x = Interval::exact(three)
  let eight = @binary.Binary::from_int(8, precision=2)
  let twelve = @binary.Binary::from_int(12, precision=2)
  let positive = x.mul(x)
  assert_true(positive.lo_.identical(eight))
  assert_true(positive.hi_.identical(twelve))
  let negative = x.mul(Interval::exact(three.neg()))
  assert_true(negative.lo_.identical(twelve.neg()))
  assert_true(negative.hi_.identical(eight.neg()))
  // The exact exponent sum is above, at and below Int32::min_value.
  for p in [2, 3, 4, 129, 512] {
    let tiny = @binary.Binary::make(
      @binary.BinCoeff::one(),
      @binary.binary_value_e_min + 1 - p,
      p,
    )
    let minus_inf = @binary.Binary::inf(negative=true, precision=p)
    let point = Interval::exact(tiny)
    let bounded = Interval::exact(tiny.neg()).mul(point)
    let tail = Interval::from_bounds(minus_inf, tiny.neg()).mul(point)
    assert_true(bounded.lo_.identical(tiny.neg()))
    assert_true(tail.lo_.identical(minus_inf))
    for r in [bounded, tail] {
      assert_true(r.hi_.identical(@binary.Binary::negative_zero(precision=p)))
      assert_true(r.upper_bound().identical(@binary.Binary::zero(precision=p)))
    }
  }
}

///|
// oracle: A
// source: 2^e_max times 2 exceeds the range. The adjacent endpoints
// are (2^p - 1) * 2^(e_max + 1 - p) and +infinity. The same hull
// results when the first operand extends up to +infinity. Negating
// the multiplier reverses and negates these endpoints.
// shares: Binary and Interval constructors, BinCoeff::parse and neg
// build the expected endpoints. Binary::identical checks all labels.
test "bounded and unbounded products agree at the overflow edge" {
  let top = @binary.binary_value_e_max
  let x = @binary.Binary::make(@binary.BinCoeff::one(), top, 1)
  let single = Interval::exact(x)
  let tail = Interval::from_bounds(x, @binary.Binary::inf(precision=1))
  for p in [2, 53, 128, 129, 512] {
    let largest = @binary.Binary::make(
      @binary.BinCoeff::parse(((1N << p) - 1N).to_string()).unwrap(),
      top + 1 - p,
      p,
    )
    let inf = @binary.Binary::inf(precision=p)
    let plus = Interval::from_int(2, precision=p)
    let minus = Interval::from_int(-2, precision=p)
    for a in [single, tail] {
      for r in [a.mul(plus), plus.mul(a)] {
        assert_eq(r.precision(), p)
        assert_true(r.lo_.identical(largest))
        assert_true(r.hi_.identical(inf))
      }
      for r in [a.mul(minus), minus.mul(a)] {
        assert_eq(r.precision(), p)
        assert_true(r.lo_.identical(inf.neg()))
        assert_true(r.hi_.identical(largest.neg()))
      }
    }
  }
}
