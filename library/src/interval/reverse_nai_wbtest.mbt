///|
fn nai_reverse_unary(
  a : DecoratedInterval,
  x : DecoratedInterval?,
) -> Array[DecoratedInterval] {
  [
    a.abs_rev(x?),
    a.sqr_rev(x?),
    a.pown_rev(3, x?),
    a.cosh_rev(x?),
    a.sin_rev(x?),
    a.cos_rev(x?),
    a.tan_rev(x?),
  ]
}

///|
fn binary_reverse_results(
  a : DecoratedInterval,
  b : DecoratedInterval,
  x : DecoratedInterval?,
) -> Array[DecoratedInterval] {
  [
    a.mul_rev(b, x?),
    a.pow_rev1(b, x?),
    a.pow_rev2(b, x?),
    a.atan2_rev1(b, x?),
    a.atan2_rev2(b, x?),
  ]
}

///|
fn assert_reverse_nai(
  results : Array[DecoratedInterval],
  precision : Int32,
) -> Unit raise {
  for result in results {
    assert_true(result.is_nai())
    assert_eq(result.decoration(), Ill)
    assert_true(result.interval().is_empty())
    assert_eq(result.interval().precision(), precision)
    assert_true(result.identical(DecoratedInterval::nai(precision=1)))
    let (converted, _) = result.apply_ctx(IntervalContext::binary16())
    assert_true(converted.is_nai())
    assert_eq(converted.decoration(), Ill)
    assert_eq(converted.interval().precision(), 11)
  }
}

///|
// oracle: A
// source: the library uses the largest operand precision including the prior, so max(3,37) = 37 and max(41,37) = 41. An explicit binary16 context has 11 bits. Two NaI are identical regardless of the stored precision.
// shares: DecoratedInterval::new and nai and Interval::from_int and empty build operands. Predicates, decoration, interval and precision observe the result.
test "NaI in a unary reverse operation includes the prior precision" {
  let a = DecoratedInterval::new(Interval::from_int(1, precision=3))
  let nai = DecoratedInterval::nai(precision=3)
  let prior = DecoratedInterval::nai(precision=37)
  assert_reverse_nai(nai_reverse_unary(a, Some(prior)), 37)
  assert_reverse_nai(nai_reverse_unary(nai, Some(prior)), 37)
  assert_reverse_nai(nai_reverse_unary(nai, None), 3)
  assert_reverse_nai(
    nai_reverse_unary(DecoratedInterval::nai(precision=41), Some(prior)),
    41,
  )
  for x in [Interval::from_int(0, precision=37), Interval::empty(precision=37)] {
    let x = Some(DecoratedInterval::new(x))
    assert_reverse_nai(nai_reverse_unary(nai, x), 37)
    for result in nai_reverse_unary(a, x) {
      assert_eq(result.decoration(), Trv)
      assert_eq(result.interval().precision(), 37)
    }
  }
}

///|
// oracle: A
// source: the library uses the largest operand precision including the prior. max(3,4,37) = 37, max(3,4) = 4, and max(3,41,37) = 41. An explicit binary16 context has 11 bits. Two NaI are identical regardless of the stored precision.
// shares: DecoratedInterval::new and nai and Interval::from_int and empty build operands. Predicates, decoration, interval and precision observe the result.
test "NaI in a binary reverse operation includes all three precisions" {
  let a = DecoratedInterval::new(Interval::from_int(1, precision=3))
  let b = DecoratedInterval::new(Interval::from_int(1, precision=4))
  let na = DecoratedInterval::nai(precision=3)
  let nb = DecoratedInterval::nai(precision=4)
  let prior = DecoratedInterval::nai(precision=37)
  assert_reverse_nai(binary_reverse_results(a, b, Some(prior)), 37)
  assert_reverse_nai(binary_reverse_results(na, nb, Some(prior)), 37)
  assert_reverse_nai(binary_reverse_results(na, b, None), 4)
  assert_reverse_nai(binary_reverse_results(a, nb, None), 4)
  assert_reverse_nai(
    binary_reverse_results(a, DecoratedInterval::nai(precision=41), Some(prior)),
    41,
  )
  assert_reverse_nai(
    binary_reverse_results(DecoratedInterval::nai(precision=41), b, Some(prior)),
    41,
  )
  for x in [Interval::from_int(0, precision=37), Interval::empty(precision=37)] {
    let x = Some(DecoratedInterval::new(x))
    assert_reverse_nai(binary_reverse_results(na, b, x), 37)
    assert_reverse_nai(binary_reverse_results(a, nb, x), 37)
    for result in binary_reverse_results(a, b, x) {
      assert_eq(result.decoration(), Trv)
      assert_eq(result.interval().precision(), 37)
    }
  }
}

///|
// oracle: A
// source: 2x = 64, x^2 = 64 for nonnegative x, and 2^x = 64 give 32, 8, and 6. No atan2 angle is 64. atan2(y,2) = 0 only for y = 0, whereas atan2(2,x) never vanishes. A prior of [6,8] retains both closed ends.
// shares: constructors build the operands and literal answers. Accessors and identical observe the result and its precision.
test "decorated binary reverse operations distinguish absent, bounded and empty priors" {
  let a = DecoratedInterval::new(Interval::from_int(2, precision=3))
  let c = DecoratedInterval::new(Interval::from_int(64, precision=4))
  let bounded = DecoratedInterval::new(
    Interval::from_bounds(
      @binary.Binary::from_int(6, precision=37),
      @binary.Binary::from_int(8, precision=37),
    ),
    decoration=Def,
  )
  let empty = DecoratedInterval::new(Interval::empty(precision=37))
  let narrow = DecoratedInterval::new(Interval::empty(precision=2))
  for
    (prior, p, values) in [
      (None, 4, [Some(32), Some(8), Some(6), None, None]),
      (Some(bounded), 37, [None, Some(8), Some(6), None, None]),
      (Some(empty), 37, [None, None, None, None, None]),
      (Some(narrow), 4, [None, None, None, None, None]),
    ] {
    for i, result in binary_reverse_results(a, c, prior) {
      let expected = match values[i] {
        Some(n) => Interval::from_int(n, precision=p)
        None => Interval::empty(precision=p)
      }
      assert_eq(result.decoration(), Trv)
      assert_true(result.interval().identical(expected))
    }
  }
  let zero = DecoratedInterval::new(Interval::from_int(0, precision=4))
  assert_true(a.atan2_rev1(zero).interval().identical(zero.interval()))
  assert_true(
    a.atan2_rev2(zero).interval().identical(Interval::empty(precision=4)),
  )
}
