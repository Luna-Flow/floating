///|
fn sum_class_iv(lo : Int32?, hi : Int32?) -> Interval {
  let l = match lo {
    Some(v) => @binary.Binary::from_int(v, precision=53)
    None => @binary.Binary::inf(negative=true, precision=53)
  }
  let h = match hi {
    Some(v) => @binary.Binary::from_int(v, precision=53)
    None => @binary.Binary::inf(precision=53)
  }
  Interval::from_bounds(l, h, precision=53)
}

///|
fn sum_class_check(
  got : Interval,
  lo : Int32?,
  hi : Int32?,
  msg : String,
) -> Unit raise {
  assert_true(got.identical(sum_class_iv(lo, hi)), msg~)
}

///|
// oracle: A
// source: worked by hand from the sum of ends (IEEE 1788-2015 10.4: the hull of { x + y }, an infinite end gives an infinite end); every class of the partition table of interval-add-sub.md: empty operand, bounded, one infinite end on either side, both ends infinite, opposite infinities in different operands
// shares: Interval::from_bounds, Binary::from_int, Binary::inf build the operands and the expected values; Interval::identical compares
test "interval add: every class of the partition" {
  let e = Interval::empty(precision=53)
  assert_true(sum_class_iv(Some(1), Some(2)).add(e).is_empty())
  assert_true(e.add(sum_class_iv(None, None)).is_empty())
  sum_class_check(
    sum_class_iv(Some(1), Some(2)).add(sum_class_iv(Some(10), Some(20))),
    Some(11),
    Some(22),
    "bounded",
  )
  sum_class_check(
    sum_class_iv(None, Some(1)).add(sum_class_iv(Some(10), Some(20))),
    None,
    Some(21),
    "lower infinite",
  )
  sum_class_check(
    sum_class_iv(Some(1), None).add(sum_class_iv(Some(10), Some(20))),
    Some(11),
    None,
    "upper infinite",
  )
  sum_class_check(
    sum_class_iv(None, Some(1)).add(sum_class_iv(None, Some(2))),
    None,
    Some(3),
    "both lower infinite",
  )
  sum_class_check(
    sum_class_iv(None, Some(1)).add(sum_class_iv(Some(2), None)),
    None,
    None,
    "opposite infinite ends in the two operands",
  )
  sum_class_check(
    sum_class_iv(None, None).add(sum_class_iv(Some(-5), Some(5))),
    None,
    None,
    "entire",
  )
}

///|
// oracle: A
// source: worked by hand from the difference of ends [al - bh, ah - bl] (IEEE 1788-2015 10.4); every class of the partition table of interval-add-sub.md
// shares: Interval::from_bounds, Binary::from_int, Binary::inf build the operands and the expected values; Interval::identical compares
test "interval sub: every class of the partition" {
  let e = Interval::empty(precision=53)
  assert_true(sum_class_iv(Some(1), Some(2)).sub(e).is_empty())
  assert_true(e.sub(sum_class_iv(None, None)).is_empty())
  sum_class_check(
    sum_class_iv(Some(1), Some(2)).sub(sum_class_iv(Some(10), Some(20))),
    Some(-19),
    Some(-8),
    "bounded",
  )
  sum_class_check(
    sum_class_iv(Some(1), Some(2)).sub(sum_class_iv(None, Some(3))),
    Some(-2),
    None,
    "subtrahend lower infinite",
  )
  sum_class_check(
    sum_class_iv(Some(1), Some(2)).sub(sum_class_iv(Some(3), None)),
    None,
    Some(-1),
    "subtrahend upper infinite",
  )
  sum_class_check(
    sum_class_iv(None, Some(1)).sub(sum_class_iv(None, Some(1))),
    None,
    None,
    "same unbounded operand",
  )
  sum_class_check(
    sum_class_iv(None, Some(1)).sub(sum_class_iv(Some(2), Some(3))),
    None,
    Some(-1),
    "minuend lower infinite",
  )
  sum_class_check(
    sum_class_iv(Some(1), None).sub(sum_class_iv(Some(2), Some(3))),
    Some(-2),
    None,
    "minuend upper infinite",
  )
}

///|
// oracle: A
// source: worked by hand at 53 bits: 1 + 2^-60 lies strictly between 1 and 1 + 2^-52, so the sum of the points is [1, (2^52 + 1) * 2^-52]; 1 - 2^-60 lies strictly between (2^53 - 1) * 2^-53 and 1, so the difference is [(2^53 - 1) * 2^-53, 1]; the ends are written as coefficients and exponents
// shares: Binary::make builds the operands and the expected ends; Binary::identical compares
test "interval add and sub: the rounding direction of each end" {
  let one = Interval::exact(@binary.Binary::from_int(1, precision=53))
  let tiny = Interval::exact(
    @binary.Binary::make(@binary.BinCoeff::one(), -60, 53),
  )
  let sum = one.add(tiny)
  assert_true(sum.lower_bound().identical(one.lower_bound()))
  assert_true(
    sum
    .upper_bound()
    .identical(
      @binary.Binary::make(
        @binary.BinCoeff::from_uint64((1UL << 52) + 1UL),
        -52,
        53,
      ),
    ),
  )
  let difference = one.sub(tiny)
  assert_true(
    difference
    .lower_bound()
    .identical(
      @binary.Binary::make(
        @binary.BinCoeff::from_uint64((1UL << 53) - 1UL),
        -53,
        53,
      ),
    ),
  )
  assert_true(difference.upper_bound().identical(one.upper_bound()))
}

///|
// oracle: A
// source: worked by hand from IEEE 1788-2015 12.6.2 and 12.10.2 (the tightest sum of the exact inputs; 12.6.2 leaves the output type open) and the project decision that the result takes the larger precision (doc/manual/floating/api/interval.md, doc/manual/floating/design/interval.md): [1, 1] at 24 bits plus [2^-30, 2^-30] at 53 bits is the point 1 + 2^-30, which a 53-bit result holds exactly (coefficient 2^30 + 1, exponent -30) and a 24-bit result would round to [1, 1 + 2^-23]; the subtraction mirrors it
// shares: Binary::make and BinCoeff::from_uint64 build the operands and the expected ends; Interval::from_bounds builds the operands; Binary::identical and Interval::precision read the result
test "interval add and sub of mixed precisions use the larger precision" {
  let one24 = Interval::from_bounds(
    @binary.Binary::one(precision=24),
    @binary.Binary::one(precision=24),
    precision=24,
  )
  let tiny = @binary.Binary::make(@binary.BinCoeff::one(), -30, 53)
  let tiny53 = Interval::from_bounds(tiny, tiny, precision=53)
  let expected = @binary.Binary::make(
    @binary.BinCoeff::from_uint64((1UL << 30) + 1UL),
    -30,
    53,
  )
  for sum in [one24.add(tiny53), tiny53.add(one24)] {
    assert_eq(sum.precision(), 53)
    assert_true(sum.lower_bound().identical(expected))
    assert_true(sum.upper_bound().identical(expected))
  }
  let expected_difference = @binary.Binary::make(
    @binary.BinCoeff::from_uint64((1UL << 30) - 1UL),
    -30,
    53,
  )
  let difference = one24.sub(tiny53)
  assert_eq(difference.precision(), 53)
  assert_true(difference.lower_bound().identical(expected_difference))
  assert_true(difference.upper_bound().identical(expected_difference))
}

///|
// oracle: A
// source: Doubling 2^e_max overflows. The outward bounds are (2^p - 1) * 2^(e_max + 1 - p)
// and +infinity. For the negative result, reflect and exchange these bounds.
// shares: BinCoeff::parse and Binary constructors build the endpoints. Interval::exact builds
// the operands. Binary::identical compares the stored values including precision and sign.
test "interval sums overflow only on the outward side" {
  for p in [512, 2048] {
    let top = @binary.binary_value_e_max
    let x = @binary.Binary::make(@binary.BinCoeff::one(), top, p)
    let positive = Interval::exact(x)
    let negative = Interval::exact(x.neg())
    let maximum = @binary.Binary::make(
      @binary.BinCoeff::parse("F".repeat(p / 4), radix=16).unwrap(),
      top + 1 - p,
      p,
    )
    let inf = @binary.Binary::inf(precision=p)
    for y in [positive.add(positive), positive.sub(negative)] {
      assert_true(y.lo_.identical(maximum))
      assert_true(y.hi_.identical(inf))
    }
    for y in [negative.add(negative), negative.sub(positive)] {
      assert_true(y.lo_.identical(inf.neg()))
      assert_true(y.hi_.identical(maximum.neg()))
    }
  }
}

///|
// oracle: E
// source: The previous checked construction from independently directed binary endpoints.
// Binary context arithmetic also handles infinite inputs here, so copied infinities must
// match the context precision even when the interval operands have different precisions.
// shares: Binary::add_ctx, Binary::sub_ctx, empty_interval and the final storage and relabelling.
// underneath: Level A partition, direction, mixed precision and overflow tests in this file,
// far_addend_wbtest.mbt for large exponent gaps and round_bound_audit_wbtest.mbt for labels.
test "interval sums agree with checked construction including stored signs and precisions" {
  let one = @binary.Binary::one(precision=512)
  let next = one.next_up_ctx(@binary.BinaryContext::new(precision=512)).0
  let quantum = @binary.Binary::make(
    @binary.BinCoeff::one(),
    @binary.binary_value_e_min - 2047,
    2048,
  )
  let operands = [
    Interval::empty(precision=@binary.binary_precision_max),
    Interval::entire(precision=1),
    sum_class_iv(None, Some(1)),
    sum_class_iv(Some(-2), None),
    Interval::exact(@binary.Binary::negative_zero(precision=3)),
    Interval::from_int(0, precision=24),
    Interval::from_bounds(one, next),
    Interval::from_bounds(next.neg(), one.neg()),
    Interval::exact(quantum),
  ]
  for a in operands {
    for b in operands {
      let precision = Int32::max(a.precision(), b.precision())
      let (sum, difference) = if a.is_empty() || b.is_empty() {
        let e = Interval::empty(precision~)
        (e, e)
      } else {
        let down = @binary.BinaryContext::new(
          precision~,
          rounding=RoundTowardNegative,
        )
        let up = @binary.BinaryContext::new(
          precision~,
          rounding=RoundTowardPositive,
        )
        (
          store_interval(
            a.lo_.add_ctx(b.lo_, down).0,
            a.hi_.add_ctx(b.hi_, up).0,
            precision,
          ),
          store_interval(
            a.lo_.sub_ctx(b.hi_, down).0,
            a.hi_.sub_ctx(b.lo_, up).0,
            precision,
          ),
        )
      }
      for pair in [(a.add(b), sum), (a.sub(b), difference)] {
        let (got, expected) = pair
        assert_eq(got.is_empty(), expected.is_empty())
        assert_eq(got.precision(), precision)
        assert_true(got.lo_.identical(expected.lo_))
        assert_true(got.hi_.identical(expected.hi_))
      }
    }
  }
}

///|
// oracle: A
// source: For A = [-inf,1] and B = [1,+inf], A+B is entire,
// A-B = [-inf,0] and B-A = [0,+inf]. The same differences hold
// with the minuend replaced by [1,1], where only the subtrahend
// can supply the infinite bound. The directed cancellations
// yield positive zero above and negative zero below. Every stored
// endpoint, including a copied infinity, must have the larger precision.
// shares: Binary constructors and Interval::from_bounds build the inputs.
// Binary::identical compares the stored endpoint signs and labels.
test "interval sums preserve labels on copied infinities and cancellations" {
  for p in [53, 128, 512, 8192] {
    for q in [53, 128, 512, 8192] {
      let a = Interval::from_bounds(
        @binary.Binary::inf(negative=true, precision=p),
        @binary.Binary::one(precision=p),
      )
      let b = Interval::from_bounds(
        @binary.Binary::one(precision=q),
        @binary.Binary::inf(precision=q),
      )
      let precision = Int32::max(p, q)
      let lower = @binary.Binary::inf(negative=true, precision~)
      let upper = @binary.Binary::inf(precision~)
      let down = @binary.Binary::negative_zero(precision~)
      let up = @binary.Binary::zero(precision~)
      let pa = Interval::exact(@binary.Binary::one(precision=p))
      let pb = Interval::exact(@binary.Binary::one(precision=q))
      for
        (actual, lo, hi) in [
          (a.add(b), lower, upper),
          (b.add(a), lower, upper),
          (a.sub(b), lower, up),
          (b.sub(a), down, upper),
          (pa.sub(b), lower, up),
          (pb.sub(a), down, upper),
        ] {
        assert_false(actual.is_empty())
        assert_eq(actual.precision(), precision)
        assert_true(actual.lo_.identical(lo))
        assert_true(actual.hi_.identical(hi))
      }
    }
  }
}
