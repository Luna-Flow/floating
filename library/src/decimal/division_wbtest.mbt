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

///|
// oracle: B
// source: Precision zero means every digit for terminating quotients.
//   The written-out integer quotients, or a shift by a power of ten,
//   fit exactly. Preserve the available preferred exponent and all its
//   digits. Being below the working Emin alone cannot imply Underflow.
// shares: Decimal::from_string and DecimalContext::raw build inputs.
//   No operation on Decimal supplies expected numbers or flags.
// primitives: integer products 2*123=246, 8*125=1000 and powers of ten
test "raw terminating quotients keep all available digits and the preferred exponent" {
  let modes : Array[DecimalRound] = [
    HalfEven,
    HalfUp,
    HalfDown,
    Down,
    Ceiling,
    Floor,
    Up,
    ZeroFiveUp,
  ]
  for
    row in [
      ("123", "1", "123", 0),
      ("123", "10", "123", -1),
      ("123", "1.00", "123", 0),
      ("1.2300", "1", "12300", -4),
      ("1200", "10", "120", 0),
      ("123E-12", "1", "123", -12),
      ("12300E-12", "1E2", "12300", -14),
      ("246E-12", "2", "123", -12),
      ("1E-12", "8", "125", -15),
      (
        "123456789012345678901234567890123456789E-50", "1", "123456789012345678901234567890123456789",
        -50,
      ),
    ] {
    let (left, right, coefficient, exponent) = row
    let b = Decimal::from_string(right).unwrap()
    for minus in [false, true] {
      let text = if minus { "-" + left } else { left }
      let a = Decimal::from_string(text, precision=64).unwrap()
      for mode in modes {
        let ctx = DecimalContext::raw(0, -6, 6, round=mode)
        let (v, flags) = a.div_ctx(b, ctx)
        assert_true(v.is_finite() && v.is_sign_minus() == minus)
        assert_eq(v.coefficient().to_string(), coefficient)
        assert_eq(v.exponent10(), exponent)
        assert_eq(v.precision(), coefficient.length())
        assert_true(flags == DecimalFlags::new())
      }
    }
  }
}

///|
// oracle: B
// source: Let U=10^-2147483645 be the smallest stored positive unit.
//   Each magnitude in U is the rational n/d. At the storage floor the
//   integer quotient, remainder and parity decide a single rounding.
//   When Emin is the storage floor, only n<d is tiny. With Emin=-6 all
//   rows are tiny. Only an inexact tiny result raises Underflow.
//   The last two divisors exceed 10000, so the indicated bound d=10000
//   gives the same open interval (0,1/2), sign, flags and rounded unit.
// shares: Decimal::from_string and DecimalContext::raw build inputs.
//   No decimal operation supplies an expected value.
// primitives: integer division, remainder, comparison and parity
test "raw terminating division respects the storage floor and the original tininess limit" {
  let modes : Array[DecimalRound] = [
    HalfEven,
    HalfUp,
    HalfDown,
    Down,
    Ceiling,
    Floor,
    Up,
    ZeroFiveUp,
  ]
  for
    (n, divisor, d) in [
      (1, "2", 2),
      (3, "2", 2),
      (5, "2", 2),
      (11, "2", 2),
      (19, "2", 2),
      (4, "2", 2),
      (1, "4", 4),
      (3, "4", 4),
      (1, "10", 10),
      (5, "10", 10),
      (25, "10", 10),
      (95, "10", 10),
      (123, "10", 10),
      (10, "10", 10),
      (1, "1E4", 10000),
      (1, "2E4", 20000),
      (1230000, "1E4", 10000),
      (2460000, "2E4", 20000),
      (1, "1E+2147483646", 10000),
      (1, "2E+2147483645", 10000),
    ] {
    let b = Decimal::from_string(divisor).unwrap()
    let lo = n / d
    let r = n % d
    for minus in [false, true] {
      let sign = if minus { "-" } else { "" }
      let a = Decimal::from_string(sign + n.to_string() + "E-2147483645").unwrap()
      for (emin, emax) in [(-2147483645, 2147483646), (-6, 6)] {
        let expected = {
          ..DecimalFlags::new(),
          inexact: r != 0,
          underflow: r != 0 && (emin == -6 || n < d),
        }
        for mode in modes {
          let ctx = DecimalContext::raw(0, emin, emax, round=mode)
          let away = match mode {
            HalfEven => 2 * r > d || (2 * r == d && lo % 2 == 1)
            HalfUp => 2 * r >= d
            HalfDown => 2 * r > d
            Down => false
            Ceiling => !minus
            Floor => minus
            Up => true
            ZeroFiveUp => lo % 5 == 0
          }
          let digit = lo + (if r != 0 && away { 1 } else { 0 })
          let text = digit.to_string()
          let (v, flags) = a.div_ctx(b, ctx)
          assert_true(v.is_finite() && v.is_sign_minus() == minus)
          assert_eq(v.coefficient().to_string(), text)
          assert_eq(v.exponent10(), -2147483645)
          assert_true(v.precision() >= text.length())
          assert_true(flags == expected)
        }
      }
    }
  }
}

///|
// oracle: B
// source: A zero divided by a nonzero finite number has sign xor
//   and exponent Qa-Qb, clipped to the representable exponent range.
//   The two extreme differences exceed even a signed 32-bit word.
// shares: from_string constructs the operands. Inspect coefficient,
//   sign and quantum separately to distinguish the zero cohorts.
// primitives: signed integer subtraction and clipping
test "an exact zero quotient clips the preferred exponent to storage" {
  let work = DecimalContext::raw(0, -2147483645, 2147483646)
  for
    row in [
      ("-0E-2147483645", "1E+2147483646", true, -2147483645),
      ("-0E+2147483646", "-1E-2147483645", false, 2147483646),
      ("0E-2147483645", "-10", true, -2147483645),
      ("0E+2147483646", "0.1", false, 2147483646),
      ("-0.00", "-1.0", false, -1),
    ] {
    let (a, b, minus, exponent) = row
    let x = Decimal::from_string(a).unwrap()
    let y = Decimal::from_string(b).unwrap()
    let (result, flags) = x.div_ctx(y, work)
    assert_true(result.is_zero() && result.is_sign_minus() == minus)
    assert_eq(result.exponent10(), exponent)
    assert_true(flags == DecimalFlags::new())
  }
}
