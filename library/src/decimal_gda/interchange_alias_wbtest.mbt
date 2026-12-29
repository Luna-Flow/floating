///|
// oracle: B
// source: M. F. Cowlishaw, A Summary of Densely Packed Decimal encoding,
//   https://speleotrove.com/decimal/DPDecimal.html, the all-large row.
//   For three digits in {8, 9}, bits 9 and 8 are ignored. The three
//   low bits of the digits occupy positions 7, 4, 0. Encode the other
//   declets and the biased exponent as zero, then decode all 24 aliases
//   in every position of each format.
// shares: GdaInterchange::to_decimal and canonical are under test.
// primitives: core BigInt shifts, addition and multiplication.
test "redundant DPD declets retain the finite coefficient and signed quantum" {
  for
    (format, bits, p, bias, groups) in [
      (GdaInterchangeFormat::Decimal32, 32, 7, 101, 2),
      (GdaInterchangeFormat::Decimal64, 64, 16, 398, 5),
      (GdaInterchangeFormat::Decimal128, 128, 34, 6176, 11),
    ] {
    let mut place = 1N
    for group in 0..<groups {
      for k in 0..<8 {
        let x = k >> 2
        let y = (k >> 1) & 1
        let z = k & 1
        let digits = 888 + 100 * x + 10 * y + z
        let code = 0x6e + (x << 7) + (y << 4) + z
        let coefficient = BigInt::from_int(digits) * place
        for negative in [false, true] {
          let sign = if negative { 1N << (bits - 1) } else { 0N }
          let canonical = sign + (BigInt::from_int(code) << (group * 10))
          for extra in 1..<=3 {
            let raw : GdaInterchange = {
              format,
              bits: canonical + (BigInt::from_int(extra) << (group * 10 + 8)),
            }
            let value = raw.to_decimal()
            assert_true(value.is_canonical() && value.is_finite())
            assert_eq(value.is_signed(), negative)
            assert_eq(value.precision(), p)
            assert_eq(value.exponent10(), -bias)
            assert_eq(value.coefficient(), coefficient)
            assert_eq(raw.canonical().bits, canonical)
          }
        }
      }
      place = place * 1000N
    }
  }
}

///|
// oracle: B
// source: IEEE 754-2019 section 3.5.2, decimal special
//   encodings. Infinity ignores trailing bits. NaN retains its sign,
//   signaling bit and diagnostic. The canonical declet for 999 is 255
//   and its all-ones alias is 1023. The extra exponent bits are ignored.
// shares: interchange decoding and canonicalization under test.
// primitives: core BigInt arithmetic and shifts.
test "noncanonical special encodings preserve sign and NaN diagnostics" {
  for
    (format, bits, p, groups) in [
      (GdaInterchangeFormat::Decimal32, 32, 7, 2),
      (GdaInterchangeFormat::Decimal64, 64, 16, 5),
      (GdaInterchangeFormat::Decimal128, 128, 34, 11),
    ] {
    for negative in [false, true] {
      let sign = if negative { 1N << (bits - 1) } else { 0N }
      let inf = sign + (30N << (bits - 6))
      let raw : GdaInterchange = {
        format,
        bits: inf + (1N << (bits - 6)) - 1N,
      }
      let infinity = raw.to_decimal()
      assert_true(infinity.is_infinite() && !infinity.is_nan())
      assert_eq(infinity.is_signed(), negative)
      assert_eq(infinity.precision(), p)
      assert_eq(infinity.coefficient(), 0N)
      assert_eq(raw.canonical().bits, inf)
      for signaling in [false, true] {
        let prefix = sign + ((if signaling { 63N } else { 62N }) << (bits - 7))
        for zero in [false, true] {
          let mut expected = 0N
          let mut diagnostic = 0N
          let mut redundant = 0N
          if !zero {
            for _ in 0..<groups {
              expected = expected * 1000N + 999N
              diagnostic = (diagnostic << 10) + 255N
              redundant = (redundant << 10) + 1023N
            }
          }
          let raw : GdaInterchange = {
            format,
            bits: prefix + (1N << (bits - 8)) + redundant,
          }
          let nan = raw.to_decimal()
          assert_true(nan.is_nan() && !nan.is_infinite())
          assert_eq(nan.is_signed(), negative)
          assert_eq(nan.is_snan(), signaling)
          assert_eq(nan.is_qnan(), !signaling)
          assert_eq(nan.precision(), p)
          assert_eq(nan.exponent10(), 0)
          assert_eq(nan.nan_payload(), expected)
          assert_eq(raw.canonical().bits, prefix + diagnostic)
        }
      }
    }
  }
}
