///|
// oracle: A
// source: each input lies 1/32 from an integer (cospi) or half-integer
//   (sinpi), so 0 < 1 - |f| < 8/32^2 < 2^-5. At p = 4 and e_min = 0,
//   nearest even gives 1 in magnitude, inward gives 7/8 and underflows.
// shares: from_hex and one build exact dyadics. The existing counter
//   detects an unnecessary series evaluation.
test "pi-scaled stationary values use the signed target grid" {
  let ctx = BinaryContext::new(precision=4, e_max=1)
  let one = Binary::one(precision=4)
  let prev = Binary::from_hex("0x7p-3", 4).unwrap()
  let start = binary_reduced_trigonometric_calls.val
  for
    (text, cosine, negative) in [
      ("0x1p-5", true, false),
      ("-0x1p-5", true, false),
      ("0x1fp-5", true, true),
      ("-0x21p-5", true, true),
      ("0xfp-5", false, false),
      ("0x11p-5", false, false),
      ("-0xfp-5", false, true),
      ("0x2fp-5", false, true),
      ("-0x31p-5", false, false),
      ("0x1000000000000000fp-5", false, false),
    ] {
    let x = Binary::from_hex(text, 128).unwrap()
    for inward in [false, true] {
      let target = if inward { ctx.with_rounding(RoundTowardZero) } else { ctx }
      let (value, flags) = if cosine {
        x.try_cospi_ctx(target).unwrap()
      } else {
        x.try_sinpi_ctx(target).unwrap()
      }
      let want = if inward { prev } else { one }
      assert_true(value.identical(if negative { want.neg() } else { want }))
      assert_eq(flags.to_testfloat_bits(), if inward { 3 } else { 1 })
    }
  }
  assert_eq(binary_reduced_trigonometric_calls.val, start)
}

///|
// oracle: A
// source: nearest integer to 2*x with ties toward positive infinity.
//   For x = odd/4 the residual is -1/4 for either sign. The last
//   argument is exactly the smallest positive value at 128 bits.
// shares: from_hex and make construct the exact dyadic inputs.
test "pi-scaled quadrant reduction keeps quarter ties and the lowest bit" {
  let quarter = Binary::from_hex("-0x1p-2", 16).unwrap()
  for
    (text, q) in [
      ("0x1p-2", 1),
      ("-0x1p-2", 0),
      ("0x3p-2", 2),
      ("-0x3p-2", 3),
      ("0x5p-2", 3),
      ("-0x5p-2", 2),
      ("0x7p-2", 0),
      ("-0x7p-2", 1),
    ] {
    let x = Binary::from_hex(text, 16).unwrap()
    let (r, quadrant) = binary_pi_scaled_quadrant_reduction(x)
    assert_true(r.identical(quarter))
    assert_eq(quadrant, q)
  }
  let tiny = Binary::make(BinCoeff::one(), -1073741949, 128)
  let (r, quadrant) = binary_pi_scaled_quadrant_reduction(tiny)
  assert_true(r.identical(tiny))
  assert_eq(quadrant, 0)
}

///|
// oracle: A
// source: cos(pi/8) = sqrt(2 + sqrt(2))/2 lies between 29/32 and
//   31/32, hence rounds to 15/16 at four bits. Odd quarter tangents
//   and half-integer sines are exact.
// shares: from_hex reads dyadics. The counter checks refinement entry.
test "pi-scaled outer cases retain their signs and exact points" {
  let ctx = BinaryContext::new(precision=4).with_refinement_limit(Some(1))
  let want = Binary::from_hex("0xfp-4", 4).unwrap()
  let start = binary_reduced_trigonometric_calls.val
  for
    (text, cosine, negative) in [
      ("0x1p-3", true, false),
      ("-0x7p-3", true, true),
      ("0x3p-3", false, false),
      ("-0x5p-3", false, true),
    ] {
    let x = Binary::from_hex(text, 8).unwrap()
    let (value, flags) = if cosine {
      x.try_cospi_ctx(ctx).unwrap()
    } else {
      x.try_sinpi_ctx(ctx).unwrap()
    }
    assert_true(value.identical(if negative { want.neg() } else { want }))
    assert_eq(flags.to_testfloat_bits(), 1)
  }
  assert_true(binary_reduced_trigonometric_calls.val > start)
  let quarter = Binary::from_hex("0x1p-2", 8).unwrap()
  let half = Binary::from_hex("-0x1p-1", 8).unwrap()
  let t = quarter.try_tanpi_ctx(ctx).unwrap()
  let s = half.try_sinpi_ctx(ctx).unwrap()
  assert_true(t.0.identical(Binary::one(precision=4)))
  assert_true(s.0.identical(Binary::one(precision=4).neg()))
  assert_eq(t.1, BinaryFlags::new())
  assert_eq(s.1, BinaryFlags::new())
}
