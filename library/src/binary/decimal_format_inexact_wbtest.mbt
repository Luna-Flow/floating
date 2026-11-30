// `to_decimal_string_ctx` and the `inexact` flag (#942): the flag is set
// exactly when the result differs from the infinitely precise one, whatever
// the digit count and whatever route the formatter takes.
//
// Clauses, quoted from the text of IEEE Std 754-2019 (pdftotext of the PDF):
//   [7.6]    "The inexact exception shall be signaled if the rounded result of
//            an operation is not exact"; the result of a conversion is exact
//            when it equals the infinitely precise one.
//   [5.12.2] a conversion to a decimal character sequence that has all the
//            digits of the value is exact, and "shall pad with trailing
//            zeros" past them.
// Oracle: Python `decimal` / integers. A binary value c * 2^e has the exact
// decimal expansion of c * 5^(-e) (or c * 2^e) shifted by 10^e; the result at
// `digits` digits is inexact iff that expansion, without trailing zeros, has
// more than `digits` digits. Number of digits: len(str(5**600000)) = 419383,
// len(str(5**1000)) = 699.

///|
fn inexact_ctx(mode : BinaryRoundingMode) -> BinaryContext {
  BinaryContext::new(precision=53, rounding=mode)
}

///|
let inexact_modes : Array[BinaryRoundingMode] = [
  BinaryRoundingMode::RoundTiesToEven,
  BinaryRoundingMode::RoundTiesToAway,
  BinaryRoundingMode::RoundTowardZero,
  BinaryRoundingMode::RoundTowardPositive,
  BinaryRoundingMode::RoundTowardNegative,
]

///|
/// `text` starts with `head`, ends with the exponent `tail`, and has only
/// zeros between the first `sig + 1` characters (`sig` digits and the point)
/// and the exponent.
fn inexact_zero_padded(
  text : String,
  head : String,
  sig : Int32,
  tail : String,
) -> Bool {
  if !text.has_prefix(head) || !text.has_suffix(tail) {
    return false
  }
  for i in (sig + 1)..<(text.length() - tail.length()) {
    if text[i] != '0' {
      return false
    }
  }
  true
}

///|
// oracle: A
// source: Python decimal: 1, 0.5, 3 and 2^-30 = 9.31322574615478515625E-10 have at most 21 digits, so they are exact at 314573, 314574, 400000 and 500000 digits in every direction: the digits then zeros (IEEE 754-2019 5.12.2), inexact clear (7.6); 2^-1000 has 699 digits
// shares: Binary::from_int, from_double and make_coeff build the operands; to_decimal_string_ctx is the code under test
test "to_decimal_string_ctx: exact values are exact at any digit count" {
  let rows : Array[(Binary, String, Int32, String)] = [
    (Binary::from_int(1), "1.0", 1, "e+0"),
    (Binary::from_double(0.5), "5.0", 1, "e-1"),
    (Binary::from_int(3), "3.0", 1, "e+0"),
    (
      Binary::from_double(0.0009765625 / 1024.0 / 1024.0),
      "9.31322574615478515625",
      21,
      "e-10",
    ),
    (Binary::make_coeff(Coeff::one(), -1000, 53), "9.3", 699, "e-302"),
  ]
  for r in rows {
    let (x, head, sig, tail) = r
    for d in [314573, 314574, 400000, 500000] {
      for m in inexact_modes {
        let (s, f) = x.to_decimal_string_ctx(d, inexact_ctx(m))
        assert_false(f.inexact())
        assert_eq(s.length(), d + 1 + tail.length())
        assert_true(inexact_zero_padded(s, head, sig, tail))
      }
    }
  }
}

///|
// oracle: A
// source: Python integers: 2^-600000 = 5^600000 * 10^-600000 and 5^600000 has 419383 digits (len(str(5**600000))), none of them a trailing zero (5^n is odd): exact at 419383 digits, inexact at 419382 and below, in every direction
// shares: make_coeff builds the operand; to_decimal_string_ctx is the code under test
test "to_decimal_string_ctx: a non-terminating cut is inexact, the exact length is not" {
  let x = Binary::make_coeff(Coeff::one(), -600000, 53)
  for m in inexact_modes {
    let (s, f) = x.to_decimal_string_ctx(419383, inexact_ctx(m))
    assert_false(f.inexact())
    assert_eq(s.length(), 419383 + 1 + 8)
    let (_, g) = x.to_decimal_string_ctx(419382, inexact_ctx(m))
    assert_true(g.inexact())
    let (_, h) = x.to_decimal_string_ctx(314574, inexact_ctx(m))
    assert_true(h.inexact())
  }
}

///|
// oracle: A
// source: Python integers: 1 with a 10^6-bit coefficient (2^999999 * 2^-999999) has the expansion "1", exact at any digit count; 1000 = 125 * 2^3 and 40 = 5 * 2^3 end in zeros that are not significant: 1000 is exact at 1 digit (1e+3) and 40 at 1 digit (4e+1); 1001 at 3 digits drops the digit 1 (inexact)
// shares: from_int and make_coeff build the operands; to_decimal_string_ctx is the code under test
test "to_decimal_string_ctx: a coefficient with trailing zero bits, and integers ending in zeros" {
  let one = Binary::make_coeff(
    Coeff::one().shift_left(999999),
    -999999,
    1000000,
  )
  for d in [3, 400000, 500000] {
    let (s, f) = one.to_decimal_string_ctx(
      d,
      inexact_ctx(BinaryRoundingMode::RoundTiesToEven),
    )
    assert_false(f.inexact())
    assert_eq(s.length(), d + 1 + 3)
    assert_true(inexact_zero_padded(s, "1.0", 1, "e+0"))
  }
  let rows : Array[(Int32, Int32, Int32, String, Bool)] = [
    (125, 3, 1, "1e+3", false),
    (125, 3, 2, "1.0e+3", false),
    (5, 3, 1, "4e+1", false),
    (5, 3, 2, "4.0e+1", false),
    (1001, 0, 3, "1.00e+3", true),
    (1001, 0, 4, "1.001e+3", false),
  ]
  for r in rows {
    let (c, e, d, text, inexact) = r
    let x = Binary::make_coeff(Coeff::from_uint64(c.to_uint64()), e, 53)
    let (s, f) = x.to_decimal_string_ctx(
      d,
      inexact_ctx(BinaryRoundingMode::RoundTiesToEven),
    )
    assert_eq(s, text)
    assert_eq(f.inexact(), inexact)
  }
}

///|
// oracle: A
// source: Python integers: 10^300000 = 5^300000 * 2^300000 exactly, an integer with 300000 trailing zeros, so its expansion without trailing zeros is "1": exact at 1 and 3 digits (1e+300000, 1.00e+300000), in every direction, although the width of the coefficient 5^300000 (696,578 bits) and of 10^300000 is above 2^20 bits
// shares: Coeff::pow_nat and make_coeff build the operand; to_decimal_string_ctx is the code under test
test "to_decimal_string_ctx: a wide integer ending in 300000 zeros is exact in one digit" {
  let c = Coeff::from_uint64(5UL).pow_nat(300000U)
  let x = Binary::make_coeff(c, 300000, 1000000)
  for m in inexact_modes {
    let (s, f) = x.to_decimal_string_ctx(1, inexact_ctx(m))
    assert_eq(s, "1e+300000")
    assert_false(f.inexact())
    let (s3, f3) = x.to_decimal_string_ctx(3, inexact_ctx(m))
    assert_eq(s3, "1.00e+300000")
    assert_false(f3.inexact())
  }
}
