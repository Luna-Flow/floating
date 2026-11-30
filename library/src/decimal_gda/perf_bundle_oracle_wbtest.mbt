///|
fn oracle_dec(text : String) -> Decimal {
  to_number(text, GdaContext::new(precision=400)).value()
}

///|
fn oracle_flags(outcome : GdaOutcome[Decimal]) -> String {
  let flags = outcome.raised()
  (if flags.inexact() { "I" } else { "" }) +
  (if flags.rounded() { "R" } else { "" }) +
  (if flags.subnormal() { "S" } else { "" }) +
  (if flags.underflow() { "U" } else { "" }) +
  (if flags.overflow() { "O" } else { "" }) +
  (if flags.clamped() { "C" } else { "" })
}

///|
fn oracle_check(
  outcome : GdaOutcome[Decimal],
  value : String,
  flags : String,
) -> Unit raise {
  assert_eq(outcome.value().to_string(), value)
  assert_eq(oracle_flags(outcome), flags)
}

///|
// oracle: A
// source: written out: an integer of at most `precision` digits is itself with exponent 0; 12345 at precision 3 rounds half even to 1.23E+4 (the dropped 45 is below a half); the Int32 minimum -2147483648 at precision 5 rounds to -2.1475E+9 (the dropped 83648 is above a half)
// shares: nothing
test "from_int of small and rounded integers, written out" {
  assert_eq(Decimal::from_int(0).to_string(), "0")
  assert_eq(Decimal::from_int(-7).to_string(), "-7")
  assert_eq(Decimal::from_int(2147483647).to_string(), "2147483647")
  assert_eq(Decimal::from_int(12345, precision=3).to_string(), "1.23E+4")
  assert_eq(
    Decimal::from_int(-2147483648, precision=5).to_string(),
    "-2.1475E+9",
  )
  let ctx = GdaContext::new(precision=7)
  assert_eq(
    compare(oracle_dec("1"), oracle_dec("2"), ctx).value().to_string(),
    "-1",
  )
  assert_eq(
    compare(oracle_dec("2.50"), oracle_dec("2.5"), ctx).value().to_string(),
    "0",
  )
  assert_eq(
    compare(oracle_dec("-1"), oracle_dec("-2"), ctx).value().to_string(),
    "1",
  )
}

///|
// oracle: A
// source: the GDA 1.70 shift, rotate and logical definitions on the digits of a coefficient of `precision` digits, written out by hand: precision 9: shift 34 by 8 is 400000000, rotate 34 by 8 is 400000003, shift 12345 by -2 is 123, rotate 12345 by -2 is 450000123, shift 123456789 by 3 is 456789000, rotate 123456789 by 1 is 234567891, and(1100, 1010) = 1000, or = 1110, xor = 110, invert(10) = 111111101; precision 20 (two limbs): shift 12345678901234567890 by -11 is 123456789, by 3 is 45678901234567890000, rotate by 3 is 45678901234567890123
// shares: to_number builds the operands
test "shift, rotate and logical operations, written out" {
  let nine = GdaContext::new(precision=9)
  oracle_check(shift(oracle_dec("34"), oracle_dec("8"), nine), "400000000", "")
  oracle_check(rotate(oracle_dec("34"), oracle_dec("8"), nine), "400000003", "")
  oracle_check(shift(oracle_dec("12345"), oracle_dec("-2"), nine), "123", "")
  oracle_check(
    rotate(oracle_dec("12345"), oracle_dec("-2"), nine),
    "450000123",
    "",
  )
  oracle_check(
    shift(oracle_dec("123456789"), oracle_dec("3"), nine),
    "456789000",
    "",
  )
  oracle_check(
    rotate(oracle_dec("123456789"), oracle_dec("1"), nine),
    "234567891",
    "",
  )
  oracle_check(
    logical_and(oracle_dec("1100"), oracle_dec("1010"), nine),
    "1000",
    "",
  )
  oracle_check(
    logical_or(oracle_dec("1100"), oracle_dec("1010"), nine),
    "1110",
    "",
  )
  oracle_check(
    logical_xor(oracle_dec("1100"), oracle_dec("1010"), nine),
    "110",
    "",
  )
  oracle_check(logical_invert(oracle_dec("10"), nine), "111111101", "")
  let twenty = GdaContext::new(precision=20)
  let big = oracle_dec("12345678901234567890")
  oracle_check(shift(big, oracle_dec("-11"), twenty), "123456789", "")
  oracle_check(shift(big, oracle_dec("3"), twenty), "45678901234567890000", "")
  oracle_check(rotate(big, oracle_dec("3"), twenty), "45678901234567890123", "")
}

///|
// oracle: A
// source: CPython decimal (libmpdec) with Emin -100, Emax 100, traps off: prec 3 half-even 5E+60 * 5E+60 = Infinity (Inexact Rounded Overflow; this library prints it as inf), the same rounded down 9.99E+100, -5E+60 * 5E+60 = -Infinity, 1E-60 * 1E-60 = 0E-102 (Inexact Rounded Subnormal Underflow Clamped), rounded up 1E-102 (no Clamped), -1E-60 * 1E-60 rounded to the floor -1E-102; prec 5 fma(9E+60, 9E+60, 1) = Infinity (Inexact Rounded Overflow)
// shares: nothing
test "multiply and fma that overflow or underflow before the product is formed" {
  let make = fn(precision : Int32, mode : GdaRoundingMode) {
    GdaContext::new(precision~, rounding=mode, e_min=-100, e_max=100)
  }
  let half = make(3, HalfEven)
  oracle_check(
    multiply(oracle_dec("5E+60"), oracle_dec("5E+60"), half),
    "inf",
    "IRO",
  )
  oracle_check(
    multiply(oracle_dec("5E+60"), oracle_dec("5E+60"), make(3, Down)),
    "9.99E+100",
    "IRO",
  )
  oracle_check(
    multiply(oracle_dec("-5E+60"), oracle_dec("5E+60"), half),
    "-inf",
    "IRO",
  )
  oracle_check(
    multiply(oracle_dec("1E-60"), oracle_dec("1E-60"), half),
    "0E-102",
    "IRSUC",
  )
  oracle_check(
    multiply(oracle_dec("1E-60"), oracle_dec("1E-60"), make(3, Up)),
    "1E-102",
    "IRSU",
  )
  oracle_check(
    multiply(oracle_dec("-1E-60"), oracle_dec("1E-60"), make(3, Floor)),
    "-1E-102",
    "IRSU",
  )
  oracle_check(
    fma(
      oracle_dec("9E+60"),
      oracle_dec("9E+60"),
      oracle_dec("1"),
      make(5, HalfEven),
    ),
    "inf",
    "IRO",
  )
}

///|
// oracle: A
// source: GDA 1.70 Appendix A (subset arithmetic) by hand: a positive exponent that fits the precision is reduced to 0 (1E+2 + 1E+2 is 200, extended arithmetic gives 2E+2); at precision 5 99999 + 1 is 1.0000E+5 (Rounded); an addend of one place below the last digit is rounded in: 1.23 + 0.004 is 1.23 (Inexact Rounded) at precision 3; the rows of issue 898: precision 1 round-down 1E+8 - 1E+6 is 0 and 1E+8 - 1E+7 is 0, precision 3 round-down 1.00E+8 - 1E+1 is 9.9E+7
// shares: nothing
test "subset sums and products, written out" {
  let subset = fn(precision : Int32, mode : GdaRoundingMode) {
    GdaContext::new(precision~, rounding=mode, extended=false)
  }
  let five = subset(5, HalfEven)
  oracle_check(add(oracle_dec("1E+2"), oracle_dec("1E+2"), five), "200", "")
  oracle_check(
    add(oracle_dec("99999"), oracle_dec("1"), five),
    "1.0000E+5",
    "R",
  )
  oracle_check(add(oracle_dec("12345"), oracle_dec("1"), five), "12346", "")
  oracle_check(
    multiply(oracle_dec("1E+2"), oracle_dec("3E+1"), five),
    "3000",
    "",
  )
  oracle_check(
    add(oracle_dec("1.23"), oracle_dec("0.004"), subset(3, HalfEven)),
    "1.23",
    "IR",
  )
  oracle_check(
    subtract(oracle_dec("1E+8"), oracle_dec("1E+6"), subset(1, Down)),
    "0",
    "IR",
  )
  oracle_check(
    subtract(oracle_dec("1.00E+8"), oracle_dec("1E+1"), subset(3, Down)),
    "9.9E+7",
    "IR",
  )
}

///|
// oracle: A
// source: by hand: the merge of an operation that completed with nothing raised adds an empty flag set, so the first outcome is returned as it is (1.23 + 0.004 at precision 3 raised Inexact and Rounded and still does after absorbing 1 + 2), and absorbing an outcome that raised Inexact adds Inexact to the flags raised and to the status of the next context
// shares: nothing
test "absorb of an outcome that raised nothing and of one that raised Inexact" {
  let ctx = GdaContext::new(precision=3)
  let first = add(oracle_dec("1.23"), oracle_dec("0.004"), ctx)
  let quiet = add(oracle_dec("1"), oracle_dec("2"), ctx)
  let merged = first.absorb(quiet)
  assert_eq(merged.value().to_string(), "1.23")
  assert_true(merged.raised().inexact() && merged.raised().rounded())
  let exact = add(oracle_dec("1"), oracle_dec("2"), ctx)
  let noisy = add(oracle_dec("1.23"), oracle_dec("0.004"), ctx)
  let merged2 = exact.absorb(noisy)
  assert_eq(merged2.value().to_string(), "3")
  assert_true(merged2.raised().inexact() && merged2.raised().rounded())
  assert_true(merged2.next_context().flags().inexact())
  assert_true(!merged.next_context().flags().overflow())
}
