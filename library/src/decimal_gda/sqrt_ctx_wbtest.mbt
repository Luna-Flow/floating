///|
// oracle: A
// source: hand-derived: sqrt(1.2E-19) = 3.46E-10, Etiny -10 at p2 emin -9 -> 3E-10 with Underflow Subnormal
//   Inexact Rounded; CPython agrees
// shares: Decimal::from_string and to_string (reading the inputs, printing the result)
test "GDA sqrt rounds directly at subnormal precision" {
  let ctx = GdaContext::try_new(precision=2, e_min=-9, e_max=9).unwrap()
  let operand = Decimal::from_string("1.2E-19", precision=2).unwrap()
  let outcome = sqrt(operand, ctx)
  let result = outcome.value()
  assert_eq(result.to_string(), "3E-10")
  let flags = outcome.raised()
  assert_true(flags.contains(GdaSignal::Underflow))
  assert_true(flags.contains(GdaSignal::Subnormal))
  assert_true(flags.contains(GdaSignal::Inexact))
  assert_true(flags.contains(GdaSignal::Rounded))
}

///|
// oracle: A
// source: hand-derived: sqrt(6.25) = 2.5 exact tie at p1 -> half-even 2 (not the configured HalfUp, which would
//   give 3); CPython at p1 HalfUp gives 2 with Inexact Rounded
// shares: Decimal::from_string and to_string (reading the inputs, printing the result)
test "GDA inexact sqrt always uses half-even" {
  let ctx = GdaContext::new(precision=1, rounding=GdaRoundingMode::HalfUp)
  let operand = Decimal::from_string("6.25", precision=3).unwrap()
  let outcome = sqrt(operand, ctx)
  assert_eq(outcome.value().to_string(), "2")
  assert_true(outcome.raised().contains(GdaSignal::Inexact))
  assert_true(outcome.raised().contains(GdaSignal::Rounded))
}

///|
// oracle: A
// source: CPython decimal.Context(prec=2, Emin=-9, Emax=9, traps=[]).sqrt.
//   Etiny is -10. The first root is 0.6 of the smallest subnormal.
//   The second is just above 10^-9, so rounding is inexact but normal.
// shares: Decimal::from_string reads the operands, to_string prints the results
test "GDA sqrt distinguishes Etiny minus one from a root at Emin" {
  let ctx = GdaContext::new(precision=2, e_min=-9, e_max=9)
  for row in [("3.6E-21", "1E-10", true), ("1.23456E-18", "1.1E-9", false)] {
    let (text, expected, tiny) = row
    let result = sqrt(Decimal::from_string(text).unwrap(), ctx)
    assert_eq(result.value().to_string(), expected)
    let flags = result.raised()
    assert_true(flags.inexact() && flags.rounded())
    assert_eq(flags.subnormal(), tiny)
    assert_eq(flags.underflow(), tiny)
    assert_false(flags.clamped())
  }
}

///|
// oracle: A
// source: CPython decimal.Context(prec=p, Emin=-9, Emax=9, traps=[]).sqrt.
//   An exact root retains floor(q/2). Although 50^2 < 2545 < 51^2,
//   its residues 49, 25, 10 and 4 modulo 64, 63, 65 and 11 all pass
//   the square tests. Its nonzero remainder must still trigger rounding.
// shares: Decimal::from_string reads the operands, to_string prints the results
test "GDA sqrt at short precisions checks exactness and the ideal exponent" {
  for
    row in [
      (2, "4", "2", true),
      (4, "10E-1", "1.0", true),
      (10, "4.0000", "2.00", true),
      (20, "2545", "50.447993022517754071", false),
    ] {
    let (precision, text, expected, exact) = row
    let ctx = GdaContext::new(precision~, e_min=-9, e_max=9)
    let outcome = sqrt(Decimal::from_string(text).unwrap(), ctx)
    assert_eq(outcome.value().to_string(), expected)
    if exact {
      assert_true(outcome.raised() == GdaFlags::new())
    } else {
      assert_true(outcome.raised().inexact() && outcome.raised().rounded())
    }
  }
}
