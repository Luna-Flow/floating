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
    // Reject the first cell before either logarithm. Its successor
    // has two positive endpoints and remains eligible.
    assert_true(decimal_power_log_cell(candidate, d("1E-5"), ctx) is None)
    guard decimal_power_log_cell(d("1.5E-5"), d("2E-5"), ctx)
      is Some((next_lo, next_hi)) else {
      fail("the second positive subnormal has a logarithmic cell")
    }
    assert_eq(next_lo.compare(d("1E-5")), 0)
    assert_eq(next_hi.compare(d("2E-5")), 0)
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

///|
// oracle: B
// source: adjacent multiples of a quantum bound a uniform rounding
//   cell. At one tenth of that quantum its two midpoint coefficients
//   are five times the sums c+(c-1) and c+(c+1). Test both signs
//   and exact carries across coefficient representation boundaries.
// shares: Decimal::make for inputs and public field access for outputs.
// primitives: core BigInt addition, subtraction and multiplication.
test "nearest certification cells span exactly one uniform quantum" {
  let mut unit = 1N
  for p in 1..<=100 {
    if [1, 2, 16, 17, 18, 19, 34, 35, 36, 37, 100].contains(p) {
      for c in [unit + 1N, 10N * unit - 1N] {
        let inner = (c - 1N + c) * 5N
        let outer = (c + (c + 1N)) * 5N
        for q in [-200 - p + 1, -p, 200 - p] {
          for negative in [false, true] {
            let r = Decimal::make(if negative { -c } else { c }, q, p)
            for
              mode in [
                DecimalRoundingMode::HalfEven,
                DecimalRoundingMode::HalfUp,
                DecimalRoundingMode::HalfDown,
              ] {
              let ctx = DecimalContext::new(
                precision=p,
                decimal_rounding=mode,
                e_min=-200,
                e_max=200,
              )
              guard decimal_power_rounding_cell(r, r, ctx) is Some((lo, hi)) else {
                fail(
                  "both neighbors of the full-precision normal number are finite",
                )
              }
              assert_eq(lo.coefficient(), if negative { outer } else { inner })
              assert_eq(hi.coefficient(), if negative { inner } else { outer })
              for endpoint in [lo, hi] {
                assert_eq(endpoint.is_signed(), negative)
                assert_eq(endpoint.exponent10(), q - 1)
                assert_eq(endpoint.precision(), p + 1)
              }
            }
          }
        }
      }
    }
    unit = unit * 10N
  }
}

///|
// oracle: A
// source: at p=3, 1.00 lies between 0.999 and 1.01. The actual
//   neighbors of 1.2 are 1.19 and 1.21. At Emin=-2 the subnormal
//   spacing is 0.0001. The greatest finite number has no upper
//   finite neighbor. These cases require the general cell.
// shares: decimal parsing and comparison for exact rational constants.
test "nonuniform and shortened cells retain their actual neighbors" {
  let ctx = DecimalContext::new(precision=3, e_min=-2, e_max=2)
  let d = (s : String) => Decimal::from_string(s).unwrap()
  for
    (v, lower, upper) in [
      ("1.00", "0.9995", "1.005"),
      ("-1.00", "-1.005", "-0.9995"),
      ("1.2", "1.195", "1.205"),
      ("0.0001", "0.00005", "0.00015"),
      ("0.0100", "0.00995", "0.01005"),
    ] {
    let r = d(v)
    guard decimal_power_rounding_cell(r, r, ctx) is Some((lo, hi)) else {
      fail("a bounded cell must exist")
    }
    assert_eq(lo.compare(d(lower)), 0)
    assert_eq(hi.compare(d(upper)), 0)
  }
  let greatest = d("999")
  assert_true(decimal_power_rounding_cell(greatest, greatest, ctx) is None)
}
