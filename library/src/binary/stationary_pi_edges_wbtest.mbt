///|
// oracle: A
// source: 23/128 < t = 15*pi/256 < 1/4. Hence
//   1/64 < (23/128)^2/2 - (1/4)^4/24 < 1-cos(t) < 1/32.
//   Nearest gives 1 at p=4 and 31/32 at p=5. The two work tests
//   have 2*top_bound(x)+p equal to -4 and -3 respectively.
// shares: from_hex and one build dyadics. The counter observes dispatch.
test "cospi rejects the first unsafe stationary binade" {
  let x = Binary::from_hex("0xfp-8", 8).unwrap()
  let low = BinaryContext::new(precision=4).with_refinement_limit(Some(1))
  let high = BinaryContext::new(precision=5).with_refinement_limit(Some(1))
  let start = binary_reduced_trigonometric_calls.val
  let (a, fa) = x.try_cospi_ctx(low).unwrap()
  assert_true(a.identical(Binary::one(precision=4)))
  assert_eq(fa.to_testfloat_bits(), 1)
  assert_eq(binary_reduced_trigonometric_calls.val, start)
  let (b, fb) = x.try_cospi_ctx(high).unwrap()
  assert_true(b.identical(Binary::from_hex("0x1fp-5", 5).unwrap()))
  assert_eq(fb.to_testfloat_bits(), 1)
  assert_eq(binary_reduced_trigonometric_calls.val, start + 1)
}

///|
// oracle: A
// source: both magnitudes are cos(pi*r) with 0 < |r| <= 1/32,
//   so the deficit is below 1/128. At p=1, e_min=0 the target
//   predecessor is zero. Nearest gives one, tiny only before rounding.
//   Rounding a negative value toward positive infinity gives negative
//   zero, tiny also after rounding on the unrestricted one-bit grid.
// shares: make and from_hex supply exact inputs. one and negative_zero
//   give the expected values. identical checks the sign of zero.
test "pi-scaled stationary values keep tininess and the sign of zero" {
  let x = Binary::make(BinCoeff::one(), -1073741949, 128)
  let narrow = BinaryContext::new(precision=1, e_max=1)
  let ctx = narrow.with_refinement_limit(Some(1))
  let (a, fa) = x.try_cospi_ctx(ctx).unwrap()
  let (b, fb) = x.try_cospi_ctx(ctx.with_tininess(BeforeRounding)).unwrap()
  assert_true(a.identical(Binary::one(precision=1)))
  assert_true(b.identical(Binary::one(precision=1)))
  assert_eq(fa.to_testfloat_bits(), 1)
  assert_eq(fb.to_testfloat_bits(), 3)
  let y = Binary::from_hex("-0xfp-5", 4).unwrap()
  let up = ctx.with_rounding(RoundTowardPositive)
  let (c, fc) = y.try_sinpi_ctx(up).unwrap()
  assert_true(c.identical(Binary::negative_zero(precision=1)))
  assert_eq(fc.to_testfloat_bits(), 3)
}

///|
// oracle: A
// source: x = (2^192-1)/32 = 2^187-1/32. The rounded half-integer
//   index carries across words. For u=pi/32, 1/16 < u < tan(u)
//   < u/(1-u^2/2) < 1/8. Nearest gives -1/8 for tanpi(x) at p=4,
//   e_min=0. At 1/2 +/- 1/32 the magnitudes are cot(u)>8, so toward
//   zero gives 15/4 with overflow, unlike the pole at exactly 1/2.
// shares: from_hex, neg and inf give inputs and expected values.
test "tanpi keeps a wide carry and distinguishes overflow from a pole" {
  let narrow = BinaryContext::new(precision=4, e_max=1)
  let ctx = narrow.with_refinement_limit(Some(1))
  let x = Binary::from_hex("0x" + "f".repeat(48) + "p-5", 192).unwrap()
  let (a, fa) = x.try_tanpi_ctx(ctx).unwrap()
  assert_true(a.identical(Binary::from_hex("-0x1p-3", 4).unwrap()))
  assert_eq(fa.to_testfloat_bits(), 3)
  let toward = ctx.with_rounding(RoundTowardZero)
  let max = Binary::from_hex("0xfp-2", 4).unwrap()
  for (text, want) in [("0xfp-5", max), ("0x11p-5", max.neg())] {
    let y = Binary::from_hex(text, 5).unwrap()
    let (b, fb) = y.try_tanpi_ctx(toward).unwrap()
    let (c, fc) = y.neg().try_tanpi_ctx(toward).unwrap()
    assert_true(b.identical(want))
    assert_true(c.identical(want.neg()))
    assert_eq(fb.to_testfloat_bits(), 5)
    assert_eq(fc.to_testfloat_bits(), 5)
  }
  let half = Binary::from_hex("0x1p-1", 1).unwrap()
  let (d, fd) = half.try_tanpi_ctx(toward).unwrap()
  assert_true(d.identical(Binary::inf(precision=4)))
  assert_eq(fd.to_testfloat_bits(), 8)
}
