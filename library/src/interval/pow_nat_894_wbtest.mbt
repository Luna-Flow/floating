///|
fn pow_nat_box(lo : Double, hi : Double, precision : Int32) -> Interval {
  Interval::from_bounds(
    @binary.Binary::from_double(lo),
    @binary.Binary::from_double(hi),
  ).with_precision(precision)
}

///|
// oracle: A
// source: interval products treat the factors as independent: [-1, 1] * [-1, 1] = [-1, 1], whereas {t^2 : t in [-1, 1]} = [0, 1] (IEEE 1788-2015 12.10.2 asks pown-class operations for valid, not tightest); written out
// shares: pow_nat_box (Interval::from_bounds on Binary::from_double) builds the input; pown and pow_nat_checked are the code under test
test "pow_nat_checked is valid but not tightest on a base containing 0 (#894)" {
  let ctx = @lf_arith.ArithmeticContext::new(53)
  let x = pow_nat_box(-1.0, 1.0, 53)
  assert_true(
    x.pow_nat_checked(2U, ctx).unwrap().equal(pow_nat_box(-1.0, 1.0, 53)),
  )
  assert_true(x.pown(2).equal(pow_nat_box(0.0, 1.0, 53)))
  // [-1, 1] is symmetric, so every product of copies of it is [-1, 1] again and
  // the odd power equals pown. This is not a property of odd powers in general.
  assert_true(x.pow_nat_checked(3U, ctx).unwrap().equal(x.pown(3)))
}

///|
// oracle: A
// source: [-2, 3] * [-2, 3] = [-6, 9] and [-6, 9] * [-2, 3] = [-18, 27], whereas the range of t^3 on [-2, 3] is [-8, 27] (t^3 is increasing); all values are exact in 53 bits; written out
// shares: pow_nat_box (Interval::from_bounds on Binary::from_double) builds the inputs; pown and pow_nat_checked are the code under test
test "pow_nat_checked is wider than pown for an odd power of an asymmetric base (#894)" {
  let ctx = @lf_arith.ArithmeticContext::new(53)
  let x = pow_nat_box(-2.0, 3.0, 53)
  let wide = x.pow_nat_checked(3U, ctx).unwrap()
  assert_true(wide.equal(pow_nat_box(-18.0, 27.0, 53)))
  assert_true(x.pown(3).equal(pow_nat_box(-8.0, 27.0, 53)))
  assert_true(@lf_arith.Contains::contains(wide, x.pown(3)))
}

///|
// oracle: B
// source: the product of n copies of X encloses {t^n : t in X}, and pown returns the hull of that set; pown is a different route (monotone pieces of one variable) from the repeated products of pow_nat_checked. First wider exponent for [3, 3] and [-3, -2] at p = 24, derived: 3^15 = 14348907 fits in 24 bits; 3^16 = 43046721 needs 26 bits, so both routes round once at n = 16 (the product route squares exact values up to 3^8, then rounds once); at n = 17 the product route multiplies an already rounded bound by 3 and rounds again. For [1.1, 1.3] at p = 53 (from n = 4) the exponent is measured on f403bd66, a regression pin of the documented example, not derived
// shares: pow_nat_box and Interval::with_precision (outward rounding of each endpoint) are used on both sides
// primitives: Interval::from_bounds, Interval::equal, Contains::contains
test "pow_nat_checked contains pown and is wider for sign-definite bases (#894)" {
  // (lower, upper, precision, first exponent where the product route is wider)
  let cases : Array[(Double, Double, Int32, Int32)] = [
    (1.1, 1.3, 53, 4),
    (3.0, 3.0, 24, 17),
    (-3.0, -2.0, 24, 17),
  ]
  for c in cases {
    let (lo, hi, p, first_wider) = c
    let x = pow_nat_box(lo, hi, p)
    let ctx = @lf_arith.ArithmeticContext::new(p)
    for n in 0..<(first_wider + 3) {
      let tight = x.pown(n)
      let wide = x.pow_nat_checked(n.reinterpret_as_uint(), ctx).unwrap()
      assert_true(@lf_arith.Contains::contains(wide, tight))
      assert_eq(tight.equal(wide), n < first_wider)
    }
  }
}
