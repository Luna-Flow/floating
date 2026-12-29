///|
fn adjacent_endpoint(
  integer : @binary_kernel.Coeff,
  exponent : Int32,
  p : Int32,
) -> @binary.Binary {
  @binary.Binary::make(@binary.BinCoeff::from_kernel(integer), exponent, p)
}

///|
fn check_sqrt_bounds(
  lo : @binary.Binary,
  hi : @binary.Binary,
  lower : @binary.Binary,
  upper : @binary.Binary,
) -> Unit raise {
  let actual = Interval::from_bounds(lo, hi).sqrt()
  assert_false(actual.is_empty())
  assert_true(actual.lo_.identical(lower))
  assert_true(actual.hi_.identical(upper))
}

///|
// oracle: A
// source: Put M = 2^(p-1). For k in 0..3, compare M(M+k) with the
//   three squares M^2, (M+1)^2 and (M+2)^2. Immediately below 1 the
//   root grid is twice as fine. The predecessor of 1 has a root strictly
//   between itself and 1, while the exact root of 1 is the upper endpoint.
// shares: Binary::make constructs the dyadic inputs and expected bounds.
//   Binary::identical checks the representation of each endpoint.
test "sqrt of adjacent endpoints distinguishes the exact upper square from the next step" {
  for
    p in [
      4, 24, 52, 53, 54, 60, 61, 62, 63, 64, 65, 66, 125, 126, 127, 128, 129, 130,
      191, 192, 193, 255, 256, 257, 511, 512, 513, 2048,
    ] {
    let one = @binary_kernel.Coeff::one()
    let m = one.shift_left(p - 1)
    let x = fn(k : UInt64) {
      adjacent_endpoint(m.add(@binary_kernel.Coeff::from_uint64(k)), 1 - p, p)
    }
    let prev = adjacent_endpoint(
      m.shift_left(1).sub_checked(one).unwrap(),
      -p,
      p,
    )
    check_sqrt_bounds(prev, x(0UL), prev, x(0UL))
    check_sqrt_bounds(x(0UL), x(1UL), x(0UL), x(1UL))
    check_sqrt_bounds(x(1UL), x(2UL), x(0UL), x(1UL))
    check_sqrt_bounds(x(2UL), x(3UL), x(0UL), x(2UL))
    check_sqrt_bounds(x(2UL), x(2UL), x(0UL), x(1UL))
    check_sqrt_bounds(x(0UL), x(0UL), x(0UL), x(0UL))
  }
}

///|
// oracle: B
// source: Compare against two independent calls to the directed context
//   operations, including a non-neighbour differing only in a high limb.
// shares: Both calculations use the same integer square-root kernel.
// primitives: bin_coeff_sqrt_rem_scaled and Binary::sqrt_ctx, checked
//   against integer square inequalities here and against independent
//   rounded answers in binary/arith_rows_wbtest.mbt.
test "sqrt agrees with the directed endpoints across exponent and spacing changes" {
  for p in [4, 24, 53, 60, 61, 64, 65, 128, 129, 192, 257, 512] {
    let one = @binary_kernel.Coeff::one()
    let m = one.shift_left(p - 1)
    let two = @binary_kernel.Coeff::from_uint64(2UL)
    let almost = m.shift_left(1).sub_checked(one).unwrap()
    for
      top in [
        @binary.binary_value_e_min, -77, -2, -1, 0, 1, 2, 77, @binary.binary_value_e_max,
      ] {
      let grid = top - (p - 1)
      let cases = [
        (m, m.add(one)),
        (m.add(one), m.add(two)),
        (m.add(one), m.add(two).add(one.shift_left(p - 3))),
        (m.add(one), m.add(one)),
        (almost.sub_checked(one).unwrap(), almost),
      ]
      for pair in cases {
        let lo = adjacent_endpoint(pair.0, grid, p)
        let hi = adjacent_endpoint(pair.1, grid, p)
        check_sqrt_bounds(
          lo,
          hi,
          lo.sqrt_ctx(
            @binary.BinaryContext::new(
              precision=p,
              rounding=RoundTowardNegative,
            ),
          ).0,
          hi.sqrt_ctx(
            @binary.BinaryContext::new(
              precision=p,
              rounding=RoundTowardPositive,
            ),
          ).0,
        )
      }
    }
    let tiny = @binary.binary_value_e_min - (p - 1)
    let minimum = adjacent_endpoint(one, tiny, p)
    let next = adjacent_endpoint(two, tiny, p)
    check_sqrt_bounds(
      minimum,
      next,
      directed_sqrt(minimum, p, false),
      directed_sqrt(next, p, true),
    )
    let low = adjacent_endpoint(one, tiny, p)
    let high = adjacent_endpoint(one, @binary.binary_value_e_max, p)
    check_sqrt_bounds(
      low,
      high,
      directed_sqrt(low, p, false),
      directed_sqrt(high, p, true),
    )
  }
}

///|
// oracle: A
// source: The nonnegative square root of four is two. The compact perfect
//   square at the largest supported precision requires no padded radicand.
// shares: Binary::make constructs the powers of two.
test "sqrt of a compact singleton at maximum precision" {
  let p = @binary.binary_precision_max
  let one = @binary_kernel.Coeff::one()
  let four = adjacent_endpoint(one, 2, p)
  let two = adjacent_endpoint(one, 1, p)
  check_sqrt_bounds(four, four, two, two)
}
