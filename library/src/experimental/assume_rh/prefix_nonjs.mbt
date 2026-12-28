///|
/// The top 64 bits of an integer of at least 64 bits. At most two
/// adjacent words contribute, even when the leading word is partial.
#inline
fn leading_word(n : Coeff, bits : Int32) -> UInt64 {
  word_at(n, bits - 64)
}

///|
/// A 64-bit window starting at bit `shift`, counted from the low end.
#inline
fn word_at(n : Coeff, shift : Int32) -> UInt64 {
  let index = shift / 64
  let offset = shift % 64
  let low = @binary_kernel.bin_coeff_word(n, index)
  if offset == 0 {
    low
  } else {
    let high = @binary_kernel.bin_coeff_word(n, index + 1)
    (low >> offset) | (high << (64 - offset))
  }
}

///|
/// Normalize the absolute quotient to X = 2^63 (a + u)/(b + v), where
/// a and b are leading words and 0 <= u,v < 1 are the omitted tails.
/// For y = 2^63 a/b, X - y < 2^63/b <= 1 and y - X < 2^63 a/b^2 < 2.
/// Thus q = floor(y) satisfies q - 2 < X < q + 2, with strict bounds.
fn prefix_quotient(
  left : Binary,
  right : Binary,
  context : @binary.BinaryContext,
) -> Binary? {
  let p = context.precision()
  guard p <= 53 &&
    left.precision() > 128 &&
    right.precision() > 128 &&
    left.is_finite() &&
    right.is_finite() else {
    return None
  }
  let x = left.coefficient().to_kernel()
  let y = right.coefficient().to_kernel()
  let nx = x.bit_length()
  let ny = y.bit_length()
  guard nx > 128 && ny > 128 else { return None }
  // The quotient's leading exponent is e or e - 1. Leave subnormals
  // and possible overflow to the regular division, including its flags.
  let e = left.exponent2().to_int64() -
    right.exponent2().to_int64() +
    (nx - ny).to_int64()
  guard e > context.e_min().to_int64() && e < context.e_max().to_int64() else {
    return None
  }
  let a = leading_word(x, nx)
  let b = leading_word(y, ny)
  // Equal words would put q on a grid line.
  guard a != b else { return None }
  // a >> 1 < 2^63 <= b. The quotient fits in a word.
  let q = @binary_kernel.binary_fast_div_wide(a >> 1, a << 63, b)
  // 2^62 <= q < 2^64. The grid of representable values and midpoints
  // in q's binade includes the powers of two at both ends.
  // Strictly inside one cell, X and q round alike in all five modes.
  let shift = @binary_kernel.binary_fast_bits(q) - p
  let step = 1UL << (shift - 1)
  let tail = q & (step - 1UL)
  guard tail >= 2UL && tail <= step - 2UL else { return None }
  // No exact result or tie is possible. A carry is at most 2^p.
  let negative = left.is_sign_minus() != right.is_sign_minus()
  let increment = match context.rounding() {
    RoundTiesToEven | RoundTiesToAway => (q & step) != 0UL
    RoundTowardZero => false
    RoundTowardPositive => !negative
    RoundTowardNegative => negative
  }
  let retained = (q >> shift) + (if increment { 1UL } else { 0UL })
  Some(
    Binary::make(
      BinCoeff::from_uint64(retained),
      e.to_int() - 63 + shift,
      p,
      negative~,
    ),
  )
}
