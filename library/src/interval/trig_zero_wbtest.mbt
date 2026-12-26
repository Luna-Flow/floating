///|
// oracle: A
// source: sin(0) = tan(0) = 0 and cos(0) = 1 exactly, at any supported precision. The interval is a singleton in each case.
// shares: Binary::negative_zero and Binary::zero build the input; Interval::from_bounds, Interval::from_int and Interval::identical construct and compare exact points
test "trig: zero at the maximum precision needs no range reduction" {
  let precision = @binary.binary_precision_max
  let x = Interval::from_bounds(
    @binary.Binary::negative_zero(precision~),
    @binary.Binary::zero(precision~),
  )
  let zero = Interval::from_int(0, precision~)
  let one = Interval::from_int(1, precision~)
  assert_true(x.try_sin().unwrap().identical(zero))
  assert_true(x.try_cos().unwrap().identical(one))
  assert_true(x.try_tan().unwrap().identical(zero))
}

///|
// oracle: A
// source: over the prior {0}, the preimage contains exactly 0 when the target contains the value at 0, otherwise it is empty. sin(0) = tan(0) = 0 and cos(0) = 1.
// shares: Interval::from_int builds input points; Interval::identical and is_empty check the results
test "trig reverse: a singleton zero prior needs no range reduction" {
  let prior = Interval::from_int(0, precision=@binary.binary_precision_max)
  let zero = Interval::from_int(0, precision=53)
  let one = Interval::from_int(1, precision=53)
  assert_true(zero.sin_rev(x=prior).identical(prior))
  assert_true(one.sin_rev(x=prior).is_empty())
  assert_true(one.cos_rev(x=prior).identical(prior))
  assert_true(zero.cos_rev(x=prior).is_empty())
  assert_true(zero.tan_rev(x=prior).identical(prior))
  assert_true(one.tan_rev(x=prior).is_empty())
}

///|
// oracle: A
// source: sin(0) = tan(0) = 0 and cos(0) = 1, with solutions repeated arbitrarily far along each half line. Their hull in the given half line is the entire half line.
// shares: Binary::zero, Binary::inf and Interval::from_bounds build the priors; Interval::identical checks the results
test "trig reverse: a zero end alone does not waive the work limit" {
  let precision = @binary.binary_precision_max
  let zero = @binary.Binary::zero(precision~)
  let lower = Interval::from_bounds(neg_inf(precision), zero)
  let upper = Interval::from_bounds(zero, pos_inf(precision))
  for prior in [lower, upper] {
    assert_true(
      Interval::from_int(0, precision=53).sin_rev(x=prior).identical(prior),
    )
    assert_true(
      Interval::from_int(1, precision=53).cos_rev(x=prior).identical(prior),
    )
    assert_true(
      Interval::from_int(0, precision=53).tan_rev(x=prior).identical(prior),
    )
  }
}

///|
// oracle: A
// source: the integer indices in [2a/pi, 2b/pi] run from ceil(2a/pi) through floor(2b/pi). For 0 < t < 1, 0 < 2t/pi < 1, and 1 < 4/pi < 2. The pairs below are written out by hand.
// shares: Binary::make and Interval::from_bounds build the operands; signed_coeff_from_int and signed_coeff_compare compare exact integers
test "trig: tiny ends on either side of zero and a distant opposite end" {
  let tiny = @binary.Binary::make(
    @binary.BinCoeff::one(),
    @binary.binary_value_e_min,
    53,
  )
  let half = @binary.Binary::from_double(0.5)
  let two = @binary.Binary::from_int(2)
  for
    row in [
      (tiny, half, 1, 0),
      (half.neg(), tiny.neg(), 0, -1),
      (tiny.neg(), tiny, 0, 0),
      (tiny, two, 1, 1),
      (two.neg(), tiny.neg(), -1, -1),
      (tiny.neg(), two, 0, 1),
      (two.neg(), tiny, -1, 0),
    ] {
    let (a, b, first, last) = row
    let (lo, hi) = trig_critical_indices(Interval::from_bounds(a, b))
    assert_eq(signed_coeff_compare(lo, signed_coeff_from_int(first)), 0)
    assert_eq(signed_coeff_compare(hi, signed_coeff_from_int(last)), 0)
  }
}

///|
// oracle: A
// source: for 0 < x <= 1/4, x/2 < sin(x) < x, x < tan(x) < 2x, and 1/2 < cos(x) < 1. The adjacent powers of two therefore give the outward one-bit bounds for [1/8, 1/4] and its reflection.
// shares: Binary::from_double and Interval::from_bounds build the input and expected bounds; Interval::identical compares them
test "trig: one-bit bounds on either side of zero" {
  let box = fn(a : Double, b : Double) {
    Interval::from_bounds(
      @binary.Binary::from_double(a),
      @binary.Binary::from_double(b),
      precision=1,
    )
  }
  let pos = box(0.125, 0.25)
  let neg = box(-0.25, -0.125)
  assert_true(pos.sin().identical(box(0.0625, 0.25)))
  assert_true(neg.sin().identical(box(-0.25, -0.0625)))
  assert_true(pos.cos().identical(box(0.5, 1.0)))
  assert_true(neg.cos().identical(box(0.5, 1.0)))
  assert_true(pos.tan().identical(box(0.125, 0.5)))
  assert_true(neg.tan().identical(box(-0.5, -0.125)))
}
