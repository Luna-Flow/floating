///|
// oracle: A
// source: the domains in IEEE 1788-2015 Table 10.5 and the hull over defined points in 10.4. The reciprocal cube root decreases on each side of zero, equals +/-1/2 at +/-8, tends to 0 at infinity and diverges with the sign of the side at zero. An even negative degree keeps only x > 0.
// shares: Binary::from_int, from_double, zero, negative_zero and inf and Interval::from_bounds build input and expected intervals; Interval::identical compares them
test "rootn: a negative degree at a zero end or across zero" {
  for precision in [1, 3, 53, 128, @binary.binary_precision_max] {
    let eight = @binary.Binary::from_int(8, precision~)
    let four = @binary.Binary::from_int(4, precision~)
    let half = @binary.Binary::from_double(0.5, precision~)
    let inf = pos_inf(precision)
    let zero = @binary.Binary::zero(precision~)
    let empty = Interval::empty(precision~)
    let pos = Interval::from_bounds(half, inf)
    let neg = Interval::from_bounds(inf.neg(), half.neg())
    for z in [zero, @binary.Binary::negative_zero(precision~)] {
      for
        row in [
          (z, zero, -3, empty),
          (zero, z, -3, empty),
          (z, z, -3, empty),
          (z, eight, -3, pos),
          (eight.neg(), z, -3, neg),
          (eight.neg(), eight, -3, Interval::entire(precision~)),
          (z, inf, -3, Interval::from_bounds(zero, inf)),
          (inf.neg(), z, -3, Interval::from_bounds(inf.neg(), zero)),
          (z, zero, -2, empty),
          (four.neg(), z, -2, empty),
          (z, four, -2, pos),
          (four.neg(), four, -2, pos),
        ] {
        let (lo, hi, degree, want) = row
        let x = Interval::from_bounds(lo, hi)
        assert_true(x.try_rootn(degree).unwrap().identical(want))
        assert_true(x.rootn(degree).identical(want))
        let dec = DecoratedInterval::new(x).rootn(degree)
        assert_true(dec.interval().identical(want))
        assert_eq(dec.decoration(), Trv)
      }
    }
  }
}

///|
// oracle: A
// source: at three bits, (3/4)^3 < 1/2 < (7/8)^3, so the reciprocal cube root of 2 rounds down to 3/4, and that of -2 rounds up to -3/4. At +/- infinity the limit is zero, printed as 0 by the project text form.
// shares: Binary::from_int, from_double, inf and negative_zero and Interval::from_bounds build the boxes; Interval::identical and to_midpoint_radius_string check the results
test "rootn: one directed rounding at the end opposite the pole" {
  let z = @binary.Binary::negative_zero(precision=3)
  let two = @binary.Binary::from_int(2, precision=3)
  let bound = @binary.Binary::from_double(0.75, precision=3)
  let inf = pos_inf(3)
  assert_true(
    Interval::from_bounds(z, two)
    .rootn(-3)
    .identical(Interval::from_bounds(bound, inf)),
  )
  assert_true(
    Interval::from_bounds(two.neg(), z)
    .rootn(-3)
    .identical(Interval::from_bounds(inf.neg(), bound.neg())),
  )
  let left = Interval::from_bounds(inf.neg(), z)
  let right = Interval::from_bounds(z, inf)
  for degree in [-3, -1, 1, 3] {
    assert_eq(left.rootn(degree).to_midpoint_radius_string(), "[-inf, 0]")
    assert_eq(right.rootn(degree).to_midpoint_radius_string(), "[0, inf]")
  }
}

///|
// oracle: A
// source: 1 / 2^(e_min-52) exceeds the largest finite magnitude (2^53-1)*2^(e_max-52). Rounding toward zero gives that magnitude. The root of 1 at any nonzero degree is 1 and the odd root of -1 is -1, including the extreme Int32 degrees.
// shares: Binary::make, one, zero and inf and Interval::from_bounds build the boxes; Interval::identical compares
test "rootn: one-sided reciprocal overflow and boundary degrees" {
  let tiny = @binary.Binary::make(
    @binary.BinCoeff::one(),
    @binary.binary_value_e_min - 52,
    53,
  )
  let largest = @binary.Binary::make(
    @binary.BinCoeff::from_uint64((1UL << 53) - 1UL),
    @binary.binary_value_e_max - 52,
    53,
  )
  let zero = @binary.Binary::zero(precision=53)
  let one = @binary.Binary::one(precision=53)
  let inf = pos_inf(53)
  for
    row in [
      (zero, tiny, -1, largest, inf),
      (tiny.neg(), zero, -1, inf.neg(), largest.neg()),
      (zero, one, -2147483647, one, inf),
      (one.neg(), zero, -2147483647, inf.neg(), one.neg()),
      (one.neg(), one, -2147483647 - 1, one, inf),
    ] {
    let (a, b, n, lo, hi) = row
    let got = Interval::from_bounds(a, b).try_rootn(n).unwrap()
    assert_true(got.identical(Interval::from_bounds(lo, hi)))
  }
}
