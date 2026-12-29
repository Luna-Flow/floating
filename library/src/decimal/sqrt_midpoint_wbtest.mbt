///|
/// For an integer s with p digits, sqrt(s^2 + s) lies strictly between
/// s and s + 1/2. Adding one to the radicand moves the root strictly
/// above s + 1/2. Both rounded results have exponent zero.
fn check_sqrt_integer_midpoint(p : Int32) -> Unit raise {
  let mut s = 1N
  for _ in 1..<p {
    s = s * 10N
  }
  s = s + 3N
  for delta in [0N, 1N] {
    let n = s * s + s + delta
    let operand = finite_with_exponent_repr(
      false,
      dec_coeff_from_bigint_repr(n),
      0,
      2 * p,
    )
    for
      rounding in [
        DecimalRoundingMode::RoundTiesToEven,
        DecimalRoundingMode::RoundTiesToAway,
      ] {
      let ctx = DecimalContext::new(precision=p, rounding~)
      let (root, flags) = operand.sqrt_ctx(ctx)
      assert_eq(root.coefficient_repr().to_bigint(), s + delta)
      assert_eq(root.exponent10(), 0)
      assert_true(flags.inexact())
      assert_false(flags.underflow() || flags.overflow())
    }
  }
}

///|
// oracle: B
// source: (s + 1/2)^2 = s^2 + s + 1/4. Use both adjacent integers.
// shares: dec_coeff_from_bigint_repr and to_bigint for conversion only.
// primitives: core BigInt integer multiplication and addition.
test "small sqrt classifies remainder equal to the root below half" {
  check_sqrt_integer_midpoint(8)
}

///|
// oracle: B
// source: (s + 1/2)^2 = s^2 + s + 1/4. A 27-digit radicand uses Pair.
// shares: dec_coeff_from_bigint_repr and to_bigint for conversion only.
// primitives: core BigInt integer multiplication and addition.
test "paired sqrt classifies remainder equal to the root below half" {
  check_sqrt_integer_midpoint(14)
}

///|
// oracle: B
// source: (s + 1/2)^2 = s^2 + s + 1/4. Use a 199-digit radicand.
// shares: dec_coeff_from_bigint_repr and to_bigint for conversion only.
// primitives: core BigInt integer multiplication and addition.
test "multi-limb sqrt classifies remainder equal to the root below half" {
  check_sqrt_integer_midpoint(100)
}
