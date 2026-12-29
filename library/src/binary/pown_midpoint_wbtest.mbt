///|
// oracle: A
// source: p=2100, x=(2^700+1)*2^-357915340 and z=2^-700.
//   The odd coefficient (2^700+1)^3 has p+1 bits, a midpoint on the
//   unrestricted p-bit grid. On the target grid Q=2^-1073743921 is
//   the least quantum and x^3=2Q*(1+z)^3 lies strictly between 2Q
//   and 2Q*(1+4z). Nearest gives 2Q and upward gives 3Q. The result
//   is inexact and tiny even after rounding with unrestricted exponents.
//   At w=2118 the square is exact and the working step is 2Q*2^-19,
//   so the last multiplication rounds to 2Q.
// shares: Coeff and make_coeff build x. make supplies the expected
//   dyadics. Direct Ziv excludes a silent exact fallback.
test "pown certifies an unrestricted midpoint on a coarser subnormal grid" {
  let one = Coeff::one()
  let x = Binary::make_coeff(one.shift_left(700).add(one), -357915340, 701)
  let twice = Binary::make(BinCoeff::one(), -1073743920, 2100)
  let thrice = Binary::make(BinCoeff::from_uint64(3UL), -1073743921, 2100)
  let near = BinaryContext::new(precision=2100)
  for
    (ctx, want) in [
      (near, twice),
      (near.with_rounding(RoundTiesToAway), twice),
      (near.with_rounding(RoundTowardPositive), thrice),
    ] {
    let (y, flags) = binary_pow_ziv(x, 3U, false, ctx).unwrap()
    assert_true(y.identical(want))
    assert_eq(flags.to_testfloat_bits(), 3)
    assert_false(flags.not_computed())
    let (value, status) = x.pown_ctx(3, ctx)
    assert_true(value.identical(want))
    assert_eq(status, flags)
  }
}
