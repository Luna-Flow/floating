///|
// oracle: A
// source: for z = 2^-16390, (2(1 +/- z))^3 differs from 8 by less
//   than 32z, on the indicated side. Both products round to a power
//   of two for each w = 8*2^i, 0 <= i <= 11. At one bit the neighbours
//   of 8 are 4 and 16. For e_max=2, truncation on either side gives
//   4 but only the upper side overflows (unbounded truncation to 8).
// shares: Coeff and make_coeff supply exact dyadics. The private Ziv
//   routine prevents the exact fallback from concealing a missed proof.
test "pown certifies both edges near a nonunit power of two" {
  let one = Coeff::one()
  let h = one.shift_left(16390)
  let low = Binary::make_coeff(h.sub_checked(one).unwrap(), -16389, 16391)
  let high = Binary::make_coeff(h.add(one), -16389, 16391)
  for
    (x, e_max, rounding, want, bits) in [
      (low, 8, RoundTowardZero, 4, 1),
      (high, 8, RoundTowardPositive, 16, 1),
      (low, 2, RoundTowardZero, 4, 1),
      (high, 2, RoundTowardZero, 4, 5),
    ] {
    let ctx = BinaryContext::new(precision=1, e_max~, rounding~)
    let (y, flags) = binary_pow_ziv(x, 3U, false, ctx).unwrap()
    assert_true(y.identical(Binary::from_int(want, precision=1)))
    assert_eq(flags.to_testfloat_bits(), bits)
  }
}

///|
// oracle: A
// source: -[2(1 +/- 2^-192)]^-3 lies on either side of -1/8, halfway
//   between -0 and -1/4 at p=1, e_min=-2. Both results are tiny after
//   rounding with unrestricted exponents, which gives -1/8.
// shares: make_coeff and from_hex build exact inputs and expected values.
test "negative reciprocal cubes straddle half the smallest quantum" {
  let h = Coeff::one().shift_left(192)
  let low = h.sub_checked(Coeff::one()).unwrap()
  let high = h.add(Coeff::one())
  let ctx = BinaryContext::new(precision=1, e_max=3)
  let quarter = Binary::from_hex("-0x1p-2", 1).unwrap()
  for (c, want) in [(low, quarter), (high, Binary::negative_zero(precision=1))] {
    let x = Binary::make_coeff(c, -191, 193, negative=true)
    let (y, flags) = x.pown_ctx(-3, ctx)
    assert_true(y.identical(want))
    assert_eq(flags.to_testfloat_bits(), 3)
  }
}

///|
// oracle: A
// source: the reciprocal of -(1+2^-192)*2^(-e_min) is between -2^e_min
//   and zero. The reciprocal of (1-2^-192)*2^(-e_max) exceeds 2^e_max.
//   At p=1 the upward results are -0 and positive infinity.
// shares: Coeff and make_coeff supply the exact inputs. Testing Ziv
//   directly isolates its working-range boundary from the range filter.
test "pown accepts both normal endpoints of the working format" {
  let h = Coeff::one().shift_left(192)
  let x = Binary::make_coeff(
    h.add(Coeff::one()),
    -binary_value_e_min - 192,
    193,
    negative=true,
  )
  let y = Binary::make_coeff(
    h.sub_checked(Coeff::one()).unwrap(),
    -binary_value_e_max - 192,
    194,
  )
  let ctx = BinaryContext::new(precision=1, rounding=RoundTowardPositive)
  let (a, fa) = binary_pow_ziv(x, 1U, true, ctx).unwrap()
  let (b, fb) = binary_pow_ziv(y, 1U, true, ctx).unwrap()
  assert_true(a.identical(Binary::negative_zero(precision=1)))
  assert_true(b.identical(Binary::inf(precision=1)))
  assert_eq(fa.to_testfloat_bits(), 3)
  assert_eq(fb.to_testfloat_bits(), 5)
}

///|
// oracle: A
// source: the cubes of 1290/1024 and 1291/1024 have numerators
//   2146689000 and 2151685171 over 2^30, on opposite sides of 2.
//   At eight bits both squares round to 203/128, then both products
//   round to 2. Its exponent 1 is not a multiple of 3. Rounding the
//   true cubes upward at one bit must give different answers.
// shares: from_hex reads the dyadics. Direct Ziv skips the small exact path.
test "pown rejects a rounded power of two between base anchors" {
  let ctx = BinaryContext::new(precision=1, rounding=RoundTowardPositive)
  for (text, want) in [("0x50ap-10", 2), ("0x50bp-10", 4)] {
    let x = Binary::from_hex(text, 11).unwrap()
    let (y, flags) = binary_pow_ziv(x, 3U, false, ctx).unwrap()
    assert_true(y.identical(Binary::from_int(want, precision=1)))
    assert_eq(flags.to_testfloat_bits(), 1)
  }
}
