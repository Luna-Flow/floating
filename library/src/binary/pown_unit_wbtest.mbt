///|
// oracle: A
// source: x = 1 + 2^-16390, n = 3 and p = 1. The twelve working
//   precisions are 8 * 2^j, j = 0..11. Both multiplications round to
//   1 throughout. The exact cube is strictly between 1 and 1 + 2^-16388.
//   The raw coefficient of its exact fallback would be just 49171 bits.
// shares: make and shift_left build the dyadic. binary_pow_ziv is
//   tested directly so an exact fallback cannot hide a missed proof.
test "pown certifies a chain rounded to one before the exact fallback" {
  let x = Binary::make_coeff(
    Coeff::one().shift_left(16390).add(Coeff::one()),
    -16390,
    16391,
  )
  let ctx = BinaryContext::new(
    precision=1,
    e_max=1,
    rounding=RoundTowardPositive,
  )
  let (value, flags) = binary_pow_ziv(x, 3U, false, ctx).unwrap()
  assert_true(value.identical(Binary::from_int(2, precision=1)))
  assert_eq(flags.to_testfloat_bits(), 1)
}

///|
// oracle: A
// source: for z = 2^-192 and 0 < |n| <= 17 the magnitudes (1 +/- z)^n
//   lie in [1-17z, 1/(1-17z)] by Bernoulli. All are distinct from 1.
//   At p = 1 and p = 4 the exterior neighbours of one are prescribed
//   below. Its predecessor has exponent -1 on the unbounded p-bit grid.
// shares: from_hex and one supply dyadics. neg and identical preserve
//   and check the signs of zero. to_testfloat_bits reads the five flags.
test "pown near signed one with reciprocal odd and even powers" {
  let above = Binary::from_hex("0x1" + "0".repeat(47) + "1p-192", 193).unwrap()
  let below = Binary::from_hex("0x" + "f".repeat(48) + "p-192", 193).unwrap()
  for
    (p, e_max, prev, next) in [
      (1, 1, "0x0p0", "0x1p1"),
      (4, 1, "0x7p-3", "0x9p-3"),
      (4, 2, "0xfp-4", "0x9p-3"),
    ] {
    let one = Binary::one(precision=p)
    let smaller = Binary::from_hex(prev, p).unwrap()
    let larger = Binary::from_hex(next, p).unwrap()
    for (x, high) in [(above, true), (below, false)] {
      for n in [-17, -16, 16, 17] {
        let greater = high != (n < 0)
        for neg in [false, true] {
          let base = if neg { x.neg() } else { x }
          let minus = neg && n % 2 != 0
          for
            (rounding, pos, neg_dir) in [
              (RoundTiesToEven, 0, 0),
              (RoundTiesToAway, 0, 0),
              (RoundTowardZero, -1, -1),
              (RoundTowardPositive, 1, -1),
              (RoundTowardNegative, -1, 1),
            ] {
            let direction = if minus { neg_dir } else { pos }
            let want = if greater && direction > 0 {
              larger
            } else if !greater && direction < 0 {
              smaller
            } else {
              one
            }
            for tininess in [BeforeRounding, AfterRounding] {
              let ctx = BinaryContext::new(
                precision=p,
                e_max~,
                rounding~,
                tininess~,
              )
              let (value, flags) = base.pown_ctx(n, ctx)
              assert_true(
                value.identical(if minus { want.neg() } else { want }),
              )
              let tiny = !greater &&
                e_max == 1 &&
                (tininess == BeforeRounding || direction < 0)
              assert_eq(flags.to_testfloat_bits(), if tiny { 3 } else { 1 })
            }
          }
        }
      }
    }
  }
}
