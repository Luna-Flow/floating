///|
/// The addition without the sign flip of the subtraction (the production name
/// carries the flag).
fn binary_pair_add(left : Binary, right : Binary) -> Binary? {
  binary_pair_add_signed(
    left,
    right,
    false,
    precision=max_precision(left, right),
  )
}

///|
/// A precision from 54 to 128, with the large values frequent.
fn fast_pair_precision(random : FastCoeffRandom) -> Int32 {
  match random.below(3) {
    0 => 128
    1 => 54 + random.below(75)
    _ => 100 + random.below(29)
  }
}

///|
// oracle: B
// source: add_ctx general route at the larger operand precision (54 to 128 bits): a different algorithm from the route under test. The general route is itself checked against exact arithmetic on the inputs this test draws from (precisions from 2 to 8192, all five directions, ties, carries between words, borrow, cancellation, far operands, exact quotients, perfect squares) by the tests "add, mul, div and sqrt are rounded once, exactly: rows from exact arithmetic" and "add, mul, div and sqrt without a context: the ties-to-even rows" of arith_rows_check_wbtest.mbt (rows of arith_rows_wbtest.mbt from tools/generate_arith_rows.py: Python fractions and math.isqrt, library-ran: no); the exponent-range edges of binary16, binary32 and binary64 are rows there for add, mul and div.
// shares: both routes call binary_inexact_flags for the flags of an exact result and the Binary constructors (finite_normalized, bin_repr_word) to build the value, which the differential does not check and the table does through the flags and the printed value; the rounding decision is written twice, in the word, pair or limb finish of the fast route and in binary_apply_round_bits behind binary_round_dyadic / binary_round_rational / binary_round_sqrt in the general route, so it is not shared; fast_test_same compares value, precision label, sign and exponent
// primitives: Coeff::add, Coeff::sub_checked, Coeff::mul, Coeff::shift_left, binary_round_dyadic, binary_round_rational, binary_round_sqrt: level A on the same operations and widths in arith_rows_wbtest.mbt and, up to 128 bits, in the TestFloat gate
test "pair add equals the general path" {
  let random = { coeff_state: 0x7F4A7C15D1UL, }
  let mut fast = 0
  for _ in 0..<60000 {
    let around = random.below(300) - 150
    let precision = fast_pair_precision(random)
    let left = fast_coeff_operand(random, around, 128, precision)
    let right = fast_coeff_operand(
      random,
      around +
      random.below(9) -
      4 -
      (if random.below(8) == 0 { random.below(130) } else { 0 }),
      128,
      precision - random.below(3) + 1,
    )
    let general = left.add_ctx(
        right,
        BinaryContext::new(precision=max_precision(left, right)),
      ).0
    match binary_pair_add(left, right) {
      Some(result) => {
        fast += 1
        assert_true(fast_test_same(result, general))
      }
      None => ()
    }
    assert_true(fast_test_same(left.add(right), general))
  }
  assert_true(fast > 30000)
}

///|
// oracle: B
// source: add_ctx general route on a value and its negation with a few low bits changed: a different algorithm from the route under test. The general route is itself checked against exact arithmetic on the inputs this test draws from (precisions from 2 to 8192, all five directions, ties, carries between words, borrow, cancellation, far operands, exact quotients, perfect squares) by the tests "add, mul, div and sqrt are rounded once, exactly: rows from exact arithmetic" and "add, mul, div and sqrt without a context: the ties-to-even rows" of arith_rows_check_wbtest.mbt (rows of arith_rows_wbtest.mbt from tools/generate_arith_rows.py: Python fractions and math.isqrt, library-ran: no); the exponent-range edges of binary16, binary32 and binary64 are rows there for add, mul and div.
// shares: both routes call binary_inexact_flags for the flags of an exact result and the Binary constructors (finite_normalized, bin_repr_word) to build the value, which the differential does not check and the table does through the flags and the printed value; the rounding decision is written twice, in the word, pair or limb finish of the fast route and in binary_apply_round_bits behind binary_round_dyadic / binary_round_rational / binary_round_sqrt in the general route, so it is not shared; fast_test_same compares value, precision label, sign and exponent
// primitives: Coeff::add, Coeff::sub_checked, Coeff::mul, Coeff::shift_left, binary_round_dyadic, binary_round_rational, binary_round_sqrt: level A on the same operations and widths in arith_rows_wbtest.mbt and, up to 128 bits, in the TestFloat gate
test "pair add of near-equal and cancelling values" {
  let random = { coeff_state: 0x1234ABCD99UL, }
  let mut fast = 0
  for _ in 0..<40000 {
    let precision = fast_pair_precision(random)
    let left = fast_coeff_operand(random, 0, 128, precision)
    let delta = Binary::make_coeff(
      fast_coeff_value(random, 1 + random.below(40)),
      left.exponent2() + random.below(20) - 10,
      precision,
      negative=left.is_sign_minus(),
    )
    let right = if random.below(3) == 0 {
      left.neg()
    } else {
      left.neg().add(delta)
    }
    let general = left.add_ctx(
        right,
        BinaryContext::new(precision=max_precision(left, right)),
      ).0
    match binary_pair_add(left, right) {
      Some(result) => {
        fast += 1
        assert_true(fast_test_same(result, general))
      }
      None => ()
    }
    assert_true(fast_test_same(left.add(right), general))
  }
  assert_true(fast > 8000)
}

///|
// oracle: B
// source: add_ctx and mul_ctx general routes at the larger operand precision, all-ones coefficients of 1 to 128 bits at every alignment from 0 to 134: a different algorithm from the route under test. The general route is itself checked against exact arithmetic on the inputs this test draws from (precisions from 2 to 8192, all five directions, ties, carries between words, borrow, cancellation, far operands, exact quotients, perfect squares) by the tests "add, mul, div and sqrt are rounded once, exactly: rows from exact arithmetic" and "add, mul, div and sqrt without a context: the ties-to-even rows" of arith_rows_check_wbtest.mbt (rows of arith_rows_wbtest.mbt from tools/generate_arith_rows.py: Python fractions and math.isqrt, library-ran: no); the exponent-range edges of binary16, binary32 and binary64 are rows there for add, mul and div.
// shares: both routes call binary_inexact_flags for the flags of an exact result and the Binary constructors (finite_normalized, bin_repr_word) to build the value, which the differential does not check and the table does through the flags and the printed value; the rounding decision is written twice, in the word, pair or limb finish of the fast route and in binary_apply_round_bits behind binary_round_dyadic / binary_round_rational / binary_round_sqrt in the general route, so it is not shared; fast_test_same compares value, precision label, sign and exponent
// primitives: Coeff::add, Coeff::sub_checked, Coeff::mul, Coeff::shift_left, binary_round_dyadic, binary_round_rational, binary_round_sqrt: level A on the same operations and widths in arith_rows_wbtest.mbt and, up to 128 bits, in the TestFloat gate
test "pair add and mul at every alignment of all-ones operands" {
  // all-ones coefficients round up to a power of two at the full precision
  let ones = Coeff::one().shift_left(128).sub_checked(Coeff::one()).unwrap()
  let mut adds = 0
  let mut muls = 0
  for width in [1, 2, 63, 64, 65, 100, 127, 128] {
    let coefficient = Coeff::one()
      .shift_left(width)
      .sub_checked(Coeff::one())
      .unwrap()
    for precision in [53, 64, 65, 127, 128] {
      for shift in 0..<135 {
        for negative in [false, true] {
          let left = Binary::make_coeff(coefficient, 0, 128)
          let right = Binary::make_coeff(ones, -shift, 128, negative~)
          let tight = Binary::make_coeff(coefficient, shift, precision)
          for
            pair in [
              (left, right),
              (right, left),
              (left, tight),
              (tight, right),
            ] {
            let (a, b) = pair
            let sum = a.add_ctx(
                b,
                BinaryContext::new(precision=max_precision(a, b)),
              ).0
            match binary_pair_add(a, b) {
              Some(result) => {
                adds += 1
                assert_true(fast_test_same(result, sum))
              }
              None => ()
            }
            let product = a.mul_ctx(
                b,
                BinaryContext::new(precision=max_precision(a, b)),
              ).0
            match binary_pair_mul(a, b) {
              Some(result) => {
                muls += 1
                assert_true(fast_test_same(result, product))
              }
              None => ()
            }
          }
        }
      }
    }
  }
  assert_true(adds > 10000)
  assert_true(muls > 10000)
}

///|
// oracle: B
// source: mul_ctx general route at the larger operand precision: a different algorithm from the route under test. The general route is itself checked against exact arithmetic on the inputs this test draws from (precisions from 2 to 8192, all five directions, ties, carries between words, borrow, cancellation, far operands, exact quotients, perfect squares) by the tests "add, mul, div and sqrt are rounded once, exactly: rows from exact arithmetic" and "add, mul, div and sqrt without a context: the ties-to-even rows" of arith_rows_check_wbtest.mbt (rows of arith_rows_wbtest.mbt from tools/generate_arith_rows.py: Python fractions and math.isqrt, library-ran: no); the exponent-range edges of binary16, binary32 and binary64 are rows there for add, mul and div.
// shares: both routes call binary_inexact_flags for the flags of an exact result and the Binary constructors (finite_normalized, bin_repr_word) to build the value, which the differential does not check and the table does through the flags and the printed value; the rounding decision is written twice, in the word, pair or limb finish of the fast route and in binary_apply_round_bits behind binary_round_dyadic / binary_round_rational / binary_round_sqrt in the general route, so it is not shared; fast_test_same compares value, precision label, sign and exponent
// primitives: Coeff::add, Coeff::sub_checked, Coeff::mul, Coeff::shift_left, binary_round_dyadic, binary_round_rational, binary_round_sqrt: level A on the same operations and widths in arith_rows_wbtest.mbt and, up to 128 bits, in the TestFloat gate
test "pair mul equals the general path" {
  let random = { coeff_state: 0x2545F4914F6CDD1DUL, }
  let mut fast = 0
  for _ in 0..<60000 {
    let precision = fast_pair_precision(random)
    let left = fast_coeff_operand(
      random,
      random.below(400) - 200,
      128,
      precision,
    )
    let right = fast_coeff_operand(
      random,
      random.below(400) - 200,
      128,
      precision - random.below(3) + 1,
    )
    let general = left.mul_ctx(
        right,
        BinaryContext::new(precision=max_precision(left, right)),
      ).0
    match binary_pair_mul(left, right) {
      Some(result) => {
        fast += 1
        assert_true(fast_test_same(result, general))
      }
      None => ()
    }
    assert_true(fast_test_same(left.mul(right), general))
  }
  assert_true(fast > 50000)
}

///|
// oracle: S
// source: the written contract of the pair routes: each case (a zero, a NaN, an infinity, a wide operand, an exact cancellation, far operands, exponents near the implementation limits) is declined (None) by an entry guard of the route; a rule of this library, no value is stated
// shares: Binary::from_int, make_coeff, zero, nan and inf and Coeff::one, shift_left, add and neg build the operands; binary_pair_add and binary_pair_mul are the code under test
test "pair paths decline what they do not cover" {
  let one = Binary::from_int(1, precision=100)
  let wide = Binary::make_coeff(
    Coeff::one().shift_left(150).add(Coeff::one()),
    0,
    200,
  )
  let narrow = Binary::make_coeff(
    Coeff::one().shift_left(100).add(Coeff::one()),
    0,
    128,
  )
  assert_true(binary_pair_add(one, Binary::zero(precision=100)) is None)
  assert_true(binary_pair_add(one, Binary::nan(precision=100)) is None)
  assert_true(binary_pair_mul(one, Binary::inf(precision=100)) is None)
  assert_true(binary_pair_add(wide, one) is None)
  assert_true(binary_pair_mul(wide, one) is None)
  assert_true(binary_pair_add(narrow, narrow.neg()) is None)
  let far = Binary::make_coeff(Coeff::one(), 100000, 100)
  assert_true(binary_pair_add(narrow, far) is None)
  let huge = Binary::make_coeff(
    Coeff::one().shift_left(120).add(Coeff::one()),
    binary_value_e_max - 200,
    128,
  )
  assert_true(binary_pair_mul(huge, huge) is None)
}

///|
// oracle: B
// source: div_ctx general route at the larger operand precision: a different algorithm from the route under test. The general route is itself checked against exact arithmetic on the inputs this test draws from (precisions from 2 to 8192, all five directions, ties, carries between words, borrow, cancellation, far operands, exact quotients, perfect squares) by the tests "add, mul, div and sqrt are rounded once, exactly: rows from exact arithmetic" and "add, mul, div and sqrt without a context: the ties-to-even rows" of arith_rows_check_wbtest.mbt (rows of arith_rows_wbtest.mbt from tools/generate_arith_rows.py: Python fractions and math.isqrt, library-ran: no); the exponent-range edges of binary16, binary32 and binary64 are rows there for add, mul and div.
// shares: both routes call binary_inexact_flags for the flags of an exact result and the Binary constructors (finite_normalized, bin_repr_word) to build the value, which the differential does not check and the table does through the flags and the printed value; the rounding decision is written twice, in the word, pair or limb finish of the fast route and in binary_apply_round_bits behind binary_round_dyadic / binary_round_rational / binary_round_sqrt in the general route, so it is not shared; fast_test_same compares value, precision label, sign and exponent
// primitives: Coeff::add, Coeff::sub_checked, Coeff::mul, Coeff::shift_left, binary_round_dyadic, binary_round_rational, binary_round_sqrt: level A on the same operations and widths in arith_rows_wbtest.mbt and, up to 128 bits, in the TestFloat gate
test "pair div equals the general path" {
  let random = { coeff_state: 0x5EED0D1FUL, }
  let mut fast = 0
  for _ in 0..<400000 {
    let around = random.below(300) - 150
    let precision = fast_pair_precision(random)
    let left = fast_coeff_operand(random, around, 128, precision)
    let right = fast_coeff_operand(
      random,
      around + random.below(9) - 4,
      128,
      precision - random.below(3) + 1,
    )
    let general = left.div_ctx(
        right,
        BinaryContext::new(precision=max_precision(left, right)),
      ).0
    match binary_pair_div(left, right) {
      Some(result) => {
        fast += 1
        assert_true(fast_test_same(result, general))
      }
      None => ()
    }
    assert_true(fast_test_same(left.div(right), general))
  }
  assert_true(fast > 300000)
}

///|
// oracle: B
// source: div_ctx general route on exact quotients, all ones, tiny divisors and quotient estimates at the top digit: a different algorithm from the route under test. The general route is itself checked against exact arithmetic on the inputs this test draws from (precisions from 2 to 8192, all five directions, ties, carries between words, borrow, cancellation, far operands, exact quotients, perfect squares) by the tests "add, mul, div and sqrt are rounded once, exactly: rows from exact arithmetic" and "add, mul, div and sqrt without a context: the ties-to-even rows" of arith_rows_check_wbtest.mbt (rows of arith_rows_wbtest.mbt from tools/generate_arith_rows.py: Python fractions and math.isqrt, library-ran: no); the exponent-range edges of binary16, binary32 and binary64 are rows there for add, mul and div.
// shares: both routes call binary_inexact_flags for the flags of an exact result and the Binary constructors (finite_normalized, bin_repr_word) to build the value, which the differential does not check and the table does through the flags and the printed value; the rounding decision is written twice, in the word, pair or limb finish of the fast route and in binary_apply_round_bits behind binary_round_dyadic / binary_round_rational / binary_round_sqrt in the general route, so it is not shared; fast_test_same compares value, precision label, sign and exponent
// primitives: Coeff::add, Coeff::sub_checked, Coeff::mul, Coeff::shift_left, binary_round_dyadic, binary_round_rational, binary_round_sqrt: level A on the same operations and widths in arith_rows_wbtest.mbt and, up to 128 bits, in the TestFloat gate
test "pair div at boundary operands: exact quotients, all ones, tiny divisors, estimates at the top digit" {
  let ones = Coeff::one().shift_left(128).sub_checked(Coeff::one()).unwrap()
  let mut done = 0
  let divisor_values = [
    Coeff::one(),
    Coeff::from_uint64(3UL),
    Coeff::from_uint64(0xffff_ffff_ffff_ffffUL),
    Coeff::one().shift_left(64).add(Coeff::one()),
    Coeff::one().shift_left(127).add(Coeff::one()),
    Coeff::one()
    .shift_left(127)
    .add(Coeff::from_uint64(0xffff_ffff_ffff_ffffUL)),
    ones,
    ones.sub_checked(Coeff::from_uint64(2UL)).unwrap(),
  ]
  for precision in [54, 61, 64, 65, 100, 127, 128] {
    for divisor in divisor_values {
      let dividends = [
        Coeff::one(),
        Coeff::from_uint64(0xffff_ffff_ffff_ffffUL),
        Coeff::one().shift_left(127).add(Coeff::one()),
        ones,
        divisor,
        divisor.add(Coeff::from_uint64(2UL)),
      ]
      for multiplier in [3UL, 0xffff_ffff_ffff_fffbUL] {
        let product = divisor.mul(Coeff::from_uint64(multiplier))
        if product.bit_length() <= 128 {
          dividends.push(product)
          dividends.push(product.add(Coeff::from_uint64(2UL)))
        }
      }
      for dividend in dividends {
        for exponent in [-70, -1, 0, 5, 131] {
          for negative in [false, true] {
            let left = Binary::make_coeff(
              dividend,
              exponent,
              precision,
              negative~,
            )
            let right = Binary::make_coeff(divisor, 3, precision)
            if left.is_zero() || right.is_zero() {
              continue
            }
            let general = left.div_ctx(
                right,
                BinaryContext::new(precision=max_precision(left, right)),
              ).0
            match binary_pair_div(left, right) {
              Some(result) => {
                done += 1
                assert_true(fast_test_same(result, general))
              }
              None => ()
            }
            assert_true(fast_test_same(left.div(right), general))
          }
        }
      }
    }
  }
  assert_true(done > 3000)
}

///|
/// `binary_pair_add` as it was before the two-word alignment (six calls of
/// `binary_pair_shl_word`), kept as the reference of the tests.
fn binary_pair_add_reference(left : Binary, right : Binary) -> Binary? {
  let precision = Int32::max(left.precision_(), right.precision_())
  guard precision <= binary_pair_precision_limit else { return None }
  guard binary_pair_is_words(left) && binary_pair_is_words(right) else {
    return None
  }
  let left_high = binary_pair_high_of(left)
  let left_low = binary_pair_low_of(left)
  let right_high = binary_pair_high_of(right)
  let right_low = binary_pair_low_of(right)
  let left_exponent = left.exponent2_()
  let right_exponent = right.exponent2_()
  guard left_exponent <= binary_fast_exponent_limit &&
    left_exponent >= -binary_fast_exponent_limit &&
    right_exponent <= binary_fast_exponent_limit &&
    right_exponent >= -binary_fast_exponent_limit else {
    return None
  }
  let left_bits = if left_high != 0UL {
    64 + binary_fast_bits(left_high)
  } else {
    binary_fast_bits(left_low)
  }
  let right_bits = if right_high != 0UL {
    64 + binary_fast_bits(right_high)
  } else {
    binary_fast_bits(right_low)
  }
  let gap = (left_exponent + left_bits - right_exponent - right_bits).to_int64()
  let far = (precision + 3).to_int64()
  guard gap <= far && gap >= -far else { return None }
  let target = Int32::min(left_exponent, right_exponent)
  let left_shift = left_exponent - target
  let right_shift = right_exponent - target
  // both aligned operands fit 191 bits, so the sum fits three words
  guard left_bits + left_shift <= 191 && right_bits + right_shift <= 191 else {
    return None
  }
  let left2 = binary_pair_shl_word(left_high, left_low, left_shift, 2)
  let left1 = binary_pair_shl_word(left_high, left_low, left_shift, 1)
  let left0 = binary_pair_shl_word(left_high, left_low, left_shift, 0)
  let right2 = binary_pair_shl_word(right_high, right_low, right_shift, 2)
  let right1 = binary_pair_shl_word(right_high, right_low, right_shift, 1)
  let right0 = binary_pair_shl_word(right_high, right_low, right_shift, 0)
  if left.negative() == right.negative() {
    let word0 = left0 + right0
    let carry0 = if word0 < left0 { 1UL } else { 0UL }
    let partial1 = left1 + right1
    let carry1a = if partial1 < left1 { 1UL } else { 0UL }
    let word1 = partial1 + carry0
    let carry1b = if word1 < partial1 { 1UL } else { 0UL }
    let word2 = left2 + right2 + carry1a + carry1b
    Some(
      binary_pair_round_with(
        left.negative(),
        0UL,
        word2,
        word1,
        word0,
        target,
        precision,
        RoundTiesToEven,
      ),
    )
  } else {
    let left_larger = left2 > right2 ||
      (
        left2 == right2 &&
        (left1 > right1 || (left1 == right1 && left0 > right0))
      )
    if left2 == right2 && left1 == right1 && left0 == right0 {
      return None
    }
    if left_larger {
      let word0 = left0 - right0
      let borrow0 = if left0 < right0 { 1UL } else { 0UL }
      let partial1 = left1 - right1
      let borrow1a = if left1 < right1 { 1UL } else { 0UL }
      let word1 = partial1 - borrow0
      let borrow1b = if partial1 < borrow0 { 1UL } else { 0UL }
      let word2 = left2 - right2 - borrow1a - borrow1b
      Some(
        binary_pair_round_with(
          left.negative(),
          0UL,
          word2,
          word1,
          word0,
          target,
          precision,
          RoundTiesToEven,
        ),
      )
    } else {
      let word0 = right0 - left0
      let borrow0 = if right0 < left0 { 1UL } else { 0UL }
      let partial1 = right1 - left1
      let borrow1a = if right1 < left1 { 1UL } else { 0UL }
      let word1 = partial1 - borrow0
      let borrow1b = if partial1 < borrow0 { 1UL } else { 0UL }
      let word2 = right2 - left2 - borrow1a - borrow1b
      Some(
        binary_pair_round_with(
          right.negative(),
          0UL,
          word2,
          word1,
          word0,
          target,
          precision,
          RoundTiesToEven,
        ),
      )
    }
  }
}

///|
// oracle: B, E
// source: add_ctx_general (B) bypasses the word and pair routes.
// The previous pair kernel (E) additionally declined a top-bit gap
// greater than p + 3. Check every newly admitted case against the
// general sum, its gap, and the width at the common exponent.
// shares: Coeff arithmetic and binary_round_dyadic; the reference shares the word helpers of the production pair add (binary_pair_shl_word is not used by the new code)
// primitives: Coeff::add, binary_round_dyadic: level A on add at these widths in arith_rows_wbtest.mbt
// underneath: the previous pair add equals the general route in the same test (B); both are checked against exact arithmetic on the same widths by arith_rows_wbtest.mbt (A)
test "pair add with the two-word alignment equals the previous pair add and the general path" {
  let random = { coeff_state: 0x2D1F00DUL, }
  let mut compared = 0
  let mut added = 0
  for _ in 0..<400000 {
    let around = random.below(300) - 150
    let precision = fast_pair_precision(random)
    // exponent differences below 64 (the new branch), at 64 and above
    let spread = match random.below(5) {
      0 => 0
      1 => random.below(20)
      2 => random.below(64)
      3 => 60 + random.below(10)
      _ => random.below(130)
    }
    let left = fast_coeff_operand(random, around, 128, precision)
    let right = fast_coeff_operand(
      random,
      around + (if random.below(2) == 0 { spread } else { -spread }),
      128,
      precision - random.below(3) + 1,
    )
    let general = left.add_ctx_general(
        right,
        BinaryContext::new(precision=max_precision(left, right)),
      ).0
    let reference = binary_pair_add_reference(left, right)
    let actual = binary_pair_add(left, right)
    match (reference, actual) {
      (Some(old), Some(new)) => {
        compared += 1
        assert_true(fast_test_same(new, old))
        assert_true(fast_test_same(new, general))
      }
      (None, Some(new)) => {
        added += 1
        let p = max_precision(left, right)
        let bottom = Int32::min(left.exponent2_(), right.exponent2_())
        let top = Int32::max(left.exact_top(), right.exact_top())
        assert_true((left.exact_top() - right.exact_top()).abs() > p + 3)
        assert_true(top - bottom + 1 <= 191)
        assert_true(fast_test_same(new, general))
      }
      (None, None) => ()
      (Some(_), None) => abort("pair add lost a previously covered case")
    }
    let subtracted = left.sub(right)
    let general_sub = left.add_ctx_general(
        right.neg(),
        BinaryContext::new(precision=max_precision(left, right)),
      ).0
    assert_true(fast_test_same(subtracted, general_sub))
  }
  assert_true(compared > 200000)
  assert_true(added > 0)
}

///|
/// `sub` reads the sign of the right operand flipped instead of negating it
/// first: for every width (one word, two words, wider) it equals `add` of the
/// negated operand and the general path, also at cancellation and zero sums.
// oracle: B
// source: add_ctx of the negated operand at the same context (the general route), for one word, two words and wider operands, at cancellation and for zero sums: a different algorithm from the route under test. The general route is itself checked against exact arithmetic on the inputs this test draws from (precisions from 2 to 8192, all five directions, ties, carries between words, borrow, cancellation, far operands, exact quotients, perfect squares) by the tests "add, mul, div and sqrt are rounded once, exactly: rows from exact arithmetic" and "add, mul, div and sqrt without a context: the ties-to-even rows" of arith_rows_check_wbtest.mbt (rows of arith_rows_wbtest.mbt from tools/generate_arith_rows.py: Python fractions and math.isqrt, library-ran: no); the exponent-range edges of binary16, binary32 and binary64 are rows there for add, mul and div.
// shares: both routes call binary_inexact_flags for the flags of an exact result and the Binary constructors (finite_normalized, bin_repr_word) to build the value, which the differential does not check and the table does through the flags and the printed value; the rounding decision is written twice, in the word, pair or limb finish of the fast route and in binary_apply_round_bits behind binary_round_dyadic / binary_round_rational / binary_round_sqrt in the general route, so it is not shared; fast_test_same compares value, precision label, sign and exponent
// primitives: Coeff::add, Coeff::sub_checked, Coeff::mul, Coeff::shift_left, binary_round_dyadic, binary_round_rational, binary_round_sqrt: level A on the same operations and widths in arith_rows_wbtest.mbt and, up to 128 bits, in the TestFloat gate
test "sub without a negated operand equals add of the negation and the general path" {
  let random = { coeff_state: 0x5B0B5B0BUL, }
  for _ in 0..<300000 {
    let around = random.below(200) - 100
    let precision = match random.below(4) {
      0 => 20 + random.below(40)
      1 => 54 + random.below(75)
      2 => 100 + random.below(150)
      _ => 200 + random.below(400)
    }
    let spread = random.below(40) -
      20 -
      (if random.below(8) == 0 { random.below(140) } else { 0 })
    let left = fast_coeff_operand(random, around, 640, precision)
    let right = if random.below(10) == 0 {
      left
    } else {
      fast_coeff_operand(
        random,
        around + spread,
        640,
        precision - random.below(3) + 1,
      )
    }
    let context = BinaryContext::new(precision=max_precision(left, right))
    let expected = left.add_ctx(right.neg(), context).0
    assert_true(fast_test_same(left.sub(right), expected))
    assert_true(fast_test_same(left.add(right.neg()), expected))
  }
}

///|
/// Read a positive integer magnitude at exponent zero. Divide by one
/// output ulp and decide from the remainder, independently of bit windows.
fn pair_check_integer_rounding(
  n : BigInt,
  p : Int32,
  negative : Bool,
  mode : BinaryRoundingMode,
  direct : Binary,
  tracked : (Binary, BinaryFlags),
) -> Unit raise {
  let unit = 1N << Int32::max(0, n.bit_length() - p)
  let q = n / unit
  let r = n % unit
  let up = match mode {
    RoundTiesToEven => 2N * r > unit || (2N * r == unit && q % 2N == 1N)
    RoundTiesToAway => 2N * r >= unit
    RoundTowardZero => false
    RoundTowardPositive => !negative && r != 0N
    RoundTowardNegative => negative && r != 0N
  }
  let expected = (if up { q + 1N } else { q }) * unit
  let (value, flags) = tracked
  assert_true(direct.identical(value))
  assert_true(value.classify() == FpClass::Finite)
  assert_eq(value.precision(), p)
  assert_eq(value.is_sign_minus(), negative)
  assert_true(value.exponent2() >= 0 && value.exponent2() <= 256)
  let coefficient = series_big(value.coefficient_())
  assert_true(coefficient % 2N == 1N)
  assert_true(coefficient << value.exponent2() == expected)
  assert_eq(flags.inexact(), r != 0N)
  assert_false(flags.overflow() || flags.underflow() || flags.not_computed())
  assert_false(flags.division_by_zero() || flags.invalid_operation())
}

///|
// oracle: B
// source: products (2^127+1)(2^(65+j)+1) have 193+j bits for
//   j = 0..62. The square of 2^128-1 has 256. These products put
//   the round bit at every position of the second word at p=128.
// shares: sites_coeff constructs the input. pair_check_integer_rounding
//   reads the direct and tracked values, the signs and all flags.
// primitives: independent core BigInt multiplication and divmod.
test "pair multiplication at every guard position in the second word" {
  let max_word = (1N << 128) - 1N
  for j in 0..<64 {
    let x = if j == 63 { max_word } else { (1N << 127) + 1N }
    let y = if j == 63 { max_word } else { (1N << (65 + j)) + 1N }
    let product = x * y
    assert_eq(product.bit_length(), 193 + j)
    let right = Binary::make_coeff(sites_coeff(y), 0, 128)
    let value = Binary::make_coeff(sites_coeff(x), 0, 128)
    for negative in [false, true] {
      let left = if negative { value.neg() } else { value }
      for p in [65, 113, 127, 128] {
        for mode in finish_test_modes {
          let direct : Binary? = binary_pair_mul_with(left, right, p, mode)
          let ctx = BinaryContext::new(precision=p, rounding=mode)
          pair_check_integer_rounding(
            product,
            p,
            negative,
            mode,
            direct.unwrap(),
            left.mul_ctx(right, ctx),
          )
        }
      }
    }
  }
}

///|
// oracle: B
// source: core BigInt product and integer divmod rounding. With B=2^64,
//   squaring 2B-1 carries twice out of word 1. Squaring B^2-2B-1
//   carries twice out of word 2. Both carries must reach the next word.
// shares: sites_coeff builds exact inputs. series_big reads the coefficient.
// primitives: core BigInt multiply, division and remainder are independent
//   of the pair kernel. finish_test_modes enumerates the five directions.
test "pair products propagate both carries of the middle columns" {
  let b = 1N << 64
  let factors = [
    1N,
    b - 1N,
    b + 1N,
    2N * b - 1N,
    b * b - 2N * b - 1N,
    b * b - 1N,
  ]
  for x in factors {
    for y in factors {
      let right = Binary::make_coeff(sites_coeff(y), 0, 128)
      for negative in [false, true] {
        let left = Binary::make_coeff(sites_coeff(x), 0, 128, negative~)
        for p in [1, 53, 64, 65, 113, 127, 128] {
          for mode in finish_test_modes {
            let direct : Binary? = binary_pair_mul_with(left, right, p, mode)
            let ctx = BinaryContext::new(precision=p, rounding=mode)
            let tracked = left.mul_ctx(right, ctx)
            pair_check_integer_rounding(
              x * y,
              p,
              negative,
              mode,
              direct.unwrap(),
              tracked,
            )
            if p == 128 && mode == RoundTiesToEven {
              assert_true(left.mul(right).identical(tracked.0))
            }
          }
        }
      }
    }
  }
}

///|
// oracle: B
// source: construct a retained integer and an exact, below-half,
//   halfway or above-half tail. Core BigInt division recovers the
//   neighbours even at the last bit of a word or the 256-bit limit.
// shares: series_big reads the coefficient. finish_test_modes lists modes.
// primitives: core BigInt multiplication, division and remainder.
test "pair rounding on both sides of every whole-word shift" {
  for shift in [63, 64, 65, 127, 128, 129, 191, 192, 193, 254, 255] {
    let p = Int32::min(128, 256 - shift)
    let half = 1N << (shift - 1)
    let ones = (1N << p) - 1N
    for kept in [ones, 1N << (p - 1)] {
      for tail in [0N, half - 1N, half, half + 1N] {
        let n = (kept << shift) + tail
        let w = FixedArray::makei(4, i => {
          ((n >> (64 * i)) % (1N << 64)).to_uint64()
        })
        for negative in [false, true] {
          for mode in finish_test_modes {
            let plain : Binary = binary_pair_round_with(
              negative,
              w[3],
              w[2],
              w[1],
              w[0],
              0,
              p,
              mode,
            )
            let tracked : (Binary, BinaryFlags) = binary_pair_round_with(
              negative,
              w[3],
              w[2],
              w[1],
              w[0],
              0,
              p,
              mode,
            )
            pair_check_integer_rounding(n, p, negative, mode, plain, tracked)
          }
        }
      }
    }
  }
}

///|
/// Compare on the target ulp grid, using integer squares of the rounded
/// value and both adjacent midpoints. The grid includes the upper binade.
fn check_pair_root_grid(input : Binary, p : Int32) -> Unit raise {
  let a = (BigInt::from_uint64(input.pair_high()) << 64) +
    BigInt::from_uint64(input.pair_low())
  let e = ((a.bit_length() - 1 + input.exponent2()) >> 1) - p + 1
  let shift = input.exponent2() - 2 * e
  let num = a << Int32::max(0, shift)
  let den = 1N << Int32::max(0, -shift)
  for mode in cc_modes {
    let ctx = BinaryContext::new(precision=p, rounding=mode)
    let (result, flags) = input.sqrt_ctx(ctx)
    assert_true(
      result.is_pair() && !result.negative() && result.precision_() == p,
    )
    let placed = result.exponent2() - e
    assert_true(placed >= 0 && placed <= p)
    let q = (
        (BigInt::from_uint64(result.pair_high()) << 64) +
        BigInt::from_uint64(result.pair_low())
      ) <<
      placed
    assert_true(q >= 1N << (p - 1) && q <= 1N << p)
    let sq = q * q * den
    match mode {
      RoundTowardNegative | RoundTowardZero =>
        assert_true(sq <= num && (q + 1N) * (q + 1N) * den > num)
      RoundTowardPositive =>
        assert_true(sq >= num && (q - 1N) * (q - 1N) * den < num)
      RoundTiesToAway | RoundTiesToEven => {
        let down = 2N * q - 1N
        let up = 2N * q + 1N
        let l = down * down * den
        let u = up * up * den
        let value = 4N * num
        let odd = (q & 1N) == 1N
        assert_true(l <= value && value <= u)
        if mode == RoundTiesToEven && odd {
          assert_true(l < value && value < u)
        }
        if mode == RoundTiesToAway {
          assert_true(value < u)
        }
      }
    }
    let expected_flags = if sq == num {
      BinaryFlags::new()
    } else {
      BinaryFlags::from_bits(binary_flag_inexact)
    }
    assert_true(flags == expected_flags)
    if p == input.precision_() && mode == RoundTiesToEven {
      assert_true(fast_test_same(input.sqrt(), result))
    }
  }
}

///|
// oracle: A
// source: exact integer inequalities for the bounding squares and the squares of both adjacent midpoints on the target grid, using core BigInt. Exactness is equality of squares.
// shares: Binary::make_coeff and fast_coeff_value generate inputs. The word accessors read the stored inputs and results. cc_modes lists the modes. The flags constructor encodes the expected inexact bit.
test "two-word roots obey the exact directed and midpoint inequalities" {
  let rng = { coeff_state: 0x94db4a15b71e229fUL, }
  for bits in [1, 2, 31, 53, 61, 63, 64, 65, 66, 98, 126, 127, 128] {
    for e in [-81, -2, 1, 40] {
      let last = Coeff::one()
        .shift_left(bits)
        .sub_checked(Coeff::one())
        .unwrap()
      for a in [last, fast_coeff_value(rng, bits)] {
        let x = Binary::make_coeff(a, e, 128)
        for p in [2, 32, 60, 61, 64, 65, 89, 113, 127, 128] {
          check_pair_root_grid(x, p)
        }
      }
    }
  }
  for _ in 0..<640 {
    let p = 61 + rng.below(68)
    let b = fast_coeff_value(rng, p)
    check_pair_root_grid(Binary::make_coeff(b, rng.below(301) - 150, p), p)
  }
}

///|
// oracle: B
// source: exact rational division on a p-bit grid using core BigInt. The
//   normalized numerator and denominator each have 128 bits. Neighbours
//   of B²/2 and B² exercise leading equality and saturated trial digits.
// shares: series_big reads the result. finish_test_modes lists directions.
// primitives: core BigInt shifts, quotient, remainder and comparison.
test "pair division corrects saturated trial digits and rounds the last bit" {
  let b = 1N << 64
  let top = b * b
  let middle = top >> 1
  let operands = [
    middle,
    middle + 1N,
    middle + b - 1N,
    middle + b + 1N,
    top - b - 1N,
    top - b,
    top - 3N,
    top - 1N,
  ]
  for x in operands {
    for y in operands {
      let right = Binary::make_coeff(sites_coeff(y), 0, 128)
      for negative in [false, true] {
        let left = Binary::make_coeff(sites_coeff(x), 0, 128, negative~)
        for p in [1, 53, 64, 65, 113, 127, 128] {
          let shift = if x < y { p } else { p - 1 }
          let q = (x << shift) / y
          let r = (x << shift) % y
          for mode in finish_test_modes {
            let round_up = match mode {
              RoundTiesToEven => 2N * r > y || (2N * r == y && q % 2N == 1N)
              RoundTiesToAway => 2N * r >= y
              RoundTowardZero => false
              RoundTowardPositive => !negative && r != 0N
              RoundTowardNegative => negative && r != 0N
            }
            let expected = if round_up { q + 1N } else { q }
            let direct : Binary? = binary_pair_div_with(left, right, p, mode)
            let ctx = BinaryContext::new(precision=p, rounding=mode)
            let (value, flags) = left.div_ctx(right, ctx)
            assert_true(direct.unwrap().identical(value))
            assert_eq(value.is_sign_minus(), negative)
            assert_eq(value.precision(), p)
            let offset = value.exponent2() + shift
            assert_true(offset >= 0 && offset <= p)
            assert_true(series_big(value.coefficient_()) << offset == expected)
            assert_eq(flags.inexact(), r != 0N)
            assert_false(
              flags.overflow() || flags.underflow() || flags.not_computed(),
            )
            assert_false(flags.division_by_zero() || flags.invalid_operation())
          }
        }
      }
    }
  }
}

///|
// oracle: A
// source: With B=2^64 and x=9B+3, the two offsets 1 and B^2-1
// leave the middle word at 9 when added or subtracted. The latter
// propagates the low carry or borrow through the entire middle word.
// The sums and differences are exact at 128 bits since each is even.
// A raw second operand B tests subtraction with an empty low word.
// shares: endpoint_integer constructs exact dyadics and Binary::identical
// checks the representation. The raw pair bypasses normalization.
test "pair carry and borrow when the middle word returns to its input" {
  let b = 1N << 64
  let x = endpoint_integer(9N * b + 3N, 0, 128)
  for t in [1N, b * b - 1N] {
    let y = endpoint_integer(t, 0, 128)
    let sum = endpoint_integer(9N * b + 3N + t, 0, 128)
    let diff = if t == 1N {
      endpoint_integer(9N * b + 2N, 0, 128)
    } else {
      endpoint_integer(b * b - 9N * b - 4N, 0, 128).neg()
    }
    for mode in cc_modes {
      for sub in [false, true] {
        let expected = if sub { diff } else { sum }
        let result : (Binary, BinaryFlags)? = binary_pair_add_signed_with(
          x, y, sub, 128, mode,
        )
        let (got, flags) = result.unwrap()
        assert_true(got.identical(expected))
        assert_false(flags.inexact())
      }
    }
  }
  let raw = Binary(
    @binary_kernel.BinRepr::Fin128(
      negative=false,
      high=1UL,
      low=0UL,
      exponent2=0,
      precision=128,
    ),
  )
  let expected = endpoint_integer(8N * b + 3N, 0, 128)
  assert_true(x.sub(raw).identical(expected))
}
