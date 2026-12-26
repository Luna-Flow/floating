///|
// oracle: A
// source: exact powers of two at p=53. The distance from the smallest quantum (-1073741874) to the highest binade (1073741823) is 2147483697. Adding or subtracting that count gives the opposite endpoint exactly, independent of rounding direction and sign.
// shares: Binary::make and from_double construct inputs, neg changes the sign of the count, identical and BinaryFlags::new check the result
test "binary scaleB accepts the full exact exponent gap in both directions" {
  let gap = @binary.Binary::from_double(2147483697.0, precision=32)
  for
    mode in [
      @binary.BinaryRoundingMode::RoundTiesToEven,
      RoundTiesToAway,
      RoundTowardZero,
      RoundTowardPositive,
      RoundTowardNegative,
    ] {
    let context = @binary.BinaryContext::new(precision=53, rounding=mode)
    for negative in [false, true] {
      let low = @binary.Binary::make(
        @binary.BinCoeff::one(),
        -1073741874,
        53,
        negative~,
      )
      let high = @binary.Binary::make(
        @binary.BinCoeff::one(),
        1073741823,
        53,
        negative~,
      )
      let (up, up_flags) = low.scaleb_ctx(gap, context)
      let (down, down_flags) = high.scaleb_ctx(gap.neg(), context)
      assert_true(up.identical(high))
      assert_true(down.identical(low))
      assert_true(up_flags == @binary.BinaryFlags::new())
      assert_true(down_flags == @binary.BinaryFlags::new())
    }
  }
}
