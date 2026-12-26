///|
// oracle: A
// source: At 3 bits the neighbors around 9/8 are 1 and 5/4. At 2 bits they are 1 and 3/2. Reflection exchanges the directed bounds. The p=3 subnormal grid step is 2^(e_min-2), four times the input.
// shares: Binary constructors create dyadic literals. Binary::compare and public precision labels check the stored endpoints.
test "round bound audit: signed directed conversion near 1 and the bottom" {
  let x = @binary.Binary::from_double(1.125, precision=53)
  let tiny = @binary.Binary::make(
    @binary.BinCoeff::one(),
    @binary.binary_value_e_min - 4,
    5,
  )
  let quantum = @binary.Binary::make(
    @binary.BinCoeff::one(),
    @binary.binary_value_e_min - 2,
    3,
  )
  let one = @binary.Binary::one()
  let zero = @binary.Binary::zero()
  for
    row in [
      (x, 3, one, @binary.Binary::from_double(1.25)),
      (x, 2, one, @binary.Binary::from_double(1.5)),
      (tiny, 3, zero, quantum),
    ] {
    let (v, p, lo, hi) = row
    let u = store_interval(v, v, p)
    let d = store_interval(v.neg(), v.neg(), p)
    assert_eq(u.lo_.compare(lo), 0)
    assert_eq(u.hi_.compare(hi), 0)
    assert_eq(d.lo_.compare(hi.neg()), 0)
    assert_eq(d.hi_.compare(lo.neg()), 0)
    for point in [u, d] {
      assert_eq(point.precision(), p)
      assert_eq(point.lo_.precision(), p)
      assert_eq(point.hi_.precision(), p)
    }
  }
}

///|
// oracle: A
// source: A zero multiplicand gives the addend including when its partner is unbounded. The result takes the largest precision. Conversion preserves the signs of infinite endpoints. Set-based observers return -0 at the lower end and +0 at the upper end.
// shares: Binary and Interval constructors and accessors build and inspect the fixtures. Interval::fma, store_interval and Interval::with_precision are under test.
test "round bound audit: FMA zero products and infinity signs in both orders" {
  let zero = @binary.Binary::zero(precision=3)
  let neg = @binary.Binary::negative_zero(precision=3)
  let inf = @binary.Binary::inf(precision=3)
  let x = @binary.Binary::from_double(1.25, precision=3)
  for p in [53, 512] {
    let z = Interval::from_int(0, precision=p)
    let all = Interval::entire(precision=3)
    for
      row in [
        (inf.neg(), neg),
        (zero, inf),
        (inf.neg(), inf),
        (neg, zero),
        (x, x),
      ] {
      let (lo, hi) = row
      let addend = Interval::from_bounds(lo, hi)
      for
        result in [
          z.fma(all, addend),
          all.fma(z, addend),
          addend.with_precision(p),
        ] {
        assert_eq(result.precision(), p)
        assert_eq(result.lo_.precision(), p)
        assert_eq(result.hi_.precision(), p)
        assert_eq(result.lo_.compare(lo), 0)
        assert_eq(result.hi_.compare(hi), 0)
        if lo.is_zero() {
          assert_true(result.lower_bound().is_negative_zero())
        }
        if hi.is_zero() {
          assert_false(result.upper_bound().is_sign_minus())
        }
      }
    }
  }
}

///|
// oracle: A
// source: The public constructor rejects NaN, reversed bounds, wrong infinity signs and precision outside 1..2^28. Empty stores +infinity and -infinity at its own precision.
// shares: Binary constructors build the operands. Interval::try_from_bounds and Interval::empty are under test.
test "round bound audit: constructor errors and empty labels" {
  let z = @binary.Binary::zero()
  let one = @binary.Binary::one()
  let inf = @binary.Binary::inf()
  let n = @binary.Binary::nan()
  let s = @binary.Binary::signaling_nan()
  for
    row in [
      (n, z),
      (z, n),
      (s, z),
      (z, s),
      (one, z),
      (inf, inf),
      (inf.neg(), inf.neg()),
    ] {
    let (a, b) = row
    assert_true(Interval::try_from_bounds(a, b) is Err(_))
    assert_true(Interval::try_from_bounds(a, b, precision=3) is Err(_))
  }
  for p in [0, 268435457] {
    assert_true(Interval::try_from_bounds(z, one, precision=p) is Err(_))
  }
  for p in [1, 53, 512, 268435456] {
    let e = Interval::empty(precision=p)
    assert_true(e.is_empty())
    assert_true(e.lo_.is_infinite() && !e.lo_.is_sign_minus())
    assert_true(e.hi_.is_infinite() && e.hi_.is_sign_minus())
    assert_eq(e.lo_.precision(), p)
    assert_eq(e.hi_.precision(), p)
  }
}

///|
// oracle: A
// source: A NaN is never a valid endpoint even if its precision is unchanged. The internal storage contract rejects it before rounding.
// shares: Binary constructors build the operands. store_interval is under test.
test "panic round bound audit: quiet NaN with matching precision" {
  ignore(store_interval(@binary.Binary::nan(), @binary.Binary::zero(), 53))
}

///|
// oracle: A
// source: Signaling NaN is not a valid upper endpoint and must be rejected before conversion to another precision.
// shares: Binary constructors build the operands. store_interval is under test.
test "panic round bound audit: signaling NaN at a different precision" {
  ignore(
    store_interval(@binary.Binary::zero(), @binary.Binary::signaling_nan(), 3),
  )
}

///|
// oracle: A
// source: +infinity is not allowed as the lower endpoint, even when both bounds coincide.
// shares: Binary::inf builds the operands. store_interval is under test.
test "panic round bound audit: positive infinity on the left" {
  let inf = @binary.Binary::inf()
  ignore(store_interval(inf, inf, 53))
}

///|
// oracle: A
// source: -infinity is not allowed as the upper endpoint, even when both bounds coincide.
// shares: Binary::inf builds the operands. store_interval is under test.
test "panic round bound audit: negative infinity on the right" {
  let inf = @binary.Binary::inf(negative=true)
  ignore(store_interval(inf, inf, 53))
}

///|
// oracle: A
// source: 9/8 exceeds 1 before rounding, even though the interval would become [1,1] if rounded to one bit before checking.
// shares: Binary constructors build the operands. store_interval is under test.
test "panic round bound audit: reject inverted bounds before conversion" {
  let a = @binary.Binary::from_double(1.125)
  ignore(store_interval(a, @binary.Binary::one(), 1))
}

///|
// oracle: A
// source: The smallest allowed format has one bit.
// shares: Binary::zero constructs a valid pair. store_interval is under test.
test "panic round bound audit: zero precision" {
  let z = @binary.Binary::zero()
  ignore(store_interval(z, z, 0))
}

///|
// oracle: A
// source: The largest allowed format has 2^28 bits.
// shares: Binary::zero constructs a valid pair. store_interval is under test.
test "panic round bound audit: precision above the implementation maximum" {
  let z = @binary.Binary::zero()
  ignore(store_interval(z, z, 268435457))
}
