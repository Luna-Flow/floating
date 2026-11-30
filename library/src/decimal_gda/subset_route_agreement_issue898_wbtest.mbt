///|
fn i898_run(
  op : String,
  p : Int32,
  mode : GdaRoundingMode,
  a : String,
  b : String,
) -> String {
  let ctx = GdaContext::new(
    precision=p,
    rounding=mode,
    e_min=-99,
    e_max=99,
    extended=false,
  )
  let x = Decimal::from_string(a).unwrap()
  let y = Decimal::from_string(b).unwrap()
  let o = if op == "sub" { subtract(x, y, ctx) } else { divide(x, y, ctx) }
  let f = o.raised()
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
  o.value().to_sci_string() + " " + s.to_string()
}

///|
// oracle: A
// source: expected values written by hand from GDA 1.70, page 56 (Appendix A, "Operation differences": the result of an addition is rounded to precision digits counting from the position of the most significant digit of the operands, the decision of #754: the text wins over decNumber). p=1, Down: 1E+8 - 1E+k for k < 8 is below 1E+8 and the result is rounded at the 1E+8 position, so 0. p=3, Down: 1.00E+8 - 1E+3 and - 1E+1 are rounded at the 1E+6 position (three digits from 1E+8): 99999000 and 99999990 give 9.9E+7. decNumber 3.68 (DECSUBSET=1) departs from the text in the rows 1E+6, 1E+5 (9E+7), 1E+3 and 1E+1 (9.99E+7); see the conformance page
// shares: Decimal::from_string, Decimal::to_sci_string
test "issue 898: subset addition counts the rounding from the most significant digit of the operands on every route" {
  let d = GdaRoundingMode::Down
  assert_eq(
    i898_run("sub", 1, d, "1E+8", "1E+7").split(" ").iter().next().unwrap(),
    "0",
  )
  assert_eq(
    i898_run("sub", 1, d, "1E+8", "1E+6").split(" ").iter().next().unwrap(),
    "0",
  )
  assert_eq(
    i898_run("sub", 1, d, "1E+8", "1E+5").split(" ").iter().next().unwrap(),
    "0",
  )
  assert_eq(
    i898_run("sub", 3, d, "1.00E+8", "1E+3").split(" ").iter().next().unwrap(),
    "9.9E+7",
  )
  assert_eq(
    i898_run("sub", 3, d, "1.00E+8", "1E+1").split(" ").iter().next().unwrap(),
    "9.9E+7",
  )
}

///|
// oracle: A
// source: decNumber 3.68 built with DECSUBSET=1 gives 0 for both quotients (the oracle of subset_underflow_literal_wbtest.mbt), and the text agrees: in the subset a subnormal result is an Underflow error (GDA 1.70 p.55) and results after errors are undefined (p.57); the library keeps 0 for it as decided in #647, #754 and #800. The extended context gives 1E-99 for both; the subset quotient is 0 whether the exact quotient (3E-251) is finite or not
// shares: Decimal::from_string, Decimal::to_sci_string
test "issue 898: subset division below Etiny is 0 for an exact and an inexact quotient" {
  let u = GdaRoundingMode::Up
  let r1 = i898_run("div", 1, u, "3E-250", "1E+1")
  let r2 = i898_run("div", 1, u, "3E-250", "7E+1")
  assert_eq(r1, "0 IRSU")
  assert_eq(r2, "0 IRSU")
}

///|
// Rows of the issue 754 decNumber matrix where decNumber 3.68 (DECSUBSET=1) rounds a power of ten minus
// a far smaller addend counting from the digit of the result and the library counts from the most
// significant digit of the operands, as page 56 says. Columns: op, precision, rounding, emax, emin,
// extended, a, b, held value, held flags, decNumber value, decNumber flags. Moved here from the matrix
// of issue 754.
let i898_deviations : String =
  #|add	9	down	999	-999	0	1.1E-999	-1	-0.99999999	Inexact,Rounded	-0.999999999	Inexact,Rounded
  #|subtract	3	ceiling	99	-99	0	123456789123	1E+99	-9.9E+98	Inexact,Lost_digits,Rounded	-9.99E+98	Inexact,Lost_digits,Rounded

///|
// oracle: A
// source: the held values (columns 9 and 10) written by hand from GDA 1.70, page 56 (the result is rounded counting from the position of the most significant digit of the operands): 1 - 1.1E-999 = 0.9999..., nine digits counting from the units position give the quantum 1E-8 and Down keeps 0.99999999; the first operand 123456789123 rounds up to 1.24E+11 (Ceiling rounds a positive value up), 1.24E+11 - 1E+99 is -9.99...876E+98 (nines down to the 1E+12 place, then 876), and three digits from the 1E+99 position give the quantum 1E+97; Ceiling (toward +infinity) rounds a negative value toward zero and keeps -9.9E+98; the decNumber values (columns 11 and 12) are the pinned 3.68 DECSUBSET=1 results of testdata/decimal_gda/deviations.tsv
// shares: Decimal::from_string and Decimal::to_sci_string (the printing of a Decimal), GdaFlags accessors, the table runner i754_run of the issue 754 test file
test "issue 898: rows where the library follows page 56 and decNumber 3.68 differs" {
  let (calls, bad) = i754_run(i898_deviations)
  assert_eq(bad, [])
  assert_eq(calls, 2)
}
