///|
// oracle: A
// source: x = 10 - 2^-253 lies strictly between 9 and 10. The exact
//   neighbour 10 needs one decimal digit. Only rounding x is inexact.
// shares: from_hex reads the inputs exactly, to_decimal_string_ctx
//   is the public operation under test. Flag accessors check the result.
test "power comparisons do not leak their flags into decimal formatting" {
  let x = @binary.Binary::from_hex("0x13" + "f".repeat(63) + "p-253", 257).unwrap()
  let y = @binary.Binary::from_int(10)
  for
    (mode, want) in [
      (@binary.BinaryRoundingMode::RoundTowardZero, "9e+0"),
      (RoundTowardPositive, "1e+1"),
    ] {
    let ctx = @binary.BinaryContext::new(precision=53, rounding=mode)
    let (s, f) = x.to_decimal_string_ctx(1, ctx)
    assert_eq(s, want)
    assert_true(f.inexact())
    assert_false(f.overflow() || f.underflow() || f.not_computed())
    let (exact, flags) = y.to_decimal_string_ctx(1, ctx)
    assert_eq(exact, "1e+1")
    assert_eq(flags, @binary.BinaryFlags::new())
  }
}

///|
// oracle: A
// source: log10(1 + 10^21475 - 1) = 21475. Its neighbours
//   at 14 bits are 21474 and 21476, with even 14-bit coefficient
//   10738 on the upper side. At 15 bits the integer is exact.
// shares: from_string_ctx reads the operand at full width and from_int
//   constructs the exact neighbours. identical includes the precision.
test "wide exact log10p1 rounds its exponent in the target context" {
  let (x, parsed) = @binary.Binary::from_string_ctx(
    "9".repeat(21_475),
    @binary.BinaryContext::new(precision=71_339),
  ).unwrap()
  assert_eq(parsed, @binary.BinaryFlags::new())
  for
    (mode, expected) in [
      (@binary.BinaryRoundingMode::RoundTowardNegative, 21474),
      (RoundTowardPositive, 21476),
      (RoundTowardZero, 21474),
      (RoundTiesToEven, 21476),
      (RoundTiesToAway, 21476),
    ] {
    let ctx = @binary.BinaryContext::new(precision=14, rounding=mode).with_refinement_limit(
      Some(1),
    )
    let (v, f) = x.try_log10p1_ctx(ctx).unwrap()
    assert_true(v.identical(@binary.Binary::from_int(expected, precision=14)))
    assert_true(f.inexact())
    assert_false(f.underflow() || f.overflow() || f.not_computed())
  }
}
