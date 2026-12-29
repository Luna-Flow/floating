///|
/// Form both full integer products independently, including every low limb.
fn check_adjacent_product(
  a : @binary_kernel.Coeff,
  a1 : @binary_kernel.Coeff,
  b : @binary_kernel.Coeff,
  b1 : @binary_kernel.Coeff,
  p : Int32,
) -> Unit raise {
  let exponent = 1 - p
  let point = fn(x : @binary_kernel.Coeff) {
    @binary.Binary::make(@binary.BinCoeff::from_kernel(x), exponent, p)
  }
  let low = @binary.Binary::make(
    @binary.BinCoeff::from_kernel(a.mul(b)),
    2 * exponent,
    p,
    mode=RoundTowardNegative,
  )
  let high = @binary.Binary::make(
    @binary.BinCoeff::from_kernel(a1.mul(b1)),
    2 * exponent,
    p,
    mode=RoundTowardPositive,
  )
  for na in [false, true] {
    for nb in [false, true] {
      let ia = if na {
        Interval::from_bounds(point(a1).neg(), point(a).neg())
      } else {
        Interval::from_bounds(point(a), point(a1))
      }
      let ib = if nb {
        Interval::from_bounds(point(b1).neg(), point(b).neg())
      } else {
        Interval::from_bounds(point(b), point(b1))
      }
      let actual = ia.mul(ib)
      assert_true(actual.lo_.identical(if na == nb { low } else { high.neg() }))
      assert_true(actual.hi_.identical(if na == nb { high } else { low.neg() }))
    }
  }
}

///|
// oracle: B
// source: For positive magnitudes multiply both integer corners exactly,
//   then round only the exact dyadic bounds outward. Reflect both ends
//   for an odd number of negative intervals. Include singleton operands,
//   a binade change, carries, non-neighbours and both sides of word cuts.
// shares: Coeff::mul performs full integer products. Binary::make normalises
//   the exact results and Binary::identical checks endpoint representations.
// primitives: Coeff::mul has exact integer products in binary_kernel/coeff_wbtest.mbt.
//   The binary MPFR and TestFloat rows check Binary::make and directed rounding.
test "adjacent magnitude products agree with exact integer corners" {
  let one = @binary_kernel.Coeff::one()
  for p in [511, 512, 513, 1023, 1024, 1025, 1055, 1056, 1087, 1088, 2048, 8192] {
    let m = one.shift_left(p - 1)
    let end = m.shift_left(1)
    let last = end.sub_checked(one).unwrap()
    let a = m.add(m.shift_right(3)).add(one.shift_left(p / 2)).add(one)
    let b = m
      .add(m.shift_right(1))
      .add(one.shift_left(p / 2 + 21))
      .add(one.shift_left(3))
    let c = a.add(one)
    let d = b.add(one)
    check_adjacent_product(a, c, b, d, p)
    check_adjacent_product(b, d, b, d, p)
    check_adjacent_product(b, b, a, c, p)
    check_adjacent_product(a, c, b, b, p)
    check_adjacent_product(a, a, b, b, p)
    check_adjacent_product(a, c, last, end, p)
    check_adjacent_product(last, end, last, end, p)
    check_adjacent_product(a, c.add(one.shift_left(p - 4)), b, d, p)
    check_adjacent_product(m, m.add(one), a, c, p)
    check_adjacent_product(
      a,
      c,
      m.add(one.shift_left(64)),
      m.add(one.shift_left(64)).add(one),
      p,
    )
  }
}
