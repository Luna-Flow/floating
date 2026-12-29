///|
// oracle: A
// source: 2^-3 = 125E-3. Multiplying its exponent shift by three
//   places these results outside either end of the target range.
//   GDA 1.70, Overflow, Subnormal, Underflow and Clamped. Cross-checked
//   by one CPython decimal.Context.divide of the exact integer ratio.
// shares: Decimal::from_string reads inputs and to_string prints results
test "negative powers keep the exponent and sign through the reciprocal" {
  let rounded = { ..GdaFlags::new(), inexact: true, rounded: true, }
  let tiny = { ..rounded, underflow: true, subnormal: true, }
  let zero = { ..tiny, clamped: true, }
  let over = { ..rounded, overflow: true, }
  let rows : Array[(String, Int32, GdaRoundingMode, String, GdaFlags)] = [
    ("2E+999999999", -3, HalfEven, "0E-999999999", zero),
    ("-2E+999999999", -3, HalfEven, "-0E-999999999", zero),
    ("-2E+999999999", -3, Floor, "-1E-999999999", tiny),
    ("2E+999999999", -3, ZeroFiveUp, "1E-999999999", tiny),
    ("2E-999999999", -3, HalfEven, "inf", over),
    ("-2E-999999999", -3, HalfEven, "-inf", over),
    ("2E-999999999", -3, Down, "9E+999999999", over),
    ("-2E-999999999", -3, Ceiling, "-9E+999999999", over),
    // Non-terminating reciprocal of a stored operand outside Emax.
    ("3E+2147483646", -1, Ceiling, "1E-999999999", tiny),
  ]
  for row in rows {
    let (text, n, rounding, expected, flags) = row
    let x = Decimal::from_string(text).unwrap()
    let y = Decimal::from_int(n)
    let ctx = GdaContext::new(precision=1, rounding~)
    for out in [power(x, y, ctx), try_power(x, y, ctx).unwrap()] {
      assert_eq(out.value().to_string(), expected)
      assert_true(out.raised() == flags)
      assert_true(out.next_context().flags() == flags)
    }
  }
}

///|
// oracle: A
// source: 2^-3 = 125E-3 and 2^3 = 8. Exact exponents are
//   -3000000000 and +2999999997, outside the target range.
// shares: Decimal::from_string reads the operand
test "the exact power path rounds wide exponents without relying on a shortcut" {
  let ctx = DecimalContext::new(precision=1)
  let base = Decimal::from_string("2E+999999999").unwrap()
  let (small, under) = decimal_power_integer_exact_result(base, -3, ctx).unwrap()
  assert_true(small.is_zero())
  assert_eq(small.exponent10(), -999999999)
  assert_true(under.inexact && under.rounded && under.underflow)
  assert_true(under.subnormal && under.clamped && !under.overflow)
  let (large, over) = decimal_power_integer_exact_result(base, 3, ctx).unwrap()
  assert_true(large.is_infinite())
  assert_true(over.overflow && over.inexact && over.rounded)
}

///|
// oracle: A
// source: 9.9E-200 squared is 9.801E-399, above half of 1E-398.
//   2^-1 is exactly half of one at Emin=0 and precision one.
// shares: Decimal::from_string reads inputs and to_string prints results
test "integer powers do not discard the half quantum at Etiny minus one" {
  let tiny = {
    ..GdaFlags::new(),
    inexact: true,
    rounded: true,
    subnormal: true,
    underflow: true,
  }
  let x = Decimal::from_string("9.9E-200").unwrap()
  let square = power(x, Decimal::from_int(2), GdaContext::decimal64())
  assert_eq(square.value().to_string(), "1E-398")
  assert_true(square.raised() == tiny)
  let half = fn(mode : GdaRoundingMode) {
    power(
      Decimal::from_int(2),
      Decimal::from_int(-1),
      GdaContext::new(precision=1, rounding=mode, e_min=0, e_max=1),
    )
  }
  let down = half(HalfEven)
  assert_eq(down.value().to_string(), "0")
  assert_true(down.raised() == { ..tiny, clamped: true, })
  let up = half(HalfUp)
  assert_eq(up.value().to_string(), "1")
  assert_true(up.raised() == tiny)
}

///|
// oracle: A
// source: (2E+2147483646)^-2 = 25E-4294967294, strictly below
//   half of the least subnormal 1E-12. A wrapped scale gives 2500.
// shares: Decimal::from_string and to_string read and display the values
test "a reciprocal cannot wrap into a finite power inside the target range" {
  let ctx = GdaContext::new(precision=4, e_min=-9, e_max=9).trap(Underflow)
  let base = Decimal::from_string("2E+2147483646").unwrap()
  let n = Decimal::from_int(-2)
  let flags = {
    ..GdaFlags::new(),
    inexact: true,
    rounded: true,
    underflow: true,
    subnormal: true,
    clamped: true,
  }
  for out in [power(base, n, ctx), try_power(base, n, ctx).unwrap()] {
    assert_true(out is Trapped(Underflow, _, _, _))
    assert_eq(out.value().to_string(), "0E-12")
    assert_true(out.raised() == flags)
    assert_true(out.next_context().flags() == flags)
  }
}

///|
// oracle: A
// source: the exact reciprocals are 100/9, 1000/27, -1000/27 and
//   1/0.0625. GDA 1.70 Appendix A rounds 0.301 to 0.30 before use.
//   Each reciprocal fits this range, though its denominator does not.
// shares: Decimal::from_string and to_string read and display the values
test "subset powers keep the denominator until the final reciprocal" {
  let rounded = { ..GdaFlags::new(), rounded: true, inexact: true, }
  let lost = { ..rounded, lost_digits: true, }
  for clamp in [false, true] {
    let ctx = GdaContext::new(
        precision=2,
        e_min=-1,
        e_max=2,
        extended=false,
        clamp~,
      )
      .trap(Overflow)
      .trap(Underflow)
    for
      row in [
        ("0.3", -2, "11", rounded),
        ("0.301", -2, "11", lost),
        ("0.3", -3, "37", rounded),
        ("-0.3", -3, "-37", rounded),
        ("0.5", -4, "16", GdaFlags::new()),
      ] {
      let (text, count, expected, flags) = row
      let base = Decimal::from_string(text).unwrap()
      let n = Decimal::from_int(count)
      for out in [power(base, n, ctx), try_power(base, n, ctx).unwrap()] {
        assert_eq(out.value().to_string(), expected)
        assert_true(out is Completed(_, _, _))
        assert_true(out.raised() == flags)
        assert_true(out.next_context().flags() == flags)
      }
    }
  }
}

///|
// oracle: A
// source: 3^-3 is 1/27, which rounds to 0.037 at precision two.
//   0.3^-4 is 10000/81, which exceeds the largest finite value 99.
// shares: Decimal::from_string and to_string read and display the values
test "subset power still tests the reciprocal against the requested range" {
  let ctx = GdaContext::new(precision=2, e_min=-2, e_max=1, extended=false).trap(
    Overflow,
  )
  let rounded = { ..GdaFlags::new(), inexact: true, rounded: true, }
  let over = { ..rounded, overflow: true, }
  let high = power(
    Decimal::from_string("0.3").unwrap(),
    Decimal::from_int(-4),
    ctx,
  )
  assert_true(high is Trapped(Overflow, _, _, _))
  assert_eq(high.value().to_string(), "inf")
  assert_true(high.raised() == over)
  let normal = try_power(
    Decimal::from_int(3),
    Decimal::from_int(-3),
    high.next_context(),
  ).unwrap()
  assert_true(normal is Completed(_, _, _))
  assert_eq(normal.value().to_string(), "0.037")
  assert_true(normal.raised() == rounded)
  assert_true(normal.next_context().flags() == over)
}

///|
// oracle: A
// source: (-20)^-5 = -1/3200000. With p=2 and Emin=-2 even
//   Etiny=-3 is much larger. GDA 1.70 Appendix A and the package
//   subset convention give positive zero with exponent zero.
// shares: Decimal::from_int and to_string read and display values
test "the negative power shortcut also finishes a subset zero" {
  let base = Decimal::from_int(-20)
  let n = Decimal::from_int(-5)
  for clamp in [false, true] {
    let ctx = GdaContext::new(
      precision=2,
      e_min=-2,
      e_max=2,
      extended=false,
      clamp~,
    )
    let (value, flags) = base.power_ctx(n, ctx.decimal_context())
    assert_false(value.is_signed())
    assert_eq(value.to_string(), "0")
    assert_eq(value.exponent10(), 0)
    assert_true(
      flags.underflow && flags.subnormal && flags.inexact && flags.rounded,
    )
    assert_false(flags.clamped)
    let out = power(base, n, ctx.trap(Underflow))
    assert_true(out is Trapped(Underflow, _, _, _))
    assert_eq(out.value().to_string(), "0")
    assert_true(out.raised().underflow && !out.raised().clamped)
  }
}

///|
// oracle: A
// source: 0.5^-6 and 0.25^-3 both equal 64. (100/49)^3 is
//   8.49985975... and (100/64)^9 is 55.51115123..., by integer
//   division of the two powers. The denominator must not round first.
// shares: Decimal::from_string reads inputs and to_string prints results
test "subset reciprocal powers round once when the denominator is exact" {
  let exact = GdaFlags::new()
  let rounded = { ..exact, rounded: true, inexact: true, }
  for mode in [GdaRoundingMode::Up, Down, Ceiling, Floor, HalfEven, ZeroFiveUp] {
    let ctx = GdaContext::new(
      precision=2,
      e_min=-1,
      e_max=2,
      rounding=mode,
      extended=false,
    ).trap(Inexact)
    for row in [("0.5", -6), ("0.25", -3)] {
      let base = Decimal::from_string(row.0).unwrap()
      let out = power(base, Decimal::from_int(row.1), ctx)
      assert_true(out is Completed(_, _, _))
      assert_eq(out.value().to_string(), "64")
      assert_true(out.raised() == exact)
    }
  }
  for
    row in [
      ("0.49", -3, GdaRoundingMode::Ceiling, "8.5"),
      ("0.64", -9, HalfEven, "56"),
    ] {
    let ctx = GdaContext::new(
      precision=2,
      e_min=-1,
      e_max=2,
      rounding=row.2,
      extended=false,
    ).trap(Inexact)
    let base = Decimal::from_string(row.0).unwrap()
    let out = try_power(base, Decimal::from_int(row.1), ctx).unwrap()
    assert_true(out is Trapped(Inexact, _, _, _))
    assert_eq(out.value().to_string(), row.3)
    assert_true(out.raised() == rounded)
  }
}

///|
// oracle: A
// source: 415.79 < 100^600/99^600 < 415.80 by exact integer products.
//   The denominator 0.99^600 is below 0.01, outside the final range.
//   At the largest Emax, 1/(9E-1000000000) rounds to 1.11E+999999999.
// shares: Decimal::from_string and to_string read and display the values
test "bounded subset products admit denominators below the result range" {
  let ctx = GdaContext::new(precision=3, e_min=-1, e_max=2, extended=false)
  let flags = { ..GdaFlags::new(), rounded: true, inexact: true, }
  let base = Decimal::from_string("0.99").unwrap()
  let result = power(base, Decimal::from_int(-600), ctx)
  assert_eq(result.value().to_string(), "416")
  assert_true(result.raised() == flags)
  let wide = GdaContext::new(precision=3, extended=false)
  let tiny = Decimal::from_string("3E-500000000").unwrap()
  let n = Decimal::from_int(-2)
  let normal = power(tiny, n, wide)
  assert_eq(normal.value().to_string(), "1.11E+999999999")
  assert_true(normal.raised() == flags)
  let (value, raised) = decimal_power_integer_bounded_result(
    tiny,
    -2,
    wide.decimal_context(),
  )
  assert_eq(value.to_string(), "1.11E+999999999")
  assert_false(raised.overflow || raised.underflow || raised.subnormal)
}

///|
// oracle: A
// source: In 1E-34 units (2512953.3)^-4 is 10^38 / 25129533^4.
//   The integer products below put it strictly between 250762348 and
//   250762348.5. GDA Appendix A, power note 1 allows the adjacent
//   decNumber subset result in official0/randoms0.decTest, rpow327.
// shares: Decimal::from_string reads the input and to_string prints the result
test "subset rpow327 rounds the exact reciprocal below the midpoint" {
  let denominator = BigInt::from_int(25129533).pow(BigInt::from_int(4))
  let scaled = BigInt::from_int(10).pow(BigInt::from_int(38))
  let remainder = scaled - BigInt::from_int(250762348) * denominator
  assert_true(remainder > BigInt::from_int(0))
  assert_true(remainder + remainder < denominator)
  let x = Decimal::from_string("2512953.3").unwrap()
  let n = Decimal::from_int(-4)
  let flags = { ..GdaFlags::new(), inexact: true, rounded: true, }
  for
    row in [
      (GdaRoundingMode::HalfUp, "2.50762348E-26"),
      (HalfEven, "2.50762348E-26"),
      (Down, "2.50762348E-26"),
      (Ceiling, "2.50762349E-26"),
    ] {
    let ctx = GdaContext::new(precision=9, rounding=row.0, extended=false)
    for out in [power(x, n, ctx), try_power(x, n, ctx).unwrap()] {
      assert_eq(out.value().to_string(), row.1)
      assert_true(out.raised() == flags)
      assert_true(out.next_context().flags() == flags)
    }
  }
}
