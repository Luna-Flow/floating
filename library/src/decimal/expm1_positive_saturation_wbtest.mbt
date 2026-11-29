///|
// oracle: A
// source: CPython decimal: Context(prec=80).exp(x) - 1 rounded to 9 digits with Context(prec=9).plus, for x = 100, 60, 54 and 2 (2.68811714E+43, 1.14200739E+26, 2.83075330E+23, 6.38905610); expm1 saturates to -1 only for negative arguments, so these positive arguments above and below the shortcut threshold 6 * precision = 54 must come back as the finite values
// shares: DecimalContext::new and Decimal::from_int (they build the operands), expm1_ctx is the code under test, to_string reads the results
test "Decimal expm1 of large positive arguments is not saturated" {
  let context = DecimalContext::new(precision=9, e_max=100)
  let rows = [
    (100, "2.68811714E+43"),
    (60, "1.14200739E+26"),
    (54, "2.83075330E+23"),
    (2, "6.38905610"),
  ]
  for row in rows {
    let (input, expected) = row
    let (value, flags) = Decimal::from_int(input).expm1_ctx(context)
    assert_eq(value.to_string(), expected)
    assert_true(flags.inexact)
  }
}
