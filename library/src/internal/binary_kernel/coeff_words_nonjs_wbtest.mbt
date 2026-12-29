///|
// oracle: A
// source: the top bit of a nonzero L-limb value has index
// 64*(L-1)+floor(log2(high)). Use synthetic lengths to check the
// exponent limit, the Int32 boundary and the alias at 2^32+65 bits.
// shares: no coefficient or limb array is allocated.
test "bounded coefficient widths reject lengths before Int32 wraparound" {
  let max = 1073741824
  let full = 0xffff_ffff_ffff_ffffUL
  assert_eq(bin_coeff_bounded_bits(16777216, full, max), Some(max))
  assert_eq(bin_coeff_bounded_bits(16777217, 1UL, max), None)
  assert_eq(
    bin_coeff_bounded_bits(33554432, full >> 1, 2147483647),
    Some(2147483647),
  )
  assert_eq(bin_coeff_bounded_bits(33554432, full, 2147483647), None)
  assert_eq(bin_coeff_bounded_bits(67108866, 1UL, max), None)
}

///|
/// The 64-bit-limb storage and its 32-bit compatibility view agree with the
/// bits of the value at one- and two-word boundaries and with a top
/// limb whose upper half is zero.
fn bin_coeff_words_test_value(bits : Int32, fill : Int32) -> Coeff {
  // `bits` bits: the top bit set, the rest from a pattern
  let words = FixedArray::make((bits + 63) / 64, 0UL)
  for index in 0..<words.length() {
    words[index] = match fill {
      0 => 0xA5A5_A5A5_5A5A_5A5AUL + index.to_uint64() * 0x0123_4567_89AB_CDEFUL
      1 => 0xFFFF_FFFF_FFFF_FFFFUL
      2 => 0UL
      _ => 1UL
    }
  }
  let top = words.length() - 1
  let used = bits - 64 * top
  if used < 64 {
    words[top] = words[top] & ((1UL << used) - 1UL)
  }
  words[top] = words[top] | (1UL << (used - 1))
  bin_coeff_from_words(words, words.length())
}

///|
// oracle: A, S
// source: A: the word count (bits + 63) / 64, the limb count (bits + 31) / 32, bit_length, the 32-bit limbs as the low and high halves of the 64-bit words, and the canonical prefix (one word up to 64 bits, two up to 128, at least three above) written from the layout; S: shift out and back, doubling and subtracting, the order of a value and its double
// shares: bin_coeff_words_test_value builds the value (top bit set, the rest from a pattern); Coeff::shift_left, shift_right, add, sub_checked and compare in the identities
test "Coeff 64-bit limbs: sizes, words and the 32-bit view agree" {
  for
    bits in [
      1, 2, 31, 32, 33, 63, 64, 65, 96, 127, 128, 129, 159, 160, 161, 191, 192, 193,
      224, 225, 255, 256, 257, 300, 512, 513,
    ] {
    for fill in 0..<4 {
      let value = bin_coeff_words_test_value(bits, fill)
      assert_eq(value.bit_length(), bits)
      let word_len = (bits + 63) / 64
      assert_eq(bin_coeff_word_len(value), word_len)
      let limb_len = (bits + 31) / 32
      assert_eq(bin_coeff_limb_len(value), limb_len)
      // the 32-bit limbs are the two halves of the 64-bit ones
      for index in 0..<limb_len {
        let word = bin_coeff_word(value, index / 2)
        let expected = if index % 2 == 0 {
          (word & bin_coeff_limb_mask).to_uint()
        } else {
          (word >> 32).to_uint()
        }
        assert_eq(bin_coeff_limb(value, index), expected)
      }
      assert_eq(bin_coeff_limb(value, limb_len), 0U)
      assert_eq(bin_coeff_word(value, word_len), 0UL)
      // packing the limbs back gives the same value
      let limbs = FixedArray::make(limb_len + 1, 0U)
      for index in 0..<limb_len {
        limbs[index] = bin_coeff_limb(value, index)
      }
      assert_eq(bin_coeff_from_limbs(limbs, limb_len + 1), value)
      // The significant prefix is canonical, regardless of spare capacity.
      assert_eq(value.used, (bits + 63) / 64)
      assert_true(value.words.length() >= value.used)
      assert_true(value.words[value.used - 1] != 0UL)
      if value.used <= 2 {
        assert_eq(value.words.length(), value.used)
      }
      // shifts round trip through the word paths
      for amount in [1, 5, 31, 32, 63, 64, 65, 127, 128, 129, 200] {
        assert_eq(value.shift_left(amount).shift_right(amount), value)
        assert_eq(value.shift_left(amount).bit_length(), bits + amount)
      }
      // addition and subtraction against the shifted value
      let doubled = value.add(value)
      assert_eq(doubled, value.shift_left(1))
      assert_eq(doubled.sub_checked(value).unwrap(), value)
      assert_eq(value.compare(doubled), -1)
      assert_eq(doubled.compare(value), 1)
      assert_eq(value.compare(value), 0)
    }
  }
}

///|
// oracle: A, S
// source: A: 2^(64 w) - 1 plus one is 1 shifted left by 64 w, bit_length 64 w + 1 and ctz 64 w, written from the definition; S: the identities (2^(64 w) - 1)^2 = 2^(128 w) - 2^(64 w + 1) + 1 and square = mul, with the kernel shift, sub and add
// shares: bin_coeff_from_words builds the all-ones value; Coeff::add, sub_checked, shift_left, mul and square in the identities
test "Coeff 64-bit limbs: carries across word boundaries" {
  for words in [2, 3, 4, 7, 8, 17] {
    // 2^(64 * words) - 1 plus one carries through every word
    let ones = FixedArray::make(words, 0xFFFF_FFFF_FFFF_FFFFUL)
    let all_ones = bin_coeff_from_words(ones, words)
    let power = all_ones.add(Coeff::one())
    assert_eq(power, Coeff::one().shift_left(64 * words))
    assert_eq(power.sub_checked(Coeff::one()).unwrap(), all_ones)
    assert_eq(power.bit_length(), 64 * words + 1)
    assert_eq(power.ctz(), 64 * words)
    // and the products of such values
    let square = all_ones.mul(all_ones)
    assert_eq(square, all_ones.square())
    assert_eq(
      square,
      power
      .shift_left(64 * words)
      .sub_checked(power.shift_left(1))
      .unwrap()
      .add(Coeff::one()),
    )
  }
}

///|
/// The previous loop of `binary_coeff_fast_add_parts` (`bin_window_combine` and
/// `bin_window_word` of `binary_fast_coeff_nonjs.mbt` before the row
/// primitive), kept verbatim as the reference of the window row.
fn window_word_reference(
  words : FixedArray[UInt64],
  len : Int32,
  word_shift : Int32,
  bit_shift : Int32,
  index : Int32,
) -> UInt64 {
  let source = index - word_shift
  let low = if source >= 0 && source < len {
    words.unsafe_get(source)
  } else {
    0UL
  }
  if bit_shift == 0 {
    return low
  }
  let below = if source >= 1 && source <= len {
    words.unsafe_get(source - 1)
  } else {
    0UL
  }
  (low << bit_shift) | (below >> (64 - bit_shift))
}

///|
fn window_combine_reference(
  words : FixedArray[UInt64],
  count : Int32,
  x : FixedArray[UInt64],
  x_len : Int32,
  x_word_shift : Int32,
  x_bit_shift : Int32,
  y : FixedArray[UInt64],
  y_len : Int32,
  y_word_shift : Int32,
  y_bit_shift : Int32,
  subtract : Bool,
  carry_in : UInt64,
) -> UInt64 {
  let mask = if subtract { 0xFFFFFFFFFFFFFFFFUL } else { 0UL }
  let mut carry = if subtract { 1UL - carry_in } else { carry_in }
  let use_y = y_len > 0
  let mut low = x_word_shift + 1
  let mut high = x_word_shift + x_len
  if use_y {
    low = Int32::max(low, y_word_shift + 1)
    high = Int32::min(high, y_word_shift + y_len)
  }
  low = Int32::max(0, Int32::min(low, count))
  high = Int32::min(count, Int32::max(high, low))
  for index in 0..<low {
    let a = window_word_reference(x, x_len, x_word_shift, x_bit_shift, index)
    let b = window_word_reference(y, y_len, y_word_shift, y_bit_shift, index) ^
      mask
    let partial = a + b
    let sum = partial + carry
    let first = if partial < a { 1UL } else { 0UL }
    let second = if sum < partial { 1UL } else { 0UL }
    carry = first | second
    words.unsafe_set(index, sum)
  }
  let x_down = 63 - x_bit_shift
  if low < high {
    let mut x_previous = x.unsafe_get(low - x_word_shift - 1)
    if use_y {
      let y_down = 63 - y_bit_shift
      let mut y_previous = y.unsafe_get(low - y_word_shift - 1)
      for index in low..<high {
        let x_current = x.unsafe_get(index - x_word_shift)
        let y_current = y.unsafe_get(index - y_word_shift)
        let a = (x_current << x_bit_shift) | (x_previous >> 1 >> x_down)
        let b = ((y_current << y_bit_shift) | (y_previous >> 1 >> y_down)) ^
          mask
        x_previous = x_current
        y_previous = y_current
        let partial = a + b
        let sum = partial + carry
        let first = if partial < a { 1UL } else { 0UL }
        let second = if sum < partial { 1UL } else { 0UL }
        carry = first | second
        words.unsafe_set(index, sum)
      }
    } else {
      for index in low..<high {
        let x_current = x.unsafe_get(index - x_word_shift)
        let a = (x_current << x_bit_shift) | (x_previous >> 1 >> x_down)
        x_previous = x_current
        let partial = a + mask
        let sum = partial + carry
        let first = if partial < a { 1UL } else { 0UL }
        let second = if sum < partial { 1UL } else { 0UL }
        carry = first | second
        words.unsafe_set(index, sum)
      }
    }
  }
  for index in high..<count {
    let a = window_word_reference(x, x_len, x_word_shift, x_bit_shift, index)
    let b = window_word_reference(y, y_len, y_word_shift, y_bit_shift, index) ^
      mask
    let partial = a + b
    let sum = partial + carry
    let first = if partial < a { 1UL } else { 0UL }
    let second = if sum < partial { 1UL } else { 0UL }
    carry = first | second
    words.unsafe_set(index, sum)
  }
  if subtract {
    1UL - carry
  } else {
    carry
  }
}

///|
/// A limb array of `len` limbs of a pattern: 0 random, 1 all ones, 2 zero, 3
/// alternating all ones and zero, 4 single top bit, 5 random with zero runs.
fn window_test_array(
  random : WordsTestRandom,
  len : Int32,
  pattern : Int32,
) -> FixedArray[UInt64] {
  let words = FixedArray::make(len, 0UL)
  for index in 0..<len {
    words[index] = match pattern {
      0 => random.next()
      1 => 0xFFFF_FFFF_FFFF_FFFFUL
      2 => 0UL
      3 => if index % 2 == 0 { 0xFFFF_FFFF_FFFF_FFFFUL } else { 0UL }
      4 => 0x8000_0000_0000_0000UL
      _ => if index % 3 == 0 { 0UL } else { random.next() }
    }
  }
  words
}

///|
/// One call of the window row against the reference: the same result array
/// and the same returned carry. `run` is the body under test.
fn window_check_one(
  run : (
    FixedArray[UInt64],
    Int32,
    FixedArray[UInt64],
    Int32,
    Int32,
    Int32,
    FixedArray[UInt64],
    Int32,
    Int32,
    Int32,
    Bool,
    UInt64,
  ) -> UInt64,
  count : Int32,
  x : FixedArray[UInt64],
  x_word_shift : Int32,
  x_bit_shift : Int32,
  y : FixedArray[UInt64],
  y_len : Int32,
  y_word_shift : Int32,
  y_bit_shift : Int32,
  subtract : Bool,
  carry_in : UInt64,
) -> Unit raise {
  let expected = FixedArray::make(count, 0xABCDUL)
  let actual = FixedArray::make(count, 0xABCDUL)
  let expected_carry = window_combine_reference(
    expected,
    count,
    x,
    x.length(),
    x_word_shift,
    x_bit_shift,
    y,
    y_len,
    y_word_shift,
    y_bit_shift,
    subtract,
    carry_in,
  )
  let actual_carry = run(
    actual,
    count,
    x,
    x.length(),
    x_word_shift,
    x_bit_shift,
    y,
    y_len,
    y_word_shift,
    y_bit_shift,
    subtract,
    carry_in,
  )
  assert_eq(actual_carry, expected_carry)
  assert_eq(actual, expected)
}

///|
fn window_check_all(
  run : (
    FixedArray[UInt64],
    Int32,
    FixedArray[UInt64],
    Int32,
    Int32,
    Int32,
    FixedArray[UInt64],
    Int32,
    Int32,
    Int32,
    Bool,
    UInt64,
  ) -> UInt64,
  seed : UInt64,
) -> Unit raise {
  let random = { words_state: seed, }
  let shifts = [0, 1, 2, 31, 32, 33, 62, 63]
  for count in [1, 2, 3, 4, 5, 7, 8, 9, 12, 13, 14, 15, 16, 17, 31, 32, 33, 40] {
    for x_len in [1, 2, count - 1, count, count + 1, count + 3] {
      if x_len >= 1 {
        for y_len in [0, 1, x_len - 1, x_len, x_len + 2] {
          if y_len >= 0 {
            for pattern in 0..<6 {
              let x = window_test_array(random, x_len, pattern)
              let y = window_test_array(
                random,
                Int32::max(y_len, 1),
                (pattern + 1) % 6,
              )
              // word shifts: x at the window bottom, one limb up, near the top;
              // y cut at the bottom, aligned, above
              for x_word_shift in [0, 1, count / 2] {
                for y_word_shift in [-2, -1, 0, 1, count / 2, count + 1] {
                  for subtract in [false, true] {
                    for carry_in in [0UL, 1UL] {
                      for k in 0..<shifts.length() {
                        // every x shift with a sampled y shift and the other way round
                        let a_shift = shifts[k]
                        let b_shift = shifts[(k * 3 + pattern) % shifts.length()]
                        window_check_one(
                          run, count, x, x_word_shift, a_shift, y, y_len, y_word_shift,
                          b_shift, subtract, carry_in,
                        )
                        window_check_one(
                          run, count, x, x_word_shift, b_shift, y, y_len, y_word_shift,
                          a_shift, subtract, carry_in,
                        )
                      }
                    }
                  }
                }
              }
            }
          }
        }
      }
    }
  }
  // every bit shift of both operands, one geometry
  let x = window_test_array(random, 12, 0)
  let y = window_test_array(random, 10, 5)
  for x_bit_shift in 0..<64 {
    for y_bit_shift in 0..<64 {
      for subtract in [false, true] {
        window_check_one(
          run, 14, x, 1, x_bit_shift, y, 10, 2, y_bit_shift, subtract, 1UL,
        )
      }
    }
  }
}

///|
// oracle: E
// source: the previous loop of the window row, `window_combine_reference` of this file, on xorshift operands and special limbs
// shares: window_check_all draws the xorshift operands (window_test_array) and runs bin_limbs_window_combine_portable (the code under test) against window_combine_reference (the previous loop); nothing is shared between the row under test and the reference loop
// underneath: `oracle: window rows equal x + (y xor mask) + carry on the shifted windows` in coeff_limbs_oracle_wbtest.mbt (level A: CPython integers, rows of coeff_window_oracle_rows_wbtest.mbt, word shifts up to 2^28 in magnitude and bit shifts 0 to 63, subtraction with and without borrow, run in the portable, C and assembly states of the binary gate)
test "the portable window row equals the previous loop: every bit shift, word shifts, subtraction with and without borrow, short and empty second operand, lengths 1 to 40, special limbs" {
  window_check_all(bin_limbs_window_combine_portable, 0x1B873593CC9E2D51UL)
}

///|
// oracle: E
// source: the previous loop of the window row, `window_combine_reference` of this file, on xorshift operands and special limbs; the tier is the one the build selects
// shares: window_check_all draws the xorshift operands (window_test_array) and runs bin_limbs_window_combine (the code under test, the tier the build selects) against window_combine_reference (the previous loop); nothing is shared between the row under test and the reference loop
// underneath: `oracle: window rows equal x + (y xor mask) + carry on the shifted windows` in coeff_limbs_oracle_wbtest.mbt (level A: CPython integers, rows of coeff_window_oracle_rows_wbtest.mbt, word shifts up to 2^28 in magnitude and bit shifts 0 to 63, subtraction with and without borrow, run in the portable, C and assembly states of the binary gate)
test "the window row of the active tier (C rows, assembly tier or portable) equals the previous loop" {
  window_check_all(bin_limbs_window_combine, 0x85EBCA6B27D4EB2FUL)
}

///|
// oracle: E
// source: the previous loop of the window row, `window_combine_reference` of this file, on xorshift operands and special limbs; word shifts -2^28, -2^28 + 1, -1, 0, 1, 2^28 - 1, 2^28
// shares: window_test_array and FixedArray::make build the inputs of both sides; window_combine_reference is the reference loop; bin_limbs_window_combine_portable and bin_limbs_window_combine are the code under test; nothing is shared between the row under test and the reference loop
// underneath: `oracle: window rows equal x + (y xor mask) + carry on the shifted windows` in coeff_limbs_oracle_wbtest.mbt (level A: CPython integers, rows of coeff_window_oracle_rows_wbtest.mbt, word shifts up to 2^28 in magnitude and bit shifts 0 to 63, subtraction with and without borrow, run in the portable, C and assembly states of the binary gate)
test "the window row at the limits of its contract: word shifts of magnitude 2^28, both bodies" {
  let random = { words_state: 0x2545F4914F6CDD1DUL, }
  let limit = bin_limbs_window_max
  let shifts = [-limit, -limit + 1, -1, 0, 1, limit - 1, limit]
  for count in [1, 3, 9, 14, 20] {
    for x_len in [1, 5, 16] {
      for y_len in [0, 1, 9] {
        for x_word_shift in shifts {
          for y_word_shift in shifts {
            for subtract in [false, true] {
              for bit_shift in [0, 1, 63] {
                let x = window_test_array(random, x_len, 0)
                let y = window_test_array(random, Int32::max(y_len, 1), 5)
                let expected = FixedArray::make(count, 0x77UL)
                let reference_carry = window_combine_reference(
                  expected,
                  count,
                  x,
                  x_len,
                  x_word_shift,
                  bit_shift,
                  y,
                  y_len,
                  y_word_shift,
                  63 - bit_shift,
                  subtract,
                  1UL,
                )
                let portable = FixedArray::make(count, 0x77UL)
                let portable_carry = bin_limbs_window_combine_portable(
                  portable,
                  count,
                  x,
                  x_len,
                  x_word_shift,
                  bit_shift,
                  y,
                  y_len,
                  y_word_shift,
                  63 - bit_shift,
                  subtract,
                  1UL,
                )
                assert_eq(portable_carry, reference_carry)
                assert_eq(portable, expected)
                let tier = FixedArray::make(count, 0x77UL)
                let tier_carry = bin_limbs_window_combine(
                  tier,
                  count,
                  x,
                  x_len,
                  x_word_shift,
                  bit_shift,
                  y,
                  y_len,
                  y_word_shift,
                  63 - bit_shift,
                  subtract,
                  1UL,
                )
                assert_eq(tier_carry, reference_carry)
                assert_eq(tier, expected)
              }
            }
          }
        }
      }
    }
  }
}

///|
// oracle: S
// source: the contract of the row, stated by the library itself: a word shift one above bin_limbs_window_max panics; no value is expected, only the panic
// shares: bin_limbs_window_max (the library constant that defines the boundary) and FixedArray::make (the operands); bin_limbs_window_combine is the code under test
test "panic the window row rejects a word shift beyond its contract" {
  let words = FixedArray::make(4, 0UL)
  let x = FixedArray::make(4, 1UL)
  ignore(
    bin_limbs_window_combine(
      words,
      4,
      x,
      4,
      bin_limbs_window_max + 1,
      0,
      x,
      0,
      0,
      0,
      false,
      0UL,
    ),
  )
}

///|
/// `bin_limbs_product` against the integer product of the operands, and against
/// the loop of rows it replaces (`bin_limbs_mul_1` then `bin_limbs_addmul_1`, as
/// the series loops had it), on both operands (every pair of the sizes below),
/// six operand patterns (random, all ones, zero, alternating, a single top bit,
/// random with zero limbs), result and sources at offsets 0 and (3, 2, 1) of
/// larger arrays.
// oracle: B
// source: core BigInt multiplication of the integers of the operand limbs: the whole result array, every limb outside the row left at 0x5A5A, for the product and for the loop of rows (replaces the comparison with bin_coeff_words_school)
// shares: window_test_array (the operands only) and bin_limbs_big (the results are read through it, limb by limb)
// primitives: bin_limbs_big (limbs to BigInt by shift and addition of core; level A in "bin_limbs_big reads the limbs least significant first")
test "the limb product equals the schoolbook product and the loop of rows it replaces" {
  let random = { words_state: 0x7F4A7C159E3779B9UL, }
  let sizes = [1, 2, 3, 4, 5, 7, 8, 9, 10, 11, 15, 16, 17, 31, 33, 40]
  let mut cases = 0
  for an in sizes {
    for bn in sizes {
      for pattern in 0..<6 {
        for offsets in [(0, 0, 0), (3, 2, 1)] {
          let (ro, ao, bo) = offsets
          let a = window_test_array(random, an + ao + 2, pattern)
          let b = window_test_array(random, bn + bo + 2, (pattern + 1) % 6)
          let product = bin_limbs_big(a, ao, an) * bin_limbs_big(b, bo, bn)
          let looped = FixedArray::make(an + bn + ro + 3, 0x5A5AUL)
          let actual = FixedArray::make(an + bn + ro + 3, 0x5A5AUL)
          // the loop of rows as the series loops had it
          looped.unsafe_set(
            ro + bn,
            bin_limbs_mul_1(looped, ro, b, bo, bn, a.unsafe_get(ao)),
          )
          for j in 1..<an {
            looped.unsafe_set(
              ro + j + bn,
              bin_limbs_addmul_1(
                looped,
                ro + j,
                b,
                bo,
                bn,
                a.unsafe_get(ao + j),
              ),
            )
          }
          bin_limbs_product(actual, ro, a, ao, an, b, bo, bn)
          for result in [actual, looped] {
            bin_limbs_assert_row(result, ro, an + bn, product)
            for index in 0..<ro {
              assert_eq(result[index], 0x5A5AUL)
            }
            for index in (ro + an + bn)..<result.length() {
              assert_eq(result[index], 0x5A5AUL)
            }
          }
          cases += 1
        }
      }
    }
  }
  assert_eq(cases, 16 * 16 * 6 * 2)
}

///|
/// The contract's edges: the carry limb is written (all `an + bn` limbs of a
/// dirty result are replaced), a single-limb operand on either side, and the
/// largest limbs everywhere (every column carries).
// oracle: B
// source: core BigInt multiplication of the all-ones operands, (2^(64 an) - 1)(2^(64 bn) - 1), built from shifts, against the whole dirty result
// shares: bin_limbs_big (the results are read through it, limb by limb)
// primitives: bin_limbs_big (level A in "bin_limbs_big reads the limbs least significant first")
test "the limb product writes every result limb: dirty result, one-limb operands, all-ones" {
  for an in [1, 2, 9] {
    for bn in [1, 3, 10] {
      let a = FixedArray::make(an, 0xFFFF_FFFF_FFFF_FFFFUL)
      let b = FixedArray::make(bn, 0xFFFF_FFFF_FFFF_FFFFUL)
      let actual = FixedArray::make(an + bn, 0xBEEFUL)
      bin_limbs_product(actual, 0, a, 0, an, b, 0, bn)
      let expected = ((BigInt::from_int(1) << (64 * an)) - BigInt::from_int(1)) *
        ((BigInt::from_int(1) << (64 * bn)) - BigInt::from_int(1))
      bin_limbs_assert_row(actual, 0, an + bn, expected)
    }
  }
}

///|
/// The coefficient of an array form: the first `count` limbs.
fn array_form_coeff(words : FixedArray[UInt64], count : Int32) -> Coeff {
  bin_coeff_from_words(words, count)
}

///|
// oracle: E
// source: Coeff::mul on the same operands (the coefficient form the array form wraps)
// shares: the operand builders dispatch_test_value and dispatch_test_sparse, array_form_coeff
// underneath: `oracle: product routes equal the oracle` in coeff_product_oracle_wbtest.mbt (level A: CPython products, routes mul and words from 6 to 600 limbs, and the production sizes in the gate)
test "bin_words_mul equals Coeff::mul: every route, sparse and dense operands, any lengths" {
  let random = { words_state: 0x71D6_7FFF_EDA6_0000UL, }
  for
    left_len in [1, 2, 3, 4, 5, 8, 9, 20, 31, 32, 33, 47, 48, 49, 64, 100, 130] {
    for right_len in [3, 4, 5, 8, 9, 31, 33, 48, 49, 64, 130, 200] {
      for pattern in [0, 1, 2, 3, 4] {
        let left = dispatch_test_value(random, left_len, pattern)
        let right = dispatch_test_value(random, right_len, (pattern + 1) % 5)
        // the contract: nonzero operands, at least one of them wider than 128 bits
        if left.bit_length() > 128 || right.bit_length() > 128 {
          let words = bin_words_mul(left, right)
          assert_eq(array_form_coeff(words, words.length()), left.mul(right))
        }
      }
    }
  }
  // sparse operands (the sparse route keeps its coefficient)
  for len in [8, 33, 100] {
    let left = dispatch_test_sparse(random, len, 2)
    let right = dispatch_test_sparse(random, len + 3, 3)
    let words = bin_words_mul(left, right)
    assert_eq(array_form_coeff(words, words.length()), left.mul(right))
  }
}

///|
// oracle: E
// source: the coefficient forms bin_coeff_mul_short, bin_coeff_div_short_quotient, bin_coeff_div_scaled_quotient and the root form on the same operands
// shares: the operand builders, bin_limbs_big, bin_coeff_sqrt_big and array_form_coeff
// underneath: the short product table coeff_short_oracle_wbtest.mbt, the division table coeff_div_oracle_wbtest.mbt (routes shortq and scaled) and the square root table coeff_sqrt_oracle_wbtest.mbt, all level A (CPython integers, tools/kernel_oracle.py)
test "the array forms of the short product, the short and the exact scaled division and the root equal their coefficient forms" {
  let random = { words_state: 0x2F6A_1C9E_B3D5_8407UL, }
  // short product
  for precision in [448, 511, 512, 513, 700, 1000, 1500, 2048, 3000] {
    for trim in [0, 1, 17, 63] {
      for pattern in [0, 1, 4] {
        let left_len = (precision - trim + 63) / 64
        let left = dispatch_test_value(random, left_len, pattern)
        let right = dispatch_test_value(random, left_len, (pattern + 2) % 5)
        if bin_coeff_mul_short_ok(left, right, precision) {
          let words = bin_words_mul_short(left, right, precision)
          let coefficient = bin_coeff_mul_short(left, right, precision)
          if words.length() == 0 {
            assert_true(coefficient.is_zero())
          } else {
            // Recover the scale from array width alone, as the caller does.
            let drop = left.used + right.used - words.length()
            let scale = left.bit_length() +
              right.bit_length() -
              64 * bin_coeff_short_product_limbs(precision)
            let alignment = scale - 64 * drop
            assert_true(alignment >= 32 && alignment < 96)
            let raw = bin_limbs_big(words, 0, words.length())
            assert_true(raw >> alignment == bin_coeff_sqrt_big(coefficient))
          }
        }
      }
    }
  }
  // short and exact division
  for divisor_len in [2, 3, 8, 20, 60, 90] {
    for extra in [0, 1, 7, 30] {
      for pattern in [0, 1, 4] {
        let divisor = dispatch_test_value(random, divisor_len, pattern)
        let dividend = dispatch_test_value(
          random,
          divisor_len + extra,
          (pattern + 1) % 5,
        )
        for scale in [0, 5, 70, 300, 1000] {
          if bin_coeff_div_short_ok(dividend, scale + 32, divisor) {
            for precision in [100, 600, 2000] {
              let words = bin_words_div_short_quotient(
                dividend,
                scale + 32,
                divisor,
                precision,
              )
              let coefficient = bin_coeff_div_short_quotient(
                dividend,
                scale + 32,
                divisor,
                precision,
              )
              if words.length() == 0 {
                assert_true(coefficient.is_zero())
              } else {
                assert_eq(array_form_coeff(words, words.length()), coefficient)
              }
            }
          }
          if bin_coeff_div_scaled_ok(dividend, scale, divisor) {
            let words = bin_words_div_scaled_quotient(dividend, scale, divisor)
            assert_eq(
              array_form_coeff(words, words.length()),
              bin_coeff_div_scaled_quotient(dividend, scale, divisor),
            )
          }
        }
      }
    }
  }
  // the root
  for len in [3, 5, 9, 17, 40, 80] {
    for scale in [0, 2, 64, 130, 400] {
      for pattern in [0, 1, 4] {
        let value = dispatch_test_value(random, len, pattern)
        let bits = value.bit_length() + scale
        for precision in [bits / 2 - 1, bits / 2 - 2, bits / 2 - 70] {
          if precision >= 129 {
            let words = bin_words_sqrt_scaled_rounded(value, scale, precision)
            assert_eq(
              array_form_coeff(words, words.length()),
              bin_coeff_sqrt_scaled_rounded(value, scale, precision),
            )
          }
        }
      }
    }
  }
}

///|
// oracle: A
// source: written out in the test: the limbs above the value are zero, the first limbs and the length are the literals, small values give exact-size arrays [5] and [9, 3] from the ownership rule
// shares: Coeff::from_uint64, bin_coeff_from_words and bin_coeff_inline build the values; bin_coeff_owned_words is the code under test; physical_equal and the array comparison read the result
test "bin_coeff_owned_words clears the limbs above a heap value: the array form never exposes scratch" {
  // a wide coefficient over a longer array with a dirty tail, as
  // `bin_coeff_mul_short` builds one (H in the first limbs, scratch above)
  let array : FixedArray[UInt64] = [
    0x1111UL, 0x2222UL, 0x3333UL, 0x4444UL, 0xDEAD_BEEFUL, 0xFFFF_FFFFUL, 0x7UL,
  ]
  let value = bin_coeff_from_words(array, 4)
  let words = bin_coeff_owned_words(value)
  assert_true(physical_equal(words, array))
  assert_eq(words.length(), 7)
  assert_eq(words[0], 0x1111UL)
  assert_eq(words[3], 0x4444UL)
  for index in 4..<7 {
    assert_eq(words[index], 0UL)
  }
  // the value is unchanged
  assert_eq(
    value,
    bin_coeff_from_words([0x1111UL, 0x2222UL, 0x3333UL, 0x4444UL], 4),
  )
  // small values give exact-size arrays
  assert_eq(bin_coeff_owned_words(Coeff::from_uint64(5UL)), [5UL])
  assert_eq(bin_coeff_owned_words(bin_coeff_inline(3UL, 9UL)), [9UL, 3UL])
}

///|
// oracle: A
// source: 5 * 2^128 + 7 has bit length 131. Both high scratch
// words lie outside the supplied three-word prefix.
// shares: the word constructor and the coefficient accessors under test
test "coefficient views ignore scratch and isolate short values" {
  let source : FixedArray[UInt64] = [7UL, 0UL, 5UL, 99UL, 42UL]
  let wide = bin_coeff_from_words(source, 3)
  let exact = bin_coeff_from_words([7UL, 0UL, 5UL], 3)
  assert_eq(wide, exact)
  assert_eq(wide.compare(exact), 0)
  assert_eq(wide.bit_length(), 131)
  assert_eq(bin_coeff_word(wide, -1), 0UL)
  assert_eq(bin_coeff_word(wide, 3), 0UL)
  assert_eq(bin_coeff_limb(wide, 6), 0U)
  assert_true(bin_coeff_from_words([], 0).is_zero())
  let short : FixedArray[UInt64] = [13UL, 17UL, 91UL]
  let first = bin_coeff_from_words(short, 1)
  let second = bin_coeff_from_words(short, 2)
  short[0] = 33UL
  short[1] = 44UL
  assert_eq(bin_coeff_word(first, 0), 13UL)
  assert_eq(bin_coeff_word(second, 0), 13UL)
  assert_eq(bin_coeff_word(second, 1), 17UL)
  let zero = bin_coeff_owned_words(Coeff::zero())
  let one = bin_coeff_owned_words(Coeff::one())
  zero[0] = 45UL
  one[0] = 46UL
  assert_eq(bin_coeff_word(Coeff::zero(), 0), 0UL)
  assert_eq(bin_coeff_word(Coeff::one(), 0), 1UL)
}

///|
// oracle: A
// source: with B = 2^64, (B^2-1)+1 = B^2 and twice B^2-1
// is 2*B^2-2. The two sums overflow at different high-word steps.
// shares: the word constructors and the coefficient accessors under test
test "coefficient sums retain both kinds of carry across 128 bits" {
  let full = 0xffff_ffff_ffff_ffffUL
  let x = bin_coeff_inline(full, full)
  let carry = x.add(Coeff::one())
  let partial = x.add(x)
  assert_eq(carry, bin_coeff_from_words([0UL, 0UL, 1UL], 3))
  assert_eq(partial, bin_coeff_from_words([full - 1UL, full, 1UL], 3))
  assert_eq(carry.sub_checked(Coeff::one()).unwrap(), x)
  assert_eq(carry.shift_right(64), bin_coeff_inline(1UL, 0UL))
  assert_eq(carry.shift_right(128), Coeff::one())
}

///|
// oracle: A
// source: expand X = 5*B^2+7 in base B = 2^64. Its square is
// 25*B^4+70*B^2+49 and X*(B+1) is 5*B^3+5*B^2+7*B+7.
// shares: nothing. The unused suffix has deliberately nonzero words.
test "a borrowed coefficient never includes scratch in shifts or products" {
  let source : FixedArray[UInt64] = [7UL, 0UL, 5UL, 99UL, 42UL]
  let x = bin_coeff_from_words(source, 3)
  let high = 1UL << 63
  assert_eq(bin_coeff_window(x, 129), 2UL)
  assert_eq(bin_coeff_window(x, 191), 0UL)
  assert_eq(bin_coeff_window(x, 192), 0UL)
  assert_eq(x.shift_right(1), bin_coeff_from_words([3UL, high, 2UL], 3))
  assert_eq(x.shift_right(64), bin_coeff_inline(5UL, 0UL))
  assert_eq(x.shift_right(128).to_uint64(), Some(5UL))
  assert_eq(x.shift_left(63), bin_coeff_from_words([high, 3UL, high, 2UL], 4))
  let y = bin_coeff_inline(1UL, 1UL)
  let expected = bin_coeff_from_words([7UL, 7UL, 5UL, 5UL], 4)
  assert_eq(x.mul(y), expected)
  assert_eq(y.mul(x), expected)
  assert_eq(x.square(), bin_coeff_from_words([49UL, 0UL, 70UL, 0UL, 25UL], 5))
  let product = bin_words_mul(y, x)
  product[0] = 19UL
  assert_eq(source, [7UL, 0UL, 5UL, 99UL, 42UL])
  assert_eq(y.words, [1UL, 1UL])
}

///|
// oracle: A
// source: for B = 2^64, D = B^n/2+1 and N = 3D+2. The packed
// quotient 2q+sticky is 7 for N/D and 2 for D/D.
// shares: nothing. The word vectors are the base B expansions.
test "a normalized two or three word divisor can be borrowed without mutation" {
  let high = 1UL << 63
  for n in [2, 3] {
    let d : FixedArray[UInt64] = if n == 2 {
      [1UL, high, 99UL]
    } else {
      [1UL, 0UL, high, 99UL]
    }
    let a : FixedArray[UInt64] = if n == 2 {
      [5UL, high, 1UL, 77UL]
    } else {
      [5UL, 0UL, high, 1UL, 77UL]
    }
    let divisor = bin_coeff_from_words(d, n)
    let dividend = bin_coeff_from_words(a, n + 1)
    let before_d = divisor.words.copy()
    let before_n = dividend.words.copy()
    let q = bin_words_div_scaled_quotient(dividend, 0, divisor)
    let exact = bin_words_div_scaled_quotient(divisor, 0, divisor)
    assert_eq(q[0], 7UL)
    assert_eq(exact[0], 2UL)
    for i in 1..<q.length() {
      assert_eq(q[i], 0UL)
    }
    for i in 1..<exact.length() {
      assert_eq(exact[i], 0UL)
    }
    q[0] = 0UL
    exact[0] = 0UL
    assert_eq(divisor.words, before_d)
    assert_eq(dividend.words, before_n)
    assert_eq(d[n], 99UL)
    assert_eq(a[n + 1], 77UL)
  }
}

///|
// oracle: A
// source: for B = 2^64, B^6-1 has floor root B^3-1 and
// remainder 2*B^3-2. Its nearest integer is B^3.
// shares: nothing. All expected values follow from this expansion.
test "root carrying past the top word does not consume the source" {
  let u = 0xffff_ffff_ffff_ffffUL
  let source : FixedArray[UInt64] = [u, u, u, u, u, u, 91UL]
  let x = bin_coeff_from_words(source, 6)
  let (root, rest) = bin_coeff_sqrt_rem_scaled(x, 0)
  assert_eq(root, bin_coeff_from_words([u, u, u], 3))
  assert_eq(rest, bin_coeff_from_words([u - 1UL, u, u, 1UL], 4))
  let rounded = bin_words_sqrt_scaled_rounded(x, 0, 192)
  assert_eq(rounded, [0UL, 0UL, 0UL, 1UL])
  rounded[0] = 13UL
  assert_eq(source, [u, u, u, u, u, u, 91UL])
}

///|
// oracle: A
// source: subtracting a number from itself gives zero with zero bits removed.
// shares: nothing
test "exact coefficient cancellation stops at the end of the prefix" {
  let value = bin_coeff_from_words([1UL, 0UL, 1UL, 93UL], 3)
  let (zero, removed) = bin_coeff_sub_normalized_odd(value, value)
  assert_eq(zero.to_uint64(), Some(0UL))
  assert_eq(removed, 0)
}
