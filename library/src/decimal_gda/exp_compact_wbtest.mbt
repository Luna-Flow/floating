///|
// oracle: A
// source: 2.718281828459045235 < e < 2.718281828459045236 by the
//   factorial series. GDA 1.70, exp, rounds half-even regardless of
//   the context mode. Inexact precedes Rounded among enabled traps.
// shares: add_plain_operand supplies the exact input, to_bigint reads
//   the coefficient, and the context and flags accessors read the result.
test "compact exponential honors mathematical rounding and both traps" {
  let one = add_plain_operand("1", 0, false)
  for mode in [GdaRoundingMode::Up, Down, Ceiling, Floor, ZeroFiveUp] {
    let ctx = GdaContext::new(
        precision=16,
        rounding=mode,
        e_min=-999999,
        e_max=999999,
      )
      .trap(Rounded)
      .trap(Inexact)
    guard exp(one, ctx) is Trapped(Inexact, value, next, raised) else {
      fail("expected Inexact before Rounded")
    }
    assert_eq(value.coefficient_repr().to_bigint(), 2718281828459045N)
    assert_eq(value.exponent10(), -15)
    assert_eq(value.precision(), 16)
    assert_true(raised.rounded() && raised.inexact())
    assert_false(
      raised.lost_digits() ||
      raised.underflow() ||
      raised.overflow() ||
      raised.clamped(),
    )
    assert_true(next.flags() == raised)
    assert_true(ctx.flags() == GdaFlags::new())
  }
}
