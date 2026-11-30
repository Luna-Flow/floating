///|
// oracle: A
// source: written out by hand: 1/3 at scale 8 is 256/3 = 85.33.., so the enclosure is 85/256 to 86/256; -1/3 is -86/256 to -85/256
// shares: CertifiedDyadic::from_int and the numerator and scale accessors
test "certified dyadic division encloses positive and negative ratios" {
  let third = certified_dyadic_div(
    CertifiedDyadic::from_int(1),
    CertifiedDyadic::from_int(3),
    8,
  ).unwrap()
  assert_eq(third.lower().numerator(), 85N)
  assert_eq(third.upper().numerator(), 86N)
  assert_eq(third.lower().scale(), 8)
  let negative = certified_dyadic_div(
    CertifiedDyadic::from_int(-1),
    CertifiedDyadic::from_int(3),
    8,
  ).unwrap()
  assert_eq(negative.lower().numerator(), -86N)
  assert_eq(negative.upper().numerator(), -85N)
}

///|
// oracle: A
// source: hand derived and checked with CPython fractions (floor and ceil of numerator / denominator * 2^scale), rows listed as numerator (value, scale), denominator (value, scale), result scale: 1/-3 at 8 is -85.33 so -86 and -85; -1/-3 at 8 is 85 and 86; 5/-2 at 4 is exactly -40; -7/-4 at 2 is exactly 7; 2/-3 at 4 is -10.67 so -11 and -10; (3/2)/(-3/4) at 3 is exactly -16; (1/4)/(-3/2) at 4 is -2.67 so -3 and -2
// shares: CertifiedDyadic::new and the numerator accessors
test "certified dyadic division with negative denominators" {
  let rows : Array[((Int32, Int32), (Int32, Int32), Int32, Int32, Int32)] = [
    ((1, 0), (-3, 0), 8, -86, -85),
    ((-1, 0), (-3, 0), 8, 85, 86),
    ((5, 0), (-2, 0), 4, -40, -40),
    ((-7, 0), (-4, 0), 2, 7, 7),
    ((2, 0), (-3, 0), 4, -11, -10),
    ((3, 1), (-3, 2), 3, -16, -16),
    ((1, 2), (-3, 1), 4, -3, -2),
  ]
  for row in rows {
    let (n, d, scale, lower, upper) = row
    let result = certified_dyadic_div(
      CertifiedDyadic::new(BigInt::from_int(n.0), n.1),
      CertifiedDyadic::new(BigInt::from_int(d.0), d.1),
      scale,
    ).unwrap()
    assert_eq(result.lower().numerator(), BigInt::from_int(lower))
    assert_eq(result.upper().numerator(), BigInt::from_int(upper))
    assert_eq(result.lower().scale(), scale)
  }
}

///|
// oracle: A
// source: the contract of CertifiedInterval::new (lower bound above upper bound is an invalid enclosure, reported at the enclosure propagation stage), written as the two enum values
// shares: the failure detail accessors
test "certified interval rejects reversed bounds" {
  let result = CertifiedInterval::new(2, 1, fn(left, right) {
    left.compare(right)
  })
  match result {
    Ok(_) => assert_true(false)
    Err(error) =>
      match error.certification_failure_detail() {
        Some(detail) => {
          assert_true(
            detail.stage() == @def.CertificationStage::EnclosurePropagation,
          )
          assert_true(
            detail.reason() == @def.CertificationFailureReason::InvalidEnclosure,
          )
        }
        None => assert_true(false)
      }
  }
}

///|
// oracle: S
// source: the written growth rule of the certified refinement budget of this library (one half more per refinement: 64, 96, 144) and the failure detail fields that equal the literals passed in; a rule of this library, not of the standard
// shares: CertifiedRefinementBudget::new, next, precision and refinements and certified_failure are the code under test (with the tags @def.CertificationStage::TargetRounding and @def.CertificationFailureReason::RefinementBudgetExhausted); certification_failure_detail, operation, target_precision and work_precision read the failure
test "certified refinement budget grows and retains failure details" {
  let initial = CertifiedRefinementBudget::new(64)
  let next = initial.next()
  let third = next.next()
  assert_eq(initial.precision(), 64)
  assert_eq(next.precision(), 96)
  assert_eq(third.precision(), 144)
  assert_eq(third.refinements(), 2)
  let error = certified_failure(
    "probe",
    @def.CertificationStage::TargetRounding,
    @def.CertificationFailureReason::RefinementBudgetExhausted,
    53,
    third,
  )
  let detail = error.certification_failure_detail().unwrap()
  assert_eq(detail.operation(), "probe")
  assert_eq(detail.target_precision(), 53)
  assert_eq(detail.work_precision(), 144)
  assert_eq(detail.refinements(), 2)
}

///|
// oracle: A
// source: the documented growth rule (each step adds max(32, work / 2), at most Int32 max in total, no step past it) applied by hand in 64-bit arithmetic to the starts and limits of the table of issue #925; the rows (attempts, work after the last step, refinements) were computed with Python integers (`.tmp/plan-0.12/fix-925/model.py`), not with this library
// shares: CertifiedRefinementBudget::new, available, next, precision and refinements are the code under test
test "certified refinement budget stops before the working precision passes Int32" {
  let rows : Array[(Int32, Int32?, Int32, Int32, Int32)] = [
    // start, limit, attempts, work at the stop, refinements at the stop
    (1, Some(60), 44, 1593542133, 44),
    (32, Some(60), 43, 1590457587, 43),
    (53, Some(60), 43, 2096694810, 43),
    (117, Some(100), 41, 1927531113, 41),
    (1048576, Some(60), 18, 1549681956, 18),
    (16000000, Some(12), 12, 2075941405, 12),
    (16777216, Some(12), 11, 1451188224, 11),
    (268435456, Some(12), 5, 2038431744, 5),
    (1000000000, Some(12), 1, 1500000000, 1),
    (2147483647, Some(12), 0, 2147483647, 0),
    (1, None, 31, 8187988, 31),
  ]
  for row in rows {
    let (start, limit, attempts, work, refinements) = row
    let mut budget = CertifiedRefinementBudget::new(start, limit~)
    let mut count = 0
    let mut previous = 0
    while budget.available() {
      assert_true(budget.precision() > previous)
      previous = budget.precision()
      count += 1
      budget = budget.next()
    }
    assert_eq(count, attempts)
    assert_eq(budget.precision(), work)
    assert_eq(budget.refinements(), refinements)
    // no re-attempt at the same precision after the stop
    assert_eq(budget.next().available(), false)
    if work >= 1431655766 {
      // no representable successor: the work stays at its value
      assert_eq(budget.next().precision(), work)
    }
  }
}

///|
// oracle: A
// source: the growth rule by hand (117, 175, 262 and so on): the failure detail of an exhausted counted budget carries the representable work precision of the stop (1927531113 after 41 refinements from 117 under Some(100)), not the clamp to 1 of a wrapped value
// shares: CertifiedRefinementBudget, certified_failure and the detail accessors are the code under test
test "certified failure detail reports the true work precision at the Int32 stop" {
  let mut budget = CertifiedRefinementBudget::new(117, limit=Some(100))
  while budget.available() {
    budget = budget.next()
  }
  let error = certified_failure(
    "probe",
    @def.CertificationStage::TargetRounding,
    @def.CertificationFailureReason::RefinementBudgetExhausted,
    53,
    budget,
  )
  let detail = error.certification_failure_detail().unwrap()
  assert_eq(detail.work_precision(), 1927531113)
  assert_eq(detail.refinements(), 41)
}

///|
// oracle: A
// source: the growth rule by hand: 100 + 50 = 150, 150 + 75 = 225; a bound is a parameter of the rule
// shares: certified_next_work, certified_step_work and certified_refinement_continues are the code under test
test "certified step rule takes the bound as a parameter" {
  assert_eq(certified_next_work(100, bound=150), Some(150))
  assert_eq(certified_next_work(100, bound=149), None)
  assert_eq(certified_next_work(1, bound=33), Some(33))
  assert_eq(certified_next_work(2147483647), None)
  assert_eq(certified_next_work(1431655765), Some(2147483647))
  assert_eq(certified_next_work(1431655766), None)
  assert_eq(certified_step_work(100, bound=149), 100)
  assert_eq(certified_step_work(100, bound=150), 150)
  assert_eq(
    certified_refinement_continues(Some(5), 0, 100, 53, bound=150),
    true,
  )
  assert_eq(
    certified_refinement_continues(Some(5), 0, 100, 53, bound=149),
    false,
  )
  assert_eq(certified_refinement_continues(None, 0, 100, 53, bound=149), false)
  // the count limit is unchanged below the bound
  assert_eq(certified_refinement_continues(Some(3), 3, 100, 53), false)
  assert_eq(certified_refinement_continues(Some(0), 0, 100, 53), true)
  assert_eq(certified_refinement_continues(Some(0), 1, 100, 53), false)
}

///|
// oracle: A
// source: the growth rule by hand with the bound 150: 1, 33, 65, 97 are attempted; 145 is reached but not attempted (145 + max(32, 72) = 217 passes 150), so four steps are taken and the work stays 145
// shares: CertifiedRefinementBudget::new with `bound`, available, next, precision and refinements are the code under test
test "certified refinement budget keeps the bound it was created with" {
  let mut budget = CertifiedRefinementBudget::new(1, limit=Some(100), bound=150)
  let seen : Array[Int32] = []
  while budget.available() {
    seen.push(budget.precision())
    budget = budget.next()
  }
  assert_eq(seen, [1, 33, 65, 97])
  assert_eq(budget.precision(), 145)
  assert_eq(budget.refinements(), 4)
  assert_eq(budget.next().precision(), 145)
}

///|
// oracle: A
// source: the growth rule by hand with the bound 150: 1, 33, 65, 97 are attempted and the work stays 145 (145 + 72 passes 150). Counted Some(4) is used up at the same moment (the count wins: not stopped by the bound), Some(100) and None are stopped by the bound; Some(2) is used up at 65 while the bound is not reached
// shares: CertifiedRefinementBudget::new, next, available, refinements and stopped_by_bound are the code under test
test "certified refinement budget tells a stop by the bound from a used up count" {
  let run = fn(limit : Int32?) {
    let mut budget = CertifiedRefinementBudget::new(1, limit~, bound=150)
    while budget.available() {
      budget = budget.next()
    }
    (budget.precision(), budget.refinements(), budget.stopped_by_bound())
  }
  assert_eq(run(Some(100)), (145, 4, true))
  assert_eq(run(None), (145, 4, true))
  assert_eq(run(Some(4)), (145, 4, false))
  assert_eq(run(Some(2)), (65, 2, false))
}

///|
// oracle: A
// source: by hand: the cap of `None` from a start of 1,000,000,000 is min(256 * 1,000,000,000, 1,000,000,000) = 1,000,000,000, so the work equals the cap at the start; its next precision 1,500,000,000 passes the bound 1,200,000,000 and fits the default bound 2,147,483,647. At the cap the count-or-cap rule still allows a step (the work does not exceed the cap), so with the small bound the budget is stopped by the bound and not available, and with the default bound it is available and not stopped
// shares: CertifiedRefinementBudget::new, available and stopped_by_bound are the code under test
test "certified refinement budget at the unbounded cap is stopped by the bound, not by the cap" {
  let small = CertifiedRefinementBudget::new(
    1000000000,
    limit=None,
    bound=1200000000,
  )
  assert_eq(small.available(), false)
  assert_eq(small.stopped_by_bound(), true)
  let default_bound = CertifiedRefinementBudget::new(1000000000, limit=None)
  assert_eq(default_bound.available(), true)
  assert_eq(default_bound.stopped_by_bound(), false)
}
