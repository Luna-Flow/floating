///|
// oracle: A
// source: e > 2, so 1 - tanh(16) < 2^-31, exp(-16) < 2^-16,
//   2^(-33/2) < 2^-16 and 10^-16 < 2^-16. At p = 1 or 4 all
//   four gaps are smaller than half the spacing below 1. Inward
//   rounding gives the listed predecessor in the target grid.
//   Before rounding all these magnitudes are below 1. After rounding
//   with unrestricted exponents only the two inward modes are below 1.
// shares: from_hex, from_int, one and neg build exact inputs and
//   expected values. identical and to_testfloat_bits inspect results.
test "unit saturation respects the exponent range and tininess rule" {
  let x = Binary::from_int(16)
  let half_integer = Binary::from_hex("-0x21p-1", 6).unwrap()
  for
    (p, e_max, text) in [
      (1, 1, "0x0p0"),
      (4, 1, "0x7p-3"),
      (1, 2, "0x1p-1"),
      (4, 2, "0xfp-4"),
    ] {
    let one = Binary::one(precision=p)
    let prev = Binary::from_hex(text, p).unwrap()
    for
      (rounding, pos_in, neg_in) in [
        (RoundTiesToEven, false, false),
        (RoundTiesToAway, false, false),
        (RoundTowardZero, true, true),
        (RoundTowardPositive, false, true),
        (RoundTowardNegative, true, false),
      ] {
      let pos = if pos_in { prev } else { one }
      let neg = if neg_in { prev.neg() } else { one.neg() }
      for tininess in [BeforeRounding, AfterRounding] {
        let ctx = BinaryContext::new(precision=p, e_max~, rounding~, tininess~)
        let before = tininess == BeforeRounding
        let pos_bits = if e_max == 1 && (before || pos_in) { 3 } else { 1 }
        let neg_bits = if e_max == 1 && (before || neg_in) { 3 } else { 1 }
        let (y, status) = x.try_tanh_ctx(ctx).unwrap()
        assert_true(y.identical(pos))
        assert_eq(status.to_testfloat_bits(), pos_bits)
        for
          (z, flags) in [
            x.neg().try_tanh_ctx(ctx).unwrap(),
            x.neg().try_expm1_ctx(ctx).unwrap(),
            half_integer.try_exp2m1_ctx(ctx).unwrap(),
            x.neg().try_exp10m1_ctx(ctx).unwrap(),
            x.neg().try_exp2m1_ctx(ctx).unwrap(),
          ] {
          assert_true(z.identical(neg))
          assert_eq(flags.to_testfloat_bits(), neg_bits)
        }
      }
    }
  }
}

///|
// oracle: A
// source: -(1 - 2^-p) is exact at p bits with unrestricted exponents.
//   At e_min = 0 it is a tie. Nearest away gives -1 but the unbounded
//   p-bit result is tiny, so underflow accompanies inexact.
// shares: from_int, one and neg build exact inputs and expected values.
test "exp2m1 subnormal tie retains tininess even when it rounds to one" {
  for p in [1, 4] {
    let ctx = BinaryContext::new(
      precision=p,
      e_max=1,
      rounding=RoundTiesToAway,
      tininess=AfterRounding,
    )
    let (x, flags) = Binary::from_int(-p).try_exp2m1_ctx(ctx).unwrap()
    assert_true(x.identical(Binary::one(precision=p).neg()))
    assert_eq(flags.to_testfloat_bits(), 3)
  }
}
