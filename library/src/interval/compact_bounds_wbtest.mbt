///|
/// Snapshot of the former stored fields. Derive Debug independently
/// of the implementation on Interval.
#derive(Debug)
#valtype
priv struct IntervalDebugFields {
  lo_ : @binary.Binary
  hi_ : @binary.Binary
  precision_ : Int32
  empty_ : Bool
}

///|
// oracle: A
// source: The empty bound pair is (+infinity, -infinity), the entire
// line uses the opposite pair, and a finite singleton repeats its bound.
// Endpoint ranks order the finite classes between -2 and 2, with
// both zero signs at rank zero and NaN excluded at rank 3.
// Every bound carries the chosen precision. The old record above defines
// the exact field order and values expected from Debug.
// shares: Binary constructors supply exact endpoint literals and
// Binary::identical checks their representations. Both debug encoders
// use the same Binary rendering and the standard debug printer.
test "interval endpoints determine precision and emptiness with unchanged Debug" {
  for
    p in [
      1, 2, 24, 53, 63, 64, 65, 127, 128, 129, 512, 8192, @binary.binary_precision_max,
    ] {
    let plus = @binary.Binary::inf(precision=p)
    let minus = @binary.Binary::inf(negative=true, precision=p)
    let positive = @binary.Binary::zero(precision=p)
    let negative = @binary.Binary::negative_zero(precision=p)
    let one = @binary.Binary::one(precision=p)
    for
      (value, lo, hi, empty, singleton) in [
        (Interval::empty(precision=p), plus, minus, true, false),
        (Interval::entire(precision=p), minus, plus, false, false),
        (Interval::exact(one), one, one, false, true),
        (Interval::exact(negative), negative, negative, false, true),
        (Interval::exact(positive), positive, positive, false, true),
        (Interval::from_bounds(minus, one), minus, one, false, false),
        (Interval::from_bounds(one, plus), one, plus, false, false),
        (
          Interval::from_bounds(negative, positive),
          negative,
          positive,
          false,
          true,
        ),
      ] {
      let old : IntervalDebugFields = {
        lo_: lo,
        hi_: hi,
        precision_: p,
        empty_: empty,
      }
      assert_eq(value.precision(), p)
      assert_eq(value.is_empty(), empty)
      assert_eq(value.is_singleton(), singleton)
      assert_true(value.lo_.identical(lo))
      assert_true(value.hi_.identical(hi))
      assert_eq(@debug.to_string(value), @debug.to_string(old))
    }
    let nai = DecoratedInterval::nai(precision=p)
    assert_true(nai.is_nai())
    assert_true(nai.interval().is_empty())
    assert_eq(nai.interval().precision(), p)
    let ends = [
      (minus, -2),
      (one.neg(), -1),
      (negative, 0),
      (positive, 0),
      (one, 1),
      (plus, 2),
      (@binary.Binary::nan(precision=p), 3),
    ]
    for (lower, l) in ends {
      for (upper, h) in ends {
        let valid = l <= h && l < 2 && h > -2 && h < 3
        match Interval::try_from_bounds(lower, upper) {
          Ok(value) => {
            assert_true(valid)
            assert_false(value.is_empty())
            assert_eq(value.is_singleton(), l == h)
            assert_true(value.lo_.identical(lower))
            assert_true(value.hi_.identical(upper))
          }
          Err(_) => assert_false(valid)
        }
      }
    }
    assert_true(Interval::try_exact(plus) is Err(_))
    assert_true(Interval::try_exact(minus) is Err(_))
  }
}

///|
// oracle: A
// source: Empty plus, minus, times or divided by any interval is
// empty at the larger precision in either order. Both endpoint
// labels must match even when the nonempty input has the larger
// precision. The entire interval and a singleton exhaust the two
// extreme cases for the width of the other input.
// shares: Binary::inf supplies the two endpoint literals and
// Binary::identical reads their exact signs and precisions.
test "mixed empty arithmetic preserves both infinity labels" {
  for
    (p, q) in [
      (1, 53),
      (128, 24),
      (1, @binary.binary_precision_max),
      (@binary.binary_precision_max, 1),
    ] {
    let e = Interval::empty(precision=p)
    let precision = Int32::max(p, q)
    let lo = @binary.Binary::inf(precision~)
    let hi = @binary.Binary::inf(negative=true, precision~)
    let relabeled = e.with_precision(q)
    assert_true(relabeled.is_empty())
    assert_eq(relabeled.lo_.precision(), q)
    assert_eq(relabeled.hi_.precision(), q)
    for
      x in [
        Interval::entire(precision=q),
        Interval::exact(@binary.Binary::one(precision=q)),
      ] {
      for
        result in [
          e.add(x),
          x.add(e),
          e.sub(x),
          x.sub(e),
          e.mul(x),
          x.mul(e),
          e.div(x),
          x.div(e),
        ] {
        assert_true(result.is_empty())
        assert_eq(result.precision(), precision)
        assert_true(result.lo_.identical(lo))
        assert_true(result.hi_.identical(hi))
      }
    }
  }
}

///|
// oracle: A
// source: At any precision 1 + 1 = 2, 1 - 1 = 0, 1 * 1 = 1,
// 1 / 1 = 1 and sqrt(1) = 1 exactly. Adding or subtracting the
// entire line, or multiplying it by one, yields the entire line.
// shares: Binary constructors supply the literals. The tests read
// both stored bounds directly to check their labels and orientation.
test "all exact interval writers preserve both labels across formats" {
  for (p, q) in [(1, 2), (53, 24), (63, 64), (128, 65), (128, 129), (512, 2048)] {
    let x = Interval::exact(@binary.Binary::one(precision=p))
    let y = Interval::exact(@binary.Binary::one(precision=q))
    let precision = Int32::max(p, q)
    let one = @binary.Binary::one(precision~)
    let two = @binary.Binary::make(@binary.BinCoeff::one(), 1, precision)
    for
      (result, expected) in [
        (x.add(y), two),
        (x.mul(y), one),
        (x.div(y), one),
        (x.mul(y).sqrt(), one),
      ] {
      assert_true(result.lo_.identical(expected))
      assert_true(result.hi_.identical(expected))
      assert_true(result.is_singleton())
    }
    let zero = x.sub(y)
    assert_true(zero.is_singleton())
    assert_true(zero.lo_.is_zero() && zero.hi_.is_zero())
    assert_eq(zero.lo_.precision(), precision)
    assert_eq(zero.hi_.precision(), precision)
    let all = Interval::entire(precision=q)
    let lower = @binary.Binary::inf(negative=true, precision~)
    let upper = @binary.Binary::inf(precision~)
    for result in [x.add(all), x.sub(all), x.mul(all)] {
      assert_true(result.is_entire())
      assert_true(!result.is_empty())
      assert_true(result.lo_.identical(lower))
      assert_true(result.hi_.identical(upper))
    }
  }
}
