///|
// oracle: A
// source: for x = 10 - 10^-32 we have 95 < x^2 < 100. At
//   precision one, rounding down gives 90 without overflow,
//   whereas the nearest result would require exponent two.
// shares: from_string and to_string handle decimal conversion.
//   pown and pow are the public operations under test.
test "decimal integer power below the overflow decade" {
  let x = Decimal::from_string("9.99999999999999999999999999999999").unwrap()
  let ctx = DecimalContext::new(precision=1, e_max=1)
  let i = { ..DecimalFlags::new(), inexact: true, }
  for mode in [DecimalRound::Down, Floor] {
    let c = ctx.with_round(mode)
    for result in [x.try_pown_ctx(2, c), x.try_pow_ctx(Decimal::from_int(2), c)] {
      let (z, f) = result.unwrap()
      assert_eq(z.to_string(), "9E+1")
      assert_true(f == i)
    }
  }
  let (z, f) = x.try_pown_ctx(2, ctx).unwrap()
  assert_true(z.is_infinite())
  assert_true(f == { ..i, overflow: true, })
}

///|
// oracle: A
// source: 0.99 < 1/(1+10^-2560) < 1 and 0.99 < (1-10^-2561)^2 < 1.
//   Both are tiny before rounding. With p = 1 they round to 1,
//   or to 0 at the least supported exponent when rounding down.
// shares: BigInt and make construct exact inputs. The expected results
//   do not use a working decimal power or reciprocal.
test "decimal integer power checks tininess even with a long tail" {
  let ctx = DecimalContext::new(precision=1, e_max=1)
  let i = { ..DecimalFlags::new(), inexact: true, underflow: true, }
  let above = Decimal::make(10N.pow(2560) + 1N, -2560, 2561)
  let below = Decimal::make(10N.pow(2561) - 1N, -2561, 2561)
  for (x, n) in [(above, -1), (below, 2)] {
    for
      (mode, want) in [
        (DecimalRound::HalfEven, "1"),
        (Ceiling, "1"),
        (Floor, "0"),
      ] {
      let (z, f) = x.try_pown_ctx(n, ctx.with_round(mode)).unwrap()
      assert_eq(z.to_string(), want)
      assert_true(f == i)
    }
  }
}

///|
// oracle: A
// source: 31622776601^2 < 10^21 < 31622776602^2. The additional
//   1e-32 in the bases changes neither inequality. The squares
//   straddle 1000. Dividing the bases by 100 puts the squares on
//   opposite sides of 0.1. Both pairs round to a common result.
// shares: make assigns the input exponents. The flags are determined
//   from integer inequalities, independently of the pown enclosure.
test "decimal integer power separates bounds straddling a range limit" {
  let ctx = DecimalContext::new(precision=1, e_max=2)
  let i = { ..DecimalFlags::new(), inexact: true, }
  for (m, o, u) in [(31622776601N, false, true), (31622776602N, true, false)] {
    let coeff = m * 10N.pow(23) + 1N
    let x = Decimal::make(coeff, -32, 34)
    let y = Decimal::make(coeff, -34, 34)
    let (z, f) = x.try_pown_ctx(2, ctx.with_round(Down)).unwrap()
    assert_eq(z.to_string(), "9E+2")
    assert_true(f == { ..i, overflow: o, })
    let (z, f) = y.try_pown_ctx(2, ctx).unwrap()
    assert_eq(z.to_string(), "0.1")
    assert_true(f == { ..i, underflow: u, })
  }
}

///|
// oracle: A
// source: (c^2 * 10^-1998002)^500.5 = c^1001 * 10^-1000000001.
//   3^1001 fits in 500 digits. 15^1001 has 1178 digits and ends in
//   75, so nearest-even at 1177 digits increments its odd quotient.
//   At p = 1178, e_max = 999998824 the coefficient exponent is
//   Etiny - 1, and the same tie lies below the normal range.
// shares: BigInt powers supply the exact integer oracle. The decimal
//   coefficient is read back directly. pow and powr are tested.
test "decimal rational powers retain coefficient exponents below minus a billion" {
  let y = Decimal::from_string("500.5").unwrap()
  let exact = DecimalFlags::new()
  let i = { ..exact, inexact: true, }
  let a = 3N.pow(1001)
  let b = 15N.pow(1001)
  assert_eq(b % 100N, 75N)
  for
    (c, p, emax, mode, v, e, g) in [
      (3N, 500, 999_999_999, DecimalRound::HalfEven, a, -1_000_000_001, exact),
      (3N, 500, 999_999_999, Ceiling, a, -1_000_000_001, exact),
      (15N, 1177, 999_998_825, HalfEven, b / 10N + 1N, -1_000_000_000, i),
      (15N, 1177, 999_998_825, Floor, b / 10N, -1_000_000_000, i),
      (
        15N,
        1178,
        999_998_824,
        HalfEven,
        b / 10N + 1N,
        -1_000_000_000,
        { ..i, underflow: true, },
      ),
    ] {
    let x = Decimal::make(c * c, -1_998_002, 34)
    let ctx = DecimalContext::new(precision=p, e_max=emax)
      .with_round(mode)
      .with_refinement_limit(Some(1))
    for result in [x.try_pow_ctx(y, ctx), x.try_powr_ctx(y, ctx)] {
      let (z, f) = result.unwrap()
      assert_eq(z.coefficient_repr().to_bigint(), v)
      assert_eq(z.exponent10(), e)
      assert_true(f == g)
    }
  }
}

///|
// oracle: A
// source: (90e-5)^1.5 = (3e-2)^3 = 27e-6. The preferred exponent
//   is floor(-5 * 1.5) = -8, capped by Etiny = -7. For the long
//   case the preferred exponent is -1000000502, below Etiny.
//   3^1001 has 478 digits. Adding 17 zeros reaches Etiny and fits.
// shares: make constructs exact inputs and BigInt supplies the
//   powers of three. The decimal power kernel is the code under test.
test "decimal exact rational powers retain the nearest available subnormal cohort" {
  for
    (scale, t, p, emax, c, q) in [
      (-5, "1.5", 5, 4, 270N, -7),
      (
        -1_998_003,
        "500.5",
        500,
        999_999_520,
        3N.pow(1001) * 10N.pow(17),
        -1_000_000_018,
      ),
    ] {
    let x = Decimal::make(90N, scale, 2)
    let y = Decimal::from_string(t).unwrap()
    let ctx = DecimalContext::new(precision=p, e_max=emax)
    for result in [x.try_pow_ctx(y, ctx), x.try_powr_ctx(y, ctx)] {
      let (z, f) = result.unwrap()
      assert_eq(z.coefficient_repr().to_bigint(), c)
      assert_eq(z.exponent10(), q)
      assert_true(f == DecimalFlags::new())
    }
  }
}

///|
// oracle: A
// source: 2^2 = 4 and 2^-3 = 0.125 are exact and fit the
//   requested format. No auxiliary digits are needed to round them.
// shares: from_int constructs 2. The test exercises try_pown_ctx
//   and checks the short coefficients without formatting large numbers.
test "decimal integer powers do not require guard digits for exact results" {
  let ctx = DecimalContext::new(precision=999_999_999, e_max=999_999_999).with_elementary_precision_limit(
    None,
  )
  let two = Decimal::from_int(2)
  for (n, c, q) in [(2, 4N, 0), (-3, 125N, -3)] {
    let (z, f) = two.try_pown_ctx(n, ctx).unwrap()
    assert_eq(z.coefficient_repr().to_bigint(), c)
    assert_eq(z.exponent10(), q)
    assert_true(f == DecimalFlags::new())
  }
}

///|
// oracle: A
// source: 3^-1 is nonterminating. The requested precision leaves no
//   room for guard digits in the working format. In contrast, 99^2147483648
//   exceeds 10^2147483648, which already overflows the target range.
// shares: from_int and from_string construct exact operands. Only
//   pow and pown in the extended-precision context are under test.
test "decimal integer powers distinguish a working limit from overflow" {
  let ctx = DecimalContext::new(precision=999_999_999, e_max=999_999_999).with_elementary_precision_limit(
    None,
  )
  let three = Decimal::from_int(3)
  match three.try_pown_ctx(-1, ctx) {
    Err(error) => assert_true(error.is_certification_failure())
    Ok(_) => abort("the reciprocal needs working digits")
  }
  let (_, g) = three.pown_ctx(-1, ctx)
  assert_true(g == { ..DecimalFlags::new(), not_computed: true, })
  let n = Decimal::from_string("2147483648").unwrap()
  let (v, f) = Decimal::from_int(99).try_pow_ctx(n, ctx).unwrap()
  assert_true(v.is_infinite() && !v.is_sign_minus())
  assert_true(f == { ..DecimalFlags::new(), overflow: true, inexact: true, })
}

///|
// oracle: A
// source: (-0.5)^(-65) = -2^65 = -36893488147419103232. At p=1,
//   Emax=18, the largest finite magnitude is 9E+18. Floor gives
//   negative infinity and Ceiling gives the largest negative magnitude
//   in range (IEEE 754-2019 4.3, 7.4).
// shares: from_string and to_string perform I/O. Only pown_ctx evaluates a power.
test "decimal power selects the target rounding mode on overflow" {
  let x = Decimal::from_string("-0.5").unwrap()
  let ctx = DecimalContext::new(precision=1, e_max=18)
  let flags = { ..DecimalFlags::new(), overflow: true, inexact: true, }
  for (mode, want) in [(DecimalRound::Floor, "-inf"), (Ceiling, "-9E+18")] {
    let (z, f) = x.pown_ctx(-65, ctx.with_round(mode))
    assert_eq(z.to_string(), want)
    assert_true(f == flags)
  }
}
