///|
fn radix_test_digits(radix : Int32) -> String {
  "0123456789abcdefghijklmnopqrstuvwxyz"[0:radix].to_owned()
}

///|
// oracle: B
// source: The quotient q and remainder r are unique when q*d + r equals the input and 0 <= r < d. The top two words include (d-1, 2^64-1), which gives the largest possible numerator for a step.
// shares: Core BigInt reconstructs the input and output directly from the words. The kernel only uses UInt64 arithmetic.
// primitives: Core BigInt::from_uint64, shift, addition and multiplication are independent of the binary kernel.
test "division by a small word preserves the integer identity in place and across arrays" {
  let max = 0xffff_ffff_ffff_ffffUL
  // 2^64 mod 0xffff0001 = 65535^2. With incoming remainder d-1
  // and a full low word, the intermediate residual exceeds 2^63.
  let divisors = [
    1UL, 2UL, 3UL, 7UL, 20001UL, 1000000000UL, 0x7fff_ffffUL, 0x8000_0000UL, 0x8000_0001UL,
    0xffff_0001UL, 0xffff_fffeUL, 0xffff_ffffUL,
  ]
  for n in [0, 1, 2, 3, 8, 33] {
    let read = fn(words : FixedArray[UInt64]) {
      let mut x = BigInt::from_int(0)
      for i = n - 1; i >= 0; i = i - 1 {
        x = (x << 64) + BigInt::from_uint64(words[i])
      }
      x
    }
    for d in divisors {
      for top in [0UL, d - 1UL, d, max] {
        for in_place in [false, true] {
          let source = FixedArray::make(n + 1, max)
          if n > 0 {
            source[n - 1] = top
          }
          let target = if in_place {
            source
          } else {
            FixedArray::make(n + 1, 0UL)
          }
          target[n] = 17UL
          let x = read(source)
          let r = bin_coeff_words_div_small(source, target, n, d)
          assert_true(r < d)
          assert_eq(
            read(target) * BigInt::from_uint64(d) + BigInt::from_uint64(r),
            x,
          )
          assert_eq(target[n], 17UL)
          if !in_place {
            assert_eq(read(source), x)
          }
        }
      }
    }
  }
}

///|
// oracle: A, S
// source: A: the texts written out for radixes 3, 10 and 36 at 1 to 130 chunks of digits, the digit counts at and next to the chunk edges: radix^(n - 1) is "1" followed by zeros, radix^n - 1 is the top digit n times and adding one gives "1" followed by n zeros; S: parse then print returns each text
// shares: Coeff::parse and Coeff::to_radix_string are both sides of the first two checks; the carry check (add one) uses Coeff::add
test "radix conversion of powers of the radix and their neighbours at chunk edges" {
  // chunk widths: 9 digits for radix 10, 20 for radix 3, 6 for radix 36
  for radix in [3, 10, 36] {
    let (chunk_width, _) = bin_coeff_radix_chunk(radix)
    let one_digit = radix_test_digits(radix)
    let top = one_digit[radix - 1:radix].to_owned()
    for chunks in [1, 2, 3, 7, 31, 32, 33, 63, 64, 65, 66, 130] {
      for extra in [-1, 0, 1] {
        let digits = chunks * chunk_width + extra
        if digits <= 0 {
          continue
        }
        // radix^(digits - 1): a one followed by zeros
        let power_text = "1" + "0".repeat(digits - 1)
        let power = Coeff::parse(power_text, radix~).unwrap()
        assert_eq(power.to_radix_string(radix), power_text)
        // radix^digits - 1: all digits at their maximum
        let max_text = top.repeat(digits)
        let max_value = Coeff::parse(max_text, radix~).unwrap()
        assert_eq(max_value.to_radix_string(radix), max_text)
        assert_eq(
          max_value.add(Coeff::one()).to_radix_string(radix),
          "1" + "0".repeat(digits),
        )
      }
    }
  }
}

///|
// oracle: A
// source: written out: a 701-digit text of sevens with the digit a at 13 positions around the chunk edges (0, 1, 8, 9, 10, 17, 18, 19, 500, 575, 576, 577, 700) is rejected and the text without it is accepted; "0", 22 zeros and "+" followed by 21 zeros and 12 parse to 0, 0 and 12
// shares: Coeff::parse is the code under test; the texts are built by the test
test "radix parsing rejects a bad digit in any chunk" {
  for position in [0, 1, 8, 9, 10, 17, 18, 19, 500, 575, 576, 577, 700] {
    let text = "7".repeat(701)
    let broken = text[0:position].to_owned() +
      "a" +
      text[position + 1:].to_owned()
    assert_true(Coeff::parse(broken, radix=10) is Err(_))
    assert_true(Coeff::parse(text, radix=10) is Ok(_))
  }
  assert_eq(Coeff::parse("0", radix=10).unwrap(), Coeff::zero())
  assert_eq(
    Coeff::parse("0000000000000000000000", radix=10).unwrap(),
    Coeff::zero(),
  )
  assert_eq(
    Coeff::parse("+000000000000000000000012", radix=10).unwrap(),
    Coeff::from_uint64(12UL),
  )
}

///|
// oracle: B, S
// source: B: two conversion algorithms (in place and divide and conquer) must give the same text for 17 lengths from 1 to 1,025 limbs in three patterns and radixes 3, 10 and 36; S: the text parses back to the value with both parsers
// shares: bin_coeff_from_words and words_test_array build the values; the two conversions and the two parsers are the code under test
// primitives: the radix conversion: level A in `radix conversion of powers of the radix and their neighbours at chunk edges` (this file, texts written out)
test "in-place and divide-and-conquer radix conversion agree on both sides of every cutoff" {
  let random = { words_state: 0x3B3B_71F1_0D0D_C5C5UL, }
  // 1 and 2 limbs, one chunk, around the old cutoffs (128 limbs, 64 chunks)
  // and well above them; the new cutoffs are above 65,536 bits
  for radix in [3, 10, 36] {
    let (chunk_width, chunk_power) = bin_coeff_radix_chunk(radix)
    for
      len in [
        1, 2, 3, 4, 5, 63, 64, 65, 66, 127, 128, 129, 255, 256, 257, 700, 1025,
      ] {
      for pattern in [0, 1, 2] {
        let value = bin_coeff_from_words(
          words_test_array(random, len, pattern),
          len,
        )
        let in_place = bin_coeff_to_radix_in_place(
          value, radix, chunk_width, chunk_power,
        )
        let divided = bin_coeff_to_radix_divide_and_conquer(
          value, radix, chunk_width, chunk_power,
        )
        assert_eq(in_place, divided)
        let chunks = bin_coeff_parse_radix_chunks(
          in_place, 0, radix, chunk_width,
        ).unwrap()
        assert_eq(bin_coeff_parse_chunks_in_place(chunks, chunk_power), value)
        assert_eq(
          bin_coeff_parse_chunks_divide_and_conquer(
            chunks,
            0,
            chunks.length(),
            chunk_power,
          ).value,
          value,
        )
      }
    }
  }
}
