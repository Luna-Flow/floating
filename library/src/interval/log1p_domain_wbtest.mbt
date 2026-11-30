///|
fn l1d_iv(lo : Int32, hi : Int32) -> Interval {
  Interval::from_bounds(
    @binary.Binary::from_int(lo, precision=53),
    @binary.Binary::from_int(hi, precision=53),
    precision=53,
  )
}

///|
// oracle: A
// source: IEEE 1788-2015 Table 10.5 (logp1 has the domain (-1, inf)), 10.4 (the natural extension is the hull of the range of f over the points of the box that lie in the domain, so a box with no such point gives the empty set; the standard's own example is sqrt[-2,-1] = empty) and 11.2 (the decoration of an empty result is trv); ln(2) = 0x1.62e42fefa39ef35793c7673007e5ed5e8p-1, so the upward 53-bit rounding is 0x1.62e42fefa39f0p-1
// shares: Interval::from_bounds, Binary::from_int and Binary::from_hex build the operands and the expected ends; Interval::identical compares
test "interval log1p: a box whose upper end is -1 or below has no point of the domain" {
  let minus_one = @binary.Binary::from_int(-1, precision=53)
  let boxes = [
    ("[-1,-1]", l1d_iv(-1, -1)),
    ("[-2,-1]", l1d_iv(-2, -1)),
    ("[-inf,-1]", Interval::from_bounds(neg_inf(53), minus_one, precision=53)),
    ("[-3,-2]", l1d_iv(-3, -2)),
  ]
  for item in boxes {
    let (name, x) = item
    assert_true(x.log1p().is_empty(), msg="log1p \{name}")
    assert_true(x.try_log1p().unwrap().is_empty(), msg="try_log1p \{name}")
    let d = DecoratedInterval::new(x).log1p()
    assert_true(d.interval().is_empty(), msg="decorated log1p \{name}")
    assert_true(d.decoration() == Trv, msg="decoration \{name}")
  }
}

///|
// oracle: A
// source: IEEE 1788-2015 Table 10.5 and 10.4 as in the test above: for a box with lo <= -1 < hi the lower end is -inf (the limit at -1 from above) and the upper end is the upward rounding of ln(1 + hi); ln(2) = 0x1.62e42fefa39ef35793c7673007e5ed5e8p-1, upward 53-bit 0x1.62e42fefa39f0p-1; the decoration is trv because the box leaves the domain (11.2)
// shares: Interval::from_bounds, Binary::from_int and Binary::from_hex build the operands and the expected ends; Interval::identical compares
test "interval log1p: a box that starts at or below -1 and reaches past it keeps -inf" {
  let ln2_up = @binary.Binary::from_hex("0x1.62e42fefa39f0p-1", 53).unwrap()
  let cases = [
    (
      "[-1,0]",
      l1d_iv(-1, 0),
      neg_inf(53),
      @binary.Binary::from_int(0, precision=53),
    ),
    (
      "[-2,0]",
      l1d_iv(-2, 0),
      neg_inf(53),
      @binary.Binary::from_int(0, precision=53),
    ),
    ("[-1,1]", l1d_iv(-1, 1), neg_inf(53), ln2_up),
  ]
  for item in cases {
    let (name, x, lo, hi) = item
    let want = Interval::from_bounds(lo, hi, precision=53)
    assert_true(x.log1p().identical(want), msg="log1p \{name}")
    assert_true(x.try_log1p().unwrap().identical(want), msg="try_log1p \{name}")
    let d = DecoratedInterval::new(x).log1p()
    assert_true(d.interval().identical(want), msg="decorated \{name}")
    assert_true(d.decoration() == Trv, msg="decoration \{name}")
  }
  // the box inside the domain keeps the decoration com
  let inside = DecoratedInterval::new(l1d_iv(0, 0)).log1p()
  assert_true(inside.decoration() == Com)
}
