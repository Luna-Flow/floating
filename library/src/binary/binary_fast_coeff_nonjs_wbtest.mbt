///|
/// The addition without the sign flip of the subtraction (the production name
/// carries the flag).
fn binary_coeff_fast_add(left : Binary, right : Binary) -> Binary? {
  binary_coeff_fast_add_signed(left, right, false)
}

///|
struct FastCoeffRandom {
  mut coeff_state : UInt64
}

///|
fn FastCoeffRandom::next(self : FastCoeffRandom) -> UInt64 {
  self.coeff_state = self.coeff_state * 6364136223846793005UL +
    1442695040888963407UL
  self.coeff_state >> 11
}

///|
fn FastCoeffRandom::below(self : FastCoeffRandom, limit : Int32) -> Int32 {
  (self.next() % limit.to_uint64()).to_int()
}

///|
/// A coefficient of exactly `width` bits (`width >= 1`): random, sparse (the
/// top bit with a few set bits), or all ones, so ties, carries, cancellation
/// and exact results occur.
fn fast_coeff_value(random : FastCoeffRandom, width : Int32) -> Coeff {
  if width == 1 {
    return Coeff::one()
  }
  let top = Coeff::one().shift_left(width - 1)
  let mut body = Coeff::zero()
  match random.below(5) {
    0 =>
      for _ in 0..<random.below(3) {
        body = body.add(Coeff::one().shift_left(random.below(width - 1)))
      }
    1 => body = top.sub_checked(Coeff::one()).unwrap()
    _ =>
      for _ in 0..<(width / 64 + 1) {
        body = body
          .shift_left(64)
          .add(
            Coeff::from_uint64(
              (random.next() << 13) | (random.next() & 0x1fffUL),
            ),
          )
      }
  }
  // keep the low `width - 1` bits of `body`, then set the top bit
  let excess = body.bit_length() - (width - 1)
  let kept = if excess > 0 {
    body.shift_right(excess).add(Coeff::zero())
  } else {
    body
  }
  top.add(kept)
}

///|
fn fast_coeff_operand(
  random : FastCoeffRandom,
  around : Int32,
  max_width : Int32,
  precision : Int32,
) -> Binary {
  let width = match random.below(4) {
    0 => 1 + random.below(Int32::min(8, max_width))
    1 => 1 + random.below(Int32::min(precision + 4, max_width))
    _ => 1 + random.below(max_width)
  }
  let exponent = around + random.below(9) - 4
  let negative = random.below(2) == 0
  Binary::make_coeff(
    fast_coeff_value(random, width),
    exponent,
    precision,
    negative~,
  )
}

///|
fn fast_coeff_precision(random : FastCoeffRandom) -> Int32 {
  match random.below(4) {
    0 => 53 + random.below(80)
    1 => 2 + random.below(300)
    2 => 100 + random.below(40)
    _ => 400 + random.below(200)
  }
}

///|
// oracle: B
// source: add_ctx general route at the larger operand precision, random operands of up to 700 bits: a different algorithm from the route under test. The general route is itself checked against exact arithmetic on the inputs this test draws from (precisions from 2 to 8192, all five directions, ties, carries between words, borrow, cancellation, far operands, exact quotients, perfect squares) by the tests "add, mul, div and sqrt are rounded once, exactly: rows from exact arithmetic" and "add, mul, div and sqrt without a context: the ties-to-even rows" of arith_rows_check_wbtest.mbt (rows of arith_rows_wbtest.mbt from tools/generate_arith_rows.py: Python fractions and math.isqrt, library-ran: no); the exponent-range edges of binary16, binary32 and binary64 are rows there for add, mul and div.
// shares: both routes call binary_inexact_flags for the flags of an exact result and the Binary constructors (finite_normalized, bin_repr_word) to build the value, which the differential does not check and the table does through the flags and the printed value; the rounding decision is written twice, in the word, pair or limb finish of the fast route and in binary_apply_round_bits behind binary_round_dyadic / binary_round_rational / binary_round_sqrt in the general route, so it is not shared; fast_test_same compares value, precision label, sign and exponent
// primitives: Coeff::add, Coeff::sub_checked, Coeff::mul, Coeff::shift_left, binary_round_dyadic, binary_round_rational, binary_round_sqrt: level A on the same operations and widths in arith_rows_wbtest.mbt and, up to 128 bits, in the TestFloat gate
test "coefficient add equals the general path" {
  let random = { coeff_state: 0x5DEECE66D1UL, }
  let mut fast = 0
  for _ in 0..<30000 {
    let around = random.below(400) - 200
    let precision = fast_coeff_precision(random)
    let left = fast_coeff_operand(random, around, 700, precision)
    let right = fast_coeff_operand(
      random,
      around + random.below(9) - 4,
      700,
      precision - random.below(3) + 1,
    )
    let general = left.add_ctx(
        right,
        BinaryContext::new(precision=max_precision(left, right)),
      ).0
    match binary_coeff_fast_add(left, right) {
      Some(result) => {
        fast += 1
        assert_true(fast_test_same(result, general))
      }
      None => ()
    }
    assert_true(fast_test_same(left.add(right), general))
  }
  assert_true(fast > 15000)
}

///|
// oracle: B
// source: add_ctx general route at 1000 to 2000 bits, operands up to 3200 bits: a different algorithm from the route under test. The general route is itself checked against exact arithmetic on the inputs this test draws from (precisions from 2 to 8192, all five directions, ties, carries between words, borrow, cancellation, far operands, exact quotients, perfect squares) by the tests "add, mul, div and sqrt are rounded once, exactly: rows from exact arithmetic" and "add, mul, div and sqrt without a context: the ties-to-even rows" of arith_rows_check_wbtest.mbt (rows of arith_rows_wbtest.mbt from tools/generate_arith_rows.py: Python fractions and math.isqrt, library-ran: no); the exponent-range edges of binary16, binary32 and binary64 are rows there for add, mul and div.
// shares: both routes call binary_inexact_flags for the flags of an exact result and the Binary constructors (finite_normalized, bin_repr_word) to build the value, which the differential does not check and the table does through the flags and the printed value; the rounding decision is written twice, in the word, pair or limb finish of the fast route and in binary_apply_round_bits behind binary_round_dyadic / binary_round_rational / binary_round_sqrt in the general route, so it is not shared; fast_test_same compares value, precision label, sign and exponent
// primitives: Coeff::add, Coeff::sub_checked, Coeff::mul, Coeff::shift_left, binary_round_dyadic, binary_round_rational, binary_round_sqrt: level A on the same operations and widths in arith_rows_wbtest.mbt and, up to 128 bits, in the TestFloat gate
test "coefficient add of very wide operands equals the general path" {
  let random = { coeff_state: 0x7777AAAA11UL, }
  let mut fast = 0
  for _ in 0..<1500 {
    let around = random.below(400) - 200
    let precision = 1000 + random.below(1000)
    let left = fast_coeff_operand(random, around, 3200, precision)
    let right = fast_coeff_operand(
      random,
      around + random.below(9) - 4,
      3200,
      precision,
    )
    let general = left.add_ctx(
        right,
        BinaryContext::new(precision=max_precision(left, right)),
      ).0
    match binary_coeff_fast_add(left, right) {
      Some(result) => {
        fast += 1
        assert_true(fast_test_same(result, general))
      }
      None => ()
    }
  }
  assert_true(fast > 600)
}

///|
// oracle: B
// source: add_ctx general route on a value and its negation with a few low bits changed: a different algorithm from the route under test. The general route is itself checked against exact arithmetic on the inputs this test draws from (precisions from 2 to 8192, all five directions, ties, carries between words, borrow, cancellation, far operands, exact quotients, perfect squares) by the tests "add, mul, div and sqrt are rounded once, exactly: rows from exact arithmetic" and "add, mul, div and sqrt without a context: the ties-to-even rows" of arith_rows_check_wbtest.mbt (rows of arith_rows_wbtest.mbt from tools/generate_arith_rows.py: Python fractions and math.isqrt, library-ran: no); the exponent-range edges of binary16, binary32 and binary64 are rows there for add, mul and div.
// shares: both routes call binary_inexact_flags for the flags of an exact result and the Binary constructors (finite_normalized, bin_repr_word) to build the value, which the differential does not check and the table does through the flags and the printed value; the rounding decision is written twice, in the word, pair or limb finish of the fast route and in binary_apply_round_bits behind binary_round_dyadic / binary_round_rational / binary_round_sqrt in the general route, so it is not shared; fast_test_same compares value, precision label, sign and exponent
// primitives: Coeff::add, Coeff::sub_checked, Coeff::mul, Coeff::shift_left, binary_round_dyadic, binary_round_rational, binary_round_sqrt: level A on the same operations and widths in arith_rows_wbtest.mbt and, up to 128 bits, in the TestFloat gate
test "coefficient add of near-equal and cancelling values" {
  let random = { coeff_state: 0x1234ABCDUL, }
  let mut fast = 0
  for _ in 0..<20000 {
    let precision = fast_coeff_precision(random)
    let left = fast_coeff_operand(random, 0, 300, precision)
    // the negated value with a few low bits changed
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
    match binary_coeff_fast_add(left, right) {
      Some(result) => {
        fast += 1
        assert_true(fast_test_same(result, general))
      }
      None => ()
    }
    assert_true(fast_test_same(left.add(right), general))
  }
  assert_true(fast > 5000)
}

///|
// oracle: B
// source: mul_ctx general route at the larger operand precision, operands of up to 700 bits: a different algorithm from the route under test. The general route is itself checked against exact arithmetic on the inputs this test draws from (precisions from 2 to 8192, all five directions, ties, carries between words, borrow, cancellation, far operands, exact quotients, perfect squares) by the tests "add, mul, div and sqrt are rounded once, exactly: rows from exact arithmetic" and "add, mul, div and sqrt without a context: the ties-to-even rows" of arith_rows_check_wbtest.mbt (rows of arith_rows_wbtest.mbt from tools/generate_arith_rows.py: Python fractions and math.isqrt, library-ran: no); the exponent-range edges of binary16, binary32 and binary64 are rows there for add, mul and div.
// shares: both routes call binary_inexact_flags for the flags of an exact result and the Binary constructors (finite_normalized, bin_repr_word) to build the value, which the differential does not check and the table does through the flags and the printed value; the rounding decision is written twice, in the word, pair or limb finish of the fast route and in binary_apply_round_bits behind binary_round_dyadic / binary_round_rational / binary_round_sqrt in the general route, so it is not shared; fast_test_same compares value, precision label, sign and exponent
// primitives: Coeff::add, Coeff::sub_checked, Coeff::mul, Coeff::shift_left, binary_round_dyadic, binary_round_rational, binary_round_sqrt: level A on the same operations and widths in arith_rows_wbtest.mbt and, up to 128 bits, in the TestFloat gate
test "coefficient mul equals the general path" {
  let random = { coeff_state: 0x2545F4914F6CDD1DUL, }
  let mut fast = 0
  for _ in 0..<30000 {
    let precision = fast_coeff_precision(random)
    let left = fast_coeff_operand(
      random,
      random.below(400) - 200,
      700,
      precision,
    )
    let right = fast_coeff_operand(
      random,
      random.below(400) - 200,
      700,
      precision - random.below(3) + 1,
    )
    let general = left.mul_ctx(
        right,
        BinaryContext::new(precision=max_precision(left, right)),
      ).0
    match binary_coeff_fast_mul(left, right) {
      Some(result) => {
        fast += 1
        assert_true(fast_test_same(result, general))
      }
      None => ()
    }
    assert_true(fast_test_same(left.mul(right), general))
  }
  assert_true(fast > 25000)
}

///|
// oracle: B
// source: div_ctx general route, every third dividend an exact multiple of the divisor: a different algorithm from the route under test. The general route is itself checked against exact arithmetic on the inputs this test draws from (precisions from 2 to 8192, all five directions, ties, carries between words, borrow, cancellation, far operands, exact quotients, perfect squares) by the tests "add, mul, div and sqrt are rounded once, exactly: rows from exact arithmetic" and "add, mul, div and sqrt without a context: the ties-to-even rows" of arith_rows_check_wbtest.mbt (rows of arith_rows_wbtest.mbt from tools/generate_arith_rows.py: Python fractions and math.isqrt, library-ran: no); the exponent-range edges of binary16, binary32 and binary64 are rows there for add, mul and div.
// shares: both routes call binary_inexact_flags for the flags of an exact result and the Binary constructors (finite_normalized, bin_repr_word) to build the value, which the differential does not check and the table does through the flags and the printed value; the rounding decision is written twice, in the word, pair or limb finish of the fast route and in binary_apply_round_bits behind binary_round_dyadic / binary_round_rational / binary_round_sqrt in the general route, so it is not shared; fast_test_same compares value, precision label, sign and exponent
// primitives: Coeff::add, Coeff::sub_checked, Coeff::mul, Coeff::shift_left, binary_round_dyadic, binary_round_rational, binary_round_sqrt: level A on the same operations and widths in arith_rows_wbtest.mbt and, up to 128 bits, in the TestFloat gate
test "coefficient div equals the general path" {
  let random = { coeff_state: 0x9E3779B97F4A7C15UL, }
  let mut fast = 0
  let mut exact = 0
  for index in 0..<30000 {
    let precision = fast_coeff_precision(random)
    let right = fast_coeff_operand(
      random,
      random.below(400) - 200,
      700,
      precision - random.below(3) + 1,
    )
    // every third dividend is `right * factor`, so the quotient is exact
    let left = if index % 3 == 0 {
      let factor = fast_coeff_operand(
        random,
        random.below(40) - 20,
        1 + random.below(300),
        precision,
      )
      right.mul_ctx(factor, BinaryContext::new(precision=2000)).0
    } else {
      fast_coeff_operand(random, random.below(400) - 200, 700, precision)
    }
    let general = left.div_ctx(
        right,
        BinaryContext::new(precision=max_precision(left, right)),
      ).0
    match binary_coeff_fast_div(left, right) {
      Some(result) => {
        fast += 1
        if index % 3 == 0 {
          exact += 1
        }
        assert_true(fast_test_same(result, general))
      }
      None => ()
    }
    assert_true(fast_test_same(left.div(right), general))
  }
  assert_true(fast > 25000)
  assert_true(exact > 5000)
}

///|
// oracle: B
// source: sqrt_for_precision (binary_round_sqrt), every third radicand an exact square: a different algorithm from the route under test. The general route is itself checked against exact arithmetic on the inputs this test draws from (precisions from 2 to 8192, all five directions, ties, carries between words, borrow, cancellation, far operands, exact quotients, perfect squares) by the tests "add, mul, div and sqrt are rounded once, exactly: rows from exact arithmetic" and "add, mul, div and sqrt without a context: the ties-to-even rows" of arith_rows_check_wbtest.mbt (rows of arith_rows_wbtest.mbt from tools/generate_arith_rows.py: Python fractions and math.isqrt, library-ran: no); the exponent-range edges of binary16, binary32 and binary64 are rows there for add, mul and div.
// shares: both routes call binary_inexact_flags for the flags of an exact result and the Binary constructors (finite_normalized, bin_repr_word) to build the value, which the differential does not check and the table does through the flags and the printed value; the rounding decision is written twice, in the word, pair or limb finish of the fast route and in binary_apply_round_bits behind binary_round_dyadic / binary_round_rational / binary_round_sqrt in the general route, so it is not shared; fast_test_same compares value, precision label, sign and exponent
// primitives: Coeff::add, Coeff::sub_checked, Coeff::mul, Coeff::shift_left, binary_round_dyadic, binary_round_rational, binary_round_sqrt: level A on the same operations and widths in arith_rows_wbtest.mbt and, up to 128 bits, in the TestFloat gate
test "coefficient sqrt equals the general path" {
  let random = { coeff_state: 0xC0FFEE123UL, }
  let mut fast = 0
  let mut squares = 0
  for index in 0..<20000 {
    let precision = fast_coeff_precision(random)
    let base = fast_coeff_operand(
      random,
      random.below(300) - 150,
      1 + random.below(300),
      precision,
    )
    // every third radicand is an exact square
    let value = if index % 3 == 0 {
      let square = base.mul_ctx(base, BinaryContext::new(precision=2000)).0
      Binary::make_coeff(
        square.coefficient_(),
        square.exponent2_(),
        precision,
        negative=false,
      )
    } else {
      base.abs()
    }
    let general = sqrt_for_precision(value, value.precision())
    match binary_coeff_fast_sqrt(value) {
      Some(result) => {
        fast += 1
        if index % 3 == 0 {
          squares += 1
        }
        assert_true(fast_test_same(result, general))
      }
      None => ()
    }
    assert_true(fast_test_same(value.sqrt(), general))
  }
  assert_true(fast > 15000)
  assert_true(squares > 3000)
}

///|
// oracle: B
// source: binary_round_dyadic on the same magnitude, exponent and precision (Coeff shift and the rounding core, against the word finish under test): a different algorithm from the route under test. The general route is itself checked against exact arithmetic on the inputs this test draws from (precisions from 2 to 8192, all five directions, ties, carries between words, borrow, cancellation, far operands, exact quotients, perfect squares) by the tests "add, mul, div and sqrt are rounded once, exactly: rows from exact arithmetic" and "add, mul, div and sqrt without a context: the ties-to-even rows" of arith_rows_check_wbtest.mbt (rows of arith_rows_wbtest.mbt from tools/generate_arith_rows.py: Python fractions and math.isqrt, library-ran: no); the exponent-range edges of binary16, binary32 and binary64 are rows there for add, mul and div.
// shares: both routes call binary_inexact_flags for the flags of an exact result and the Binary constructors (finite_normalized, bin_repr_word) to build the value, which the differential does not check and the table does through the flags and the printed value; the rounding decision is written twice, in the word, pair or limb finish of the fast route and in binary_apply_round_bits behind binary_round_dyadic / binary_round_rational / binary_round_sqrt in the general route, so it is not shared; fast_test_same compares value, precision label, sign and exponent
// primitives: Coeff::add, Coeff::sub_checked, Coeff::mul, Coeff::shift_left, binary_round_dyadic, binary_round_rational, binary_round_sqrt: level A on the same operations and widths in arith_rows_wbtest.mbt and, up to 128 bits, in the TestFloat gate
test "coefficient finish equals binary_round_dyadic" {
  let random = { coeff_state: 0xABCDEF01UL, }
  for _ in 0..<30000 {
    let precision = 1 + random.below(300)
    let magnitude = fast_coeff_value(random, 1 + random.below(700)).shift_left(
      random.below(70),
    )
    let exponent = random.below(2000) - 1000
    let negative = random.below(2) == 0
    let expected = binary_round_dyadic(
        negative,
        magnitude,
        exponent,
        BinaryContext::new(precision~),
      ).0
    let actual = binary_coeff_fast_finish(
      negative, magnitude, exponent, precision, false,
    )
    assert_true(fast_test_same(actual, expected))
  }
}

///|
// oracle: A, B
// source: declined cases are written out (is None for zero, NaN, infinity, a negative radicand, exact cancellation, exponents near the implementation limits); the far-operand sum is compared with add_ctx on the general route (B, rows of arith_rows_wbtest.mbt cover far operands at level A)
// shares: Coeff arithmetic and binary_round_dyadic for the far-operand sum
// primitives: Coeff::add, Coeff::shift_left, binary_round_dyadic: level A on the same operation and widths in arith_rows_wbtest.mbt
test "coefficient paths decline what they do not cover" {
  let one = Binary::from_int(1, precision=100)
  let wide = Binary::make_coeff(
    Coeff::one().shift_left(150).add(Coeff::one()),
    0,
    200,
  )
  assert_true(binary_coeff_fast_add(one, Binary::zero(precision=100)) is None)
  assert_true(binary_coeff_fast_add(one, Binary::nan(precision=100)) is None)
  assert_true(
    (binary_coeff_fast_mul(one, Binary::inf(precision=100)) : Binary?) is None,
  )
  assert_true(
    (binary_coeff_fast_div(one, Binary::zero(precision=100)) : Binary?) is None,
  )
  assert_true(
    (binary_coeff_fast_div(Binary::zero(precision=100), one) : Binary?) is None,
  )
  assert_true(binary_coeff_fast_sqrt(one.neg()) is None)
  assert_true(binary_coeff_fast_sqrt(Binary::zero(precision=100)) is None)
  // exact cancellation is left to the general path
  assert_true(binary_coeff_fast_add(wide, wide.neg()) is None)
  // operands whose exponents are far apart are added through a sticky bit
  let far = Binary::make_coeff(Coeff::one(), 100000, 100)
  match binary_coeff_fast_add(wide, far) {
    Some(sum) =>
      assert_true(
        fast_test_same(
          sum,
          wide.add_ctx(far, BinaryContext::new(precision=200)).0,
        ),
      )
    None => abort("far operands are added by the coefficient path")
  }
  // exponents near the implementation limits
  let huge = Binary::make_coeff(
    Coeff::one().shift_left(120).add(Coeff::one()),
    binary_value_e_max - 200,
    128,
  )
  assert_true((binary_coeff_fast_mul(huge, huge) : Binary?) is None)
}

///|
/// Operands that are hard for the short division: exact quotients (`A = T * B`),
/// their neighbours, all-ones and `2^k + 1` divisors, and every precision from a
/// word boundary to a few bits above it. `binary_coeff_fast_div` and the plain
/// `div` must equal `div_ctx` in the unbounded nearest-even context.
// oracle: B
// source: div_ctx general route on A = T * B, A = T * B plus or minus 1 to 3, all-ones and 2^k + 1 divisors at word-boundary precisions: a different algorithm from the route under test. The general route is itself checked against exact arithmetic on the inputs this test draws from (precisions from 2 to 8192, all five directions, ties, carries between words, borrow, cancellation, far operands, exact quotients, perfect squares) by the tests "add, mul, div and sqrt are rounded once, exactly: rows from exact arithmetic" and "add, mul, div and sqrt without a context: the ties-to-even rows" of arith_rows_check_wbtest.mbt (rows of arith_rows_wbtest.mbt from tools/generate_arith_rows.py: Python fractions and math.isqrt, library-ran: no); the exponent-range edges of binary16, binary32 and binary64 are rows there for add, mul and div.
// shares: both routes call binary_inexact_flags for the flags of an exact result and the Binary constructors (finite_normalized, bin_repr_word) to build the value, which the differential does not check and the table does through the flags and the printed value; the rounding decision is written twice, in the word, pair or limb finish of the fast route and in binary_apply_round_bits behind binary_round_dyadic / binary_round_rational / binary_round_sqrt in the general route, so it is not shared; fast_test_same compares value, precision label, sign and exponent
// primitives: Coeff::add, Coeff::sub_checked, Coeff::mul, Coeff::shift_left, binary_round_dyadic, binary_round_rational, binary_round_sqrt: level A on the same operations and widths in arith_rows_wbtest.mbt and, up to 128 bits, in the TestFloat gate
test "coefficient div equals the general path on exact quotients, neighbours and hard divisors" {
  let mut checked = 0
  for limbs in [2, 3, 4, 8, 9, 17, 32, 33, 64, 100, 128] {
    let divisors = [
      Coeff::one().shift_left(limbs * 64).sub_checked(Coeff::one()).unwrap(),
      Coeff::one().shift_left(limbs * 64 - 1).add(Coeff::one()),
      Coeff::one()
      .shift_left(limbs * 64 - 1)
      .add(Coeff::one().shift_left(64))
      .add(Coeff::one()),
      fast_coeff_value(
        { coeff_state: 77UL + limbs.to_uint64(), },
        limbs * 64 - 5,
      ),
    ]
    for divisor in divisors {
      for
        precision in [
          limbs * 64 - 1,
          limbs * 64,
          limbs * 64 + 1,
          limbs * 64 + 40,
        ] {
        for multiplier_bits in [1, 2, 3, 40] {
          let multiplier = fast_coeff_value(
            { coeff_state: 5UL + multiplier_bits.to_uint64(), },
            multiplier_bits,
          )
          let product = multiplier.mul(divisor)
          if product.bit_length() > precision {
            continue
          }
          for delta in [-3, -1, 0, 1, 2] {
            let dividend = if delta == 0 {
              product
            } else if delta > 0 {
              product.add(Coeff::from_uint64(delta.to_uint64()))
            } else {
              product
              .sub_checked(Coeff::from_uint64((-delta).to_uint64()))
              .unwrap()
            }
            for exponent in [-40, 0, 7] {
              let left = Binary::make_coeff(dividend, exponent, precision)
              let right = Binary::make_coeff(
                divisor,
                3,
                precision,
                negative=true,
              )
              if left.is_zero() || right.is_zero() {
                continue
              }
              let general = left.div_ctx(
                  right,
                  BinaryContext::new(precision=max_precision(left, right)),
                ).0
              match binary_coeff_fast_div(left, right) {
                Some(result) => {
                  checked += 1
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
  }
  assert_true(checked > 1000)
}

///|
/// Products next to rounding boundaries through the short product: powers of
/// two plus or minus small numbers (`(2^k + 1) (2^k - 1)`), all ones, a top
/// limb just above half, at precisions around the limb boundaries.
/// `binary_coeff_fast_mul` and the plain `mul` must equal `mul_ctx`.
// oracle: B
// source: mul_ctx general route on powers of two plus or minus small numbers, all ones and random operands at limb-boundary precisions: a different algorithm from the route under test. The general route is itself checked against exact arithmetic on the inputs this test draws from (precisions from 2 to 8192, all five directions, ties, carries between words, borrow, cancellation, far operands, exact quotients, perfect squares) by the tests "add, mul, div and sqrt are rounded once, exactly: rows from exact arithmetic" and "add, mul, div and sqrt without a context: the ties-to-even rows" of arith_rows_check_wbtest.mbt (rows of arith_rows_wbtest.mbt from tools/generate_arith_rows.py: Python fractions and math.isqrt, library-ran: no); the exponent-range edges of binary16, binary32 and binary64 are rows there for add, mul and div.
// shares: both routes call binary_inexact_flags for the flags of an exact result and the Binary constructors (finite_normalized, bin_repr_word) to build the value, which the differential does not check and the table does through the flags and the printed value; the rounding decision is written twice, in the word, pair or limb finish of the fast route and in binary_apply_round_bits behind binary_round_dyadic / binary_round_rational / binary_round_sqrt in the general route, so it is not shared; fast_test_same compares value, precision label, sign and exponent
// primitives: Coeff::add, Coeff::sub_checked, Coeff::mul, Coeff::shift_left, binary_round_dyadic, binary_round_rational, binary_round_sqrt: level A on the same operations and widths in arith_rows_wbtest.mbt and, up to 128 bits, in the TestFloat gate
test "coefficient mul equals the general path on structured and random operands" {
  let mut checked = 0
  for limbs in [3, 4, 5, 8, 9, 17, 32, 33, 63, 64] {
    for precision_offset in [0, -1, -63] {
      let precision = limbs * 64 + precision_offset
      let power = Coeff::one().shift_left(precision - 1)
      let ones = Coeff::one()
        .shift_left(precision)
        .sub_checked(Coeff::one())
        .unwrap()
      let operands = [
        power.add(Coeff::one()),
        power.sub_checked(Coeff::one()).unwrap().add(Coeff::one()),
        ones,
        ones.sub_checked(Coeff::from_uint64(2UL)).unwrap(),
        power.add(Coeff::one().shift_left(64)).add(Coeff::one()),
        power.add(power.shift_right(1)).add(Coeff::one()),
        Coeff::one().shift_left(precision / 2).add(Coeff::one()),
        fast_coeff_value({ coeff_state: 31UL + limbs.to_uint64(), }, precision),
        fast_coeff_value(
          { coeff_state: 99UL + limbs.to_uint64(), },
          precision - 17,
        ),
      ]
      for left_coefficient in operands {
        for right_coefficient in operands {
          if left_coefficient.bit_length() > precision ||
            right_coefficient.bit_length() > precision {
            continue
          }
          for exponent in [-100, 0, 9] {
            let left = Binary::make_coeff(left_coefficient, exponent, precision)
            let right = Binary::make_coeff(
              right_coefficient,
              exponent / 2,
              precision,
              negative=true,
            )
            if left.is_zero() || right.is_zero() {
              continue
            }
            let general = left.mul_ctx(
                right,
                BinaryContext::new(precision=max_precision(left, right)),
              ).0
            match binary_coeff_fast_mul(left, right) {
              Some(result) => {
                checked += 1
                assert_true(fast_test_same(result, general))
              }
              None => ()
            }
            assert_true(fast_test_same(left.mul(right), general))
          }
        }
      }
    }
  }
  assert_true(checked > 2000)
}

///|
// oracle: A
// source: At 129 bits, (2^129 + 1)/2 is halfway between 2^128 and 2^128 + 1. The lower integer is even. The plain quotient at 130 bits retains the full coefficient with exponent -1. The sign of each quotient is the XOR of the input signs.
// shares: Coeff::shift_left and add, BinCoeff::from_kernel and Binary::make build operands and endpoints, identical and to_testfloat_bits check results
test "the coefficient route rounds a signed power-of-two divisor only once" {
  let one = Coeff::one()
  let c = BinCoeff::from_kernel(one.shift_left(129).add(one))
  let upper = BinCoeff::from_kernel(one.shift_left(128).add(one))
  for sx in [false, true] {
    let x = Binary::make(c, 0, 130, negative=sx)
    for sy in [false, true] {
      let y = Binary::make(BinCoeff::one(), 1, 53, negative=sy)
      let negative = sx != sy
      let exact = Binary::make(c, -1, 130, negative~)
      assert_true(x.div(y).identical(exact))
      for
        rounding in [
          BinaryRoundingMode::RoundTiesToEven,
          RoundTiesToAway,
          RoundTowardPositive,
          RoundTowardNegative,
          RoundTowardZero,
        ] {
        let ctx = BinaryContext::new(precision=129, rounding~)
        let away = rounding == RoundTiesToAway ||
          (negative && rounding == RoundTowardNegative) ||
          (!negative && rounding == RoundTowardPositive)
        let expected = if away {
          Binary::make(upper, 0, 129, negative~)
        } else {
          Binary::make(BinCoeff::one(), 128, 129, negative~)
        }
        let (q, flags) = binary_ctx_div_coeff(x, y, ctx).unwrap()
        assert_true(q.identical(expected))
        assert_eq(flags.to_testfloat_bits(), 1)
      }
    }
  }
}

///|
// oracle: B
// source: Core BigInt aligns X and Y and computes the exact sum or
// difference before extracting each word of its right shift. Compare
// the raw row, before the finisher forces the low bit to one.
// shares: nothing
// primitives: core BigInt shifts, addition, subtraction, remainder and
// UInt64 conversion are independent of the binary coefficient kernel.
test "short sum rows retain the top spill and carry through both shifts" {
  let one = BigInt::from_int(1)
  let base = one << 64
  for count in [3, 8, 13] {
    let width = 64 * count
    for (delta, position) in [(1, 1), (1, 63), (31, 17), (63, 1), (63, 63)] {
      // Centre X << delta on 2^(width + min(delta, position) - 1).
      // Subtracting Y stays positive. Both results fit after the shift.
      let top_x = one << (width - 1 - Int32::max(delta - position, 0))
      let top_y = one << (width - 3)
      // Long chains of ones, a sparse pair and a synthetic zero low
      // word of Y (low equals the first word of X << delta).
      for
        (x, y) in [
          (top_x - one, top_y - one),
          (top_x + one, top_y + one),
          (top_x + one, top_y),
        ] {
        let xs = FixedArray::makei(count, i => {
          ((x >> (64 * i)) % base).to_uint64()
        })
        let ys = FixedArray::makei(count, i => {
          ((y >> (64 * i)) % base).to_uint64()
        })
        for subtract in [false, true] {
          let exact = if subtract { (x << delta) - y } else { (x << delta) + y }
          let expected = exact >> position
          let low = (exact % base).to_uint64()
          let words = FixedArray::make(count, 0x5555_5555_5555_5555UL)
          binary_sum_short_words(words, xs, ys, delta, position, subtract, low)
          for i in 0..<count {
            let offset = 64 * i
            assert_eq(words[i], ((expected >> offset) % base).to_uint64())
            assert_eq(xs[i], ((x >> offset) % base).to_uint64())
            assert_eq(ys[i], ((y >> offset) % base).to_uint64())
          }
        }
      }
    }
  }
}
