// `to_decimal_string_ctx` (#938): the `Int64` work-precision and scale rules,
// and the exact digits of a value followed by padded zeros.
//
// Clauses, quoted from the text of IEEE Std 754-2019 (pdftotext of the PDF):
//   [5.12.2] "H shall be such that H >= M + 3 and it should be that H is
//            unbounded"; above H the conversion "shall pad with trailing
//            zeros". So no limit on `digits` is added, and a value that is
//            exact in fewer digits is printed with the zeros after them.
// Reference values are exact expansions of binary64 values from Python
// `decimal` (`Decimal(0.1)`, `Decimal(2) ** -30`, `Decimal(2) ** 100`).

///|
// oracle: A
// source: Int64 arithmetic written out by hand: 4 * 536870895 + 64 = 2147483644 fits in Int32; 4 * 536870896 + 64 = 2147483648 does not (wrapped it is -2147483648); 4 * 536870912 + 64 = 2147483712 and 4 * 536870913 + 64 = 2147483716 do not (wrapped -2147483584 and -2147483580); 2 * 1073741823 = 2147483646 fits and 2 * 1073741824 = 2147483648 does not; the scale -400 - 2147483647 + 1 = -2147484046 does not fit (wrapped it is 2147482900)
// shares: nothing
test "decimal work precision and scale: Int64 rules at the Int32 boundary" {
  assert_eq(binary_decimal_work_initial(1), 68)
  assert_eq(binary_decimal_work_initial(536870895), 2147483644)
  assert_eq(binary_decimal_work_initial(536870896), 2147483647)
  assert_eq(binary_decimal_work_initial(536870912), 2147483647)
  assert_eq(binary_decimal_work_initial(536870913), 2147483647)
  assert_eq(binary_decimal_work_initial(2147483647), 2147483647)
  assert_eq(binary_decimal_work_next(100), 200)
  assert_eq(binary_decimal_work_next(1073741823), 2147483646)
  assert_eq(binary_decimal_work_next(1073741824), 2147483647)
  assert_eq(binary_decimal_work_next(2147483647), 2147483647)
  assert_eq(binary_decimal_scale(5, 3), 3)
  assert_eq(binary_decimal_scale(-1, 100000), -100000)
  assert_eq(binary_decimal_scale(-400, 2147483647), -2147483647)
  assert_eq(binary_decimal_scale(2147483647, 1), 2147483647)
  assert_eq(binary_decimal_scale(2147483647, -2147483647), 2147483647)
}

///|
// oracle: A
// source: Python decimal: Decimal(0.1) = 0.1000000000000000055511151231257827021181583404541015625 (55 significant digits), so 55 digits are exact and 60 digits are those followed by five zeros (IEEE 754-2019 5.12.2); at 54 digits the dropped digit is exactly 5, a tie: round to nearest even keeps ...562, round toward positive gives ...563, both inexact
// shares: Binary::from_double builds the operand; to_decimal_string_ctx is the code under test
test "to_decimal_string_ctx: exact digits then zeros, and the digit count just below" {
  let tenth = Binary::from_double(0.1)
  let ctx = BinaryContext::new(precision=53)
  let (s60, f60) = tenth.to_decimal_string_ctx(60, ctx)
  assert_eq(
    s60, "1.00000000000000005551115123125782702118158340454101562500000e-1",
  )
  assert_false(f60.inexact())
  let (s55, f55) = tenth.to_decimal_string_ctx(55, ctx)
  assert_eq(s55, "1.000000000000000055511151231257827021181583404541015625e-1")
  assert_false(f55.inexact())
  let (s54, f54) = tenth.to_decimal_string_ctx(54, ctx)
  assert_eq(s54, "1.00000000000000005551115123125782702118158340454101562e-1")
  assert_true(f54.inexact())
  let up = BinaryContext::new(
    precision=53,
    rounding=BinaryRoundingMode::RoundTowardPositive,
  )
  let (u54, _) = tenth.to_decimal_string_ctx(54, up)
  assert_eq(u54, "1.00000000000000005551115123125782702118158340454101563e-1")
}

///|
// oracle: A
// source: Python decimal: Decimal(2) ** -30 = 9.31322574615478515625E-10 (21 digits), Decimal(2) ** 100 = 1267650600228229401496703205376 (31 digits), 10^22 and 2.5 are exact binary64 values; the zeros after the last digit are the padding of IEEE 754-2019 5.12.2; a digit count below the expansion rounds as before
// shares: Binary::from_double builds the operand; to_decimal_string_ctx is the code under test
test "to_decimal_string_ctx: negative and positive exponents, integers, signs" {
  let ctx = BinaryContext::new(precision=113)
  let cases : Array[(Binary, Int32, String, Bool)] = [
    (
      Binary::from_double(0.0009765625 / 1024.0 / 1024.0),
      25,
      "9.313225746154785156250000e-10",
      false,
    ),
    (
      Binary::from_double(0.0009765625 / 1024.0 / 1024.0).neg(),
      21,
      "-9.31322574615478515625e-10",
      false,
    ),
    (
      Binary::from_double(1267650600228229401496703205376.0),
      40,
      "1.267650600228229401496703205376000000000e+30",
      false,
    ),
    (
      Binary::from_double(1267650600228229401496703205376.0),
      5,
      "1.2677e+30",
      true,
    ),
    (Binary::from_double(1.0e22), 23, "1.0000000000000000000000e+22", false),
    (Binary::from_double(1.0e22), 5, "1.0000e+22", false),
    (Binary::from_double(2.5), 3, "2.50e+0", false),
    (Binary::from_double(2.5), 1, "2e+0", true),
    (Binary::from_double(-2.5), 6, "-2.50000e+0", false),
    (Binary::zero(), 3, "0.00e+0", false),
    (Binary::negative_zero(), 3, "-0.00e+0", false),
  ]
  for c in cases {
    let (x, d, expected, inexact) = c
    let (s, f) = x.to_decimal_string_ctx(d, ctx)
    assert_eq(s, expected)
    assert_eq(f.inexact(), inexact)
  }
}

///|
// oracle: A
// source: Python decimal: Decimal(0.1) has 55 digits, so 100000 digits are those followed by 99945 zeros; the text is "d." + 99999 digits + "e-1", 100004 characters
// shares: Binary::from_double builds the operand; to_decimal_string_ctx is the code under test
test "to_decimal_string_ctx: 100000 digits are the exact digits and zeros" {
  let (s, f) = Binary::from_double(0.1).to_decimal_string_ctx(
    100000,
    BinaryContext::new(precision=53),
  )
  assert_eq(s.length(), 100004)
  assert_false(f.inexact())
  let head = "1.000000000000000055511151231257827021181583404541015625"
  assert_eq(s[0:head.length()].to_owned(), head)
  let mut zeros = true
  for i in head.length()..<(s.length() - 3) {
    if s[i] != '0' {
      zeros = false
    }
  }
  assert_true(zeros)
  assert_eq(s[s.length() - 3:].to_owned(), "e-1")
}

///|
// oracle: A
// source: Python decimal: Decimal(0.1) = 0.1000000000000000055511151231257827021181583404541015625, Decimal(2) ** -30 = 9.31322574615478515625E-10, Decimal(2) ** 100 = 1267650600228229401496703205376; the digit string without trailing zeros and the decimal exponent of the first digit are read from those; `None` when `digits` is below the bound of the expansion length (rounding is then needed)
// shares: Binary::from_double builds the operand; binary_exact_decimal_digits is the code under test; the trailing zeros of the string (a coefficient that is not odd) are trimmed by the test
test "binary_exact_decimal_digits: digits and exponent, None below the bound" {
  let trim = fn(s : String) {
    let mut n = s.length()
    while n > 1 && s[n - 1] == '0' {
      n -= 1
    }
    s[0:n].to_owned()
  }
  let rows : Array[(Double, Int32, String, Int32)] = [
    (0.1, 60, "1000000000000000055511151231257827021181583404541015625", -1),
    (0.0009765625 / 1024.0 / 1024.0, 60, "931322574615478515625", -10),
    (
      1267650600228229401496703205376.0, 40, "1267650600228229401496703205376", 30,
    ),
  ]
  for r in rows {
    let (x, d, digits_text, exponent) = r
    match binary_exact_decimal_digits(Binary::from_double(x), d) {
      Some((text, e)) => {
        assert_eq(trim(text), digits_text)
        assert_eq(e, exponent)
      }
      None => fail("expected exact digits for \{x} at \{d} digits")
    }
  }
  for
    r in [
      (0.1, 20),
      (0.0009765625 / 1024.0 / 1024.0, 5),
      (1267650600228229401496703205376.0, 10),
    ] {
    let (x, d) = r
    assert_true(binary_exact_decimal_digits(Binary::from_double(x), d) is None)
  }
}
