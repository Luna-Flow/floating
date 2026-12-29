///|
// oracle: A
// source: U = 10^36. With H = 4U+3 and L = (2U+5)/10, the two
// exact results are 42U/10+3.5 and 38U/10+2.5. At 37 digits the
// quantum is one, so ties to even give 42U/10+4 and 38U/10+2.
// shares: make and the public observers only. The saved BigInt values
// are independent of the five-limb coefficients shared by the copies.
test "short aligned sums preserve both inputs and their earlier copies" {
  let u = 1000000000000000000000000000000000000N
  let h = 4N * u + 3N
  let l = 2N * u + 5N
  let high = Decimal::make(h, 0, 37)
  let low = Decimal::make(l, -1, 37)
  let negative_high = high.neg()
  let low_copy = low.copy()
  let ctx = DecimalContext::new(precision=37)
  let (product, exact) = high.mul_ctx(Decimal::make(1N, 0, 37), ctx)
  assert_true(exact == DecimalFlags::new())
  for subtract in [false, true] {
    let (result, flags) = if subtract {
      high.sub_ctx(low, ctx)
    } else {
      high.add_ctx(low, ctx)
    }
    let expected = if subtract {
      38N * u / 10N + 2N
    } else {
      42N * u / 10N + 4N
    }
    assert_true(flags == { ..DecimalFlags::new(), inexact: true, })
    for
      (value, coefficient, exponent, negative) in [
        (high, h, 0, false),
        (negative_high, h, 0, true),
        (product, h, 0, false),
        (low, l, -1, false),
        (low_copy, l, -1, false),
        (result, expected, 0, false),
      ] {
      assert_true(value.is_finite())
      assert_eq(value.coefficient(), coefficient)
      assert_eq(value.exponent10(), exponent)
      assert_eq(value.is_sign_minus(), negative)
      assert_eq(value.precision(), 37)
    }
  }
}
