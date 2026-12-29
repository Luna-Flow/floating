///|
/// The addition without the sign flip of the subtraction (the production name
/// carries the flag).
fn binary_fast_add(left : Binary, right : Binary) -> Binary? {
  binary_word_add_with(left, right, false, max_precision(left, right), ())
}

///|
struct FastTestRandom {
  mut state : UInt64
}

///|
fn FastTestRandom::next(self : FastTestRandom) -> UInt64 {
  self.state = self.state * 6364136223846793005UL + 1442695040888963407UL
  self.state >> 11
}

///|
fn FastTestRandom::below(self : FastTestRandom, limit : Int32) -> Int32 {
  (self.next() % limit.to_uint64()).to_int()
}

///|
/// A finite operand: a coefficient of 1 to 64 bits (small widths are frequent,
/// so ties, carries and exact results occur), a nearby or far exponent, and its
/// own precision. Also draws zeros now and then.
fn fast_test_operand(random : FastTestRandom, around : Int32) -> Binary {
  let precision = 2 + random.below(61)
  let width = match random.below(4) {
    0 => 1 + random.below(4)
    1 => 1 + random.below(20)
    _ => 1 + random.below(64)
  }
  let mut word = (random.next() << 13) | (random.next() & 0x1fffUL)
  if width < 64 {
    word = word >> (64 - width)
  }
  word = word | (1UL << (width - 1)) | 1UL
  let exponent = around +
    random.below(9) -
    4 -
    (if random.below(8) == 0 { random.below(150) } else { 0 })
  let negative = random.below(2) == 0
  if random.below(60) == 0 {
    Binary::zero(precision~)
  } else {
    Binary::make_coeff(Coeff::from_uint64(word), exponent, precision, negative~)
  }
}

///|
fn fast_test_same(actual : Binary, expected : Binary) -> Bool {
  actual.identical(expected) &&
  actual.precision() == expected.precision() &&
  actual.is_sign_minus() == expected.is_sign_minus() &&
  actual.exponent2() == expected.exponent2()
}

///|
// oracle: B
// source: add_ctx general route (Coeff addition, then binary_round_dyadic) at the larger operand precision, one-word operands with near and far exponents: a different algorithm from the route under test. The general route is itself checked against exact arithmetic on the inputs this test draws from (precisions from 2 to 8192, all five directions, ties, carries between words, borrow, cancellation, far operands, exact quotients, perfect squares) by the tests "add, mul, div and sqrt are rounded once, exactly: rows from exact arithmetic" and "add, mul, div and sqrt without a context: the ties-to-even rows" of arith_rows_check_wbtest.mbt (rows of arith_rows_wbtest.mbt from tools/generate_arith_rows.py: Python fractions and math.isqrt, library-ran: no); the exponent-range edges of binary16, binary32 and binary64 are rows there for add, mul and div.
// shares: both routes call binary_inexact_flags for the flags of an exact result and the Binary constructors (finite_normalized, bin_repr_word) to build the value, which the differential does not check and the table does through the flags and the printed value; the rounding decision is written twice, in the word, pair or limb finish of the fast route and in binary_apply_round_bits behind binary_round_dyadic / binary_round_rational / binary_round_sqrt in the general route, so it is not shared; fast_test_same compares value, precision label, sign and exponent
// primitives: Coeff::add, Coeff::sub_checked, Coeff::mul, Coeff::shift_left, binary_round_dyadic, binary_round_rational, binary_round_sqrt: level A on the same operations and widths in arith_rows_wbtest.mbt and, up to 128 bits, in the TestFloat gate
test "one-word add equals the general path" {
  let random = { state: 0x5DEECE66DUL, }
  let mut fast = 0
  for index in 0..<40000 {
    let around = random.below(120) - 60
    let left = fast_test_operand(random, around)
    let right = fast_test_operand(random, around + random.below(7) - 3)
    let general = left.add_ctx(
        right,
        BinaryContext::new(precision=max_precision(left, right)),
      ).0
    match binary_fast_add(left, right) {
      Some(result) => {
        fast += 1
        assert_true(fast_test_same(result, general))
      }
      None => ()
    }
    // the public entry point is the same value either way
    assert_true(fast_test_same(left.add(right), general))
    ignore(index)
  }
  assert_true(fast > 20000)
}

///|
// oracle: B
// source: mul_ctx general route at the larger operand precision, one-word operands: a different algorithm from the route under test. The general route is itself checked against exact arithmetic on the inputs this test draws from (precisions from 2 to 8192, all five directions, ties, carries between words, borrow, cancellation, far operands, exact quotients, perfect squares) by the tests "add, mul, div and sqrt are rounded once, exactly: rows from exact arithmetic" and "add, mul, div and sqrt without a context: the ties-to-even rows" of arith_rows_check_wbtest.mbt (rows of arith_rows_wbtest.mbt from tools/generate_arith_rows.py: Python fractions and math.isqrt, library-ran: no); the exponent-range edges of binary16, binary32 and binary64 are rows there for add, mul and div.
// shares: both routes call binary_inexact_flags for the flags of an exact result and the Binary constructors (finite_normalized, bin_repr_word) to build the value, which the differential does not check and the table does through the flags and the printed value; the rounding decision is written twice, in the word, pair or limb finish of the fast route and in binary_apply_round_bits behind binary_round_dyadic / binary_round_rational / binary_round_sqrt in the general route, so it is not shared; fast_test_same compares value, precision label, sign and exponent
// primitives: Coeff::add, Coeff::sub_checked, Coeff::mul, Coeff::shift_left, binary_round_dyadic, binary_round_rational, binary_round_sqrt: level A on the same operations and widths in arith_rows_wbtest.mbt and, up to 128 bits, in the TestFloat gate
test "one-word mul equals the general path" {
  let random = { state: 0x2545F4914F6CDD1DUL, }
  let mut fast = 0
  for _ in 0..<40000 {
    let around = random.below(400) - 200
    let left = fast_test_operand(random, around)
    let right = fast_test_operand(random, random.below(400) - 200)
    let general = left.mul_ctx(
        right,
        BinaryContext::new(precision=max_precision(left, right)),
      ).0
    match binary_fast_mul(left, right) {
      Some(result) => {
        fast += 1
        assert_true(fast_test_same(result, general))
      }
      None => ()
    }
    assert_true(fast_test_same(left.mul(right), general))
  }
  assert_true(fast > 20000)
}

///|
// oracle: B
// source: div_ctx general route at the larger operand precision, one-word operands: a different algorithm from the route under test. The general route is itself checked against exact arithmetic on the inputs this test draws from (precisions from 2 to 8192, all five directions, ties, carries between words, borrow, cancellation, far operands, exact quotients, perfect squares) by the tests "add, mul, div and sqrt are rounded once, exactly: rows from exact arithmetic" and "add, mul, div and sqrt without a context: the ties-to-even rows" of arith_rows_check_wbtest.mbt (rows of arith_rows_wbtest.mbt from tools/generate_arith_rows.py: Python fractions and math.isqrt, library-ran: no); the exponent-range edges of binary16, binary32 and binary64 are rows there for add, mul and div.
// shares: both routes call binary_inexact_flags for the flags of an exact result and the Binary constructors (finite_normalized, bin_repr_word) to build the value, which the differential does not check and the table does through the flags and the printed value; the rounding decision is written twice, in the word, pair or limb finish of the fast route and in binary_apply_round_bits behind binary_round_dyadic / binary_round_rational / binary_round_sqrt in the general route, so it is not shared; fast_test_same compares value, precision label, sign and exponent
// primitives: Coeff::add, Coeff::sub_checked, Coeff::mul, Coeff::shift_left, binary_round_dyadic, binary_round_rational, binary_round_sqrt: level A on the same operations and widths in arith_rows_wbtest.mbt and, up to 128 bits, in the TestFloat gate
test "one-word div equals the general path" {
  let random = { state: 0x9E3779B97F4A7C15UL, }
  let mut fast = 0
  for _ in 0..<40000 {
    let left = fast_test_operand(random, random.below(400) - 200)
    let right = fast_test_operand(random, random.below(400) - 200)
    if right.is_zero() {
      continue
    }
    let general = left.div_ctx(
        right,
        BinaryContext::new(precision=max_precision(left, right)),
      ).0
    match binary_fast_div(left, right) {
      Some(result) => {
        fast += 1
        assert_true(fast_test_same(result, general))
      }
      None => ()
    }
    assert_true(fast_test_same(left.div(right), general))
  }
  assert_true(fast > 20000)
}

///|
// oracle: A, B
// source: the declined cases are written out (is None for zero, NaN, infinity, a one-word and a 128-bit operand, an exact zero sum, exponents near the implementation limits, far-apart operands); the far-apart sum is compared with add_ctx on the general route (B)
// shares: Binary::add_ctx for the far-apart sum
// primitives: Coeff::add, binary_round_dyadic: level A on add at these widths in arith_rows_wbtest.mbt
test "one-word paths decline what they do not cover" {
  let one = Binary::from_int(1, precision=53)
  let big = Binary::make_coeff(
    Coeff::one().shift_left(100).add(Coeff::one()),
    0,
    128,
  )
  assert_true(binary_fast_add(one, Binary::zero(precision=53)) is None)
  assert_true(binary_fast_add(one, Binary::nan(precision=53)) is None)
  assert_true(binary_fast_mul(one, Binary::inf(precision=53)) is None)
  assert_true(binary_fast_div(one, Binary::zero(precision=53)) is None)
  assert_true(binary_fast_add(one, big) is None)
  // an exact zero sum
  assert_true(binary_fast_add(one, one.neg()) is None)
  // exponents near the implementation limits
  let far = Binary::make_coeff(Coeff::one(), 400000000, 53)
  assert_true(binary_fast_mul(far, far) is None)
  // far apart operands use the general path
  let tiny = Binary::make_coeff(Coeff::one(), -200, 53)
  assert_true(binary_fast_add(one, tiny) is None)
  assert_true(
    fast_test_same(
      one.add(tiny),
      one.add_ctx(tiny, BinaryContext::new(precision=53)).0,
    ),
  )
}

///|
// oracle: B
// source: add_ctx general route at 53 and 54 bits on the cases built for ties, a carry out of all ones and cancellation: a different algorithm from the route under test. The general route is itself checked against exact arithmetic on the inputs this test draws from (precisions from 2 to 8192, all five directions, ties, carries between words, borrow, cancellation, far operands, exact quotients, perfect squares) by the tests "add, mul, div and sqrt are rounded once, exactly: rows from exact arithmetic" and "add, mul, div and sqrt without a context: the ties-to-even rows" of arith_rows_check_wbtest.mbt (rows of arith_rows_wbtest.mbt from tools/generate_arith_rows.py: Python fractions and math.isqrt, library-ran: no); the exponent-range edges of binary16, binary32 and binary64 are rows there for add, mul and div.
// shares: both routes call binary_inexact_flags for the flags of an exact result and the Binary constructors (finite_normalized, bin_repr_word) to build the value, which the differential does not check and the table does through the flags and the printed value; the rounding decision is written twice, in the word, pair or limb finish of the fast route and in binary_apply_round_bits behind binary_round_dyadic / binary_round_rational / binary_round_sqrt in the general route, so it is not shared; fast_test_same compares value, precision label, sign and exponent
// primitives: Coeff::add, Coeff::sub_checked, Coeff::mul, Coeff::shift_left, binary_round_dyadic, binary_round_rational, binary_round_sqrt: level A on the same operations and widths in arith_rows_wbtest.mbt and, up to 128 bits, in the TestFloat gate
test "one-word paths handle ties, carries and cancellation" {
  // 1 + 2^-53 is a tie at 53 bits (round to even keeps 1); 1 + 3 * 2^-54 rounds up
  let one = Binary::from_int(1, precision=53)
  for tail in [1, 3, 5, 7] {
    let small = Binary::make_coeff(
      Coeff::from_uint64(tail.to_uint64()),
      -55,
      53,
    )
    let general = one.add_ctx(small, BinaryContext::new(precision=53)).0
    assert_true(fast_test_same(one.add(small), general))
    let general_sub = one.add_ctx(small.neg(), BinaryContext::new(precision=53)).0
    assert_true(fast_test_same(one.sub(small), general_sub))
  }
  // all ones plus one carries into a new bit
  let ones = Binary::make_coeff(
    Coeff::one().shift_left(53).sub_checked(Coeff::one()).unwrap(),
    0,
    53,
  )
  let general = ones.add_ctx(one, BinaryContext::new(precision=53)).0
  assert_true(fast_test_same(ones.add(one), general))
  // heavy cancellation
  let near = Binary::make_coeff(
    Coeff::one().shift_left(53).add(Coeff::one()),
    -53,
    54,
  )
  let general_diff = near.add_ctx(one.neg(), BinaryContext::new(precision=54)).0
  assert_true(fast_test_same(near.sub(one), general_diff))
}

///|
// oracle: B
// source: sqrt_for_precision (binary_round_sqrt) at the operand precision: a different algorithm from the route under test. The general route is itself checked against exact arithmetic on the inputs this test draws from (precisions from 2 to 8192, all five directions, ties, carries between words, borrow, cancellation, far operands, exact quotients, perfect squares) by the tests "add, mul, div and sqrt are rounded once, exactly: rows from exact arithmetic" and "add, mul, div and sqrt without a context: the ties-to-even rows" of arith_rows_check_wbtest.mbt (rows of arith_rows_wbtest.mbt from tools/generate_arith_rows.py: Python fractions and math.isqrt, library-ran: no); the exponent-range edges of binary16, binary32 and binary64 are rows there for add, mul and div.
// shares: both routes call binary_inexact_flags for the flags of an exact result and the Binary constructors (finite_normalized, bin_repr_word) to build the value, which the differential does not check and the table does through the flags and the printed value; the rounding decision is written twice, in the word, pair or limb finish of the fast route and in binary_apply_round_bits behind binary_round_dyadic / binary_round_rational / binary_round_sqrt in the general route, so it is not shared; fast_test_same compares value, precision label, sign and exponent
// primitives: Coeff::add, Coeff::sub_checked, Coeff::mul, Coeff::shift_left, binary_round_dyadic, binary_round_rational, binary_round_sqrt: level A on the same operations and widths in arith_rows_wbtest.mbt and, up to 128 bits, in the TestFloat gate
test "one-word sqrt equals the general path" {
  let random = { state: 0x1234ABCD5678EF01UL, }
  let mut fast = 0
  for _ in 0..<40000 {
    let value = fast_test_operand(random, random.below(600) - 300).abs()
    if value.is_zero() {
      continue
    }
    let general = sqrt_for_precision(value, value.precision())
    match binary_fast_sqrt(value) {
      Some(result) => {
        fast += 1
        assert_true(fast_test_same(result, general))
      }
      None => ()
    }
    assert_true(fast_test_same(value.sqrt(), general))
  }
  assert_true(fast > 20000)
}

///|
// oracle: B
// source: sqrt_for_precision on squares, powers of two and odd exponents; the square is formed with mul_ctx at the same precision: a different algorithm from the route under test. The general route is itself checked against exact arithmetic on the inputs this test draws from (precisions from 2 to 8192, all five directions, ties, carries between words, borrow, cancellation, far operands, exact quotients, perfect squares) by the tests "add, mul, div and sqrt are rounded once, exactly: rows from exact arithmetic" and "add, mul, div and sqrt without a context: the ties-to-even rows" of arith_rows_check_wbtest.mbt (rows of arith_rows_wbtest.mbt from tools/generate_arith_rows.py: Python fractions and math.isqrt, library-ran: no); the exponent-range edges of binary16, binary32 and binary64 are rows there for add, mul and div.
// shares: both routes call binary_inexact_flags for the flags of an exact result and the Binary constructors (finite_normalized, bin_repr_word) to build the value, which the differential does not check and the table does through the flags and the printed value; the rounding decision is written twice, in the word, pair or limb finish of the fast route and in binary_apply_round_bits behind binary_round_dyadic / binary_round_rational / binary_round_sqrt in the general route, so it is not shared; fast_test_same compares value, precision label, sign and exponent
// primitives: Coeff::add, Coeff::sub_checked, Coeff::mul, Coeff::shift_left, binary_round_dyadic, binary_round_rational, binary_round_sqrt: level A on the same operations and widths in arith_rows_wbtest.mbt and, up to 128 bits, in the TestFloat gate
test "one-word sqrt handles perfect squares, powers of two and odd exponents" {
  for precision in [2, 24, 53, 60] {
    for
      word in [
        1UL, 3UL, 9UL, 25UL, 0xFFFFFFFFUL, 0xFFFFFFFFFFFFFFFFUL, 0x4000000000000001UL,
      ] {
      for exponent in [-7, -6, -1, 0, 1, 2, 3, 100, 101] {
        let value = Binary::make_coeff(
          Coeff::from_uint64(word),
          exponent,
          precision,
        )
        let general = sqrt_for_precision(value, value.precision())
        assert_true(fast_test_same(value.sqrt(), general))
        let squared = value.mul_ctx(value, BinaryContext::new(precision~)).0
        let general_root = sqrt_for_precision(squared, squared.precision())
        assert_true(fast_test_same(squared.sqrt(), general_root))
      }
    }
  }
  assert_true(binary_fast_sqrt(Binary::from_int(-4, precision=53)) is None)
  assert_true(binary_fast_sqrt(Binary::zero(precision=53)) is None)
  assert_true(binary_fast_sqrt(Binary::inf(precision=53)) is None)
}

///|
/// A finite operand of exactly `precision` bits (top bit and low bit set), the
/// full-width case of the benchmark and of binary64 use.
fn fast_test_full_operand(
  random : FastTestRandom,
  precision : Int32,
  around : Int32,
) -> Binary {
  let mut word = (random.next() << 13) | (random.next() & 0x1fffUL)
  word = (word >> (64 - precision)) | (1UL << (precision - 1))
  if random.below(4) != 0 {
    word = word | 1UL
  }
  Binary::make_coeff(
    Coeff::from_uint64(word),
    around + random.below(17) - 8,
    precision,
    negative=random.below(2) == 0,
  )
}

///|
// oracle: B
// source: div_ctx and sqrt_for_precision at 53 bits against binary_fast_div_words and binary_fast_sqrt_words (the integer word route under test): a different algorithm from the route under test. The general route is itself checked against exact arithmetic on the inputs this test draws from (precisions from 2 to 8192, all five directions, ties, carries between words, borrow, cancellation, far operands, exact quotients, perfect squares) by the tests "add, mul, div and sqrt are rounded once, exactly: rows from exact arithmetic" and "add, mul, div and sqrt without a context: the ties-to-even rows" of arith_rows_check_wbtest.mbt (rows of arith_rows_wbtest.mbt from tools/generate_arith_rows.py: Python fractions and math.isqrt, library-ran: no); the exponent-range edges of binary16, binary32 and binary64 are rows there for add, mul and div.
// shares: both routes call binary_inexact_flags for the flags of an exact result and the Binary constructors (finite_normalized, bin_repr_word) to build the value, which the differential does not check and the table does through the flags and the printed value; the rounding decision is written twice, in the word, pair or limb finish of the fast route and in binary_apply_round_bits behind binary_round_dyadic / binary_round_rational / binary_round_sqrt in the general route, so it is not shared; fast_test_same compares value, precision label, sign and exponent
// primitives: Coeff::add, Coeff::sub_checked, Coeff::mul, Coeff::shift_left, binary_round_dyadic, binary_round_rational, binary_round_sqrt: level A on the same operations and widths in arith_rows_wbtest.mbt and, up to 128 bits, in the TestFloat gate
test "binary64 quotient and root equal the integer word path and the general path" {
  let random = { state: 0xB0B0CAFE12345UL, }
  let mut done = 0
  for round in 0..<200000 {
    let around = random.below(2000) - 1000
    let left_precision = if round % 5 == 0 { 20 + random.below(34) } else { 53 }
    let right_precision = if round % 7 == 0 {
      20 + random.below(34)
    } else {
      53
    }
    let left = fast_test_full_operand(random, left_precision, around)
    let right = fast_test_full_operand(random, right_precision, around)
    let result_precision = Int32::max(left_precision, right_precision)
    let quotient = binary_fast_div(left, right).unwrap()
    let general_quotient = left.div_ctx(
        right,
        BinaryContext::new(precision=result_precision),
      ).0
    assert_true(fast_test_same(quotient, general_quotient))
    if result_precision == 53 {
      done += 1
      assert_true(
        fast_test_same(quotient, binary_fast_div_words(left, right).unwrap()),
      )
    }
    let value = left.abs()
    let root = binary_fast_sqrt(value).unwrap()
    let general_root = sqrt_for_precision(value, left_precision)
    assert_true(fast_test_same(root, general_root))
    if left_precision == 53 {
      assert_true(fast_test_same(root, binary_fast_sqrt_words(value).unwrap()))
    }
  }
  assert_true(done > 100000)
}

///|
// oracle: B
// source: div_ctx and sqrt_for_precision at 53 bits on quotients at ties, exact quotients and powers of two: a different algorithm from the route under test. The general route is itself checked against exact arithmetic on the inputs this test draws from (precisions from 2 to 8192, all five directions, ties, carries between words, borrow, cancellation, far operands, exact quotients, perfect squares) by the tests "add, mul, div and sqrt are rounded once, exactly: rows from exact arithmetic" and "add, mul, div and sqrt without a context: the ties-to-even rows" of arith_rows_check_wbtest.mbt (rows of arith_rows_wbtest.mbt from tools/generate_arith_rows.py: Python fractions and math.isqrt, library-ran: no); the exponent-range edges of binary16, binary32 and binary64 are rows there for add, mul and div.
// shares: both routes call binary_inexact_flags for the flags of an exact result and the Binary constructors (finite_normalized, bin_repr_word) to build the value, which the differential does not check and the table does through the flags and the printed value; the rounding decision is written twice, in the word, pair or limb finish of the fast route and in binary_apply_round_bits behind binary_round_dyadic / binary_round_rational / binary_round_sqrt in the general route, so it is not shared; fast_test_same compares value, precision label, sign and exponent
// primitives: Coeff::add, Coeff::sub_checked, Coeff::mul, Coeff::shift_left, binary_round_dyadic, binary_round_rational, binary_round_sqrt: level A on the same operations and widths in arith_rows_wbtest.mbt and, up to 128 bits, in the TestFloat gate
test "binary64 quotient and root at ties, exact results and powers of two" {
  let words = [
    1UL,
    3UL,
    5UL,
    9UL,
    0x1fffffffffffffUL,
    0x10000000000001UL,
    0x15555555555555UL,
    0x1ffffffffffffeUL | 1UL,
    0x10000000000000UL | 1UL,
  ]
  for left_word in words {
    for right_word in words {
      for exponent in [-3, -2, -1, 0, 1, 2, 3, 1000, -1001] {
        let left = Binary::make_coeff(
          Coeff::from_uint64(left_word),
          exponent,
          53,
        )
        let right = Binary::make_coeff(
          Coeff::from_uint64(right_word),
          exponent / 2,
          53,
          negative=true,
        )
        let quotient = binary_fast_div(left, right).unwrap()
        assert_true(
          fast_test_same(
            quotient,
            left.div_ctx(right, BinaryContext::new(precision=53)).0,
          ),
        )
        assert_true(
          fast_test_same(quotient, binary_fast_div_words(left, right).unwrap()),
        )
      }
    }
    for exponent in [-3, -2, -1, 0, 1, 2, 3, 1000, -1001] {
      let value = Binary::make_coeff(
        Coeff::from_uint64(left_word),
        exponent,
        53,
      )
      assert_true(
        fast_test_same(
          binary_fast_sqrt(value).unwrap(),
          sqrt_for_precision(value, 53),
        ),
      )
      let square = value.mul_ctx(value, BinaryContext::new(precision=53)).0
      assert_true(
        fast_test_same(
          binary_fast_sqrt(square).unwrap(),
          sqrt_for_precision(square, 53),
        ),
      )
    }
  }
}

///|
// oracle: A
// source: (q-1)^2, q^2 and (q+1)^2 by hand for 4, 2^32 and 2^53. The first two belong to the bracket, the third is excluded. At a power of two the square crosses a word boundary.
// shares: nothing
test "checked sqrt estimate accepts only the two certified roots" {
  for
    (n, expected) in [
      (8UL, 0UL),
      (9UL, 3UL),
      (15UL, 3UL),
      (16UL, 4UL),
      (24UL, 4UL),
      (25UL, 0UL),
    ] {
    assert_eq(binary_checked_small_root(0UL, n, 4UL), expected)
  }
  assert_eq(binary_checked_small_root(0UL, 1UL, 0UL), 0UL)
  assert_eq(binary_checked_small_root(0UL, 1UL, 1UL), 1UL)
  assert_eq(binary_checked_small_root(1UL, 16UL, 4UL), 0UL)
  let max_word = 0xffff_ffff_ffff_ffffUL
  for bits in [32, 53] {
    let q = 1UL << bits
    let high = 1UL << (2 * bits - 64)
    let last = high - 1UL
    let start = max_word - (q << 1) + 2UL
    assert_eq(binary_checked_small_root(last, start - 1UL, q), 0UL)
    assert_eq(binary_checked_small_root(last, start, q), q - 1UL)
    assert_eq(binary_checked_small_root(last, max_word, q), q - 1UL)
    assert_eq(binary_checked_small_root(high, 0UL, q), q)
    assert_eq(binary_checked_small_root(high, q << 1, q), q)
    assert_eq(binary_checked_small_root(high, (q << 1) + 1UL, q), 0UL)
  }
  let large = (1UL << 53) + 1UL
  assert_eq(binary_checked_small_root(1UL << 42, 0UL, large), 0UL)
}

///|
// oracle: A
// source: for r = 2^53 - 1 the midpoint squared is r*2^53 + 1/4. The 64-bit inputs r*2^53 and r*2^53 + 2^42 straddle it. Both roots lie strictly between r and 2^53. The upper neighbour carries to the next binade.
// shares: Binary::make builds the inputs and exact representable answers. BinaryFlags::from_bits names the single expected flag.
test "sqrt_ctx rounds a 53-bit root on each side of a carry midpoint" {
  let r = (1UL << 53) - 1UL
  let lower = Binary::make(BinCoeff::from_uint64(r), 0, 53)
  let upper = Binary::make(BinCoeff::one(), 53, 53)
  let flags = BinaryFlags::from_bits(binary_flag_inexact)
  for mode in cc_modes {
    let context = BinaryContext::new(precision=53, rounding=mode)
    for tail in [0UL, 1UL] {
      let input = Binary::make(BinCoeff::from_uint64((r << 11) + tail), 42, 64)
      assert_true(binary_sqrt_ctx_words_ok(input, context))
      let expected = match mode {
        RoundTowardPositive => upper
        RoundTowardNegative | RoundTowardZero => lower
        RoundTiesToEven | RoundTiesToAway =>
          if tail == 0UL {
            lower
          } else {
            upper
          }
      }
      assert_identical_with_flags(input.sqrt_ctx(context), (expected, flags))
    }
  }
}

///|
// oracle: A
// source: An integer under the root cannot equal (k+1/2)^2, but a
// wider input can. Test both tie parities and the exact neighbours
// one quarter away, then require all five rounding modes and flags.
// shares: endpoint_integer builds exact dyadics, and the flag and
// representation checks are those of the other contextual tests.
test "wide root midpoint ties and directed neighbours keep their flags" {
  let flags = BinaryFlags::from_bits(binary_flag_inexact)
  for p in [192, 256, 512] {
    for offset in [1N, 2N] {
      let k = (1N << (p - 1)) + offset
      let odd = 2N * k + 1N
      let middle = odd * odd
      let lower = endpoint_integer(k, 0, p)
      let upper = endpoint_integer(k + 1N, 0, p)
      for n in [middle - 1N, middle, middle + 1N] {
        let x = endpoint_integer(n, -2, 2 * p + 2)
        for mode in cc_modes {
          let up = match mode {
            RoundTowardPositive => true
            RoundTowardNegative | RoundTowardZero => false
            RoundTiesToAway => n >= middle
            RoundTiesToEven => n > middle || (n == middle && offset == 1N)
          }
          let expected = if up { upper } else { lower }
          let context = BinaryContext::new(precision=p, rounding=mode)
          assert_identical_with_flags(x.sqrt_ctx(context), (expected, flags))
        }
      }
    }
  }
}

///|
/// The word route of `sqrt_ctx` (`binary_sqrt_ctx_words`) against the general
/// path `binary_round_sqrt` on the same coefficient and exponent: result,
/// representation and flags identical, in every rounding direction and in
/// contexts whose range puts results in the normal, subnormal and overflowing
/// ranges (where the route declines and the general path answers).
fn sqrt_words_check(
  coefficient : UInt64,
  exponent : Int32,
  context : BinaryContext,
) -> Unit raise {
  if coefficient == 0UL {
    return
  }
  let zeros = coefficient.reinterpret_as_int64().ctz()
  let odd = coefficient >> zeros
  let exponent2 = exponent + zeros
  let value = finite_from_parts(false, Coeff::from_uint64(odd), exponent2, 64)
  let actual = value.sqrt_ctx(context)
  let expected = binary_round_sqrt(Coeff::from_uint64(odd), exponent2, context)
  assert_identical_with_flags(actual, expected)
}

///|
// oracle: B
// source: binary_round_sqrt on the same coefficient and exponent in every direction and in contexts that put the root in the normal, subnormal and overflowing ranges (the word route declines the last two); the exponent-range edges are rows of binary16, binary32 and binary64 in arith_rows_wbtest.mbt only for add, mul and div, and in the TestFloat gate for sqrt: a different algorithm from the route under test. The general route is itself checked against exact arithmetic on the inputs this test draws from (precisions from 2 to 8192, all five directions, ties, carries between words, borrow, cancellation, far operands, exact quotients, perfect squares) by the tests "add, mul, div and sqrt are rounded once, exactly: rows from exact arithmetic" and "add, mul, div and sqrt without a context: the ties-to-even rows" of arith_rows_check_wbtest.mbt (rows of arith_rows_wbtest.mbt from tools/generate_arith_rows.py: Python fractions and math.isqrt, library-ran: no); the exponent-range edges of binary16, binary32 and binary64 are rows there for add, mul and div.
// shares: both routes call binary_inexact_flags for the flags of an exact result and the Binary constructors (finite_normalized, bin_repr_word) to build the value, which the differential does not check and the table does through the flags and the printed value; the rounding decision is written twice, in the word, pair or limb finish of the fast route and in binary_apply_round_bits behind binary_round_dyadic / binary_round_rational / binary_round_sqrt in the general route, so it is not shared; fast_test_same compares value, precision label, sign and exponent
// primitives: Coeff::add, Coeff::sub_checked, Coeff::mul, Coeff::shift_left, binary_round_dyadic, binary_round_rational, binary_round_sqrt: level A on the same operations and widths in arith_rows_wbtest.mbt and, up to 128 bits, in the TestFloat gate
test "sqrt_ctx on words equals the general path: edges and random, every direction and range" {
  let random = { state: 0x7A3C_91D5_E2B4_0F68UL, }
  let modes = [
    BinaryRoundingMode::RoundTiesToEven,
    BinaryRoundingMode::RoundTiesToAway,
    BinaryRoundingMode::RoundTowardZero,
    BinaryRoundingMode::RoundTowardPositive,
    BinaryRoundingMode::RoundTowardNegative,
  ]
  for precision in [1, 2, 3, 5, 8, 24, 31, 32, 33, 52, 53, 54, 58, 59, 60, 61] {
    for mode in modes {
      for e_max in [1, 3, 20, 1000, binary_value_e_max] {
        let context = BinaryContext::new(precision~, e_max~, rounding=mode)
        let span = 4 * e_max.to_int64().to_int() + 2 * precision + 10
        for round in 0..<40 {
          let width = 1 + random.below(64)
          let raw = (random.next() << 11) | (random.next() >> 53)
          let coefficient = if width == 64 {
            raw | 0x8000_0000_0000_0000UL
          } else {
            (raw & ((1UL << width) - 1UL)) | (1UL << (width - 1))
          }
          let top = if e_max == binary_value_e_max {
            random.below(2000) - 1000
          } else {
            -2 * (e_max + precision + 3) + random.below(span)
          }
          let exponent = top - (binary_fast_bits(coefficient) - 1)
          sqrt_words_check(coefficient, exponent, context)
          sqrt_words_check(coefficient, exponent + 1, context)
          // perfect squares, one above, the last value below the midpoint and
          // the first above it
          let root = coefficient >> 33
          if root > 0UL && round % 4 == 0 {
            let square = root * root
            for
              radicand in [
                square,
                square + 1UL,
                square + root,
                square + root + 1UL,
                if square > 1UL {
                  square - 1UL
                } else {
                  square
                },
              ] {
              let adjusted = top - (binary_fast_bits(radicand) - 1)
              sqrt_words_check(radicand, adjusted, context)
              sqrt_words_check(radicand, adjusted - 1, context)
            }
          }
        }
        // exact ties: the root of `r^2` with `r` odd of `precision + 1` bits is
        // exactly halfway between two `precision`-bit numbers
        if precision <= 31 {
          for _ in 0..<4 {
            let r = ((random.next() >> 10) & ((1UL << (precision + 1)) - 1UL)) |
              (1UL << precision) |
              1UL
            for exponent in [0, 2, -2, 4 * precision, -4 * precision] {
              sqrt_words_check(r * r, exponent, context)
            }
          }
        }
        // all ones and a single bit
        for width in [1, 2, 31, 32, 53, 63, 64] {
          let ones = if width == 64 {
            0xFFFF_FFFF_FFFF_FFFFUL
          } else {
            (1UL << width) - 1UL
          }
          for exponent in [-3 * precision, -1, 0, 1, 2 * precision] {
            sqrt_words_check(ones, exponent, context)
            sqrt_words_check(1UL << (width - 1), exponent, context)
          }
        }
      }
    }
  }
}

///|
// oracle: A
// source: At four bits 21 and 27 tie to 20 and 28. Products 35, 49 and 63 round to 36, 48 and 64. For k = 2^51, (2k+1)(3k±1) leaves k±1 modulo 2k. The conjugate products are 2^64−1 and 2^122−1. Squaring 2^32+1 gives 2^64+2^33+1. The last square is 2^124−2^63+1 and drops 62 bits.
// shares: bin_repr_word stores the given exact odd coefficients. fast_test_same compares the complete result including its precision and sign.
test "one-word products straddle guard, carry and word boundaries" {
  let k = 1UL << 51
  let m = 1UL << 32
  let n = 1UL << 61
  for
    (x, px, y, p, q, e) in [
      (3UL, 2, 5UL, 4, 15UL, 0),
      (3UL, 2, 7UL, 4, 5UL, 2),
      (3UL, 2, 9UL, 4, 7UL, 2),
      (5UL, 3, 7UL, 4, 9UL, 2),
      (7UL, 3, 7UL, 4, 3UL, 4),
      (7UL, 3, 9UL, 4, 1UL, 6),
      (m - 1UL, 32, m + 1UL, 33, 1UL, 64),
      (m + 1UL, 33, m + 1UL, 33, (m >> 1) + 1UL, 33),
      ((k << 1) + 1UL, 53, 3UL * k - 1UL, 53, 3UL, 103),
      ((k << 1) + 1UL, 53, 3UL * k + 1UL, 53, 3UL * k + 3UL, 52),
      (n - 1UL, 61, n + 1UL, 62, 1UL, 122),
      ((n << 1) - 1UL, 62, (n << 1) - 1UL, 62, n - 1UL, 63),
    ] {
    let left = bin_repr_word(true, x, -31, px)
    let right = bin_repr_word(false, y, 13, p)
    let expected = bin_repr_word(true, q, e - 18, p)
    assert_true(fast_test_same(binary_fast_mul(left, right).unwrap(), expected))
    assert_true(fast_test_same(right.mul(left), expected))
    assert_true(fast_test_same(left.mul(right.neg()), expected.neg()))
  }
}

///|
// oracle: A
// source: h = 2^53. The spacing above h is 2 and above 2h it is 4.
// Thus h+1 lies halfway between h and h+2, 2h-1 halfway between
// 2h-2 and 2h, and 2h+1 one unit above 2h. Both midpoints have
// their even neighbor at a power of two. The first pair has the
// smaller magnitude at the larger stored exponent.
// shares: endpoint_integer constructs the exact dyadics. Binary::neg
// sets the requested sign. Binary::identical compares the representations.
test "scaled binary64 sums correct both sides of a binade boundary" {
  let h = 1N << 53
  for
    (d, b, subtract, lo, near, hi) in [
      (1, h - 1N, false, h, h, h + 2N),
      (1, h - 1N, true, 3N - h, 3N - h, 3N - h),
      (54, 1N, true, 2N * h - 2N, 2N * h, 2N * h),
      (54, 1N, false, 2N * h, 2N * h, 2N * h + 4N),
      (62, 1N, true, 512N * h - 512N, 512N * h, 512N * h),
    ] {
    for base in [-binary_fast_exponent_limit, 0, binary_fast_exponent_limit - d] {
      let x = endpoint_integer(1N, base + d, 53)
      let y = endpoint_integer(b, base, 53)
      fn signed(v : BigInt) -> Binary {
        if v < 0N {
          endpoint_integer(-v, base, 53).neg()
        } else {
          endpoint_integer(v, base, 53)
        }
      }
      let other = if subtract { y.neg() } else { y }
      assert_true(x.add(other).identical(signed(near)))
      assert_true(other.neg().sub(x).identical(signed(-near)))
      let down = x.add_endpoint(y, 53, RoundTowardNegative, subtract~)
      let up = x.add_endpoint(y, 53, RoundTowardPositive, subtract~)
      assert_true(down.identical(signed(lo)))
      assert_true(up.identical(signed(hi)))
      let negative_down = other
        .neg()
        .add_endpoint(x, 53, RoundTowardNegative, subtract=true)
      let negative_up = other
        .neg()
        .add_endpoint(x, 53, RoundTowardPositive, subtract=true)
      assert_true(negative_down.identical(signed(-hi)))
      assert_true(negative_up.identical(signed(-lo)))
    }
  }
}

///|
// oracle: A
// source: The original non-JS Binary debug output in constructor field order
// before common fields were moved to the front. Explicit coefficient words
// keep these examples independent of any spare capacity of arithmetic.
// shares: Binary constructors build each form and @debug.to_string renders it.
test "non-JS Binary debug order is independent of the payload layout" {
  assert_eq(
    @debug.to_string(bin_repr_word(true, 3UL, -7, 53)),
    "Binary(Fin64(negative=true, word=3, exponent2=-7, precision=53))",
  )
  assert_eq(
    @debug.to_string(bin_repr_pair(false, 2UL, 17UL, -9, 97)),
    "Binary(Fin128(negative=false, high=2, low=17, exponent2=-9, precision=97))",
  )
  let wide = Binary(
    @binary_kernel.BinRepr::FinBig(
      negative=false,
      coefficient=@binary_kernel.bin_coeff_view([3UL, 0UL, 1UL], 3),
      exponent2=5,
      precision=256,
    ),
  )
  assert_eq(
    @debug.to_string(wide),
    (
      #|Binary(
      #|  FinBig(
      #|    negative=false,
      #|    coefficient={ words: <FixedArray: [3, 0, 1]>, used: 3 },
      #|    exponent2=5,
      #|    precision=256,
      #|  ),
      #|)
    ),
  )
  assert_eq(
    @debug.to_string(Binary::inf(negative=true, precision=256)),
    "Binary(Inf(negative=true, precision=256))",
  )
  assert_eq(
    @debug.to_string(bin_repr_nan(true, true, Coeff::from_uint64(5UL), 80)),
    (
      #|Binary(
      #|  NaN(
      #|    negative=true,
      #|    signaling=true,
      #|    payload={ words: <FixedArray: [5]>, used: 1 },
      #|    precision=80,
      #|  ),
      #|)
    ),
  )
}

///|
// oracle: A
// source: h=2^53. (h-1)*(2^d+1) is just below (2^d+1)*h
// by 2^d+1, where the spacing is 2^(d+1). Likewise the difference
// lies just below (2^d-1)*h by 2^d-1, at spacing 2^d. Both round
// to the lower neighbor. For d=10 the sum exceeds Int64::max_value.
// shares: endpoint_integer constructs exact dyadics. Binary::neg and
// Binary::identical select a sign and check the full representation.
test "53-bit endpoint sums cross the signed integer range" {
  let h = 1N << 53
  for d in [9, 10] {
    let x = endpoint_integer(h - 1N, d, 53)
    let y = endpoint_integer(h - 1N, 0, 53)
    for subtract in [false, true] {
      let power = 1N << d
      let k = if subtract { power - 1N } else { power + 1N }
      let step = if subtract { power } else { 2N * power }
      let lo = endpoint_integer(k * h - step, 0, 53)
      let hi = endpoint_integer(k * h, 0, 53)
      let rhs = if subtract { y.neg() } else { y }
      assert_true(x.add(rhs).identical(lo))
      assert_true(rhs.add(x).identical(lo))
      let down = x.add_endpoint(y, 53, RoundTowardNegative, subtract~)
      let up = x.add_endpoint(y, 53, RoundTowardPositive, subtract~)
      assert_true(down.identical(lo))
      assert_true(up.identical(hi))
      let reflected = x.neg()
      let minus = y.neg()
      let down = reflected.add_endpoint(
        minus,
        53,
        RoundTowardNegative,
        subtract~,
      )
      let up = reflected.add_endpoint(minus, 53, RoundTowardPositive, subtract~)
      assert_true(down.identical(hi.neg()))
      assert_true(up.identical(lo.neg()))
    }
  }
}

///|
// oracle: A
// source: Both raw magnitudes are 2^63-1 with precision label 53.
// Their sum is 2^64-2, strictly between 2^64-2048 and 2^64 and
// closer to 2^64. Changing both signs reflects the directed bounds.
// shares: bin_repr_word builds intentionally over-wide internal
// inputs. endpoint_integer builds the exact neighboring powers and
// Binary::identical checks all parts of the result.
test "a word sum checks the actual width of internal operands" {
  let x = bin_repr_word(false, (1UL << 63) - 1UL, 0, 53)
  let lo = endpoint_integer((1N << 64) - 2048N, 0, 53)
  let hi = endpoint_integer(1N << 64, 0, 53)
  assert_true(binary_fast_add(x, x) is None)
  assert_true(x.add(x).identical(hi))
  assert_true(x.sub(x.neg()).identical(hi))
  for mode in cc_modes {
    let outward = mode == RoundTowardPositive
    let inward = mode == RoundTowardNegative
    let trunc = mode == RoundTowardZero
    let positive = if inward || trunc { lo } else { hi }
    let negative = if outward || trunc { lo.neg() } else { hi.neg() }
    assert_true(x.add_endpoint(x, 53, mode, subtract=false).identical(positive))
    assert_true(
      x.neg().add_endpoint(x, 53, mode, subtract=true).identical(negative),
    )
  }
}

///|
// oracle: A
// source: Let m=2^52+5, odd. At 2m the spacing is two. Offsets
// +/-1 and +/-3 are ties, both selecting the adjacent even m+/-1.
// At 512m the spacing is 512. Offsets of 255 stay at m and offsets
// of 257 move to the next neighbor. Reverse either subtraction to
// exercise a negative result relative to the left operand.
// shares: endpoint_integer creates exact dyadics. Binary::neg and
// Binary::identical select signs and compare complete representations.
test "one aligned signed sum rounds once on either side of the left operand" {
  let m = (1N << 52) + 5N
  for
    (d, tail, step) in [(1, 1N, 1N), (1, 3N, 1N), (9, 255N, 0N), (9, 257N, 1N)] {
    let x = endpoint_integer(m, d, 53)
    let y = endpoint_integer(tail, 0, 53)
    let sum = endpoint_integer(m + step, d, 53)
    let diff = endpoint_integer(m - step, d, 53)
    assert_true(x.add(y).identical(sum))
    assert_true(y.add(x).identical(sum))
    assert_true(y.neg().sub(x).identical(sum.neg()))
    assert_true(x.sub(y).identical(diff))
    assert_true(y.sub(x).identical(diff.neg()))
    assert_true(x.neg().add(y).identical(diff.neg()))
  }
}

///|
// oracle: A
// source: Put H=2^63. The exact sums (H+4)+t for t=4..7
// are H+8 plus a remainder of 0, 1, 2 or 3 on the spacing-four
// grid at precision 62. H+8 has even retained parity, so the
// halfway case stays there. Reflect both signs for the other bound.
// shares: endpoint_integer constructs exact grid values. The raw
// Fin64 intentionally bypasses odd-coefficient normalization.
// Binary::identical compares complete representations.
test "word sum reads the actual sticky bits of an even internal word" {
  let h = 1N << 61
  let x = endpoint_integer(h + 1N, 2, 62)
  let lo = endpoint_integer(h + 2N, 2, 62)
  let hi = endpoint_integer(h + 3N, 2, 62)
  for t in [4UL, 5UL, 6UL, 7UL] {
    let y = Binary(
      @binary_kernel.BinRepr::Fin64(
        negative=false,
        word=t,
        exponent2=0,
        precision=62,
      ),
    )
    let nearest = if t == 7UL { hi } else { lo }
    assert_true(x.add(y).identical(nearest))
    assert_true(y.add(x).identical(nearest))
    assert_true(x.neg().sub(y).identical(nearest.neg()))
    for mode in cc_modes {
      let near = (mode == RoundTiesToEven && t == 7UL) ||
        (mode == RoundTiesToAway && t >= 6UL)
      let positive = if near || (mode == RoundTowardPositive && t != 4UL) {
        hi
      } else {
        lo
      }
      let negative = if near || (mode == RoundTowardNegative && t != 4UL) {
        hi.neg()
      } else {
        lo.neg()
      }
      assert_true(
        y.add_endpoint(x, 62, mode, subtract=false).identical(positive),
      )
      assert_true(
        x.neg().add_endpoint(y, 62, mode, subtract=true).identical(negative),
      )
    }
  }
}

///|
// oracle: A
// source: On the three-bit grid 3*6=18 ties 16 and 20, choosing
// the even 16. Likewise 5*6=30 ties 28 and 32, choosing 32.
// The product 5*4=20 is exact. Reflecting signs exchanges directed
// choices. All operands fit their precision even before normalization.
// shares: The even Fin64 is constructed directly. endpoint_integer
// makes exact operands and bracketing values. Binary::identical
// compares the representations.
test "word multiplication handles an even low word at both tie parities" {
  for
    (a, b, below, above, upper_even) in [
      (3N, 6UL, 16N, 20N, false),
      (5N, 6UL, 28N, 32N, true),
      (5N, 4UL, 20N, 20N, false),
    ] {
    let x = endpoint_integer(a, 0, 3)
    let y = Binary(
      @binary_kernel.BinRepr::Fin64(
        negative=false,
        word=b,
        exponent2=0,
        precision=3,
      ),
    )
    let lo = endpoint_integer(below, 0, 3)
    let hi = endpoint_integer(above, 0, 3)
    let nearest = if upper_even { hi } else { lo }
    assert_true(binary_fast_mul(x, y).unwrap().identical(nearest))
    assert_true(y.mul(x).identical(nearest))
    assert_true(x.neg().mul(y).identical(nearest.neg()))
    for mode in cc_modes {
      let near = mode == RoundTiesToAway ||
        (mode == RoundTiesToEven && upper_even)
      let pos = if near || mode == RoundTowardPositive { hi } else { lo }
      let neg = if near || mode == RoundTowardNegative {
        hi.neg()
      } else {
        lo.neg()
      }
      assert_true(x.mul_endpoint(y, 3, mode).identical(pos))
      assert_true(x.neg().mul_endpoint(y, 3, mode).identical(neg))
    }
  }
}

///|
// oracle: A
// source: The raw product (2^63+1)*31 = 2^68-2^63+31 lies
// between 7*2^65 and 2^68, strictly closer to 2^68. The guard
// for this intentionally over-wide pair would be bit 64.
// shares: bin_repr_word constructs raw words. endpoint_integer
// builds an exact power of two and Binary::identical checks it.
test "word multiplication handles a guard above the low word" {
  let a = bin_repr_word(false, (1UL << 63) + 1UL, 0, 3)
  let b = bin_repr_word(false, 31UL, 0, 3)
  let expected = endpoint_integer(1N, 68, 3)
  assert_true(binary_fast_mul(a, b).unwrap().identical(expected))
  assert_true(b.mul(a).identical(expected))
}

///|
// oracle: A
// source: At H=2^53 the spacing is two. H+1 and H+3 are midpoints
// with even neighbours H and H+4. Each midpoint has two decompositions.
// A leading operand H has stored exponent 53, whereas H+2 has exponent
// one. Both alignments must make the same rounding decision.
// shares: endpoint_integer makes exact inputs and neighbours. The
// comparisons inspect all fields through Binary::identical.
test "53-bit midpoint sums agree across both word alignments" {
  let h = 1N << 53
  let start = endpoint_integer(h, 0, 53)
  let middle = endpoint_integer(h + 2N, 0, 53)
  let end = endpoint_integer(h + 4N, 0, 53)
  let one = Binary::from_int(1)
  let three = Binary::from_int(3)
  for
    (a, b, subtract, lo, hi, even) in [
      (start, one, false, start, middle, start),
      (middle, one, true, start, middle, start),
      (start, three, false, middle, end, end),
      (middle, one, false, middle, end, end),
    ] {
    let rhs = if subtract { b.neg() } else { b }
    assert_true(a.add(rhs).identical(even))
    assert_true(rhs.add(a).identical(even))
    assert_true(a.neg().sub(rhs).identical(even.neg()))
    for mode in cc_modes {
      let (pos, neg) = match mode {
        RoundTiesToEven => (even, even.neg())
        RoundTiesToAway => (hi, hi.neg())
        RoundTowardPositive => (hi, lo.neg())
        RoundTowardNegative => (lo, hi.neg())
        RoundTowardZero => (lo, lo.neg())
      }
      assert_true(a.add_endpoint(b, 53, mode, subtract~).identical(pos))
      assert_true(
        a.neg().add_endpoint(b.neg(), 53, mode, subtract~).identical(neg),
      )
    }
  }
}

///|
// oracle: A
// source: 2^54 div 3 leaves 1, 2^55 div 5 leaves 3. For d=2^53-1,
// 2^105 = d*2^52 + 2^52. At the upper candidate subtract d from the
// remainder. Exercise both candidate encodings without changing the host.
// shares: Calls the nearest correction directly with integer constants.
test "53-bit division corrects either adjacent hardware quotient" {
  let h = 1UL << 52
  let last = (1UL << 53) - 1UL
  for
    (lo, d, r, delta) in [
      (0x3fd5_5555_5555_5555UL, 3UL, 1UL, 0UL),
      (0x3fc9_9999_9999_9999UL, 5UL, 3UL, 1UL),
      (0x3ca0_0000_0000_0000UL, last, h, 1UL),
    ] {
    let want = lo + delta
    assert_eq(binary_div53_nearest_bits(lo, d, r), want)
    assert_eq(binary_div53_nearest_bits(lo + 1UL, d, r - d), want)
  }
  let one = 0x3ff0_0000_0000_0000UL
  assert_eq(binary_div53_nearest_bits(one, 1UL, 0UL), one)
}

///|
// oracle: A
// source: The exact square at each regular midpoint has fractional
// part 1/4. At a power of two the lower midpoint square has fractional
// part 1/16. Test the two integers bracketing each cut. For a=2^54-2,
// residuals below and at 2^27 are 2^53-1 and -2^51 respectively.
// shares: Calls the nearest correction on synthetic encodings and
// uses endpoint_integer for exact input and adjacent output values.
test "53-bit root midpoint corrections include the finer lower binade" {
  let b = 0x3ff6_a09e_667f_3bcdUL
  let m = 6369051672525773UL
  assert_eq(binary_sqrt53_nearest_bits(b, m, m), b)
  assert_eq(binary_sqrt53_nearest_bits(b, m, m + 1UL), b + 1UL)
  assert_eq(binary_sqrt53_nearest_bits(b, m, 1UL - m), b)
  assert_eq(binary_sqrt53_nearest_bits(b, m, 0UL - m), b - 1UL)
  let h = 1UL << 52
  let high = 0x41a0_0000_0000_0000UL
  let low = high - 1UL
  let last = (1UL << 53) - 1UL
  assert_eq(binary_sqrt53_nearest_bits(high, h, 0UL), high)
  assert_eq(binary_sqrt53_nearest_bits(high, h, 1UL - (h >> 1)), high)
  assert_eq(binary_sqrt53_nearest_bits(high, h, 0UL - (h >> 1)), low)
  assert_eq(binary_sqrt53_nearest_bits(low, last, last), low)
  let x = endpoint_integer((1N << 53) - 1N, 1, 53)
  let down = endpoint_integer((1N << 53) - 1N, -26, 53)
  let up = endpoint_integer(1N, 27, 53)
  assert_true(x.sqrt().identical(down))
  for mode in cc_modes {
    let want = if mode == RoundTowardPositive { up } else { down }
    assert_true(x.sqrt_endpoint(53, mode).identical(want))
    for candidate in [low, high] {
      let root = candidate.reinterpret_as_double()
      let result = binary_sqrt53_finish(last << 1, root, 0, mode)
      assert_true(
        result.identical(want),
        msg="sqrt(2^54-2) candidate=\{candidate} expected=\{want} got=\{result}",
      )
    }
  }
}

///|
// oracle: A
// source: Multiplying both operands of 1/3 and 1/5 by two doubles
//   their low remainders to 2 and 6. With H=2^52 and d=2H-2,
//   2^105 = d*(H+1)+2. At the step 2^-54 below 1/2, the quotient
//   (H-2)/d is 2+4/d steps below 1/2. At the step 2^-53 below 1,
//   d/(d+1) is 1+1/(d+1) steps below 1. Finally (2H-1)/2 is
//   exactly the predecessor of H.
// shares: bin_repr_word preserves raw even words. Binary::from_double
//   decodes known encodings. Binary::neg and identical compare signs,
//   precision and exact dyadic values.
test "53-bit division accepts raw even coefficients on either side" {
  let h = 1UL << 52
  let d = (h << 1) - 2UL
  for
    (x, y, bits, r, up) in [
      (2UL, 6UL, 0x3fd5_5555_5555_5555UL, 2UL, false),
      (2UL, 10UL, 0x3fc9_9999_9999_9999UL, 6UL, true),
      (1UL, d, 0x3ca0_0000_0000_0001UL, 2UL, false),
      (h - 2UL, d, 0x3fdf_ffff_ffff_fffdUL, d - 4UL, true),
      (d, d + 1UL, 0x3fef_ffff_ffff_fffeUL, d, true),
    ] {
    let high = bits + 1UL
    let want = if up { high } else { bits }
    assert_eq(binary_div53_nearest_bits(bits, y, r), want)
    assert_eq(binary_div53_nearest_bits(high, y, r - y), want)
    let lo = Binary::from_double(bits.reinterpret_as_double())
    let hi = Binary::from_double(high.reinterpret_as_double())
    let nearest = if up { hi } else { lo }
    let right = bin_repr_word(false, y, 0, 53)
    assert_eq(right.word_(), y)
    for negative in [false, true] {
      let left = bin_repr_word(negative, x, 0, 53)
      assert_eq(left.word_(), x)
      assert_true(binary_div53_ok(left, right))
      let even = if negative { nearest.neg() } else { nearest }
      assert_true(left.div(right).identical(even))
      for mode in cc_modes {
        let expected = match mode {
          RoundTiesToEven | RoundTiesToAway => even
          RoundTowardPositive => if negative { lo.neg() } else { hi }
          RoundTowardNegative => if negative { hi.neg() } else { lo }
          RoundTowardZero => if negative { lo.neg() } else { lo }
        }
        assert_true(left.div_endpoint(right, 53, mode).identical(expected))
      }
    }
  }
  let last = bin_repr_word(false, d + 1UL, 0, 53)
  let two = bin_repr_word(false, 2UL, 0, 53)
  let previous = endpoint_integer((1N << 53) - 1N, -1, 53)
  assert_true(binary_div53_ok(last, two))
  assert_true(last.div(two).identical(previous))
  for mode in cc_modes {
    assert_true(last.div_endpoint(two, 53, mode).identical(previous))
  }
  let wide = bin_repr_word(false, 1UL << 53, 0, 53)
  assert_false(binary_div53_ok(wide, two))
  assert_false(binary_div53_ok(two, wide))
}

///|
// oracle: A
// source: For k=6369051672525772, (2k+1)^2 < 2^107 < (2k+2)^2.
//   Thus sqrt(2) rounds up. The radicand (2^53-2)*2, scaled by 2^52,
//   is (2^53-1)^2-1, just below the square of the predecessor of
//   2^27. The two lower remainders are 2^105-k^2 and 2*(2^53-2).
//   Also sqrt(2*2^-1) is exactly 1.
// shares: bin_repr_word bypasses normalization. Binary::from_double
//   decodes exact adjacent values. Binary::identical compares them.
test "53-bit roots accept raw even words with odd and even exponents" {
  let d = (1UL << 53) - 2UL
  let k = 6369051672525772UL
  for
    (word, exponent, bits, m, r) in [
      (2UL, 0, 0x3ff6_a09e_667f_3bccUL, k, 0UL - k * k),
      (d, 1, 0x419f_ffff_ffff_fffeUL, d, d << 1),
    ] {
    let high = bits + 1UL
    let next = m + 1UL
    let remainder = r - (m << 1) - 1UL
    assert_eq(binary_sqrt53_nearest_bits(bits, m, r), high)
    assert_eq(binary_sqrt53_nearest_bits(high, next, remainder), high)
    let lo = Binary::from_double(bits.reinterpret_as_double())
    let hi = Binary::from_double(high.reinterpret_as_double())
    let x = bin_repr_word(false, word, exponent, 53)
    assert_eq(x.word_(), word)
    assert_true(x.sqrt().identical(hi))
    for mode in cc_modes {
      let expected = match mode {
        RoundTowardNegative | RoundTowardZero => lo
        _ => hi
      }
      assert_true(x.sqrt_endpoint(53, mode).identical(expected))
    }
  }
  let unit = bin_repr_word(false, 2UL, -1, 53)
  let one = Binary::from_int(1)
  assert_true(unit.sqrt().identical(one))
  for mode in cc_modes {
    assert_true(unit.sqrt_endpoint(53, mode).identical(one))
  }
}

///|
// oracle: A
// source: For every input binade find the two adjacent significands
//   by binary search on full integer squares. Compare four times the
//   scaled radicand with the square of the odd midpoint numerator.
//   For the upper neighbour of sqrt(2^54-2) the hardware significand
//   wraps to 2^52, so the input-scale test must reject it. Encoding
//   the neighbours separately exercises the same final rounding as
//   the public operation even when the host always rounds to nearest.
// shares: BigInt supplies exact products. bin_repr_word builds the
//   input and endpoint_integer constructs the expected rounded value.
//   Binary::identical checks value, sign and precision.
test "53-bit nearest root checks both neighbours across all input binades" {
  let h = 1UL << 52
  for top in 0..<54 {
    let first = 1UL << top
    let step = if top == 53 { 2UL } else { 1UL }
    let last = (first << 1) - step
    for a in [first, first + step, first + (first >> 1), last] {
      if a > last {
        continue
      }
      let n = BigInt::from_uint64(a) << (104 - 2 * (top / 2))
      let mut lo = h
      let mut hi = h << 1
      while lo + 1UL < hi {
        let mid = (lo + hi) >> 1
        let b = BigInt::from_uint64(mid)
        if b * b <= n {
          lo = mid
        } else {
          hi = mid
        }
      }
      let l = BigInt::from_uint64(lo)
      let midpoint = (l << 1) + 1N
      let up = n << 2 > midpoint * midpoint
      assert_eq(binary_sqrt53_is_nearest(a, lo), !up)
      if l * l != n {
        let m = if hi == h << 1 { h } else { hi }
        assert_eq(binary_sqrt53_is_nearest(a, m), up)
      }
      let odd = if top == 53 { 1 } else { 0 }
      let x = bin_repr_word(false, a >> odd, odd, 53)
      let expected = endpoint_integer(
        BigInt::from_uint64(if up { hi } else { lo }),
        top / 2 - 52,
        53,
      )
      let biased = (top / 2 + 1023).to_int64().reinterpret_as_uint64()
      let bits = (biased << 52) + (lo - h)
      for candidate in [bits, bits + 1UL] {
        if candidate != bits && l * l == n {
          continue
        }
        let root = candidate.reinterpret_as_double()
        for mode in [BinaryRoundingMode::RoundTiesToEven, RoundTiesToAway] {
          let result = binary_sqrt53_finish(a, root, 0, mode)
          assert_true(
            result.identical(expected),
            msg="a=\{a} candidate=\{candidate} expected=\{expected} got=\{result}",
          )
        }
      }
      assert_true(x.sqrt().identical(expected))
      assert_true(x.sqrt_endpoint(53, RoundTiesToAway).identical(expected))
    }
  }
}
