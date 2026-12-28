///|
// oracle: A
// source: integer division on the 64-, 65- and 129-bit grids around
//   10^100 and 1/10^100. The equality row is 5^100 times 2^100.
//   All comparisons reduce to shifting and multiplying small integers.
// shares: Binary::from_hex reads the exact dyadics and neg reflects signs.
//   binary_decimal_exponent is the function under test.
test "decimal leading exponents at and between directed power bounds" {
  for
    (text, expected) in [
      ("0x1249ad2594c37cebp272", 99),
      ("0x924d692ca61be759p269", 100),
      ("0x1249ad2594c37ceb1p268", 100),
      ("0x4926b496530df3ac2c9e1313382fce2bp206", 99),
      ("0x1249ad2594c37ceb0b2784c4ce0bf38adp204", 100),
      ("0x1249ad2594c37ceb0b2784c4ce0bf38ace408e211a7caab24308a82e8f1p100", 100),
      ("0xdff9772470297ebdp-396", -101),
      ("0x6ffcbb923814bf5fp-395", -100),
      ("0x1bff2ee48e052fd7bp-397", -100),
      ("0xdff9772470297ebd59787e2b93bc56f7p-460", -101),
      ("0x1bff2ee48e052fd7ab2f0fc572778adefp-461", -100),
    ] {
    let x = Binary::from_hex(text, 256).unwrap()
    assert_eq(binary_decimal_exponent(x), expected)
    assert_eq(binary_decimal_exponent(x.neg()), expected)
  }
}

///|
// oracle: A
// source: outward integer squaring and multiplication at 512 bits bound
//   10^301029995 strictly inside both pairs, below the first pair's midpoint.
//   The first pair is adjacent on the 64-bit grid despite the
//   precision label. The last pair is adjacent on the 129-bit grid.
// shares: Binary::from_hex reads each dyadic exactly.
test "decimal exponent across the grid at 10^301029995" {
  for
    (text, p, expected) in [
      ("0x377ee1798666640bp999999936", 4096, 301029994),
      ("0xddfb85e61999902dp999999934", 4096, 301029995),
      ("0x1bbf70bcc33332059p999999933", 65, 301029995),
      ("0x1bbf70bcc333320580dea62e3eff5ec19p999999869", 129, 301029994),
      ("0xddfb85e61999902c06f53171f7faf60dp999999870", 129, 301029995),
    ] {
    let x = Binary::from_hex(text, p).unwrap()
    assert_eq(binary_decimal_exponent(x), expected)
  }
}

///|
// oracle: A
// source: outward 512-bit integer powers and reciprocal bounds give
//   10^n < x < 10^(n+1). The least positive p-bit values have exponent
//   -1073741822-(p-1). The greatest 129-bit value is (2^129-1)*2^1073741695.
// shares: Binary::make and Binary::from_hex construct exact inputs.
test "decimal exponent at the limits of the working grid" {
  // At narrower precisions the input lies between zero and the least
  // positive grid point. Its coefficient has just one bit.
  for
    (p, e, expected) in [
      (128, -1073741949, -323228535),
      (257, -1073742078, -323228574),
    ] {
    let x = Binary::make(BinCoeff::one(), e, p)
    assert_eq(binary_decimal_exponent(x), expected)
  }
  // At 64 and 128 bits, x lies above the predecessor of +infinity.
  let text = "0x1" + "f".repeat(32) + "p1073741695"
  let x = Binary::from_hex(text, 129).unwrap()
  assert_eq(binary_decimal_exponent(x), 323228496)
}

///|
// oracle: A
// source: floor(2^1028 / 10) is hex 1 followed by 256 nines, remainder
//   6. Its odd coefficient needs 1025 bits. The last input is 10-2^-253.
// shares: Binary::from_hex reads each dyadic exactly.
test "decimal exponent at a high precision reciprocal and an exact power" {
  let prefix = "0x1" + "9".repeat(255)
  let below = Binary::from_hex(prefix + "9p-1028", 1025).unwrap()
  let above = Binary::from_hex(prefix + "ap-1028", 1025).unwrap()
  assert_eq(binary_decimal_exponent(below), -2)
  assert_eq(binary_decimal_exponent(above), -1)
  let text = "0x13" + "f".repeat(63) + "p-253"
  assert_eq(binary_decimal_exponent(Binary::from_hex(text, 257).unwrap()), 0)
}
