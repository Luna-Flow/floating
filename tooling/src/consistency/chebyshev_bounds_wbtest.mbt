///|
// oracle: A
// source: tools/chebyshev_bounds_test.py certifies the two progressions on
//   every argument. Accumulate their exact dyadic steps in binary64. Each
//   multiple of 1/64 needs at most 17 bits, so no addition can round.
// shares: Binary::from_double constructs exact expected values. Interval
//   accessors and Binary equality check them.
test "experimental Chebyshev endpoints match both certified progressions" {
  for
    (first, last, start, end, step) in [
      (74, 129, 68.375, 78.5, 0.9375),
      (599, 1422, 559.421875, 579.0, 0.953125),
    ] {
    let mut low = start
    let mut high = end
    for n in first..<=last {
      let word = n.to_uint64()
      let input = @binary.BinCoeff::from_uint64(word)
      let bounds = if first == 74 {
        [
          @non_rh.chebyshev_psi(word, precision=17),
          @assume_rh.chebyshev_psi(word, precision=17),
          @assume_rh.chebyshev_psi_coeff(input, precision=17),
        ]
      } else {
        [
          @non_rh.chebyshev_theta(word, precision=17),
          @assume_rh.chebyshev_theta(word, precision=17),
          @assume_rh.chebyshev_theta_coeff(input, precision=17),
        ]
      }
      for result in bounds {
        let interval = result.unwrap()
        assert_true(interval.lower_bound() == @binary.Binary::from_double(low))
        assert_true(interval.upper_bound() == @binary.Binary::from_double(high))
      }
      low = low + step
      high = high + 1.0
    }
  }
}

///|
// oracle: A
// source: at 25 * 2^59, the nearest 25-bit rounding boundaries lie
//   2^38 either side. The certified radii in tools/chebyshev_bounds_test.py
//   are 269161779200 under RH, 275961779200 and 281161779200 without RH.
//   Thus each unconditional interval reaches both adjacent rounding cells.
// shares: Binary::with_precision and to_hex read the rounded endpoints.
test "the RH interval certifies a common 25-bit rounding at a word input" {
  let n = 25UL << 59
  for
    result in [
      @assume_rh.chebyshev_theta(n, precision=65),
      @assume_rh.chebyshev_psi(n, precision=65),
    ] {
    let bounds = result.unwrap()
    for x in [bounds.lower_bound(), bounds.upper_bound()] {
      assert_eq(x.with_precision(25, RoundTiesToEven).to_hex(), "0x19p59")
    }
  }
  for
    result in [
      @non_rh.chebyshev_theta(n, precision=65),
      @non_rh.chebyshev_psi(n, precision=65),
    ] {
    let bounds = result.unwrap()
    let lo = bounds.lower_bound().with_precision(25, RoundTiesToEven)
    let hi = bounds.upper_bound().with_precision(25, RoundTiesToEven)
    assert_eq(lo.to_hex(), "0x18fffffp39")
    assert_eq(hi.to_hex(), "0x1900001p39")
  }
}
