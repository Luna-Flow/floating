///|
fn i896_flags(f : GdaFlags) -> String {
  let s = StringBuilder()
  if f.inexact() {
    s.write_string("I")
  }
  if f.rounded() {
    s.write_string("R")
  }
  if f.subnormal() {
    s.write_string("S")
  }
  if f.underflow() {
    s.write_string("U")
  }
  if f.overflow() {
    s.write_string("O")
  }
  if f.clamped() {
    s.write_string("C")
  }
  s.to_string()
}

///|
fn i896_div(p : Int32, a : String, b : String) -> String {
  let ctx = gda_plain_working_context(p)
  let o = divide(
    Decimal::from_string(a).unwrap(),
    Decimal::from_string(b).unwrap(),
    ctx,
  )
  o.value().to_sci_string() + " " + i896_flags(o.raised())
}

///|
// oracle: A
// source: CPython `decimal` (libmpdec) with Context(prec=p, Emax=2147483646, Emin=-2147483645+p-1, ROUND_HALF_EVEN, clamp=0), the plain working context of `Decimal::div`, Etiny -2147483645. Flags: I Inexact, R Rounded, S Subnormal, U Underflow, O Overflow
// shares: Decimal::from_string, Decimal::to_sci_string, gda_plain_working_context
test "issue 896: division with a quotient exponent just inside the Int range" {
  // public API, operands of 10 digits (Decimal::div works at precision 10)
  assert_eq(
    (Decimal::from_string("1234567890E-2147483640").unwrap() /
    Decimal::from_string("1000000000E+0").unwrap()).to_sci_string(),
    "1.23457E-2147483640",
  )
  assert_eq(
    i896_div(10, "1234567890E-2147483640", "1000000000E+0"),
    "1.23457E-2147483640 IRSU",
  )
  assert_eq(i896_div(10, "1234567891E+1", "8E-2147483640"), "Infinity IRO")
  assert_eq(i896_div(10, "1234567890E+1", "7E-2147483640"), "Infinity IRO")
  assert_eq(
    i896_div(10, "1234567890E-2147483640", "3000000000E+0"),
    "4.1152E-2147483641 IRSU",
  )
  assert_eq(
    i896_div(10, "1234567890E-2147483640", "1000000000E-5"),
    "1.23456789E-2147483635 ",
  )
  // precision 2 (white-box context)
  assert_eq(i896_div(2, "1234567890E+1", "7E-2147483640"), "Infinity IRO")
  assert_eq(i896_div(2, "1234567891E+1", "8E-2147483640"), "Infinity IRO")
  assert_eq(
    i896_div(2, "1234567890E-2147483640", "1000000000E+0"),
    "1.2E-2147483640 IR",
  )
  assert_eq(i896_div(2, "12E-2147483640", "10E+0"), "1.2E-2147483640 ")
}
