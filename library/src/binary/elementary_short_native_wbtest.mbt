///|
// oracle: B
// source: the existing certified ln2 and pi enclosures at 384 bits. The lower and upper ends must give the same floor at both fixed scales.
// shares: Coeff and exact integer comparisons. The constant kernels do not use the fixed literals.
// primitives: binary_ln2_bounds, binary_pi_bounds and fixed_scaled_floor.
test "short reduction constants have the certified floors" {
  let log = binary_ln2_bounds(384).unwrap()
  let pi = binary_pi_bounds(384).unwrap()
  for
    (f, l, h) in [
      (192, short_ln2_192, short_half_pi_192),
      (256, short_ln2_256, short_half_pi_256),
    ] {
    for x in [log.0, log.1] {
      assert_eq(l.compare(fixed_scaled_floor(x, f)), 0)
    }
    for x in [pi.0, pi.1] {
      assert_eq(h.compare(fixed_scaled_floor(x, f - 1)), 0)
    }
  }
}

///|
// oracle: A
// source: GNU MPFR 4.2.2 via gmpy2, dyadic inputs evaluated at p with RoundDown, RoundUp and RoundToNearest. The last column chooses the upper neighbor in nearest mode. No exact or halfway result exists, so both nearest modes coincide and inexact is the only flag. The library supplied no reference value.
// shares: Binary::from_hex and to_hex convert exact dyadic inputs and observed results only. BinaryContext::new selects each rounding mode.
test "short elementary projections match MPFR in every rounding mode" {
  for
    (name, input, p, lo, hi, nearest_up) in [
      ("exp", "0x5p-2", 1, "0x1p1", "0x1p2", true),
      ("ln", "0x5p-2", 1, "0x1p-3", "0x1p-2", true),
      ("sin", "0x5p-2", 1, "0x1p-1", "0x1p0", true),
      ("cos", "0x5p-2", 1, "0x1p-2", "0x1p-1", false),
      ("exp", "0x5p-2", 53, "0x1bec38edb0faefp-51", "0x1bec38edb0fafp-47", true),
      (
        "ln", "0x1p-3", 53, "-0x428ac8fceeaddp-49", "-0x10a2b23f3bab73p-51", true,
      ),
      (
        "sin", "0x27p-2", 53, "-0x51cc02870d4d1p-52", "-0x147300a1c35343p-54", false,
      ),
      (
        "cos", "-0xdp-2", 53, "-0x3f9fd213afeffp-50", "-0x1fcfe909d7f7f7p-53", false,
      ),
      (
        "exp", "-0xdp-2", 128, "0x4f68da148640b4a8ba3c3485e6eed73p-127", "0x9ed1b4290c8169517478690bcdddae61p-132",
        true,
      ),
      (
        "ln", "0x5p-2", 128, "0xe47fbe3cd4d10d612ec0f797fdcd1257p-130", "0x1c8ff7c79a9a21ac25d81ef2ffb9a24bp-127",
        false,
      ),
      (
        "sin", "0x5p-2", 128, "0x1e5e14fe11418c1f26492c1c25a01393p-125", "0xf2f0a7f08a0c60f9324960e12d009c99p-128",
        true,
      ),
      (
        "cos", "0x1p-3", 128, "0xfe00aa93eade9b6d1e6a129df6f18ce5p-128", "0x7f005549f56f4db68f35094efb78c673p-127",
        false,
      ),
      (
        "exp", "0x5p-2", 162, "0x1bec38edb0faefe5754f04514ce658f17158dce4bp-159",
        "0x37d871db61f5dfcaea9e08a299ccb1e2e2b1b9c97p-160", true,
      ),
      (
        "ln", "0x5p-2", 162, "0x391fef8f353443584bb03de5ff734495c765ea741p-164",
        "0x1c8ff7c79a9a21ac25d81ef2ffb9a24ae3b2f53a1p-163", false,
      ),
      (
        "sin", "0x5p-2", 162, "0x797853f84506307c9924b07096804e4c6f3f4c2fp-159",
        "0x3cbc29fc2283183e4c9258384b402726379fa6179p-162", true,
      ),
      (
        "cos", "0x5p-2", 162, "0x142e3dd88bd951d958ac11681b561f11df0328f9fp-162",
        "0x285c7bb117b2a3b2b15822d036ac3e23be0651f3fp-163", false,
      ),
    ] {
    let value = Binary::from_hex(input, Int32::max(p, 3)).unwrap()
    let modes : Array[BinaryRoundingMode] = [
      RoundTiesToEven,
      RoundTiesToAway,
      RoundTowardZero,
      RoundTowardNegative,
      RoundTowardPositive,
    ]
    for rounding in modes {
      let context = BinaryContext::new(precision=p, rounding~)
      let use_hi = match rounding {
        RoundTowardNegative => false
        RoundTowardPositive => true
        RoundTowardZero => lo.has_prefix("-")
        _ => nearest_up
      }
      let result = if name == "sin" || name == "cos" {
        binary_short_trig(
          value,
          context,
          name == "cos",
          p + 96 + Int32::max(0, binary_top_bound(value).to_int()),
        )
      } else {
        binary_short_exp_ln(value, context, name == "exp")
      }
      guard result is Some((number, flags)) else {
        fail("short path missed \{name} at \{input}, p=\{p}")
      }
      assert_eq(number.to_hex(), if use_hi { hi } else { lo })
      assert_true(flags == BinaryFlags::from_bits(binary_flag_inexact))
    }
  }
}

///|
// oracle: A
// source: with U = 2^192 and p = 128, the half-ulp at U is exactly 2^64. Radius 3 plus one work ulp (2 units) touches a boundary at offsets 5 and 2^64-5 but cannot reach it one unit further inside.
// shares: Coeff addition and binary exponent construction only.
test "short projections decline at either side of a half-ulp" {
  let ctx = BinaryContext::new(precision=128)
  let unit = Coeff::one().shift_left(192)
  for
    (offset, accepted) in [
      (5UL, false),
      (6UL, true),
      (0xffff_ffff_ffff_fffaUL, true),
      (0xffff_ffff_ffff_fffbUL, false),
    ] {
    let point : BinarySeriesPoint = {
      mid: unit.add(Coeff::from_uint64(offset)),
      radius: 3,
      exponent: -192,
      negative: false,
    }
    assert_eq(point.certified(ctx), accepted)
  }
}

///|
// oracle: B
// source: certified pi bounds with 128 extra bits determine the half-pi floor and its largest multiple for the direct reduction.
// shares: integer scale conversion, product and comparison. The pi kernel does not depend on the rotation table.
// primitives: binary_pi_bounds, fixed_scaled_floor, Coeff::mul.
test "half pi multiple covers every direct precision" {
  let pi = binary_pi_bounds(8576).unwrap()
  for w in 3..<=132 {
    for bound in [pi.0, pi.1] {
      let expected = fixed_scaled_floor(bound, w * 64 - 1).mul(
        Coeff::from_uint64(163UL),
      )
      assert_eq(binary_half_pi_multiple(w * 64, 163UL).compare(expected), 0)
    }
  }
}

///|
// oracle: A
// source: after reserving 5 window units the offsets 5 and 2^64-5 touch a cell edge. Moving inward one unit permits certification. Exercise shifts across word boundaries and both sides of the normal exponent range.
// shares: Coeff construction and BinaryContext::new with the implementation exponent limits.
test "series cells align to target precision and reject range edges" {
  for p in [1, 53, 128, 129, 512, 8192] {
    let ctx = BinaryContext::new(precision=p)
    for shift in [1, 63, 64, 65, 130] {
      let scale = p + 64 + shift
      let unit = Coeff::one().shift_left(scale)
      for
        (offset, accepted) in [
          (5UL, false),
          (6UL, true),
          (0xffff_ffff_ffff_fffaUL, true),
          (0xffff_ffff_ffff_fffbUL, false),
        ] {
        let mid = unit.add(Coeff::from_uint64(offset).shift_left(shift))
        let point : BinarySeriesPoint = {
          mid,
          radius: 3,
          exponent: -scale,
          negative: true,
        }
        assert_eq(point.certified(ctx), accepted)
        let high = { ..point, exponent: ctx.range_e_max() - scale, }
        let low = { ..point, exponent: ctx.range_e_min() - scale - 1, }
        assert_false(high.certified(ctx))
        assert_false(low.certified(ctx))
      }
    }
  }
}
