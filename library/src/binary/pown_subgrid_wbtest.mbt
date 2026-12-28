///|
// oracle: A
// source: Q=2^e_min at p=1. The reciprocals of (1 +/- z)*2^e_max,
//   z=2^-14342, straddle Q/2. Nearest gives Q or zero, but without
//   exponent limits it gives Q/2 on both sides. Upward gives Q on
//   both sides, with unbounded rounding to Q only on the upper side.
//   The twelve working precisions 7*2^j never exceed 14336.
// shares: Coeff and make build exact dyadics. Direct Ziv avoids an
//   exact fallback hiding a missed certificate at the working limit.
test "subnormal pown anchor at one bit distinguishes both tininess rules" {
  let one = Coeff::one()
  let h = one.shift_left(14342)
  let lo = h.sub_checked(one).unwrap()
  let hi = h.add(one)
  let q = Binary::make(BinCoeff::one(), binary_value_e_min, 1)
  let zero = Binary::negative_zero(precision=1)
  let nearest = BinaryContext::new(precision=1)
  let up = nearest.with_rounding(RoundTowardPositive)
  let before = BinaryContext::new(
    precision=1,
    rounding=RoundTowardPositive,
    tininess=BeforeRounding,
  )
  for (c, want, bits) in [(lo, q.neg(), 1), (hi, zero, 3)] {
    let x = Binary::make_coeff(c, binary_value_e_max - 14342, 14343)
    let (a, fa) = binary_pow_ziv(x.neg(), 1U, true, nearest).unwrap()
    let (b, fb) = binary_pow_ziv(x, 1U, true, up).unwrap()
    let (d, fd) = binary_pow_ziv(x, 1U, true, before).unwrap()
    assert_true(a.identical(want))
    assert_true(b.identical(q))
    assert_true(d.identical(q))
    assert_eq(fa.to_testfloat_bits(), 3)
    assert_eq(fb.to_testfloat_bits(), bits)
    assert_eq(fd.to_testfloat_bits(), 3)
  }
}

///|
// oracle: A
// source: z=2^-14, A=2^(-1073741838). The cubes of (1 +/- z) times
//   2^(-357913946) are A*(1 +/- d), z < d < 4z. This exceeds the
//   ordinary relative half spacing at p=16 or 17. In the working
//   grid the cubes round to A. In the target grid A is half a quantum
//   at p=16, one at p=17, or a quarter at p=16 with e_max reduced by 1.
//   All unbounded roundings are below the smallest normal.
// shares: make builds exact inputs and expected dyadics. Direct Ziv
//   bypasses the small exact cube route. The final reciprocal cube
//   uses the public API and (1-z)^(-3) lies strictly between 1 and 1+4z.
test "pown resolves subnormal anchors above and below the smallest grid" {
  let lo = Binary::make(BinCoeff::from_uint64(16383UL), -357913960, 15)
  let hi = Binary::make(BinCoeff::from_uint64(16385UL), -357913960, 15)
  let one = BinCoeff::one()
  let q16 = Binary::make(one, -1073741837, 16)
  let q17 = Binary::make(one, -1073741838, 17)
  let twice = Binary::make(one, -1073741837, 17)
  let coarse = Binary::make(one, -1073741836, 16)
  let zero = Binary::zero(precision=16)
  let near = BinaryContext::new(precision=16)
  let fine = BinaryContext::new(precision=17)
  let narrow = BinaryContext::new(precision=16, e_max=binary_value_e_max - 1)
  for
    (x, ctx, want) in [
      (lo, near, zero),
      (hi, near, q16),
      (lo, fine.with_rounding(RoundTowardZero), Binary::zero(precision=17)),
      (lo, fine.with_rounding(RoundTowardPositive), q17),
      (hi, fine.with_rounding(RoundTowardPositive), twice),
      (hi, narrow, zero),
      (hi, narrow.with_rounding(RoundTowardPositive), coarse),
    ] {
    let (y, flags) = binary_pow_ziv(x, 3U, false, ctx).unwrap()
    assert_true(y.identical(want))
    assert_eq(flags.to_testfloat_bits(), 3)
  }
  let x = Binary::make(BinCoeff::from_uint64(16383UL), 357913932, 15)
  let (y, flags) = x.pown_ctx(-3, near)
  assert_true(y.identical(q16))
  assert_eq(flags.to_testfloat_bits(), 3)
}
