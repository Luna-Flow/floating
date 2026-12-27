///|
// oracle: B
// source: core BigInt / and % of limb patterns of 5, 33 and 129 limbs divisors with dividends of twice the length plus 7, and q d + r = n with the kernel product and sum
// shares: Coeff::parse, Coeff::to_string (the comparison goes through the decimal text, so a fault that is the same in both would pass; the text of powers of the radix is written out in the radix block); bin_coeff_test_limb_pattern builds the operands; the kernel mul and add in the identity
// primitives: core BigInt (moonbitlang/core) arithmetic is an implementation independent of the kernel; the decimal text path (Coeff::parse, Coeff::to_string): the powers of the radix and their neighbours are written out as text in `radix conversion of powers of the radix and their neighbours at chunk edges` (coeff_radix_nonjs_wbtest.mbt)
test "Coeff reciprocal Newton division is exact" {
  for divisor_limbs in [5, 33, 129] {
    let denominator_big = bin_coeff_test_limb_pattern(divisor_limbs, 8)
    let numerator_big = bin_coeff_test_limb_pattern(divisor_limbs * 2 + 7, 12)
    let denominator = bin_coeff_test_from_bigint(denominator_big)
    let numerator = bin_coeff_test_from_bigint(numerator_big)
    let (quotient, remainder) = bin_coeff_div_rem_newton(numerator, denominator)
    bin_coeff_test_assert_matches(quotient, numerator_big / denominator_big)
    bin_coeff_test_assert_matches(remainder, numerator_big % denominator_big)
    assert_eq(quotient.mul(denominator).add(remainder), numerator)
  }
}

///|
// oracle: B
// source: core BigInt / and % of limb patterns with divisors of 1,022 to 1,026 limbs (the production threshold of the Newton division) and dividends 73 limbs longer, and q d + r = n with the kernel product and sum
// shares: Coeff::parse, Coeff::to_string (the comparison goes through the decimal text, so a fault that is the same in both would pass; the text of powers of the radix is written out in the radix block); bin_coeff_test_limb_pattern builds the operands; the kernel mul and add in the identity
// primitives: core BigInt (moonbitlang/core) arithmetic is an implementation independent of the kernel; the decimal text path (Coeff::parse, Coeff::to_string): the powers of the radix and their neighbours are written out as text in `radix conversion of powers of the radix and their neighbours at chunk edges` (coeff_radix_nonjs_wbtest.mbt)
test "Coeff reciprocal Newton production threshold" {
  for divisor_limbs in [1022, 1023, 1024, 1025, 1026] {
    let denominator_big = bin_coeff_test_limb_pattern(divisor_limbs, 6)
    let numerator_big = bin_coeff_test_limb_pattern(divisor_limbs + 73, 10)
    let denominator = bin_coeff_test_from_bigint(denominator_big)
    let numerator = bin_coeff_test_from_bigint(numerator_big)
    let (quotient, remainder) = numerator.div_rem_checked(denominator).unwrap()
    bin_coeff_test_assert_matches(quotient, numerator_big / denominator_big)
    bin_coeff_test_assert_matches(remainder, numerator_big % denominator_big)
    assert_eq(quotient.mul(denominator).add(remainder), numerator)
  }
}

///|
// oracle: A
// source: the definition of the padding written in the test: for every divisor length 1 to 2,999 the padded length n >= the length, equal to it up to the leaf, else n = j * 2^k with j <= leaf, k minimal and n - length < 2^k
// shares: bin_coeff_bz_leaf_words (the leaf)
test "the padded length of Burnikel-Ziegler is j * 2^k with j <= leaf, never more than 2^k - 1 above the divisor" {
  let leaf = bin_coeff_bz_leaf_words
  for divisor_len in 1..<3000 {
    let n = bin_coeff_bz_padded_words(divisor_len)
    assert_true(n >= divisor_len)
    if divisor_len <= leaf {
      assert_eq(n, divisor_len)
    } else {
      // n = j * 2^k with the block length j at most the leaf, and k minimal
      let mut blocks = 1
      while n / blocks > leaf || n % blocks != 0 {
        blocks *= 2
      }
      assert_true(n / blocks <= leaf)
      assert_true(n - divisor_len < blocks)
      assert_true(
        blocks == 1 || n / (blocks / 2) > leaf || n % (blocks / 2) != 0,
      )
    }
  }
}

///|
// oracle: A
// source: for B = 2^64 and D = B^64 + 1, D B^n - 1 gives quotient B^n - 1
//   and remainder B^64. In the sparse cases N = Q + B^64 Q + 1 has no carries.
// shares: bin_coeff_from_words builds inputs. bin_coeff_word_len
//   and bin_coeff_word read the results.
test "binary Burnikel-Ziegler quotient blocks retain gaps and the top digit" {
  let k = 64
  let width = 66 // D has 65 words before padding.
  let d = FixedArray::make(k + 1, 0UL)
  d[0] = 1UL
  d[k] = 1UL
  let divisor = bin_coeff_from_words(d, k + 1)
  let start = 24 * width
  for n in [width, 2 * width, start + 1, start + 2, start + 3] {
    let expected = FixedArray::make(n, 0UL)
    let digits = FixedArray::make(n + k + 1, 0UL)
    let dense = n < start
    if dense {
      for i in 0..<n {
        expected[i] = 0xffff_ffff_ffff_ffffUL
        digits[i] = 0xffff_ffff_ffff_ffffUL
      }
      digits[n + k] = 1UL
    } else {
      expected[0] = 3UL
      expected[width + 1] = 5UL
      expected[3 * width + 2] = 7UL
      expected[n - 1] = 1UL
      digits[0] = 1UL
      for i in 0..<n {
        digits[i] += expected[i]
        digits[i + k] += expected[i]
      }
    }
    let dividend = bin_coeff_from_words(digits, digits.length())
    let (q, r) = bin_coeff_div_rem_burnikel_ziegler(dividend, divisor)
    assert_eq(bin_coeff_word_len(q), n)
    for i in 0..<n {
      assert_eq(bin_coeff_word(q, i), expected[i])
    }
    let top = if dense { k } else { 0 }
    assert_eq(bin_coeff_word_len(r), top + 1)
    for i in 0..<top {
      assert_eq(bin_coeff_word(r, i), 0UL)
    }
    assert_eq(bin_coeff_word(r, top), 1UL)
  }
}
