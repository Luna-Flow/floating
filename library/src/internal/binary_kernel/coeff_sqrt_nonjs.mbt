///|
fn bin_coeff_sqrt_rem_u64(value : UInt64) -> (UInt64, UInt64) {
  if value < 2UL {
    return (value, 0UL)
  }
  let mut remainder = value
  let mut root = 0UL
  let mut bit = 1UL << 62
  while bit > remainder {
    bit = bit >> 2
  }
  while bit != 0UL {
    let candidate = root + bit
    if remainder >= candidate {
      remainder -= candidate
      root = (root >> 1) + bit
    } else {
      root = root >> 1
    }
    bit = bit >> 2
  }
  (root, remainder)
}

///|
fn bin_coeff_sqrt_rem_u128(
  value_high : UInt64,
  value_low : UInt64,
) -> (Coeff, Coeff) {
  let value = bin_coeff_inline(value_high, value_low)
  let pair_count = (value.bit_length() + 1) / 2
  // Zero has no digit pair: without this the loop below counts `pair_index`
  // down from -1 through the whole Int32 range (about a minute in a debug build).
  if pair_count == 0 {
    return (Coeff::zero(), Coeff::zero())
  }
  let mut root = 0UL
  let mut remainder_high = 0UL
  let mut remainder_low = 0UL
  let mut pair_index = pair_count - 1
  while true {
    let bit_offset = pair_index * 2
    let pair = if bit_offset >= 64 {
      (value_high >> (bit_offset - 64)) & 3UL
    } else if bit_offset == 63 {
      ((value_high & 1UL) << 1) | (value_low >> 63)
    } else {
      (value_low >> bit_offset) & 3UL
    }
    remainder_high = (remainder_high << 2) | (remainder_low >> 62)
    remainder_low = (remainder_low << 2) | pair
    root = root << 1
    let candidate_high = root >> 63
    let candidate_low = (root << 1) | 1UL
    if remainder_high > candidate_high ||
      (remainder_high == candidate_high && remainder_low >= candidate_low) {
      let borrow = if remainder_low < candidate_low { 1UL } else { 0UL }
      remainder_low -= candidate_low
      remainder_high = remainder_high - candidate_high - borrow
      root += 1UL
    }
    if pair_index == 0 {
      break
    }
    pair_index -= 1
  }
  (Coeff::from_uint64(root), bin_coeff_inline(remainder_high, remainder_low))
}

///|
fn bin_coeff_sqrt_rem_u256(value : Coeff) -> (Coeff, Coeff) {
  let words = FixedArray::make(4, 0UL)
  for word_index in 0..<4 {
    words.unsafe_set(word_index, bin_coeff_word(value, word_index))
  }
  let pair_count = (value.bit_length() + 1) / 2
  if pair_count == 0 {
    return (Coeff::zero(), Coeff::zero())
  }
  let mut root_high = 0UL
  let mut root_low = 0UL
  let mut remainder2 = 0UL
  let mut remainder1 = 0UL
  let mut remainder0 = 0UL
  let mut pair_index = pair_count - 1
  while true {
    let bit_offset = pair_index * 2
    let pair = (words.unsafe_get(bit_offset / 64) >> (bit_offset % 64)) & 3UL
    remainder2 = (remainder2 << 2) | (remainder1 >> 62)
    remainder1 = (remainder1 << 2) | (remainder0 >> 62)
    remainder0 = (remainder0 << 2) | pair
    root_high = (root_high << 1) | (root_low >> 63)
    root_low = root_low << 1
    let candidate0 = (root_low << 1) | 1UL
    let candidate1 = (root_high << 1) | (root_low >> 63)
    let candidate2 = root_high >> 63
    if remainder2 > candidate2 ||
      (
        remainder2 == candidate2 &&
        (
          remainder1 > candidate1 ||
          (remainder1 == candidate1 && remainder0 >= candidate0)
        )
      ) {
      let borrow0 = if remainder0 < candidate0 { 1UL } else { 0UL }
      remainder0 -= candidate0
      let partial1 = remainder1 - candidate1
      let borrow1 = if remainder1 < candidate1 || partial1 < borrow0 {
        1UL
      } else {
        0UL
      }
      remainder1 = partial1 - borrow0
      remainder2 = remainder2 - candidate2 - borrow1
      let next_low = root_low + 1UL
      if next_low == 0UL {
        root_high += 1UL
      }
      root_low = next_low
    }
    if pair_index == 0 {
      break
    }
    pair_index -= 1
  }
  let remainder_words = FixedArray::make(3, 0UL)
  remainder_words.unsafe_set(0, remainder0)
  remainder_words.unsafe_set(1, remainder1)
  remainder_words.unsafe_set(2, remainder2)
  (
    bin_coeff_inline(root_high, root_low),
    bin_coeff_from_words(remainder_words, 3),
  )
}

///|
pub fn bin_coeff_sqrt_rem_kernel(value : Coeff) -> (Coeff, Coeff) {
  match value.used {
    1 => {
      let word = value.words.unsafe_get(0)
      if bin_coeff_sqrt_words_enabled {
        // The corrected root is at most 2^32 - 1, so its square fits.
        let root = bin_coeff_isqrt64(word)
        (Coeff::from_uint64(root), Coeff::from_uint64(word - root * root))
      } else {
        let (root, remainder) = bin_coeff_sqrt_rem_u64(word)
        (Coeff::from_uint64(root), Coeff::from_uint64(remainder))
      }
    }
    2 => {
      let low = value.words.unsafe_get(0)
      let high = value.words.unsafe_get(1)
      if bin_coeff_sqrt_words_enabled {
        bin_coeff_sqrt_rem_u128_words(high, low)
      } else {
        bin_coeff_sqrt_rem_u128(high, low)
      }
    }
    _ if value.bit_length() <= 256 =>
      if bin_coeff_sqrt_words_enabled {
        bin_coeff_sqrt_rem_u256_words(value)
      } else {
        bin_coeff_sqrt_rem_u256(value)
      }
    _ => bin_coeff_sqrt_rem_words_recursive(value)
  }
}
