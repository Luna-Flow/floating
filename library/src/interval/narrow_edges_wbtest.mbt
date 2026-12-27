///|
// oracle: A
// source: Write M = 2^189. The displayed integers satisfy H*M = x^2 + 7.
//   Hence (x-1)^2 < (H-1)*M < x^2 < H*M < (x+1)^2. The first two
//   64-bit comparison windows agree, the last differs by seven.
// shares: BinCoeff::parse reads the constants. The constructors place
//   both input and output integers on the same exact grid.
test "sqrt resolves the upper step in the final word" {
  let h = @binary.BinCoeff::parse(
      "25940a9e40176087294b4bca69bedea161c5ec1320089fa3",
      radix=16,
    )
    .unwrap()
    .to_kernel()
  let x = @binary.BinCoeff::parse(
      "22ad5a2148a31edcea39f1bf73c0523a19b4bb639c98c0b5",
      radix=16,
    )
    .unwrap()
    .to_kernel()
  let one = @binary_kernel.Coeff::one()
  check_sqrt_bounds(
    adjacent_endpoint(h.sub_checked(one).unwrap(), -189, 190),
    adjacent_endpoint(h, -189, 190),
    adjacent_endpoint(x.sub_checked(one).unwrap(), -189, 190),
    adjacent_endpoint(x.add(one), -189, 190),
  )
}

///|
// oracle: A
// source: The two endpoints are powers of four. Their exponent difference
//   exceeds Int32::max_value even though each exponent and its half fit.
// shares: Binary::make constructs the four compact powers of two.
test "sqrt of a wide interval needs no signed exponent difference" {
  let p = @binary.binary_precision_max
  let one = @binary_kernel.Coeff::one()
  check_sqrt_bounds(
    adjacent_endpoint(one, -1342177276, p),
    adjacent_endpoint(one, 1073741822, p),
    adjacent_endpoint(one, -671088638, p),
    adjacent_endpoint(one, 536870911, p),
  )
}

///|
// oracle: A
// source: The square root is defined on the nonnegative part. Its values
//   at 0, 1, 4 and 9 are exact. An infinite upper endpoint stays infinite.
//   The root of the predecessor of 1 lies strictly between that value and 1.
// shares: The interval constructor widens the precision of exact bounds.
test "sqrt keeps the public bounds for mixed precisions and clipped intervals" {
  for p in [61, 128, 512] {
    let z = @binary.Binary::zero(precision=p)
    let nz = @binary.Binary::negative_zero(precision=p)
    let inf = @binary.Binary::inf(precision=p)
    let ninf = @binary.Binary::inf(negative=true, precision=p)
    let one = @binary.Binary::from_int(1, precision=p)
    let two = @binary.Binary::from_int(2, precision=p)
    let three = @binary.Binary::from_int(3, precision=p)
    let neg = @binary.Binary::from_int(-1, precision=p)
    let four = @binary.Binary::from_int(4, precision=5)
    let nine = @binary.Binary::from_int(9, precision=p)
    check_sqrt_bounds(four, nine, two, three)
    check_sqrt_bounds(four, inf, two, inf)
    check_sqrt_bounds(ninf, nine, z, three)
    check_sqrt_bounds(nz, nine, z, three)
    check_sqrt_bounds(z, inf, z, inf)
    assert_true(Interval::from_bounds(ninf, neg).sqrt().is_empty())
    assert_true(Interval::empty(precision=p).sqrt().is_empty())
    let zeros = Interval::from_bounds(nz, nz).sqrt()
    assert_true(zeros.lower_bound().identical(nz))
    assert_true(zeros.upper_bound().identical(z))
    let c = @binary_kernel.Coeff::one()
    let prev = adjacent_endpoint(c.shift_left(p).sub_checked(c).unwrap(), -p, p)
    check_sqrt_bounds(prev, prev, prev, one)
    // At p = 61, 1 and 9 agree in the first window on prev's grid.
    // Only the former is adjacent. The latter shares an exponent with 1.
    check_sqrt_bounds(prev, nine, prev, three)
    check_sqrt_bounds(one, nine, one, three)
    check_sqrt_bounds(prev, inf, prev, inf)
    // At 9/4 the exact root 3/2 is inside a binade. A spurious extra
    // upper step survives normalisation. For u = 2^(1-p) the lower
    // operand is 9/4 - 2u, strictly between (3/2-u)^2 and (3/2)^2.
    let h = @binary_kernel.Coeff::from_uint64(9UL).shift_left(p - 4)
    let x = @binary_kernel.Coeff::from_uint64(3UL).shift_left(p - 2)
    check_sqrt_bounds(
      adjacent_endpoint(h.sub_checked(c).unwrap(), 2 - p, p),
      adjacent_endpoint(h, 2 - p, p),
      adjacent_endpoint(x.sub_checked(c).unwrap(), 1 - p, p),
      adjacent_endpoint(x, 1 - p, p),
    )
  }
}
