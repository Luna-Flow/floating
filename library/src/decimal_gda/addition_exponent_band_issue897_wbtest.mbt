///|
fn i897_flags(f : GdaFlags) -> String {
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
fn i897_op(sub : Bool, p : Int32, a : String, b : String) -> String {
  let ctx = gda_plain_working_context(p)
  let x = Decimal::from_string(a).unwrap()
  let y = Decimal::from_string(b).unwrap()
  let o = if sub { subtract(x, y, ctx) } else { add(x, y, ctx) }
  o.value().to_sci_string() + " " + i897_flags(o.raised())
}

///|
// oracle: A
// source: CPython `decimal` (libmpdec) with Context(prec=p, Emax=2147483646, Emin=-2147483645+p-1, ROUND_HALF_EVEN, clamp=0), the plain working context of `Decimal::add`, Etiny -2147483645. At precision 34 Emin is -2147483612, so 1.01E-2147483640 is subnormal and exact: Subnormal only (GDA 1.70 pp.11-12, 53). Flags: I Inexact, R Rounded, S Subnormal, U Underflow
// shares: Decimal::from_string, Decimal::to_sci_string, gda_plain_working_context
test "issue 897: addition near the smallest exponent does not wrap in Int32" {
  // public API, the issue's example
  let a = Decimal::from_string("1E-2147483640", precision=34).unwrap()
  let b = Decimal::from_string("1E-2147483642", precision=34).unwrap()
  assert_eq(a.add(b).to_sci_string(), "1.01E-2147483640")
  assert_eq(
    i897_op(false, 34, "1E-2147483640", "1E-2147483642"),
    "1.01E-2147483640 S",
  )
  assert_eq(
    i897_op(false, 34, "1E-2147483640", "-1E-2147483642"),
    "9.9E-2147483641 S",
  )
  assert_eq(
    i897_op(true, 34, "1E-2147483640", "1E-2147483642"),
    "9.9E-2147483641 S",
  )
  assert_eq(
    i897_op(false, 34, "1E-2147483000", "1E-2147483002"),
    "1.01E-2147483000 ",
  )
  assert_eq(
    i897_op(false, 3, "1E-2147483640", "1E-2147483642"),
    "1.01E-2147483640 ",
  )
  assert_eq(
    i897_op(false, 3, "123E-2147483640", "1E-2147483644"),
    "1.23E-2147483638 IR",
  )
  assert_eq(
    i897_op(false, 3, "123E-2147483640", "5E-2147483643"),
    "1.23E-2147483638 IR",
  )
  assert_eq(
    i897_op(false, 2, "15E-2147483640", "1E-2147483642"),
    "1.5E-2147483639 IR",
  )
}
