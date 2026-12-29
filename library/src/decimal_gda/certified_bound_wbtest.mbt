// The certified loops of `decimal_gda` stop before the working precision would
// pass `binary_precision_max` (2^28 = 268,435,456 bits, the largest precision of
// an `Interval`), instead of aborting in `Interval::from_bounds` (#926). Reaching
// that precision with real arithmetic takes hours and gigabytes: the loops run
// here with an `evaluate` that only records the working precision, or start
// above the bound, where nothing is computed.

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
/// (work precision, refinements, is RefinementBudgetExhausted, is EnclosurePropagation) of
/// the failure `result` holds.
fn bound_detail(
  result : Result[(Decimal, DecimalFlags), @def.ArithmeticError],
) -> (Int32, Int32, Bool, Bool) {
  match result {
    Err(error) =>
      match error.certification_failure_detail() {
        Some(detail) =>
          (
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
// source: by hand for precision 20,000,000 and the value 1: the context precision is above 64, so there is no fast first attempt and the first working precision is the conservative one, 4 * 20,000,000 + 64 = 80,000,064 (a fast attempt, and with it the restart of the budget, exists only for a precision of at most 64 digits, far below the bound). The growth rule gives 80,000,064 + 40,000,032 = 120,000,096 and 120,000,096 + 60,000,048 = 180,000,144 (both fit under 268,435,456); from 180,000,144 the next step, + 90,000,072 = 270,000,216, passes the bound. So 80,000,064 and 120,000,096 are attempted, two refinements are counted and the work stays 180,000,144
// shares: decimal_certified_unary_candidate_result is the code under test; DecimalContext::new and Decimal::from_int build the operands
test "decimal_gda unary loop stops before the binary precision limit" {
  let ctx = DecimalContext::new(precision=20_000_000)
  let value = Decimal::from_int(1, precision=34)
  let run = fn(limit : Int32?) {
    let seen : Array[Int32] = []
    let result = decimal_certified_unary_candidate_result(
      value,
      ctx.with_refinement_limit(limit),
      "stub",
      fn(input) {
        seen.push(input.precision())
        Err(bound_stub_failure())
      },
    )
    (seen, bound_detail(result))
  }
  let expected = ([80000064, 120000096], (180000144, 2, true, true))
  assert_eq(run(Some(12)), expected)
  assert_eq(run(None), expected)
  // with Some(2) the count is used up as well: the reason stays the count
  assert_eq(run(Some(2)), ([80000064, 120000096], (180000144, 2, true, false)))
}

///|
// oracle: A
// source: by hand for precision 80,530,637 and the value 1 (exponent range of the default context): the first working precision of exp is (10 * 80,530,637 + 2) / 3 + 12 + 4 = 268,435,473, 17 above the bound 268,435,456, so the loop attempts nothing and reports that precision after zero refinements (RefinementBudgetExhausted, EnclosurePropagation). Before the fix the loop built an `Interval` of that precision and aborted
// shares: decimal_certified_exp_result is the code under test; DecimalContext::new and Decimal::from_int build the operands
test "decimal_gda exp loop does not build an enclosure above the binary precision limit" {
  let ctx = DecimalContext::new(precision=80_530_637)
  let value = Decimal::from_int(1, precision=34)
  assert_eq(
    bound_detail(decimal_certified_exp_result(value, ctx)),
    (268435473, 0, true, true),
  )
  assert_eq(
    bound_detail(
      decimal_certified_exp_result(value, ctx.with_refinement_limit(None)),
    ),
    (268435473, 0, true, true),
  )
}

///|
fn bound_stub_candidate(
  base : Decimal,
  _exponent : Decimal,
  _precision : Int32,
) -> Decimal {
  base
}

///|
// oracle: A
// source: by hand for precision 70,000,000: the conservative working precision of power is 4 * 70,000,000 + 64 = 280,000,064, above the bound 268,435,456, so the loop attempts nothing and reports it after zero refinements (RefinementBudgetExhausted, EnclosurePropagation). The candidate is a stub (the real one is a 70,000,016 digit computation), so that reverting the fix fails fast with the abort of `Interval::from_bounds` and never hangs
// shares: decimal_certified_power_result is the code under test; DecimalContext::new and Decimal::from_int build the operands
test "decimal_gda power loop does not build an enclosure above the binary precision limit" {
  let ctx = DecimalContext::new(precision=70_000_000)
  let two = Decimal::from_int(2, precision=34)
  let half = Decimal::from_string("0.5", precision=34).unwrap()
  assert_eq(
    bound_detail(
      decimal_certified_power_result(
        two,
        half,
        ctx,
        candidate_of=bound_stub_candidate,
      ),
    ),
    (280000064, 0, true, true),
  )
  assert_eq(
    bound_detail(
      decimal_certified_power_result(
        two,
        half,
        ctx.with_refinement_limit(None),
        candidate_of=bound_stub_candidate,
      ),
    ),
    (280000064, 0, true, true),
  )
}

///|
// oracle: A
// source: the bound of `Interval` is `binary_precision_max` = 268,435,456: a precision of 268,435,457 is refused, 268,435,456 is the largest accepted; the failure is the certification failure of stage EnclosurePropagation and reason RefinementBudgetExhausted (chosen in one place, `certified_bound_failure`)
// shares: decimal_try_certified_ball is the code under test
test "decimal_gda enclosure refuses a precision outside the Interval range" {
  let value = Decimal::from_int(1, precision=34)
  for precision in [268435457, 0, 2147483647] {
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
}

///|
// oracle: A
// source: the growth rule by hand in Int64 with the bound 268,435,456 (2^28): the same values as the decimal budget test (4,000,064 gives 230,663,844 after ten steps, whose next step passes the bound; `Some(5)` is used up at 30,375,486; from 180,000,000 and from 2^28 - 1 nothing is attempted)
// shares: decimal_certified_budget, CertifiedRefinementBudget::available, next, precision, refinements and stopped_by_bound are the code under test
test "decimal_gda budget states from 4,000,064, 180,000,000 and 2^28 - 1" {
  let ctx = DecimalContext::new(precision=34)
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
  assert_eq(run(268435455, Some(12)), (268435455, 0, true))
}

///|
// oracle: A
// source: by hand for precision 80,530,637 and the value 1 (see the exp loop test): the loop attempts nothing and fails with the certification failure; the plain `exp_ctx` maps every `Err` of `try_exp_ctx` to the NaN of a failed certification, positive, with Invalid operation (GDA 1.70, page 52, insufficient storage). A public call with this context precision is refused earlier as a restricted context (more than 999,999 digits), so the loop result and the mapping are checked apart
// shares: decimal_certified_exp_result and decimal_certification_invalid are the code under test
test "decimal_gda plain forms map the bound stop to NaN with invalid_operation" {
  let ctx = DecimalContext::new(precision=80_530_637)
  let value = Decimal::from_int(1, precision=34)
  assert_true(decimal_certified_exp_result(value, ctx) is Err(_))
  let (result, flags) = decimal_certification_invalid(ctx)
  assert_true(result.is_nan())
  assert_true(!result.is_signed())
  assert_true(flags.invalid_operation)
}

///|
fn bound_wide_interval(input : @interval.Interval) -> @interval.Interval {
  let precision = input.precision()
  @interval.Interval::from_bounds(
    @binary.Binary::from_int(1, precision~),
    @binary.Binary::from_int(10, precision~),
    precision~,
  )
}

///|
/// Runs a gda loop with a stub that fails, or (`fail` false) returns an enclosure
/// too wide to decide anything at the fast first attempt and fails after it, and returns what it saw and the failure.
fn bound_restart_run(
  exp : Bool,
  fail : Bool,
  limit : Int32?,
) -> (Array[Int32], (Int32, Int32, Bool, Bool)) {
  let ctx = DecimalContext::new(precision=34).with_refinement_limit(limit)
  let value = Decimal::from_int(1, precision=34)
  let seen : Array[Int32] = []
  let stub = fn(input : @interval.Interval) {
    seen.push(input.precision())
    // the undecided enclosure only for the fast first attempt (below 200 bits):
    // the candidate of a wide enclosure at 100,000,000 bits would be a real computation
    if fail || input.precision() >= 200 {
      Err(bound_stub_failure())
    } else {
      Ok(bound_wide_interval(input))
    }
  }
  let result = if exp {
    decimal_certified_exp_result(value, ctx, evaluate=stub)
  } else {
    decimal_certified_unary_candidate_result(value, ctx, "stub", stub)
  }
  (seen, bound_detail(result))
}

///|
// oracle: A
// source: by hand for precision 34 and the value 1: the fast first precision is (10 * 34 + 2) / 3 + 12 = 126 for the unary loop and (10 * 34 + 2) / 3 + 12 + 4 = 130 for exp (integer arithmetic of the code, both below the conservative precision 4 * 34 + 64 = 200), so one fast attempt is made, its failure (or undecided enclosure) restarts the budget at 200, and the growth rule (+ max(32, w / 2)) gives 200, 300, 450, 675, ... up to 129,326,989 after 33 steps; from 129,326,989 the next step (+ 64,663,494 = 193,990,483) fits and is reached, from 193,990,483 the next one (+ 96,995,241 = 290,985,724) passes 268,435,456. So 35 precisions are seen (the fast one and 34 conservative ones: the last attempted is 129,326,989), the work stays 193,990,483 after 34 refinements counted from the restart, with the stage EnclosurePropagation; for `Some(100)` the bound stops it. With `None` the cap of the restart (8,000,000 bits, from the start 200) stops it first: 200, 300, ... 7,569,207 (27 precisions, the work 11,353,810 passes the cap), so 28 are seen, the stage is TargetRounding
// shares: decimal_certified_unary_candidate_result and decimal_certified_exp_result are the code under test (both restarts of each: the failing and the undecided fast attempt)
test "decimal_gda unary and exp loops restart under the bound after a fast attempt" {
  for exp in [false, true] {
    for fail in [true, false] {
      let (seen, detail) = bound_restart_run(exp, fail, Some(100))
      assert_eq(seen.length(), 35)
      assert_eq(seen[0], if exp { 130 } else { 126 })
      assert_eq(seen[1], 200)
      assert_eq(seen[2], 300)
      assert_eq(seen[3], 450)
      assert_eq(seen[34], 129326989)
      assert_eq(detail, (193990483, 34, true, true))
      // `None` is stopped by its own cap first (8,000,000 bits from the start 200):
      // 200, 300, ... 7,569,207 are attempted (27 of them), the work 11,353,810 passes the cap
      let (seen_none, detail_none) = bound_restart_run(exp, fail, None)
      assert_eq(seen_none.length(), 28)
      assert_eq(seen_none[27], 7569207)
      assert_eq(detail_none, (11353810, 27, true, false))
    }
  }
}
