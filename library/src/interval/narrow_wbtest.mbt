///|
fn narrow_box(p : Int32, left : String, right : String) -> Interval {
  Interval::from_bounds(
    @binary.Binary::from_hex(left, p).unwrap(),
    @binary.Binary::from_hex(right, p).unwrap(),
    precision=p,
  )
}

///|
fn narrow_check(
  image : Interval,
  p : Int32,
  ends : (String, String),
) -> Unit raise {
  assert_true(!image.is_empty() && image.precision() == p)
  assert_true(image.lo_.identical(@binary.Binary::from_hex(ends.0, p).unwrap()))
  assert_true(image.hi_.identical(@binary.Binary::from_hex(ends.1, p).unwrap()))
}

///|
// oracle: A
// source: MPFI exp, log, sin and cos on [1/2 - 2^(-p-1), 1/2] at each listed precision, printed with MPFR 4.2.1 %Ra. This library did not produce the expected values.
// shares: Binary::from_hex reads the exact dyadics, Interval::from_bounds constructs the input and Binary::identical compares the values and precision labels.
test "narrow maps on both sides of the trial precision threshold" {
  for
    (p, x, ex, ln, sn, cs) in [
      (
        31,
        "0x7.fffffffp-4",
        ("0x1.a61298ep0", "0x1.a61298e4p0"),
        ("-0xb.17217fap-4", "-0xb.17217f6p-4"),
        ("0x7.abba1dp-4", "0x7.abba1d2p-4"),
        ("0xe.0a94032p-4", "0xe.0a94034p-4"),
      ),
      (
        32,
        "0x7.fffffff8p-4",
        ("0x1.a61298ep0", "0x1.a61298e2p0"),
        ("-0xb.17217f9p-4", "-0xb.17217f7p-4"),
        ("0x7.abba1d08p-4", "0x7.abba1d18p-4"),
        ("0xe.0a94032p-4", "0xe.0a94034p-4"),
      ),
      (
        33,
        "0x7.fffffffcp-4",
        ("0x1.a61298e1p0", "0x1.a61298e2p0"),
        ("-0xb.17217f88p-4", "-0xb.17217f78p-4"),
        ("0x7.abba1d0cp-4", "0x7.abba1d14p-4"),
        ("0xe.0a940328p-4", "0xe.0a94033p-4"),
      ),
    ] {
    let box = narrow_box(p, x, "0x1p-1")
    narrow_check(box.try_exp().unwrap(), p, ex)
    narrow_check(box.try_ln().unwrap(), p, ln)
    narrow_check(box.try_sin().unwrap(), p, sn)
    narrow_check(box.try_cos().unwrap(), p, cs)
  }
}

///|
// oracle: A, S
// source: A from MPFI exp, log, sin and cos at p=53 on the consecutive numbers immediately below and at 2, printed with MPFR 4.2.1 %Ra, library-ran: no. S requires the trial itself to succeed. Both circular functions decrease on this arc and cosine is negative.
// shares: Binary::from_hex and Interval::from_bounds read the inputs, Binary::identical compares the written results. The four Binary::try_*_ctx calls are part of the trial under test.
test "narrow maps certify both endpoints including a negative decreasing arc" {
  let box = narrow_box(53, "0x1.fffffffffffffp0", "0x2p0")
  let ex = box.try_narrow_image(Exponential, box.lo_, fn(x, c) {
    x.try_exp_ctx(c)
  })
  let ln = box.try_narrow_image(Logarithmic, box.lo_, fn(x, c) {
    x.try_ln_ctx(c)
  })
  let sn = box.try_narrow_image(Circular, box.hi_, fn(x, c) { x.try_sin_ctx(c) })
  let cs = box.try_narrow_image(Circular, box.hi_, fn(x, c) { x.try_cos_ctx(c) })
  for
    (trial, actual, ends) in [
      (ex, box.try_exp(), ("0x7.63992e35376acp0", "0x7.63992e35376b8p0")),
      (ln, box.try_ln(), ("0xb.17217f7d1cf7p-4", "0xb.17217f7d1cf8p-4")),
      (sn, box.try_sin(), ("0xe.8c7b7568da228p-4", "0xe.8c7b7568da238p-4")),
      (cs, box.try_cos(), ("-0x6.a88995d4dc814p-4", "-0x6.a88995d4dc804p-4")),
    ] {
    let pair = trial.unwrap()
    assert_true(
      pair.lower.identical(@binary.Binary::from_hex(ends.0, 53).unwrap()),
    )
    assert_true(
      pair.upper
      .unwrap()
      .identical(@binary.Binary::from_hex(ends.1, 53).unwrap()),
    )
    narrow_check(actual.unwrap(), 53, ends)
  }
}

///|
// oracle: A
// source: exact arithmetic at eight bits. With d=1/4, exp at image 1 and log on [3/4,1] give the bounds 1/4 and 1/3 rounded up to 171/512. For [-3/4,-1/2] the derivative magnitudes are between sqrt(7)/4 and sqrt(3)/2. Rounding down and up gives 169/256 and 222/256. Subtract or add 1/4, then divide by four.
// shares: Binary::from_hex constructs the operands and written expected values. Binary::identical compares the two directed bounds.
test "short bounds round the change outwards before the final sums" {
  let box = narrow_box(8, "0x3p-2", "0x1p0")
  let down = @binary.BinaryContext::new(
    precision=8,
    rounding=@binary.BinaryRoundingMode::RoundTowardNegative,
  )
  let up = down.with_rounding(@binary.BinaryRoundingMode::RoundTowardPositive)
  let d = @binary.Binary::from_hex("0x1p-2", 8).unwrap()
  for kind in [NarrowMap::Exponential, NarrowMap::Logarithmic] {
    let (a, b) = box
      .narrow_increase(kind, d, box.hi_, box.hi_, down, up)
      .unwrap()
    assert_true(a.identical(d))
    assert_true(b.identical(@binary.Binary::from_hex("0xabp-9", 8).unwrap()))
  }
  let (a, b) = box
    .narrow_increase(
      Circular,
      d,
      box.lo_.neg(),
      @binary.Binary::from_hex("-0x1p-1", 8).unwrap(),
      down,
      up,
    )
    .unwrap()
  assert_true(a.identical(@binary.Binary::from_hex("0x69p-10", 8).unwrap()))
  assert_true(b.identical(@binary.Binary::from_hex("0x8fp-9", 8).unwrap()))
}

///|
// oracle: A, S
// source: A from MPFI log on [1+2^-52,1+2^-51] and exp, sin and cos on [-6,7] at 53 bits, printed with MPFR 4.2.1 %Ra, library-ran: no. S checks that a logarithm too near one is excluded. The two 32-bit denominators differ by a full short unit, far more than the target spacing of ln near zero.
// shares: Binary::from_hex, Interval::from_bounds and Binary::identical read and compare the exact dyadics. Binary::try_ln_ctx is part of the trial under test.
test "narrow logarithm declines inputs near one and wide intervals retain their hull" {
  let near = narrow_box(53, "0x1.0000000000001p0", "0x1.0000000000002p0")
  assert_true(
    near.try_narrow_image(Logarithmic, near.lo_, fn(x, c) { x.try_ln_ctx(c) })
    is None,
  )
  narrow_check(
    near.try_ln().unwrap(),
    53,
    ("0xf.ffffffffffff8p-56", "0x1.fffffffffffffp-52"),
  )
  let wide = narrow_box(53, "-0x6p0", "0x7p0")
  narrow_check(
    wide.try_exp().unwrap(),
    53,
    ("0xa.2728f889ea6a8p-12", "0x4.48a216abb76acp8"),
  )
  for image in [wide.try_sin().unwrap(), wide.try_cos().unwrap()] {
    narrow_check(image, 53, ("-0x1p0", "0x1p0"))
  }
}

///|
// oracle: A
// source: MPFI sin and cos at p=53 on the two numbers bracketing pi/2, printed with MPFR 4.2.1 %Ra, library-ran: no. For the half-turn calls set M=0x16a09e667f3bcc. Squaring gives M+1/2 < 2^53/sqrt(2) < M+5/8. On [1/4,1/4+2^-53] both derivative magnitudes in half-turns are between 2.2 and 2.3 (pi/sqrt(2) at 1/4 and the change is at most pi^2 2^-53). Thus the sine endpoints in units of 2^-53 are M and M+3, the cosine endpoints M-2 and M+1.
// shares: Binary::from_hex and Interval::from_bounds build the inputs, Binary::from_hex and Binary::identical compare the endpoints.
test "a quarter-turn extremum and half-turn functions keep their own bounds" {
  let turn = narrow_box(53, "0x1.921fb54442d18p0", "0x1.921fb54442d19p0")
  narrow_check(turn.try_sin().unwrap(), 53, ("0xf.ffffffffffff8p-4", "0x1p0"))
  narrow_check(
    turn.try_cos().unwrap(),
    53,
    ("-0xb.9676733ae8fe8p-56", "0x4.69898cc51701cp-56"),
  )
  let half = narrow_box(53, "0x1p-2", "0x1.0000000000002p-2")
  narrow_check(
    half.try_sinpi().unwrap(),
    53,
    ("0x16a09e667f3bccp-53", "0x16a09e667f3bcfp-53"),
  )
  narrow_check(
    half.try_cospi().unwrap(),
    53,
    ("0x16a09e667f3bcap-53", "0x16a09e667f3bcdp-53"),
  )
}

///|
// oracle: S
// source: the trial admits only finite, non-point inputs, p in 32..=binary_precision_max-80 and a width exactly representable at 32 bits with exponent at most min(20-p, -floor(p/2)-8) for exp. It requests a single downward refinement at p+16 bits. An error must make the trial decline.
// shares: Binary and Interval constructors build inputs. A recording stub stops before any precision-sized evaluation.
test "narrow trial screens width and precision before requesting an enclosure" {
  let limit = @binary.binary_precision_max
  for
    (p, exponent, count) in [
      (31, -31, 0),
      (32, -24, 1),
      (32, -23, 0),
      (33, -24, 1),
      (53, -34, 1),
      (53, -33, 0),
      (128, -108, 1),
      (128, -107, 0),
      (limit - 80, -limit, 1),
      (limit - 79, -limit, 0),
      (limit, -limit, 0),
    ] {
    let x = @binary.Binary::zero(precision=p)
    let y = @binary.Binary::make(@binary.BinCoeff::one(), exponent, p)
    let box = Interval::from_bounds(x, y, precision=p)
    let calls = Ref(0)
    let valid = Ref(true)
    let result = box.try_narrow_image(Exponential, x, fn(value, context) {
      calls.val += 1
      valid.val = value.identical(x) &&
        context.precision() == p + 16 &&
        context.rounding() == @binary.BinaryRoundingMode::RoundTowardNegative &&
        context.refinement_limit() == Some(1)
      Err(@def.ArithmeticError::domain_error("trial stopped"))
    })
    assert_true(result is None && valid.val)
    assert_eq(calls.val, count)
  }
  for
    box in [
      Interval::empty(),
      Interval::entire(),
      narrow_box(53, "0x1p0", "0x1p0"),
      // A short width by exponent, but its exact coefficient needs 33 bits.
      narrow_box(53, "0x0p0", "0x1.00000001p-53"),
    ] {
    let image = box.try_narrow_image(Exponential, box.lo_, fn(_, _) {
      abort("an excluded box reached the trial")
    })
    assert_true(image is None)
  }
}

///|
// oracle: S
// source: only a finite, nonzero trial result without overflow or underflow may be reused. Isolate the flag checks by returning each flag with the same ordinary value.
// shares: Binary::apply_ctx supplies underflow and overflow flags in binary16. Binary constructors build the trial responses.
test "narrow trial discards exceptional evaluations" {
  let box = narrow_box(53, "0x0p0", "0x1p-54")
  let small = @binary.BinaryContext::binary16()
  let tiny = @binary.Binary::from_hex("0x1p-128", 53).unwrap().apply_ctx(small).1
  let huge = @binary.Binary::from_hex("0x1p128", 53).unwrap().apply_ctx(small).1
  assert_true(tiny.underflow() && huge.overflow())
  let clear = @binary.BinaryFlags::new()
  let one = @binary.Binary::one(precision=69)
  assert_true(
    box.try_narrow_image(Exponential, box.lo_, fn(_, _) { Ok((one, clear)) })
    is Some(_),
  )
  for
    pair in [
      (one, tiny),
      (one, huge),
      (@binary.Binary::nan(precision=69), clear),
      (@binary.Binary::inf(precision=69), clear),
      (@binary.Binary::zero(precision=69), clear),
    ] {
    assert_true(
      box.try_narrow_image(Exponential, box.lo_, fn(_, _) { Ok(pair) }) is None,
    )
  }
}

///|
// oracle: A, S
// source: MPFI sin at 53 bits on [2-2^-52,2], printed with MPFR 4.2.1 %Ra, library-ran: no. S injects an error only on the tentative call. The decreasing arc uses the upper argument for its lower result and retries both endpoints in their original directions.
// shares: Binary::from_hex, Interval::from_bounds and Binary::identical read and compare exact dyadics. trig_critical_indices identifies the arc and Binary::try_sin_ctx evaluates the fallback.
test "a failed narrow trial retries the ordinary directed arc" {
  let box = narrow_box(53, "0x1.fffffffffffffp0", "0x2p0")
  let calls : Array[(@binary.Binary, @binary.BinaryContext)] = []
  let image = box
    .try_sine_like_hull(
      trig_critical_indices(box),
      0,
      fn(x, c) {
        calls.push((x, c))
        if c.precision() > 53 {
          Err(@def.ArithmeticError::domain_error("trial only"))
        } else {
          x.try_sin_ctx(c)
        }
      },
      radian_slope=true,
    )
    .unwrap()
  narrow_check(image, 53, ("0xe.8c7b7568da228p-4", "0xe.8c7b7568da238p-4"))
  assert_eq(calls.length(), 3)
  assert_true(calls[0].0.identical(box.hi_) && calls[0].1.precision() == 69)
  assert_true(
    calls[1].0.identical(box.hi_) &&
    calls[1].1.rounding() == @binary.BinaryRoundingMode::RoundTowardNegative,
  )
  assert_true(
    calls[2].0.identical(box.lo_) &&
    calls[2].1.rounding() == @binary.BinaryRoundingMode::RoundTowardPositive,
  )
}

///|
// oracle: A, S
// source: MPFR 4.2.2 mpfr_exp on 0 and 2^-52, MPFR_RNDD and MPFR_RNDU at 53 bits. This library did not produce the values. The lower increment d gives exactly 1+d, while the upper increment d/(1-d) is strictly larger. S requires reuse of only the lower endpoint and one ordinary evaluation of the upper endpoint.
// shares: Binary::from_hex and Interval::from_bounds build the operands. Binary::identical compares the written values. Binary::try_exp_ctx is part of the algorithm under test.
test "an ambiguous upper sum reuses only the certified lower endpoint" {
  let box = narrow_box(53, "0x0p0", "0x1p-52")
  let trial = box
    .try_narrow_image(Exponential, box.lo_, fn(x, c) { x.try_exp_ctx(c) })
    .unwrap()
  assert_true(
    trial.lower.identical(@binary.Binary::one()) && trial.upper is None,
  )
  let calls : Array[(@binary.Binary, @binary.BinaryContext)] = []
  let image = box
    .try_certified_monotone(
      true,
      fn(x, c) {
        calls.push((x, c))
        x.try_exp_ctx(c)
      },
      narrow=Exponential,
    )
    .unwrap()
  let expected = ("0x1p0", "0x1.0000000000002p0")
  narrow_check(image, 53, expected)
  narrow_check(box.try_exp().unwrap(), 53, expected)
  assert_eq(calls.length(), 2)
  assert_true(calls[0].0.identical(box.lo_) && calls[0].1.precision() == 69)
  assert_true(calls[1].0.identical(box.hi_) && calls[1].1.precision() == 53)
  assert_true(
    calls[1].1.rounding() == @binary.BinaryRoundingMode::RoundTowardPositive,
  )
}
