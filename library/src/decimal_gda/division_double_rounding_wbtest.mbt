///|
/// 1/2222 = 0.00045004..., so one digit rounds to 0.0005. Rounding the guarded
/// quotient with the target mode made the discarded tail look like an exact
/// 50...0 tie, and the final HalfEven then rounded down to 0.0004.
// oracle: A
// source: Python decimal: 1/2222 at p1 is 0.0005 in HalfEven, HalfUp, HalfDown
//   The same quotient with both exponents shifted by 600000000 and clamp
//   enabled exercises the general division path.
// shares: Decimal::from_string and to_string (reading the inputs, printing the result)
test "gda divide rounds once near a manufactured midpoint" {
  let one = Decimal::from_string("1").unwrap()
  let divisor = Decimal::from_string("2222").unwrap()
  let none = GdaTrapSet::new()
  for
    mode in [
      GdaRoundingMode::HalfEven,
      GdaRoundingMode::HalfUp,
      GdaRoundingMode::HalfDown,
    ] {
    let ctx = GdaContext::new(precision=1, rounding=mode, traps=none)
    inspect(divide(one, divisor, ctx).value(), content="0.0005")
    let wide = GdaContext::new(precision=1, rounding=mode, clamp=true)
    let shifted = divide(
      Decimal::from_string("1E+600000000").unwrap(),
      Decimal::from_string("2222E+600000000").unwrap(),
      wide,
    )
    assert_eq(shifted.value().to_string(), "0.0005")
    assert_true(shifted.raised().inexact() && shifted.raised().rounded())
  }
}

///|
// oracle: A
// source: hand and Python decimal: 1/2=0.5, 1/4=0.25, 6/3=2, 1/8=0.125
// shares: Decimal::from_string and to_string (reading the inputs, printing the result)
test "gda divide stays exact when the quotient terminates" {
  let none = GdaTrapSet::new()
  let ctx = GdaContext::new(
    precision=9,
    rounding=GdaRoundingMode::HalfEven,
    traps=none,
  )
  let cases = [
    ("1", "2", "0.5"),
    ("1", "4", "0.25"),
    ("6", "3", "2"),
    ("1", "8", "0.125"),
  ]
  for row in cases {
    let (left, right, want) = row
    let a = Decimal::from_string(left).unwrap()
    let b = Decimal::from_string(right).unwrap()
    assert_eq(divide(a, b, ctx).value().to_string(), want)
  }
}

///|
// oracle: A
// source: 1.00 / 2 has ideal exponent -2. In 1 / 3 every digit after
//   the point is 3, so the first 34 digits are retained with a nonzero tail.
// shares: Decimal::from_string reads the operands, to_string prints the results
test "GDA divide distinguishes short exact quotients from repeating decimals" {
  let ctx = GdaContext::new(precision=34)
  let d = (s : String) => Decimal::from_string(s).unwrap()
  let exact = divide(d("1.00"), d("2"), ctx)
  assert_eq(exact.value().to_string(), "0.50")
  assert_true(exact.raised() == GdaFlags::new())
  let third = divide(d("1"), d("3"), ctx)
  assert_eq(third.value().to_string(), "0.3333333333333333333333333333333333")
  assert_true(third.raised().inexact() && third.raised().rounded())
}
