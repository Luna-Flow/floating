///|
// oracle: A
// source: written out and checked with Python decimal (CPython, libmpdec): 123456789012345678901234567890 / 7 at 6 digits is 1.76367E+28, inexact
// shares: Decimal::from_string, div_ctx and compare (the code under test)
test "bounded division rounds a long coefficient at context precision" {
  let dividend = Decimal::from_string(
    "123456789012345678901234567890",
    precision=64,
  ).unwrap()
  let divisor = Decimal::from_string("7", precision=64).unwrap()
  let ctx = DecimalContext::new(precision=6)
  let (value, flags) = dividend.div_ctx(divisor, ctx)
  assert_eq(value.compare(Decimal::from_string("1.76367E+28").unwrap()), 0)
  assert_true(flags.inexact)
}

///|
// oracle: A
// source: written out from the preferred exponent rule of IEEE 754-2019 5.4.1 and GDA (the exact quotient of 1.20 and 1 is 1.20: coefficient 120, exponent -2), not inexact
// shares: Decimal::from_string, one, div_ctx and the accessors (the code under test)
test "exact division preserves the preferred cohort" {
  let dividend = Decimal::from_string("1.20", precision=16).unwrap()
  let divisor = Decimal::one(precision=16)
  let (value, flags) = dividend.div_ctx(
    divisor,
    DecimalContext::new(precision=16),
  )
  assert_eq(value.coefficient().to_string(), "120")
  assert_eq(value.exponent10(), -2)
  assert_false(flags.inexact)
}

///|
// oracle: A
// source: written out: 1/8 = 0.125 exactly, a tie at two digits: half-even gives 0.12, half-up (ties to away) gives 0.13, both inexact (Python decimal agrees)
// shares: Decimal::from_string, div_ctx and compare (the code under test)
test "exact division honors decimal tie rounding" {
  let dividend = Decimal::from_string("1", precision=8).unwrap()
  let divisor = Decimal::from_string("8", precision=8).unwrap()
  let half_even = DecimalContext::new(precision=2)
  let half_up = DecimalContext::new(
    precision=2,
    rounding=DecimalRoundingMode::RoundTiesToAway,
  )
  let (even_value, even_flags) = dividend.div_ctx(divisor, half_even)
  let (up_value, up_flags) = dividend.div_ctx(divisor, half_up)
  assert_eq(even_value.compare(Decimal::from_string("0.12").unwrap()), 0)
  assert_eq(up_value.compare(Decimal::from_string("0.13").unwrap()), 0)
  assert_true(even_flags.inexact)
  assert_true(up_flags.inexact)
}

///|
// oracle: B
// source: The internal precision-zero nonterminating path uses one
//   significant digit. At the smallest stored exponent, the first two
//   magnitudes in grid units are 4/3 and 40001/30000. Both are strictly
//   between 1 and 3/2. Neither exact value is below Emin. At ordinary
//   exponents, 1/4 < 2/7 < 3/10 and 45/1000 < 1/22 < 5/100.
// shares: Decimal::from_string and DecimalContext::raw build inputs.
//   Route checks do not supply any expected value for div_ctx.
// primitives: integer cross-products and the one-digit nearest rule
test "a raw repeating quotient keeps its signed guard exponent wide" {
  let ctx = DecimalContext::raw(0, -2147483645, 2147483646)
  let expected = { ..DecimalFlags::new(), inexact: true, }
  for
    row in [
      ("4E-2147483645", "3", "1", -2147483645),
      ("40001E-2147483645", "3E4", "1", -2147483645),
      ("2", "7", "3", -1),
      ("1", "22", "5", -2),
    ] {
    let (left, right, digit, exponent) = row
    let b = Decimal::from_string(right).unwrap()
    for minus in [false, true] {
      let text = if minus { "-" + left } else { left }
      let a = Decimal::from_string(text).unwrap()
      assert_true(decimal_div_plain(a, b, ctx) is None)
      assert_true(division_beyond_exponent_range(a, b, ctx) is None)
      assert_true(exact_division_by_power_of_ten_result(a, b, ctx) is None)
      assert_true(exact_decimal_division_result(a, b, ctx) is None)
      assert_true(bounded_inexact_decimal_division_result(a, b, ctx) is None)
      let (v, flags) = a.div_ctx(b, ctx)
      assert_true(v.is_finite() && v.is_sign_minus() == minus)
      assert_eq(v.precision(), 1)
      assert_eq(v.exponent10(), exponent)
      assert_eq(v.coefficient().to_string(), digit)
      assert_true(flags == expected)
    }
  }
}

///|
// oracle: B
// source: A repeating quotient in a precision-zero working context
//   retains one digit. At 10^-12 / 3 with Emin=-6, the leading digit
//   is 3 at -13, far below the grid of a bounded one-digit context.
//   In units of the smallest stored positive number, 1/3 rounds to
//   zero, 2/3 to one, and 1/300 to zero under nearest-even. All three
//   lie below Emin before rounding. At the upper end 29/3 is above
//   9.5 and carries past the largest one-digit value.
// shares: The parser and raw context make inputs. Accessors inspect
//   the result. No library division supplies any expected answer.
// primitives: integer inequalities at 1/2 and 19/2
test "raw repeating quotients retain range flags and avoid tiny surrogates" {
  let work = DecimalContext::raw(0, -6, 6)
  let three = Decimal::from_string("3").unwrap()
  let tiny = { ..DecimalFlags::new(), inexact: true, underflow: true, }
  let (small, flags) = Decimal::from_string("1E-12")
    .unwrap()
    .div_ctx(three, work)
  assert_eq(small.coefficient().to_string(), "3")
  assert_eq(small.exponent10(), -13)
  assert_true(flags == tiny)
  let ctx = DecimalContext::raw(0, -2147483645, 2147483646)
  for minus in [false, true] {
    for row in [("1", "3", "0"), ("2", "3", "1"), ("1", "300", "0")] {
      let (a, b, digit) = row
      let x = Decimal::from_string(
        (if minus { "-" } else { "" }) + a + "E-2147483645",
      ).unwrap()
      let (y, flags) = x.div_ctx(Decimal::from_string(b).unwrap(), ctx)
      assert_true(y.is_finite() && y.is_sign_minus() == minus)
      assert_eq(y.coefficient().to_string(), digit)
      assert_eq(y.exponent10(), -2147483645)
      assert_true(flags == tiny)
    }
    let a = Decimal::from_string(
      if minus {
        "-29E+2147483645"
      } else {
        "29E+2147483645"
      },
    ).unwrap()
    let (large, flags) = a.div_ctx(Decimal::from_string("0.3").unwrap(), ctx)
    assert_true(large.is_infinite() && large.is_sign_minus() == minus)
    assert_true(
      flags == { ..DecimalFlags::new(), inexact: true, overflow: true, },
    )
  }
}
