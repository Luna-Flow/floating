///|
fn trig_point_check(image : Interval, ends : (String, String)) -> Unit raise {
  assert_true(!image.is_empty() && image.precision() == 53)
  assert_true(
    image.lo_.identical(@binary.Binary::from_hex(ends.0, 53).unwrap()),
  )
  assert_true(
    image.hi_.identical(@binary.Binary::from_hex(ends.1, 53).unwrap()),
  )
}

///|
// oracle: A
// source: MPFR 4.2.2 mpfr_sin, mpfr_cos and mpfr_tan at 53 bits with MPFR_RNDD and MPFR_RNDU on the written dyadics. Inputs include both neighbours of pi/2 and the lower neighbour of pi. This library did not produce the values.
// shares: Binary::from_hex reads each dyadic, Interval::from_bounds constructs the point, Binary::identical compares the endpoints.
test "directed radian point bounds on both sides of zero and a pole" {
  for
    (arg, sn, cs, tn) in [
      (
        "0x1p0",
        ("0x1.aed548f090ceep-1", "0x1.aed548f090cefp-1"),
        ("0x1.14a280fb5068bp-1", "0x1.14a280fb5068cp-1"),
        ("0x1.8eb245cbee3a5p0", "0x1.8eb245cbee3a6p0"),
      ),
      (
        "-0x1p0",
        ("-0x1.aed548f090cefp-1", "-0x1.aed548f090ceep-1"),
        ("0x1.14a280fb5068bp-1", "0x1.14a280fb5068cp-1"),
        ("-0x1.8eb245cbee3a6p0", "-0x1.8eb245cbee3a5p0"),
      ),
      (
        "0x1p-60",
        ("0x1.fffffffffffffp-61", "0x1p-60"),
        ("0x1.fffffffffffffp-1", "0x1p0"),
        ("0x1p-60", "0x1.0000000000001p-60"),
      ),
      (
        "-0x1p-60",
        ("-0x1p-60", "-0x1.fffffffffffffp-61"),
        ("0x1.fffffffffffffp-1", "0x1p0"),
        ("-0x1.0000000000001p-60", "-0x1p-60"),
      ),
      (
        "0x1.921fb54442d18p0",
        ("0x1.fffffffffffffp-1", "0x1p0"),
        ("0x1.1a62633145c06p-54", "0x1.1a62633145c07p-54"),
        ("0x1.d02967c31cdb4p53", "0x1.d02967c31cdb5p53"),
      ),
      (
        "0x1.921fb54442d19p0",
        ("0x1.fffffffffffffp-1", "0x1p0"),
        ("-0x1.72cece675d1fdp-53", "-0x1.72cece675d1fcp-53"),
        ("-0x1.617a15494767bp52", "-0x1.617a15494767ap52"),
      ),
      (
        "0x1.921fb54442d18p1",
        ("0x1.1a62633145c06p-53", "0x1.1a62633145c07p-53"),
        ("-0x1p0", "-0x1.fffffffffffffp-1"),
        ("-0x1.1a62633145c07p-53", "-0x1.1a62633145c06p-53"),
      ),
    ] {
    let x = @binary.Binary::from_hex(arg, 53).unwrap()
    let box = Interval::from_bounds(x, x, precision=53)
    trig_point_check(box.try_sin().unwrap(), sn)
    trig_point_check(box.try_cos().unwrap(), cs)
    trig_point_check(box.try_tan().unwrap(), tn)
  }
}

///|
// oracle: A, S
// source: sin(0) = tan(0) = 0 and cos(0) = 1 with canonical stored zeros. The two adjacent dyadics contain pi/2 strictly by pi/2 = 0x1.921fb54442d18469898cc51701b8...p0. The tangent has both infinite limits there. S checks the point evaluator uses one directed call, passes through a reported failure and does not widen an exact response.
// shares: Binary constructors and Interval::from_bounds build the points. Binary::identical compares endpoints, Interval::is_entire checks the hull.
test "radian point dispatch keeps exact values, errors and pole crossings separate" {
  let x = @binary.Binary::one()
  let point = Interval::from_bounds(x, x, precision=53)
  let calls : Array[(@binary.Binary, @binary.BinaryContext)] = []
  let exact = point.try_trig_point_interval(fn(value, c) {
    calls.push((value, c))
    Ok((x, @binary.BinaryFlags::new()))
  })
  assert_eq(calls.length(), 1)
  assert_true(calls[0].0.identical(x) && calls[0].1.precision() == 53)
  assert_true(
    calls[0].1.rounding() == @binary.BinaryRoundingMode::RoundTowardNegative,
  )
  trig_point_check(exact.unwrap().unwrap(), ("0x1p0", "0x1p0"))
  let failure = point.try_trig_point_interval(fn(_, _) {
    Err(@def.ArithmeticError::domain_error("point"))
  })
  assert_true(failure is Some(Err(_)))
  let zero = Interval::from_bounds(
    @binary.Binary::negative_zero(),
    @binary.Binary::zero(),
    precision=53,
  )
  trig_point_check(zero.try_sin().unwrap(), ("0x0p0", "0x0p0"))
  trig_point_check(zero.try_cos().unwrap(), ("0x1p0", "0x1p0"))
  trig_point_check(zero.try_tan().unwrap(), ("0x0p0", "0x0p0"))
  let pole = Interval::from_bounds(
    @binary.Binary::from_hex("0x1.921fb54442d18p0", 53).unwrap(),
    @binary.Binary::from_hex("0x1.921fb54442d19p0", 53).unwrap(),
    precision=53,
  )
  assert_true(pole.try_tan().unwrap().is_entire())
}

///|
// oracle: A
// source: let s = 2^(emin-52), the 53-bit format's least positive value. For 0 < s < 1/2, 0 < sin(s) < s by integrating cos on [0,s]. Integrating sec^2 on the same interval gives s < tan(s) < 2s since cos(s) > 1-s^2/2 > 7/8. Odd symmetry gives the negative cases. Interval storage uses positive zero for both signs.
// shares: Binary constructors build the dyadics, Interval::from_bounds makes a point and Binary::identical checks both stored endpoints, including zero signs.
test "radian point bounds adjacent to zero at the format bottom" {
  let unit = @binary.BinCoeff::one()
  let s = @binary.Binary::make(unit, @binary.binary_value_e_min - 52, 53)
  let twice = @binary.Binary::make(unit, @binary.binary_value_e_min - 51, 53)
  let zero = @binary.Binary::zero()
  for
    (x, sl, sh, tl, th) in [
      (s, zero, s, s, twice),
      (s.neg(), s.neg(), zero, twice.neg(), s.neg()),
    ] {
    let point = Interval::from_bounds(x, x, precision=53)
    let sn = point.try_sin().unwrap()
    let tn = point.try_tan().unwrap()
    assert_true(sn.lo_.identical(sl) && sn.hi_.identical(sh))
    assert_true(tn.lo_.identical(tl) && tn.hi_.identical(th))
  }
}
