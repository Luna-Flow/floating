///|
/// At p = 3 and Emax = 99, the overflow boundary for nearest
/// rounding is the midpoint T between 999 * 10^97 and 1000 * 10^97.
/// T = 9995 * 10^96 is an integer below 2^333. Its odd part is
/// 1999 * 5^97, so a 104-bit outward lower bound is strictly below
/// T - 1. A 384-bit interval can represent the two neighbors exactly.
fn check_straddling_overflow_cell(candidate : Decimal) -> Unit raise {
  let ctx = DecimalContext::new(precision=3, e_min=-99, e_max=99)
  let mut t = 9995N
  for _ in 0..<96 {
    t = t * 10N
  }
  let lower = @binary.Binary::from_string((t - 1N).to_string(), precision=384).unwrap()
  let upper = @binary.Binary::from_string((t + 1N).to_string(), precision=384).unwrap()
  let enclosure = @interval.Interval::from_bounds(lower, upper, precision=384)
  assert_eq(enclosure.lower_bound().compare(lower), 0)
  assert_eq(enclosure.upper_bound().compare(upper), 0)
  let source = Decimal::from_int(1)
  assert_true(
    decimal_certified_half_even_candidate(enclosure, candidate, source, ctx, 72)
    is None,
  )
  let above = @binary.Binary::from_string("1e100", precision=384).unwrap()
  let decided = @interval.Interval::from_bounds(above, above, precision=384)
  guard decimal_certified_half_even_candidate(
      decided, candidate, source, ctx, 72,
    )
    is Some((value, flags)) else {
    fail("an interval wholly above the overflow boundary must decide")
  }
  assert_true(value.is_infinite() && flags.overflow && flags.inexact)
}

///|
// oracle: B
// source: the two neighboring integers of T = 9995 * 10^96
//   straddle the nearest overflow boundary. An infinite candidate
//   cannot decide an interval containing both.
// shares: binary parsing and interval construction for the input only.
// primitives: core BigInt multiplication, addition and decimal rendering.
test "infinite candidate declines an enclosure straddling overflow" {
  check_straddling_overflow_cell(Decimal::inf())
}

///|
// oracle: B
// source: at precision 3 and Emax 99, 10^100 rounds to overflow.
//   The candidate alone cannot certify the enclosure [T-1,T+1].
// shares: binary parsing and interval construction for the input only.
// primitives: core BigInt multiplication, addition and decimal rendering.
test "finite candidate rounded to overflow declines a straddling enclosure" {
  check_straddling_overflow_cell(Decimal::from_string("1e100").unwrap())
}
