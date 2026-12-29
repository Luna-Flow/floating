///|
// oracle: A
// source: GDA 1.70: 1/0 is Infinity with Division_by_zero; trap enabled leads to Trapped
// shares: Decimal::one and Decimal::zero (build the operands), GdaContext::new, GdaContext::basic_default, GdaRoundingMode::HalfUp and GdaSignal::DivisionByZero (build the contexts and name the signal), the variants GdaOutcome::Completed and GdaOutcome::Trapped (read the outcome), trap, flags, contains and is_infinite; divide is the code under test
test "GDA outcomes retain sticky status and defined trap results" {
  let operand = Decimal::one(precision=9)
  let divisor = Decimal::zero(precision=9)
  let disabled = divide(
    operand,
    divisor,
    GdaContext::new(
      precision=9,
      rounding=GdaRoundingMode::HalfUp,
      extended=false,
    ),
  )
  match disabled {
    GdaOutcome::Completed(value, context, raised) => {
      assert_true(value.is_infinite())
      assert_true(raised.contains(GdaSignal::DivisionByZero))
      assert_true(context.flags().contains(GdaSignal::DivisionByZero))
    }
    GdaOutcome::Trapped(_, _, _, _) =>
      fail("explicitly disabled traps must complete")
  }
  let trapped = divide(
    operand,
    divisor,
    GdaContext::basic_default().trap(GdaSignal::DivisionByZero),
  )
  match trapped {
    GdaOutcome::Trapped(signal, value, context, raised) => {
      assert_true(signal == GdaSignal::DivisionByZero)
      assert_true(value.is_infinite())
      assert_true(raised.contains(GdaSignal::DivisionByZero))
      assert_true(context.flags().contains(GdaSignal::DivisionByZero))
    }
    GdaOutcome::Completed(_, _, _) => fail("enabled trap must trap")
  }
}

///|
// oracle: A
// source: GDA 1.70 radix operation: result 10
// shares: GdaContext::basic_default (builds the context); radix is the code under test
test "GDA context exposes radix ten" {
  assert_eq(GdaContext::basic_default().radix(), 10)
}

///|
// oracle: S
// source: field pass-through of try_new; the expected values are those passed in
// shares: GdaTrapSet::new, with_signal, GdaSignal::Inexact, GdaRoundingMode::Floor and GdaFlags::new (build the inputs and the expected flags), precision, rounding, e_min, e_max, clamp, extended, flags and traps (read the context); GdaContext::try_new is the code under test
test "GDA try_new preserves validated context fields" {
  let traps = GdaTrapSet::new().with_signal(GdaSignal::Inexact)
  let context = GdaContext::try_new(
    precision=17,
    rounding=GdaRoundingMode::Floor,
    e_min=-34,
    e_max=34,
    clamp=true,
    extended=false,
    traps~,
  ).unwrap()
  assert_eq(context.precision(), 17)
  assert_true(context.rounding() == GdaRoundingMode::Floor)
  assert_eq(context.e_min(), -34)
  assert_eq(context.e_max(), 34)
  assert_true(context.clamp())
  assert_false(context.extended())
  assert_true(context.flags() == GdaFlags::new())
  assert_true(context.traps() == traps)
}

///|
// oracle: S
// source: field pass-through of the conversion; the expected values are those put into the context
// shares: ArithmeticContext::new (builds the input) and precision, e_min, e_max and clamp (read the context); DecimalContext::from_arithmetic_context is the code under test
test "GDA Decimal contextual conversion preserves exponent bounds and clamp" {
  let arithmetic = @lf_arith.ArithmeticContext::new(
    16,
    e_min=-383,
    e_max=384,
    clamp=true,
  )
  let context = DecimalContext::from_arithmetic_context(arithmetic).unwrap()
  assert_eq(context.precision(), 16)
  assert_eq(context.e_min(), -383)
  assert_eq(context.e_max(), 384)
  assert_true(context.clamp())
}

///|
// oracle: A
// source: hand: 2^10 = 1.024E+3 has adjusted exponent 3 > Emax 2
// shares: ArithmeticContext::new and Decimal::from_int (build the context and the operand), classify and FpClass::Infinity (read the result); pow_nat_checked is the code under test
test "GDA Decimal checked powers preserve arithmetic exponent bounds" {
  let context = @lf_arith.ArithmeticContext::new(7, e_min=-95, e_max=2)
  let result = @lf_arith.PowNatChecked::pow_nat_checked(
    Decimal::from_int(2, precision=7),
    10U,
    context,
  ).unwrap()
  assert_true(result.classify() == @lf_arith.FpClass::Infinity)
}

///|
// oracle: A
// source: hand: 1/0 flags DivisionByZero; 1+1 = 2; flags are sticky per spec
// shares: Decimal::to_string (printing the result)
test "GDA exact outcomes preserve sticky status without raising flags" {
  let sticky = divide(
    Decimal::one(precision=9),
    Decimal::zero(precision=9),
    GdaContext::new(),
  ).next_context()
  let outcome = add(
    Decimal::one(precision=9),
    Decimal::one(precision=9),
    sticky,
  )
  match outcome {
    GdaOutcome::Completed(value, context, raised) => {
      assert_eq(value.to_string(), "2")
      assert_true(context.flags().contains(GdaSignal::DivisionByZero))
      assert_true(raised == GdaFlags::new())
    }
    GdaOutcome::Trapped(_, _, _, _) => fail("exact addition must complete")
  }
}

///|
// oracle: A, S
// source: GDA 1.70 (Conditions, precedence): Subnormal, Inexact, Rounded and Clamped traps come after every other
//   condition; the order Invalid operation before Division by zero asserted here is the library's choice (S)
// shares: GdaFlags::new, GdaTrapSet::new, with_signal and the GdaSignal constants (build the raised flags, the traps and the expected signals); trapped_signal is the code under test
test "GDA trap selection preserves signal precedence" {
  let raised = {
    ..GdaFlags::new(),
    invalid_operation: true,
    division_by_zero: true,
    inexact: true,
  }
  let traps = GdaTrapSet::new()
    .with_signal(GdaSignal::Inexact)
    .with_signal(GdaSignal::DivisionByZero)
    .with_signal(GdaSignal::InvalidOperation)
  assert_true(
    trapped_signal(raised, traps) == Some(GdaSignal::InvalidOperation),
  )
  assert_true(
    trapped_signal({ ..raised, invalid_operation: false, }, traps) ==
    Some(GdaSignal::DivisionByZero),
  )
}

///|
// oracle: A
// source: GDA 1.70 default contexts: decimal32/64/128 precisions 7, 16, 34; hand: 1/0 raises DivisionByZero
// shares: Decimal::one and Decimal::zero (build the operands), GdaContext::decimal32, decimal64, decimal128 and basic_default (the presets), GdaSignal::DivisionByZero, trap, next_context, flags, traps, precision and contains (read the contexts); the presets and divide are the code under test
test "GDA cached presets do not share sticky status or traps" {
  let configured = GdaContext::basic_default().trap(GdaSignal::DivisionByZero)
  let outcome = divide(
    Decimal::one(precision=9),
    Decimal::zero(precision=9),
    configured,
  )
  assert_true(
    outcome.next_context().flags().contains(GdaSignal::DivisionByZero),
  )
  let fresh = GdaContext::basic_default()
  assert_true(!fresh.flags().contains(GdaSignal::DivisionByZero))
  assert_true(fresh.traps().contains(GdaSignal::DivisionByZero))
  assert_eq(GdaContext::decimal32().precision(), 7)
  assert_eq(GdaContext::decimal64().precision(), 16)
  assert_eq(GdaContext::decimal128().precision(), 34)
}

///|
// oracle: A
// source: GDA 1.70 Basic default context (precision 9, half-up, traps all but inexact/rounded/subnormal, lost
//   digits 0), checked in the spec text
// shares: GdaRoundingMode::HalfUp, GdaFlags::new and the GdaSignal constants (the expected values), extended, flags, precision, rounding, traps and contains (read the context); GdaContext::basic_default is the code under test
test "GDA basic context matches the 1.70 defaults" {
  let ctx = GdaContext::basic_default()
  assert_eq(ctx.precision(), 9)
  assert_true(ctx.rounding() == GdaRoundingMode::HalfUp)
  assert_true(!ctx.extended())
  assert_true(ctx.flags() == GdaFlags::new())
  let traps = ctx.traps()
  assert_true(traps.contains(GdaSignal::Clamped))
  assert_true(traps.contains(GdaSignal::DivisionByZero))
  assert_true(traps.contains(GdaSignal::InvalidOperation))
  assert_true(traps.contains(GdaSignal::Overflow))
  assert_true(traps.contains(GdaSignal::Underflow))
  assert_true(!traps.contains(GdaSignal::Inexact))
  assert_true(!traps.contains(GdaSignal::Rounded))
  assert_true(!traps.contains(GdaSignal::Subnormal))
  assert_true(!traps.contains(GdaSignal::LostDigits))
}

///|
// oracle: A
// source: GDA 1.70: a syntax error in a conversion is Invalid_operation
// shares: GdaContext::new (builds the context), GdaSignal::InvalidOperation (the expected signal), trap, flags, contains and is_qnan (read the outcome); conversion_syntax is the code under test
test "GDA invalid conditions signal InvalidOperation" {
  let outcome = to_number(
    "not-a-number",
    GdaContext::new().trap(GdaSignal::InvalidOperation),
  )
  match outcome {
    GdaOutcome::Trapped(signal, value, context, raised) => {
      assert_true(signal == GdaSignal::InvalidOperation)
      assert_true(value.is_qnan())
      assert_true(raised.conversion_syntax())
      assert_true(raised.contains(GdaSignal::InvalidOperation))
      assert_true(context.flags().conversion_syntax())
      assert_true(context.flags().contains(GdaSignal::InvalidOperation))
    }
    GdaOutcome::Completed(_, _, _) =>
      fail("ConversionSyntax must trigger the InvalidOperation trap")
  }
}

///|
// oracle: A
// source: hand: (-1)^odd and (-1)^even; exponent not rounded to precision 7
// shares: Decimal::to_string (printing the result)
test "GDA Decimal checked integer powers use the exact exponent" {
  // An exponent longer than the context precision must not be rounded
  // before use: rounding 12345679 to seven digits makes it even (#51).
  let context = @lf_arith.ArithmeticContext::new(7)
  let minus_one = Decimal::from_int(-1, precision=7)
  let int_power = fn(exponent : Int32) {
    @lf_arith.PowIntChecked::pow_int_checked(minus_one, exponent, context)
    .unwrap()
    .to_string()
  }
  let nat_power = fn(exponent : UInt32) {
    @lf_arith.PowNatChecked::pow_nat_checked(minus_one, exponent, context)
    .unwrap()
    .to_string()
  }
  assert_eq(int_power(12345679), "-1")
  assert_eq(int_power(-12345679), "-1")
  assert_eq(int_power(12345678), "1")
  assert_eq(int_power(2147483647), "-1")
  assert_eq(int_power(-2147483648), "1")
  assert_eq(nat_power(12345679U), "-1")
  assert_eq(nat_power(999999999U), "-1")
  assert_eq(nat_power(999999998U), "1")
}

///|
/// GDA 1.70, pages 51 and 52: Conversion syntax, Division impossible, Division
/// undefined and Invalid context each signal invalid-operation. The library
/// raises the specific condition (the decTest files name conditions, and
/// `Conversion_syntax` and `Invalid_context` come without the plain
/// `Invalid_operation`); the signal is read with `contains` and trapped with the
/// one trap-enabler of the signal.
// oracle: A
// source: GDA 1.70: Conversion syntax, Division undefined, Division impossible, Invalid context are Invalid
//   operation; inputs 0/0, 1E+10 // 1 at p5, precision 5,000,000 beyond the 999,999 limit
// shares: Decimal::from_string (reading the inputs)
test "the four conditions that signal invalid-operation are raised, read and trapped as InvalidOperation" {
  let plain = GdaContext::new(precision=5)
  let trapping = plain.trap(GdaSignal::InvalidOperation)
  let ten_to_ten = Decimal::from_string("1E+10").unwrap()
  let one = Decimal::from_int(1)
  let zero = Decimal::from_int(0)
  let cases : Array[(String, GdaOutcome[Decimal], GdaOutcome[Decimal], Bool)] = [
    // condition, untrapped outcome, trapped outcome, plain invalid_operation field
    (
      "conversion_syntax",
      to_number("abc", plain),
      to_number("abc", trapping),
      false,
    ),
    (
      "division_undefined",
      divide(zero, zero, plain),
      divide(zero, zero, trapping),
      true,
    ),
    (
      "division_impossible",
      divide_integer(ten_to_ten, one, plain),
      divide_integer(ten_to_ten, one, trapping),
      true,
    ),
    (
      "invalid_context",
      exp(one, GdaContext::new(precision=5_000_000)),
      exp(
        one,
        GdaContext::new(precision=5_000_000).trap(GdaSignal::InvalidOperation),
      ),
      false,
    ),
  ]
  for case in cases {
    let (name, untrapped, trapped, plain_field) = case
    let raised = untrapped.raised()
    let specific = match name {
      "conversion_syntax" => raised.conversion_syntax()
      "division_undefined" => raised.division_undefined()
      "division_impossible" => raised.division_impossible()
      _ => raised.invalid_context()
    }
    assert_true(specific)
    assert_true(raised.contains(GdaSignal::InvalidOperation))
    assert_eq(raised.invalid_operation(), plain_field)
    assert_true(
      untrapped.next_context().flags().contains(GdaSignal::InvalidOperation),
    )
    match trapped {
      Trapped(signal, _, _, _) =>
        assert_true(signal == GdaSignal::InvalidOperation)
      Completed(_, _, _) =>
        fail("\{name} must trigger the InvalidOperation trap")
    }
  }
}

///|
// oracle: A, S
// source: the nine signals of GDA 1.70 (Clamped, Division by zero, Inexact, Invalid operation, Lost digits,
//   Overflow, Rounded, Subnormal, Underflow) and the 9 x 9 truth table written out; the enable and disable round
//   trip is an identity (S)
// shares: GdaTrapSet::new, with_signal and the GdaSignal constants (build the trap sets), contains (reads them); with_signal is the code under test
test "a trap-enabler exists for each of the nine signals and nothing else traps" {
  let all : Array[GdaSignal] = [
    Clamped,
    DivisionByZero,
    Inexact,
    InvalidOperation,
    LostDigits,
    Overflow,
    Rounded,
    Subnormal,
    Underflow,
  ]
  for signal in all {
    let only = GdaTrapSet::new().with_signal(signal)
    for other in all {
      assert_eq(only.contains(other), other == signal)
    }
    assert_true(!only.with_signal(signal, enabled=false).contains(signal))
  }
}

///|
// oracle: A
// source: GDA 1.70 Precedence of exceptions: any other trap before Subnormal/Inexact/Rounded; 9.99E+9*10
//   overflows at Emax 9
// shares: Decimal::from_string (reading the inputs)
test "the first trapped signal follows the handler order" {
  let traps = GdaTrapSet::new()
    .with_signal(GdaSignal::Inexact)
    .with_signal(GdaSignal::Rounded)
    .with_signal(GdaSignal::Overflow)
  let context = GdaContext::new(precision=3, e_min=-9, e_max=9, traps~)
  // overflow raises Inexact and Rounded too: Overflow is the trapped signal
  match
    multiply(
      Decimal::from_string("9.99E+9").unwrap(),
      Decimal::from_int(10),
      context,
    ) {
    Trapped(signal, _, _, _) => assert_true(signal == GdaSignal::Overflow)
    Completed(_, _, _) => fail("overflow must trap")
  }
}

///|
// oracle: A
// source: 1 / 6 at two significant digits is 0.16 rounded down and
// 0.17 rounded up. Both discard a nonzero tail. GDA 1.70 accumulates
// conditions, tests traps only on new signals, and leaves 1 + 1 exact.
// shares: decimal constructors for the operands and to_string for output.
test "GDA context branches keep independent rounding, traps and sticky status" {
  let start = GdaContext::new(precision=2, rounding=Down).with_refinement_limit(
    Some(7),
  )
  let one = Decimal::one(precision=2)
  let six = Decimal::from_string("6").unwrap()
  let rounded = divide(one, six, start)
  assert_eq(rounded.value().to_string(), "0.16")
  let branch = rounded.next_context().with_rounding(Up).trap(Inexact)
  let trapped = divide(one, six, branch)
  assert_true(trapped is Trapped(Inexact, _, _, _))
  assert_eq(trapped.value().to_string(), "0.17")
  let exact = add(one, one, trapped.next_context())
  assert_true(exact is Completed(_, _, _))
  assert_eq(exact.value().to_string(), "2")
  assert_true(exact.raised() == GdaFlags::new())
  assert_true(exact.next_context().flags().inexact())
  assert_true(exact.next_context().flags().rounded())
  assert_true(rounded.next_context().rounding() == Down)
  assert_false(rounded.next_context().traps().inexact())
  assert_true(start.flags() == GdaFlags::new())
  assert_true(branch.clear_flags().traps().inexact())
  assert_false(branch.reset().traps().inexact())
  assert_true(branch.reset().flags() == GdaFlags::new())
  assert_eq(branch.reset().refinement_limit(), Some(7))
}

///|
// oracle: A
// source: value returns the payload of each variant verbatim, including
//   mutable reference identity. Reading a shared outcome leaves both its
//   context and its raised conditions available to the second reader.
// shares: direct construction of the outcome variants and payloads.
test "taking a GDA value preserves shared and temporary payloads" {
  let base = GdaContext::new(precision=16)
  let payload = [3, 7]
  let raised = gda_flags_rounded_inexact
  let next = gda_context_with_flags(base, raised)
  let shared : Array[GdaOutcome[Array[Int32]]] = [
    Completed(payload, next, raised),
    Trapped(Inexact, payload, next, raised),
  ]
  for outcome in shared {
    let left = outcome.value()
    left[0] += 1
    assert_true(physical_equal(outcome.value(), payload))
    assert_eq(outcome.value()[0], payload[0])
    assert_true(outcome.raised() == raised)
    assert_true(outcome.next_context().flags() == raised)
  }
  assert_eq(payload, [5, 7])
  let first = GdaOutcome::Completed([11, 13], next, raised).value()
  let second = GdaOutcome::Trapped(Inexact, [17, 19], next, raised).value()
  assert_eq(first, [11, 13])
  assert_eq(second, [17, 19])
  assert_true(base.flags() == GdaFlags::new())
}
