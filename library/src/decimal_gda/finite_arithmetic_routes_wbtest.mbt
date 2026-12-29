///|
// oracle: A
// source: GDA addition uses the smaller exponent. Mixed signed zeros
//   sum to negative zero only under Floor. Adding 0.00 to 1.5 gives
//   1.50 exactly when all three digits fit.
// shares: Decimal parsing and public field access. Exercise the finite
//   fallback directly even if the public entry point takes a faster path.
test "finite add retains signed zero and the preferred exponent" {
  let a = Decimal::from_string("-0.00").unwrap()
  let b = Decimal::from_string("0.0").unwrap()
  let c = Decimal::from_string("1.5").unwrap()
  for mode in [DecimalRoundingMode::Floor, DecimalRoundingMode::HalfEven] {
    let ctx = DecimalContext::new(precision=3, decimal_rounding=mode)
    for (x, y) in [(a, b), (b, a), (a, c), (c, a)] {
      let (sum, flags) = add_finite_values_ctx(x, y, ctx)
      let both_zero = x.is_zero() && y.is_zero()
      assert_eq(sum.coefficient(), if both_zero { 0N } else { 150N })
      assert_eq(sum.exponent10(), -2)
      assert_eq(
        sum.is_signed(),
        both_zero && mode == DecimalRoundingMode::Floor,
      )
      assert_true(flags == DecimalFlags::new())
    }
  }
}

///|
// oracle: A
// source: 2222 times 4500 is 9999000. The exact ratio 1/2222 is
//   strictly above 0.00045, so a single HalfEven rounding at one digit
//   gives 0.0005. A guarded quotient of 4500 would create a false tie.
// shares: decimal integer input and field access only.
test "working division keeps a nonzero tail beyond the halfway digit" {
  let ctx = DecimalContext::new(
    precision=1,
    decimal_rounding=DecimalRoundingMode::HalfEven,
  )
  let rhs = Decimal::from_int(2222)
  for n in [-1, 1] {
    let (q, flags) = decimal_div_finite_work(Decimal::from_int(n), rhs, ctx)
    assert_eq(q.coefficient(), 5N)
    assert_eq(q.exponent10(), -4)
    assert_eq(q.is_signed(), n < 0)
    assert_true(flags.rounded && flags.inexact)
  }
}

///|
// oracle: A
// source: the exact alignment limit is 2000000000. The signed difference
//   of +/-1200000000 is +/-2400000000, which would wrap to a magnitude
//   of only 1894967296 in Int32. Test both signs without aligning operands.
// shares: Decimal::make sets the input exponent.
test "exact alignment tests a wide gap before padding" {
  let lo = Decimal::make(1N, -1200000000, 1)
  for
    (e, rejected) in [(800000000, false), (800000001, true), (1200000000, true)] {
    let hi = Decimal::make(1N, e, 1)
    assert_eq(exact_aligned_gap_too_large(lo, hi), rejected)
    assert_eq(exact_aligned_gap_too_large(hi, lo), rejected)
  }
}
