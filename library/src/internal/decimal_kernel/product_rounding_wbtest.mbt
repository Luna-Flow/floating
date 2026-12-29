///|
// oracle: A
// source: exact integer products by hand. 250 and 251 times 5*10^17 give 12.5 and 12.55 units of 10^19. (10^17+1)*(10^17+3) is 10^34+4*10^17+3, so its low 18 digits alone make the result inexact. (10^n-1)*(10^n+1) gives 2n nines and rounds up to a power of ten. Powers of ten and multiplication by zero or one give the remaining literals.
// shares: dec_coeff_from_decimal_digits_repr reads the operands and DecCoeff::to_string reads the output. The expected digits, flags and coefficients use no library operation.
test "product rounding keeps the exact digit count and the low half" {
  let rows : Array[
    (String, String, Int32, Bool, DecCoeffRounding, String, Int32, Bool),
  ] = [
    ("250", "500000000000000000", 2, false, HalfEven, "12", 21, true),
    ("251", "500000000000000000", 2, false, HalfEven, "13", 21, true),
    (
      "100000000000000001",
      "100000000000000003",
      16,
      true,
      Floor,
      "1000000000000001",
      35,
      true,
    ),
    (
      "100000000000000001",
      "100000000000000003",
      16,
      true,
      Ceiling,
      "1000000000000000",
      35,
      true,
    ),
    (
      "100000000000000001",
      "100000000000000003",
      16,
      false,
      ZeroFiveUp,
      "1000000000000001",
      35,
      true,
    ),
    (
      "200000000000000000",
      "500000000000000000",
      16,
      false,
      HalfEven,
      "1000000000000000",
      36,
      false,
    ),
    (
      "9999999999",
      "10000000001",
      18,
      false,
      HalfEven,
      "1000000000000000000",
      20,
      true,
    ),
    (
      "99999999999999999999",
      "100000000000000000001",
      34,
      false,
      HalfEven,
      "10000000000000000000000000000000000",
      40,
      true,
    ),
    (
      "100000000000000000000",
      "200000000000000000000",
      34,
      false,
      HalfEven,
      "2000000000000000000000000000000000",
      41,
      false,
    ),
    (
      "1",
      "100000000000000000001",
      16,
      false,
      HalfEven,
      "1000000000000000",
      21,
      true,
    ),
    (
      "1",
      "999999999999999999",
      16,
      false,
      HalfEven,
      "10000000000000000",
      18,
      true,
    ),
    ("0", "999999999999999999", 1, false, HalfEven, "0", 1, false),
  ]
  for row in rows {
    let (x, y, p, negative, mode, text, digits, inexact) = row
    let a = dec_coeff_from_decimal_digits_repr(x).unwrap()
    let b = dec_coeff_from_decimal_digits_repr(y).unwrap()
    for pair in [(a, b), (b, a)] {
      let result = dec_coeff_product_rounded(pair.0, pair.1, p, negative, mode)
      assert_eq(result.magnitude.to_string(), text)
      assert_eq(result.digits, digits)
      assert_eq(result.inexact, inexact)
      if result.magnitude is Small(word) {
        assert_true(word < 1000000000000000000UL)
      }
      assert_eq(a.to_string(), x)
      assert_eq(b.to_string(), y)
    }
  }
}

///|
// oracle: A
// source: prescribed quotient and remainder, 0 <= remainder < 10^18,
// including both ends of the domain 0 <= X < 2 * 10^36.
// shares: nothing
test "decimal carry recovers a full middle column and its word boundaries" {
  let w = 1000000000000000000N
  for q in [0N, 1N, 2N, 4294967295N, w - 1N, w, w + 1N, 2N * w - 1N] {
    for r in [0N, 1N, w / 2N, w - 1N] {
      let x = q * w + r
      assert_eq(
        dec_coeff_word_carry((x >> 64).to_uint64(), x.to_uint64()),
        q.to_uint64(),
      )
    }
  }
}

///|
fn check_decimal_word_product(x : BigInt, y : BigInt, p : Int32) -> Unit raise {
  let a = dec_coeff_from_bigint_repr(x)
  let b = dec_coeff_from_bigint_repr(y)
  let total = x * y
  let digits = total.to_string().length()
  let f = aligned_sum_power10(Int32::max(0, digits - p))
  let q = total / f
  let r = total % f
  let modes : Array[DecCoeffRounding] = [
    HalfEven,
    HalfUp,
    HalfDown,
    Down,
    Ceiling,
    Floor,
    Up,
    ZeroFiveUp,
  ]
  for negative in [false, true] {
    for mode in modes {
      let increment = match mode {
        HalfEven => 2N * r > f || (2N * r == f && q % 2N == 1N)
        HalfUp => 2N * r >= f
        HalfDown => 2N * r > f
        Down => false
        Ceiling => !negative
        Floor => negative
        Up => true
        ZeroFiveUp => q % 5N == 0N
      }
      let expected = if r != 0N && increment { q + 1N } else { q }
      let actual = dec_coeff_product_rounded(a, b, p, negative, mode)
      assert_eq(actual.magnitude.to_bigint(), expected)
      assert_eq(actual.magnitude.digits10(), expected.to_string().length())
      assert_eq(actual.digits, digits)
      assert_eq(actual.inexact, r != 0N)
    }
  }
}

///|
// oracle: B
// source: direct core BigInt product divided by 10^(digits-p), with
// rounding from its exact remainder, including half, carry and sticky.
// shares: dec_coeff_from_bigint_repr and to_bigint convert inputs and output.
// primitives: core BigInt arithmetic, powers of ten and decimal rendering.
test "decimal products at every drop from eighteen through thirty-six" {
  for p in 18..<=36 {
    let unit = aligned_sum_power10(p - 1)
    let max = 10N * unit - 1N
    check_decimal_word_product(max, max, p)
    check_decimal_word_product(unit, unit, p)
    check_decimal_word_product(unit + 1N, 5N * unit, p)
    check_decimal_word_product(unit + 3N, 5N * unit, p)
    check_decimal_word_product(2N * unit + 1N, 5N * unit - 1N, p)
    check_decimal_word_product(2N * unit + 1N, 5N * unit + 1N, p)
    check_decimal_word_product(max, 10N * unit + 1N, p)
    check_decimal_word_product(31N * unit / 10N + 1N, 32N * unit / 10N + 3N, p)
  }
  for i in 19..<=36 {
    let x = aligned_sum_power10(i) - 19563144371450251N
    let y = aligned_sum_power10(55 - i) - 510102082033491575N
    check_decimal_word_product(x, y, 34)
    check_decimal_word_product(y, x, 35)
  }
}

///|
// oracle: B
// source: BigInt multiplication followed by exact decimal quotient
//   and remainder, around powers of ten and the 64-bit product boundary.
// shares: dec_coeff_from_bigint_repr and to_bigint for conversion only.
// primitives: core BigInt integer arithmetic and decimal rendering.
test "compact products round on either side of the binary high word" {
  for p in 1..<=18 {
    for c in [4294967295N, 4294967296N, 4294967297N] {
      check_decimal_word_product(c, c, p)
    }
    for width in [10, 13, 17, 18] {
      let z = aligned_sum_power10(width - 1)
      check_decimal_word_product(z, z, p)
      check_decimal_word_product(z - 1N, z + 1N, p)
      check_decimal_word_product(10N * z - 1N, 10N * z - 1N, p)
      check_decimal_word_product(5N * z, z + 1N, p)
    }
  }
}

///|
// oracle: B
// source: the unique b satisfying 2^b <= 10^k < 2^(b+1) and
//   the ceiling inequalities for each reciprocal table entry.
// shares: none.
// primitives: core BigInt shifts, multiplication and comparison.
test "all decimal word powers have exact shift and reciprocal certificates" {
  assert_eq(dec_coeff_word_powers10.length(), 20)
  assert_eq(dec_coeff_word_reciprocal.length(), 20)
  let mut d = 1N
  for k in 0..<=19 {
    let b = dec_coeff_power10_log2(k)
    assert_true(1N << b <= d && d < 1N << (b + 1))
    assert_eq(BigInt::from_uint64(dec_coeff_word_powers10[k]), d)
    if k != 0 {
      let m = BigInt::from_uint64(dec_coeff_word_reciprocal[k])
      let scale = 1N << (64 + b)
      assert_true((m - 1N) * d < scale && scale <= m * d)
    }
    d = d * 10N
  }
}
