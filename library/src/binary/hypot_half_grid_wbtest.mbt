///|
fn hypot_grid_number(c : UInt64, e : Int32, p : Int32) -> Binary {
  Binary::make_coeff(Coeff::from_uint64(c), e, p)
}

///|
fn hypot_grid_check(
  x : Binary,
  y : Binary,
  ctx : BinaryContext,
  want : Binary,
  before : Int32,
  after : Int32,
) -> Unit raise {
  for
    (rule, bits) in [
      (TininessDetection::BeforeRounding, before),
      (AfterRounding, after),
    ] {
    let context = ctx.with_tininess(rule)
    for (a, b) in [(x.neg(), y), (y, x.neg())] {
      guard a.try_hypot_ctx(b, context) is Ok((v, f)) else {
        fail("hypot did not certify an exact dyadic test case")
      }
      assert_identical(v, want)
      assert_eq(f.to_testfloat_bits(), bits)
      assert_false(f.not_computed())
    }
  }
}

///|
fn hypot_grid_modes() -> Array[BinaryRoundingMode] {
  [
    RoundTiesToEven,
    RoundTiesToAway,
    RoundTowardZero,
    RoundTowardNegative,
    RoundTowardPositive,
  ]
}

///|
// oracle: A
// source: at p=3 the midpoint 9/8 has square 5184/4096.
//   With (1,31/64), (71/64,1/16) and (71/64,1/4) the squared
//   norms in the same units are 5057, 5057 and 5297. The last
//   input crosses the midpoint. The 3-4-5 triangle is exact.
//   sqrt(49+1/4) is strictly between 7 and 7.5, while 8 is
//   beyond e_max=2 even with rounding toward zero.
// shares: make_coeff constructs exactly representable inputs and
//   answers. identical and the flag accessors check try_hypot_ctx.
test "hypot keeps long tails and distinguishes a midpoint from a tie" {
  let one = Binary::one(precision=3)
  let five = hypot_grid_number(5UL, -2, 3)
  let seven = hypot_grid_number(7UL, 0, 3)
  let inf = Binary::inf(precision=3)
  let zero = Binary::negative_zero()
  let mid = hypot_grid_number(9UL, -3, 4)
  let below = hypot_grid_number(71UL, -6, 7)
  let quarter = hypot_grid_number(1UL, -2, 3)
  for mode in hypot_grid_modes() {
    let ctx = BinaryContext::new(precision=3, e_max=2, rounding=mode)
    let up = mode == RoundTowardPositive
    let high = up || mode == RoundTiesToEven || mode == RoundTiesToAway
    let low_side = if up { five } else { one }
    let tie = if up || mode == RoundTiesToAway { five } else { one }
    let high_side = if high { five } else { one }
    hypot_grid_check(one, hypot_grid_number(31UL, -6, 5), ctx, low_side, 1, 1)
    hypot_grid_check(below, hypot_grid_number(1UL, -4, 3), ctx, low_side, 1, 1)
    hypot_grid_check(below, quarter, ctx, high_side, 1, 1)
    hypot_grid_check(mid, quarter, ctx, high_side, 1, 1)
    hypot_grid_check(mid, zero, ctx, tie, 1, 1)
    hypot_grid_check(one, hypot_grid_number(3UL, -2, 3), ctx, five, 0, 0)
    hypot_grid_check(seven, zero, ctx, seven, 0, 0)
    hypot_grid_check(Binary::zero(), zero, ctx, Binary::zero(precision=3), 0, 0)
    let edge = if up { inf } else { seven }
    let flags = if up { 5 } else { 1 }
    hypot_grid_check(
      seven,
      hypot_grid_number(1UL, -1, 3),
      ctx,
      edge,
      flags,
      flags,
    )
    let overflow = if high { inf } else { seven }
    for y in [zero, quarter] {
      hypot_grid_check(hypot_grid_number(1UL, 3, 3), y, ctx, overflow, 5, 5)
    }
  }
}

///|
// oracle: A
// source: sqrt(5)/4 lies between 1/2 and 3/4. At p=1 the nearest
//   unbounded result is 1/2 but the final result is 1. Similarly
//   sqrt(197)/32 lies between 7/16 and 15/32. At p=3 only rounding
//   up reaches 1/2 on the unbounded grid. A positive perturbation of
//   half a minimum subnormal breaks the tie. In the last case
//   1/4 < sqrt(257)/64 < 9/32, below the p=5 midpoint.
// shares: exact dyadic constructors and the flag accessors are used
//   by hypot_grid_check. Tininess is checked both before and after.
test "hypot distinguishes the two tininess rules on the subnormal grid" {
  for mode in hypot_grid_modes() {
    let up = mode == RoundTowardPositive
    let high = up || mode == RoundTiesToEven || mode == RoundTiesToAway
    let after = if up { 1 } else { 3 }
    let p1 = BinaryContext::new(precision=1, e_max=1, rounding=mode)
    let half = hypot_grid_number(1UL, -1, 3)
    let quarter = hypot_grid_number(1UL, -2, 3)
    let z = if high {
      Binary::one(precision=1)
    } else {
      Binary::zero(precision=1)
    }
    hypot_grid_check(half, quarter, p1, z, 3, after)
    let p3 = BinaryContext::new(precision=3, e_max=2, rounding=mode)
    let x = hypot_grid_number(7UL, -4, 3)
    let y = hypot_grid_number(1UL, -5, 3)
    let near = if high { half } else { hypot_grid_number(3UL, -3, 3) }
    hypot_grid_check(x, y, p3, near, 3, after)
    let tiny = hypot_grid_number(1UL, -7, 3)
    let tie = hypot_grid_number(1UL, -4, 3)
    let min_sub = hypot_grid_number(1UL, -3, 3)
    let zero = Binary::zero(precision=3)
    let exact_half = if up || mode == RoundTiesToAway { min_sub } else { zero }
    hypot_grid_check(tie, zero, p3, exact_half, 3, 3)
    hypot_grid_check(tie, tiny, p3, if high { min_sub } else { zero }, 3, 3)
    hypot_grid_check(y, tiny, p3, if up { min_sub } else { zero }, 3, 3)
    let p5 = BinaryContext::new(precision=5, e_max=1, rounding=mode)
    let short = if up {
      hypot_grid_number(5UL, -4, 5)
    } else {
      hypot_grid_number(1UL, -2, 5)
    }
    hypot_grid_check(quarter, hypot_grid_number(1UL, -6, 3), p5, short, 3, 3)
  }
}

///|
// oracle: A
// source: for x=1+2^-128 and y=2^-65 the displacement is positive
//   and below 2^-131. At p=129 the successor is 1+2^-127. At
//   p=3 the two bracketing values are 1 and 5/4. At p=130 with
//   x=1 and y=2^-66 the successor is 1+2^-129. The two extreme
//   exponents are separated by more than two billion bits.
// shares: shifts and addition construct the exact reference words
//   without the fused shift-and-add. No norm constructs the oracle.
test "hypot rounds across inline coefficient and exponent limits" {
  let one = Coeff::one()
  let offset = fn(n : Int32, p : Int32) {
    Binary::make_coeff(one.shift_left(n).add(one), -n, p)
  }
  let x = offset(128, 129)
  let y = hypot_grid_number(1UL, -65, 3)
  let large = hypot_grid_number(1UL, binary_value_e_max, 2)
  let small = hypot_grid_number(1UL, binary_value_e_min, 2)
  for mode in hypot_grid_modes() {
    let up = mode == RoundTowardPositive
    let ctx = fn(p : Int32) { BinaryContext::new(precision=p, rounding=mode) }
    let a = if up { offset(127, 129) } else { x }
    hypot_grid_check(x, y, ctx(129), a, 1, 1)
    let b = if up {
      hypot_grid_number(5UL, -2, 3)
    } else {
      Binary::one(precision=3)
    }
    hypot_grid_check(x, y, ctx(3), b, 1, 1)
    let c = if up { offset(129, 130) } else { Binary::one(precision=130) }
    hypot_grid_check(
      Binary::one(),
      hypot_grid_number(1UL, -66, 3),
      ctx(130),
      c,
      1,
      1,
    )
    let d = if up {
      hypot_grid_number(3UL, binary_value_e_max - 1, 2)
    } else {
      large
    }
    hypot_grid_check(large, small, ctx(2), d, 1, 1)
  }
}

///|
// oracle: A
// source: 0 < sqrt(1+2^(-2k))-1 < 2^(-2k-1). For p=2k-1
//   and p=2k-2 this is below the nearest midpoint 1+2^-p.
//   The destination precision is metadata on the exact anchor 1.
// shares: one and make_coeff construct single-bit coefficients.
//   identical and the flag accessors read the public result.
test "hypot certifies a half step at maximum precision" {
  for (p, k) in [(1_000_001, 500_001), (binary_precision_max, 134_217_729)] {
    let tiny = hypot_grid_number(1UL, -k, 2)
    let ctx = BinaryContext::new(precision=p)
    guard Binary::one().try_hypot_ctx(tiny, ctx) is Ok((v, f)) else {
      fail("hypot should decide the gap without alignment")
    }
    assert_true(v.identical(Binary::one(precision=p)))
    assert_eq(f.to_testfloat_bits(), 1)
    assert_false(f.not_computed())
  }
}

///|
// oracle: S
// source: the existing alignment limit is one million bits. With
//   p=1000002, 2U+1-T=-1000001 does not certify the open half step
//   and the exact sum would need a 1000002-bit shift.
// shares: one and make_coeff construct the operands. The error
//   accessors inspect the documented range-reduction failure.
test "hypot retains the alignment budget just outside the certificate" {
  let tiny = hypot_grid_number(1UL, -500_001, 2)
  let ctx = BinaryContext::new(precision=1_000_002)
  guard Binary::one().try_hypot_ctx(tiny, ctx) is Err(error) else {
    fail("uncertified gap bypassed the exact alignment budget")
  }
  guard error.certification_failure_detail() is Some(detail) else {
    fail("missing hypot certification detail")
  }
  assert_eq(detail.operation(), "hypot")
  assert_true(detail.stage() == @def.CertificationStage::RangeReduction)
  assert_true(
    detail.reason() ==
    @def.CertificationFailureReason::RefinementBudgetExhausted,
  )
  assert_eq(detail.target_precision(), 1_000_002)
  assert_eq(detail.work_precision(), 1_000_002)
}
