///|
// oracle: A
// source: exact integer products by hand. 250 and 251 times 5*10^17 give 12.5 and 12.55 units of 10^19. (10^17+1)*(10^17+3) is 10^34+4*10^17+3, so its low 18 digits alone make the result inexact. (10^n-1)*(10^n+1) gives 2n nines and rounds up to a power of ten. Powers of ten and multiplication by zero or one give the remaining literals.
// shares: dec_coeff_from_decimal_digits_repr reads the operands and DecCoeff::to_string reads the output. The expected digits, flags and coefficients use no library operation.
test "product rounding keeps the exact digit count and the low half" {
  let rows : Array[
    (String, String, Int32, Bool, DecCoeffRounding, String, Int32, Bool),
  ] = [
    ("250", "500000000000000000", 2, false, HalfEven, "12", 21, true),
    ("251", "500000000000000000", 2, false, HalfEven, "13", 21, true),
    (
      "100000000000000001",
      "100000000000000003",
      16,
      true,
      Floor,
      "1000000000000001",
      35,
      true,
    ),
    (
      "100000000000000001",
      "100000000000000003",
      16,
      true,
      Ceiling,
      "1000000000000000",
      35,
      true,
    ),
    (
      "100000000000000001",
      "100000000000000003",
      16,
      false,
      ZeroFiveUp,
      "1000000000000001",
      35,
      true,
    ),
    (
      "200000000000000000",
      "500000000000000000",
      16,
      false,
      HalfEven,
      "1000000000000000",
      36,
      false,
    ),
    (
      "9999999999",
      "10000000001",
      18,
      false,
      HalfEven,
      "1000000000000000000",
      20,
      true,
    ),
    (
      "99999999999999999999",
      "100000000000000000001",
      34,
      false,
      HalfEven,
      "10000000000000000000000000000000000",
      40,
      true,
    ),
    (
      "100000000000000000000",
      "200000000000000000000",
      34,
      false,
      HalfEven,
      "2000000000000000000000000000000000",
      41,
      false,
    ),
    (
      "1",
      "100000000000000000001",
      16,
      false,
      HalfEven,
      "1000000000000000",
      21,
      true,
    ),
    (
      "1",
      "999999999999999999",
      16,
      false,
      HalfEven,
      "10000000000000000",
      18,
      true,
    ),
    ("0", "999999999999999999", 1, false, HalfEven, "0", 1, false),
  ]
  for row in rows {
    let (x, y, p, negative, mode, text, digits, inexact) = row
    let a = dec_coeff_from_decimal_digits_repr(x).unwrap()
    let b = dec_coeff_from_decimal_digits_repr(y).unwrap()
    for pair in [(a, b), (b, a)] {
      let result = dec_coeff_product_rounded(pair.0, pair.1, p, negative, mode)
      assert_eq(result.magnitude.to_string(), text)
      assert_eq(result.digits, digits)
      assert_eq(result.inexact, inexact)
      if result.magnitude is Small(word) {
        assert_true(word < 1000000000000000000UL)
      }
      assert_eq(a.to_string(), x)
      assert_eq(b.to_string(), y)
    }
  }
}
