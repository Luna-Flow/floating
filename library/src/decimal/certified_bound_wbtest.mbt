// The certified loops of `decimal` stop before the working precision would pass
// `binary_precision_max` (2^28 = 268,435,456 bits, the largest precision of an
// `Interval`), instead of aborting in `Interval::from_bounds` (#926). Reaching
// that precision with real arithmetic takes hours and gigabytes, so the loops
// run here with an `evaluate` that only records the working precision and
// reports that the enclosure is not decided.

///|
fn bound_stub_failure() -> @def.ArithmeticError {
  @def.ArithmeticError::certification_failure(
    @def.CertificationFailureDetail::new(
      "stub",
      @def.CertificationStage::EnclosurePropagation,
      @def.CertificationFailureReason::InvalidEnclosure,
      1,
      1,
      0,
    ),
  )
}

///|
/// Runs `run` and returns the working precisions it saw and the failure detail
/// as (work precision, refinements, is RefinementBudgetExhausted, is EnclosurePropagation).
fn bound_summary(
  seen : Array[Int32],
  result : Result[(Decimal, DecimalFlags), @def.ArithmeticError],
) -> (Array[Int32], Int32, Int32, Bool, Bool) {
  match result {
    Err(error) =>
      match error.certification_failure_detail() {
        Some(detail) =>
          (
            seen,
            detail.work_precision(),
            detail.refinements(),
            detail.reason() ==
            @def.CertificationFailureReason::RefinementBudgetExhausted,
            detail.stage() == @def.CertificationStage::EnclosurePropagation,
          )
        None => abort("not a certification failure")
      }
    Ok(_) => abort("decided")
  }
}

///|
// oracle: A
// source: the growth rule by hand with the bound 268,435,456: 119,304,647 + 59,652,323 = 178,956,970 and 178,956,970 + 89,478,485 = 268,435,455 (both steps fit); from 268,435,455 the next one, + 134,217,727, passes the bound, so 119,304,647 and 178,956,970 are attempted, two refinements are counted and the work stays 268,435,455; with Some(2) the count is used up as well, so the stage is that of the count (TargetRounding, the reason is the same); with Some(1) the loop stops after 119,304,647 at 178,956,970
// shares: decimal_certified_work_bits places the start (extra_bits); decimal_certified_unary_result is the code under test
test "decimal unary loop stops before the binary precision limit" {
  let ctx = DecimalContext::new(precision=34, e_max=999_999)
  let value = Decimal::from_int(1, precision=34)
  let start : Int32 = 119304647
  let extra = start - decimal_certified_work_bits(value, ctx).to_int()
  let run = fn(limit : Int32?) {
    let seen : Array[Int32] = []
    let result = decimal_certified_unary_result(
      value,
      ctx.with_refinement_limit(limit),
      "stub",
      fn(input) {
        seen.push(input.precision())
        Err(bound_stub_failure())
      },
      extra_bits=extra,
    )
    bound_summary(seen, result)
  }
  let expected = ([119304647, 178956970], 268435455, 2, true, true)
  assert_eq(run(Some(12)), expected)
  assert_eq(run(Some(100)), expected)
  assert_eq(run(None), expected)
  assert_eq(run(Some(2)), ([119304647, 178956970], 268435455, 2, true, false))
  assert_eq(run(Some(1)), ([119304647], 178956970, 1, true, false))
}

///|
// oracle: A
// source: the same hand rule as the unary loop (119,304,647 then 178,956,970, stop at 268,435,455 after two refinements); the binary loop builds the two enclosures at each working precision
// shares: decimal_certified_work_bits places the start; decimal_certified_binary_result is the code under test
test "decimal binary loop stops before the binary precision limit" {
  let ctx = DecimalContext::new(precision=34, e_max=999_999)
  let value = Decimal::from_int(1, precision=34)
  let start : Int32 = 119304647
  let guard_bits = start - decimal_certified_work_bits(value, ctx).to_int()
  let seen : Array[Int32] = []
  let result = decimal_certified_binary_result(
    value,
    value,
    ctx,
    "stub",
    fn(left, right) {
      if left.precision() != right.precision() {
        abort("different precisions")
      }
      seen.push(left.precision())
      Err(bound_stub_failure())
    },
    guard_bits~,
  )
  assert_eq(
    bound_summary(seen, result),
    ([119304647, 178956970], 268435455, 2, true, true),
  )
}

///|
// oracle: A
// source: the same hand rule (119,304,647, 178,956,970, stop at 268,435,455 after two refinements); the first working precision 268,435,457 is refused at once by the context limit before any step
// shares: decimal_certified_scaled_loop (the loop of the reciprocal and of the elementary functions with a scaled operand) is the code under test
test "decimal scaled loop stops before the binary precision limit" {
  let ctx = DecimalContext::new(precision=34, e_max=999_999)
  let run = fn(start : Int32, limit : Int32?) {
    let seen : Array[Int32] = []
    let result = decimal_certified_scaled_loop(
      start,
      0,
      ctx.with_refinement_limit(limit),
      "stub",
      fn(precision) {
        seen.push(precision)
        Err(bound_stub_failure())
      },
    )
    bound_summary(seen, result)
  }
  let expected = ([119304647, 178956970], 268435455, 2, true, true)
  assert_eq(run(119304647, Some(12)), expected)
  assert_eq(run(119304647, None), expected)
  // from the start 268,435,455 nothing is attempted: the next step passes the bound
  assert_eq(run(268435455, Some(12)), ([], 268435455, 0, true, true))
  assert_eq(run(268435455, None), ([], 268435455, 0, true, true))
  // above the bound the context limit refuses at once (RangeReduction, no step)
  match
    decimal_certified_scaled_loop(268435457, 0, ctx, "stub", fn(_) {
      abort("evaluated")
    }) {
    Err(error) => {
      let detail = error.certification_failure_detail().unwrap()
      assert_true(
        detail.reason() == @def.CertificationFailureReason::ResourceLimit,
      )
      assert_eq(detail.refinements(), 0)
    }
    Ok(_) => abort("decided")
  }
}

///|
// oracle: A
// source: the bound of `Interval` is `binary_precision_max` = 268,435,456 (the manual and `Interval::try_from_bounds`): a precision of 268,435,457 or 0 is refused, 268,435,456 is the largest accepted; the failure is the certification failure of stage EnclosurePropagation and reason RefinementBudgetExhausted (the reason #928 uses for a stop; chosen in one place, `certified_bound_failure`) that reports the requested precision (at least 1, the detail clamps it)
// shares: decimal_try_certified_ball is the code under test
test "decimal enclosure refuses a precision outside the Interval range" {
  let value = Decimal::from_int(1, precision=34)
  for precision in [268435457, 0, -1, 2147483647] {
    match decimal_try_certified_ball(value, precision) {
      Err(error) => {
        let detail = error.certification_failure_detail().unwrap()
        assert_true(
          detail.stage() == @def.CertificationStage::EnclosurePropagation,
        )
        assert_true(
          detail.reason() ==
          @def.CertificationFailureReason::RefinementBudgetExhausted,
        )
        assert_eq(detail.work_precision(), Int32::max(1, precision))
      }
      Ok(_) => abort("accepted")
    }
  }
  assert_eq(
    decimal_try_certified_ball(value, 268435456).unwrap().precision(),
    268435456,
  )
  assert_eq(decimal_try_certified_ball(value, 1).unwrap().precision(), 1)
}

///|
// oracle: A
// source: the growth rule by hand in Int64 with the bound 268,435,456 (2^28): from 4,000,064 ten steps give 230,663,844 (each step adds max(32, w / 2): 6,000,096, 9,000,144, 13,500,216, 20,250,324, 30,375,486, 45,563,229, 68,344,843, 102,517,264, 153,775,896, 230,663,844), and from 230,663,844 the next one (+ 115,331,922 = 345,995,766) passes the bound, so the loop stops there for `None` (the cap is 1,024,016,384 bits, capped at 1,000,000,000) and for `Some(100)`; `Some(5)` is used up at 30,375,486 after five steps; from 180,000,000 the next step (270,000,000) passes the bound at once, so nothing is attempted and the work stays; from 2^28 - 1 the same, with no clamped extra step at 2^28
// shares: decimal_certified_budget, CertifiedRefinementBudget::available, next, precision, refinements and stopped_by_bound are the code under test
test "decimal budget states from 4,000,064, 180,000,000 and 2^28 - 1" {
  let ctx = DecimalContext::new(precision=34, e_max=999_999)
  let run = fn(start : Int32, limit : Int32?) {
    let mut budget = decimal_certified_budget(
      start,
      ctx.with_refinement_limit(limit),
    )
    while budget.available() {
      budget = budget.next()
    }
    (budget.precision(), budget.refinements(), budget.stopped_by_bound())
  }
  assert_eq(run(4000064, None), (230663844, 10, true))
  assert_eq(run(4000064, Some(100)), (230663844, 10, true))
  assert_eq(run(4000064, Some(5)), (30375486, 5, false))
  assert_eq(run(180000000, None), (180000000, 0, true))
  assert_eq(run(180000000, Some(100)), (180000000, 0, true))
  assert_eq(run(268435455, None), (268435455, 0, true))
  assert_eq(run(268435455, Some(12)), (268435455, 0, true))
}

///|
// oracle: A
// source: by hand: a first working precision of 199,315,771 bits (value 1 at 60,000,000 digits: 60,000,000 * 3.321929 + 31 in integer arithmetic) is at most the bound 268,435,456, so the start is not refused, and its next precision (+ 99,657,885 = 298,973,656) passes the bound, so nothing is attempted (the stub is never called): the loop returns the certification failure of stage EnclosurePropagation, reason RefinementBudgetExhausted, work precision 199,315,771 after 0 refinements; the plain `exp_ctx` maps every `Err` of `try_exp_ctx` to `not_computed_result`, NaN with not_computed. The loop runs with a stub (a real `exp` at that precision is not run, so that reverting the fix fails fast)
// shares: decimal_certified_unary_result is the code under test; not_computed_result is the mapping of the plain form; decimal_certified_work_bits places the start
test "decimal loop that starts at the bound stops with the failure and the plain form maps it to NaN" {
  let ctx = DecimalContext::new(precision=34, e_max=999_999)
  let value = Decimal::from_int(1, precision=34)
  let start : Int32 = 199315771
  let extra = start - decimal_certified_work_bits(value, ctx).to_int()
  let seen : Array[Int32] = []
  let result = decimal_certified_unary_result(
    value,
    ctx,
    "stub",
    fn(input) {
      seen.push(input.precision())
      Err(bound_stub_failure())
    },
    extra_bits=extra,
  )
  assert_eq(bound_summary(seen, result), ([], 199315771, 0, true, true))
  let (nan, flags) = not_computed_result(ctx)
  assert_true(nan.is_nan())
  assert_true(flags.not_computed)
}
