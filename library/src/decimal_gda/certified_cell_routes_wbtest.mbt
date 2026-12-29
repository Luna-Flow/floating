///|
// oracle: A
// source: rounding -1.24 away from zero with two digits gives -1.3.
//   The open cell containing the candidate lies between -1.3 and -1.2.
// shares: decimal parsing and value comparison only.
test "Up uses the side toward zero for a negative rounded power" {
  let ctx = DecimalContext::new(
    precision=2,
    decimal_rounding=DecimalRoundingMode::Up,
  )
  let d = (s : String) => Decimal::from_string(s).unwrap()
  guard decimal_power_rounding_cell(d("-1.24"), d("-1.3"), ctx)
    is Some((lo, hi)) else {
    fail("the adjacent finite values define a cell")
  }
  assert_eq(lo.compare(d("-1.3")), 0)
  assert_eq(hi.compare(d("-1.2")), 0)
}

///|
// oracle: A
// source: 2 < e < 3 gives 0 < exp(-1000) < 10^-300, since 2^10 > 10^3.
//   The deliberately loose enclosure [0, 1] is valid. Its midpoint 0.5
//   distinguishes the binary midpoint route from the required series
//   at the threshold without running a huge exact conversion.
// shares: binary interval construction, decimal parsing and comparison.
test "large exp inputs switch to the series at one thousand" {
  let ctx = DecimalContext::new(precision=16)
  let enclosure = @interval.Interval::from_bounds(
    @binary.Binary::zero(precision=104),
    @binary.Binary::from_string("1", precision=104).unwrap(),
    precision=104,
  )
  let candidate = decimal_exp_ball_candidate(
    Decimal::from_int(-1000),
    enclosure,
    ctx,
    80,
  )
  assert_true(
    candidate.is_finite() && !candidate.is_zero() && !candidate.is_signed(),
  )
  assert_true(candidate.compare(Decimal::from_string("1E-300").unwrap()) < 0)
}

///|
// oracle: A
// source: p=2 and Emin=-4 give Etiny=-5. The exact value 0.1^6
//   lies strictly between zero and the smallest positive subnormal.
//   Its upward cell has no finite lower logarithm, so the log check
//   must leave the result undecided. ln([0, 0]) has an empty domain.
// shares: decimal parsing and interval construction for the input.
test "a zero lower endpoint leaves logarithmic certification undecided" {
  let d = (s : String) => Decimal::from_string(s).unwrap()
  let candidate = d("1E-6")
  for mode in [DecimalRoundingMode::Up, DecimalRoundingMode::Ceiling] {
    let ctx = DecimalContext::new(
      precision=2,
      decimal_rounding=mode,
      e_min=-4,
      e_max=4,
    )
    guard decimal_power_rounding_cell(candidate, d("1E-5"), ctx)
      is Some((lo, hi)) else {
      fail("the subnormal cell must exist")
    }
    assert_true(lo.is_zero() && !lo.is_signed())
    assert_eq(hi.compare(d("1E-5")), 0)
    let lower = decimal_bounded_ball(lo, 104).unwrap()
    let upper = decimal_bounded_ball(hi, 104).unwrap()
    guard lower.try_ln() is Ok(lower_log) else {
      fail("zero has an empty interval logarithm")
    }
    guard upper.try_ln() is Ok(upper_log) else {
      fail("the positive endpoint has a logarithm")
    }
    assert_true(lower_log.is_empty() && !upper_log.is_empty())
    assert_true(
      decimal_certified_power_log_candidate(
        d("0.1"),
        d("6"),
        candidate,
        ctx,
        80,
      )
      is Ok(None),
    )
  }
}
