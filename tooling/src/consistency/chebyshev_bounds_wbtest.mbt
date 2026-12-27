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
          @asm_rh.chebyshev_psi(word, precision=17),
          @asm_rh.chebyshev_psi_coeff(input, precision=17),
        ]
      } else {
        [
          @non_rh.chebyshev_theta(word, precision=17),
          @asm_rh.chebyshev_theta(word, precision=17),
          @asm_rh.chebyshev_theta_coeff(input, precision=17),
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
