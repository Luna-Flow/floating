///|
/// The loop of `binary_ln_unit_fixed_bounds` after `Z` and `Q` are known: the sum
/// of the terms `T(k) = floor(P(k) / (2k + 1))` with `P(0) = Z`, `P(k) =
/// floor(P(k-1) Q / 2^F)`, stopping at the first `P(index) < 2^6`; returns the
/// sum (without `P(index)`) and `index`, or `None` after 10000 terms.
///
/// The state lives in five limb arrays allocated once (`power`, `multiplier` =
/// `Q`, `scratch` for the product, `quotient`, `sum`), so a term allocates
/// nothing. Every integer is the one the `Coeff` form computes: the product is
/// the exact product (`bin_limbs_product`),
/// `P` is its floor shifted right by `F` (one copy pass, `F = 64 whole + part`;
/// both in `fixed_limbs_mul_shift`),
/// and `T` is the floor of `P` by the odd divisor `2k + 1` (at most 20001, the
/// loop stops at 10000 terms), by the word division `bin_coeff_words_div_small`.
fn binary_ln_artanh_loop(
  z : Coeff,
  square : Coeff,
  fractional : Int32,
) -> (Coeff, Int32)? {
  let limbs = (z.bit_length() + 63) / 64
  let multiplier_limbs = (square.bit_length() + 63) / 64
  let power = FixedArray::make(limbs, 0UL)
  let quotient = FixedArray::make(limbs, 0UL)
  let sum = FixedArray::make(limbs + 1, 0UL)
  let scratch = FixedArray::make(limbs + multiplier_limbs + 1, 0UL)
  let multiplier = FixedArray::make(Int32::max(multiplier_limbs, 1), 0UL)
  for i in 0..<limbs {
    let word = bin_coeff_word(z, i)
    power.unsafe_set(i, word)
    sum.unsafe_set(i, word)
  }
  for i in 0..<multiplier_limbs {
    multiplier.unsafe_set(i, bin_coeff_word(square, i))
  }
  let whole = fractional / 64
  let part = fractional % 64
  let mut length = limbs
  let mut index = 0
  while index < 10000 {
    index += 1
    // P <- floor(P Q / 2^F); a zero Q gives 0
    let product_limbs = length + multiplier_limbs
    if multiplier_limbs == 0 || product_limbs <= whole {
      return Some((bin_coeff_from_words(sum, limbs + 1), index))
    }
    // The floor lies below the old P, so it fits in `length` limbs.
    length = fixed_limbs_mul_shift(
      power, length, multiplier, multiplier_limbs, scratch, whole, part,
    )
    if length == 0 || (length == 1 && power.unsafe_get(0) < 64UL) {
      return Some((bin_coeff_from_words(sum, limbs + 1), index))
    }
    // T = floor(P / (2 index + 1))
    ignore(
      bin_coeff_words_div_small(
        power,
        quotient,
        length,
        (2 * index + 1).to_uint64(),
      ),
    )
    // sum += T
    fixed_limbs_add(sum, quotient, length, limbs + 1)
  }
  None
}
