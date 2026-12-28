///|
// oracle: A
// source: Python integer divmod(x << 52, y) gives remainders strictly
//   below, above, above and below half the divisor. For the first two
//   rows the quotient of the leading words rounds the other way.
//   The last two rows lie just inside the certified region.
// shares: Binary::make constructs the 129-bit inputs exactly.
test "one unit from a quotient grid line can cross it, two cannot" {
  let ctx = @binary.BinaryContext::new(precision=53)
  let den_low = "10000000000000001ffffffffffffffff"
  let den_high = "100000000000000020000000000000001"
  for
    (a, b, accept, expected) in [
      (
        "1fffffffffffff8020000000000000001", den_low, false, "0x1fffffffffffffp-52",
      ),
      (
        "10000000000000803ffffffffffffffff", den_high, false, "0x10000000000001p-52",
      ),
      ("1fffffffffffff8040000000000000001", den_low, true, "0x1p1"),
      ("10000000000000801ffffffffffffffff", den_high, true, "0x1p0"),
    ] {
    let x = Binary::make(BinCoeff::parse(a, radix=16).unwrap(), 0, 129)
    let y = Binary::make(BinCoeff::parse(b, radix=16).unwrap(), 0, 129)
    assert_eq(prefix_quotient(x, y, ctx) is Some(_), accept)
    let (result, flags) = div_ctx(x, y, ctx)
    assert_eq(result.to_hex(), expected)
    assert_true(flags.inexact())
  }
}

///|
// oracle: A
// source: put M=2^63 and T=2^65. In ((M+512)T+1)/(MT+1) the
//   exact increment over 1 is below 2^-54. In ((M+1024)T+1)/(2MT-1)
//   the increment over 1/2 is just above 2^-54. The high-word
//   quotients are M+512 and M/2+512, with half-steps 1024 and 512.
// shares: public constructors build the operands.
test "the quotient binade determines the midpoint spacing" {
  let ctx = @binary.BinaryContext::new(precision=53)
  let x = prefix_div_input("1", "4000000000000000001", 0)
  let y = prefix_div_input("1", "1", 0)
  assert_true(prefix_quotient(x, y, ctx) is Some(_))
  prefix_div_choices(x, y, 53, "0x1p0", "0x10000000000001p-52", false, false)
  let a = prefix_div_input("1", "8000000000000000001", 0)
  let b = prefix_div_input("1", "f".repeat(32), 0)
  assert_true(prefix_quotient(a, b, ctx) is None)
  prefix_div_choices(a, b, 53, "0x1p-1", "0x10000000000001p-53", true, true)
}

///|
// oracle: A
// source: (0xfedcba9876543211 * 2^s) + 1 starts with the same
//   64 bits for every s >= 1, including aligned and split windows.
// shares: coefficient shifts and addition build the input.
test "the leading word can straddle any two source limbs" {
  for s in 1..<=192 {
    let n = Coeff::from_uint64(0xfedcba9876543211UL)
      .shift_left(s)
      .add(Coeff::one())
    assert_eq(leading_word(n, 64 + s), 0xfedcba9876543211UL)
  }
}
