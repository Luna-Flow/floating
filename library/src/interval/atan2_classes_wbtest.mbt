///|
fn at2c_b(text : String) -> @binary.Binary {
  @binary.Binary::from_hex(text, 53).unwrap()
}

///|
fn at2c_iv(lo : Int32, hi : Int32) -> Interval {
  Interval::from_bounds(
    @binary.Binary::from_int(lo, precision=53),
    @binary.Binary::from_int(hi, precision=53),
    precision=53,
  )
}

///|
fn at2c_check(
  got : Result[Interval, @def.ArithmeticError],
  lo : String,
  hi : String,
  msg : String,
) -> Unit raise {
  let want = Interval::from_bounds(at2c_b(lo), at2c_b(hi), precision=53)
  assert_true(got.unwrap().identical(want), msg~)
}

///|
// oracle: A
// source: the 53-bit neighbours of pi, pi/2 and pi/4, written as hexadecimal doubles from the digits of pi (pi = 0x1.921fb54442d18469898cc51701b8p1, so the downward rounding ends in ...d18 and the upward rounding in ...d19); the class of each box from IEEE 1788-2015 Table 9.1 (atan2 at (0, x < 0) is pi, at (0, x > 0) is 0, no value at (0, 0)) and 10.4 (hull of the range)
// shares: Binary::from_hex, Binary::from_int and Interval::from_bounds build the operands and the expected ends; Interval::identical compares
test "interval atan2: every class of the partition" {
  let pi_lo = "0x1.921fb54442d18p1"
  let pi_hi = "0x1.921fb54442d19p1"
  // empty operand
  assert_true(
    Interval::empty(precision=53).try_atan2(at2c_iv(1, 1)).unwrap().is_empty(),
  )
  // the box crosses the cut: the stand-in [-RU(pi), RU(pi)]
  at2c_check(
    at2c_iv(-1, 1).try_atan2(at2c_iv(-1, -1)),
    "-0x1.921fb54442d19p1",
    pi_hi,
    "cut",
  )
  // the point ordinate 0: no value at (0, 0)
  assert_true(at2c_iv(0, 0).try_atan2(at2c_iv(0, 0)).unwrap().is_empty())
  // point ordinate 0, abscissa ending at 0 from below: pi only
  at2c_check(at2c_iv(0, 0).try_atan2(at2c_iv(-1, 0)), pi_lo, pi_hi, "y=0, x<0")
  // point ordinate 0, abscissa starting at 0: the value 0 only
  at2c_check(
    at2c_iv(0, 0).try_atan2(at2c_iv(0, 1)),
    "0x0p0",
    "0x0p0",
    "y=0, x>0",
  )
  // point ordinate 0, abscissa on both sides: 0 and pi
  at2c_check(
    at2c_iv(0, 0).try_atan2(at2c_iv(-1, 1)),
    "0x0p0",
    pi_hi,
    "y=0, x both",
  )
  // general boxes: a point, the axis, a box of one corner pair
  at2c_check(
    at2c_iv(1, 1).try_atan2(at2c_iv(1, 1)),
    "0x1.921fb54442d18p-1",
    "0x1.921fb54442d19p-1",
    "pi/4",
  )
  at2c_check(
    at2c_iv(1, 1).try_atan2(at2c_iv(0, 0)),
    "0x1.921fb54442d18p0",
    "0x1.921fb54442d19p0",
    "pi/2",
  )
  at2c_check(
    at2c_iv(-1, -1).try_atan2(at2c_iv(1, 1)),
    "-0x1.921fb54442d19p-1",
    "-0x1.921fb54442d18p-1",
    "-pi/4",
  )
  at2c_check(
    at2c_iv(1, 1).try_atan2(at2c_iv(0, 1)),
    "0x1.921fb54442d18p-1",
    "0x1.921fb54442d19p0",
    "y>0, x from 0 to 1: [pi/4, pi/2]",
  )
  // a box ordinate that touches 0 is not a point ordinate: the whole range
  at2c_check(
    at2c_iv(0, 1).try_atan2(at2c_iv(1, 1)),
    "0x0p0",
    "0x1.921fb54442d19p-1",
    "y=[0,1], x=1: [0, pi/4]",
  )
  at2c_check(
    at2c_iv(-1, 0).try_atan2(at2c_iv(1, 1)),
    "-0x1.921fb54442d19p-1",
    "0x0p0",
    "y=[-1,0], x=1: [-pi/4, 0]",
  )
  // the abscissa starting at 0 does not cross the cut, even with y across 0
  at2c_check(
    at2c_iv(-1, 1).try_atan2(at2c_iv(0, 1)),
    "-0x1.921fb54442d19p0",
    "0x1.921fb54442d19p0",
    "y across 0, x from 0: [-pi/2, pi/2]",
  )
}

///|
// oracle: A
// source: IEEE 1788-2015 Table 9.1 and 10.4. At negative x, atan2(0,x)
// is pi while values for negative y approach -pi. On the positive
// vertical axis the only defined angle is pi/2. The adjacent dyadics
// follow from pi = 0x1.921fb54442d18469898cc51701b8...p1.
// shares: at2c_iv constructs exact integer bounds. at2c_check reads the
// written hexadecimal endpoints and compares them with Interval::identical.
test "interval atan2 includes the edge of the cut but excludes the origin" {
  at2c_check(
    at2c_iv(-1, 0).try_atan2(at2c_iv(-1, -1)),
    "-0x1.921fb54442d19p1",
    "0x1.921fb54442d19p1",
    "y reaches the cut from below",
  )
  at2c_check(
    at2c_iv(0, 1).try_atan2(at2c_iv(0, 0)),
    "0x1.921fb54442d18p0",
    "0x1.921fb54442d19p0",
    "the positive y-axis starts at the omitted origin",
  )
}
