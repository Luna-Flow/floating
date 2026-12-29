///|
// oracle: B
// source: for U = 10^(p-1) and odd q = 1-p, the scaled radicands
//   are U^2 + U and U^2 + 2U. Their roots straddle U + 1/2.
//   The last retained digit of U is zero for ZeroFiveUp.
// shares: Decimal::make and the public fields construct and read values.
// primitives: core BigInt arithmetic and the eight rounding definitions.
test "full width roots straddle the midpoint across coefficient classes" {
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
  for p in [2, 16, 18, 20, 34, 36, 38, 100] {
    let mut u = 1N
    for _ in 1..<p {
      u = u * 10N
    }
    for delta in [1N, 2N] {
      let input = Decimal::make(u + delta, 1 - p, p)
      for mode in modes {
        let ctx = DecimalContext::raw(p, -9, 10, round=mode, clamp=true)
        let up = match mode {
          HalfEven | HalfUp | HalfDown => delta == 2N
          Ceiling | Up | ZeroFiveUp => true
          Floor | Down => false
        }
        let expected = if up { u + 1N } else { u }
        let plain = decimal_sqrt_plain(input, ctx).unwrap()
        let actual = input.sqrt_ctx(ctx)
        for result in [plain, actual] {
          assert_eq(result.0.coefficient(), expected)
          assert_eq(result.0.exponent10(), 1 - p)
          assert_eq(result.0.precision(), p)
          assert_false(result.0.is_sign_minus())
          assert_true(result.1 == { ..DecimalFlags::new(), inexact: true, })
        }
      }
    }
  }
}

///|
// oracle: A
// source: 1100 = 33^2 + 11, 9900 = 99^2 + 99. Upward rounding
//   of sqrt(99) carries to 10. The exact square 4.0 prefers 2.0.
//   The two rejected range cases have adjusted root exponents -2 and 2.
// shares: only input construction and the fields read from the results.
test "plain roots preserve decimal range edges and exact square cohorts" {
  let ctx = DecimalContext::new(precision=2, e_max=2)
  let (low, flags) = decimal_sqrt_plain(Decimal::make(11N, -2, 2), ctx).unwrap()
  assert_eq(low.coefficient(), 33N)
  assert_eq(low.exponent10(), -2)
  assert_true(flags == { ..DecimalFlags::new(), inexact: true, })
  let up = DecimalContext::new(precision=2, e_max=1).with_round(Up)
  let (top, flags) = decimal_sqrt_plain(Decimal::make(99N, 0, 2), up).unwrap()
  assert_eq(top.coefficient(), 10N)
  assert_eq(top.exponent10(), 0)
  assert_true(flags == { ..DecimalFlags::new(), inexact: true, })
  let square = Decimal::make(40N, -1, 2)
  for
    input in [
      square,
      Decimal::make(49N, 0, 2),
      Decimal::make(11N, -4, 2),
      Decimal::make(11N, 3, 2),
      Decimal::make(-11N, 0, 2),
      Decimal::make(2N, 0, 2),
      Decimal::make(111N, 0, 3),
    ] {
    assert_true(decimal_sqrt_plain(input, ctx) is None)
  }
  let (exact, flags) = square.sqrt_ctx(ctx)
  assert_eq(exact.coefficient(), 20N)
  assert_eq(exact.exponent10(), -1)
  assert_true(flags == DecimalFlags::new())
}
