///|
/// Reference: the multi-limb add of 0.11 (before the aligned pass), kept
/// verbatim except for the names.

///|
/// Word `index` of `words << shift` (`words` has `len` words).
fn ref_aligned_word(
  words : FixedArray[UInt64],
  len : Int32,
  shift : Int32,
  index : Int32,
) -> UInt64 {
  let source = index - shift / 64
  if source < 0 || source > len {
    return 0UL
  }
  let bit_shift = shift % 64
  let word = if source < len { words.unsafe_get(source) } else { 0UL }
  if bit_shift == 0 {
    word
  } else if source == 0 {
    word << bit_shift
  } else {
    (word << bit_shift) | (words.unsafe_get(source - 1) >> (64 - bit_shift))
  }
}

///|
/// Sums wider than this many words are added with whole-coefficient
/// operations (bulk shifts and one addition), which beat the word loops
/// there.
let ref_add_words_limit : Int32 = 24

///|
fn ref_add_wide(
  left : Binary,
  right : Binary,
  target : Int32,
  left_shift : Int32,
  right_shift : Int32,
  precision : Int32,
) -> Binary? {
  let aligned_left = left.coefficient_().shift_left(left_shift)
  let aligned_right = right.coefficient_().shift_left(right_shift)
  if left.negative() == right.negative() {
    return Some(
      ref_finish(
        left.negative(),
        aligned_left.add(aligned_right),
        target,
        precision,
        false,
      ),
    )
  }
  let comparison = aligned_left.compare(aligned_right)
  if comparison == 0 {
    None
  } else if comparison > 0 {
    Some(
      ref_finish(
        left.negative(),
        aligned_left.sub_checked(aligned_right).unwrap(),
        target,
        precision,
        false,
      ),
    )
  } else {
    Some(
      ref_finish(
        right.negative(),
        aligned_right.sub_checked(aligned_left).unwrap(),
        target,
        precision,
        false,
      ),
    )
  }
}

///|
/// Whether both operands are finite, nonzero, narrow enough, and have exponents
/// far from the implementation limits (the reference of the scalar test of
/// `binary_coeff_fast_scalars_ok`).
fn binary_coeff_fast_operands_ok(left : Binary, right : Binary) -> Bool {
  left.class() == FpClass::Finite &&
  right.class() == FpClass::Finite &&
  binary_coeff_fast_scalars_ok(
    Int32::max(left.precision_(), right.precision_()),
    left.exponent2_(),
    right.exponent2_(),
  ) &&
  !left.coefficient_is_zero() &&
  !right.coefficient_is_zero()
}

///|
fn ref_add(left : Binary, right : Binary) -> Binary? {
  guard binary_coeff_fast_operands_ok(left, right) else { return None }
  let precision = Int32::max(left.precision_(), right.precision_())
  let left_bits = left.coefficient_bits()
  let right_bits = right.coefficient_bits()
  guard left_bits <= binary_coeff_fast_bits_limit &&
    right_bits <= binary_coeff_fast_bits_limit else {
    return None
  }
  let left_exponent = left.exponent2_()
  let right_exponent = right.exponent2_()
  let gap = (left_exponent + left_bits - right_exponent - right_bits).to_int64()
  let far = (precision + 3).to_int64()
  guard gap <= far && gap >= -far else { return None }
  let target = Int32::min(left_exponent, right_exponent)
  let left_shift = left_exponent - target
  let right_shift = right_exponent - target
  let left_top = left_bits + left_shift
  let right_top = right_bits + right_shift
  let count = Int32::max(left_top, right_top) / 64 + 1
  if count > ref_add_words_limit {
    return ref_add_wide(left, right, target, left_shift, right_shift, precision)
  }
  let words = FixedArray::make(count, 0UL)
  let left_coefficient = left.coefficient_()
  let left_words = left_coefficient.words
  let left_len = left_coefficient.used
  let right_coefficient = right.coefficient_()
  let right_words = right_coefficient.words
  let right_len = right_coefficient.used
  if left.negative() == right.negative() {
    let mut carry = 0UL
    for index in 0..<count {
      let a = ref_aligned_word(left_words, left_len, left_shift, index)
      let b = ref_aligned_word(right_words, right_len, right_shift, index)
      let partial = a + b
      let sum = partial + carry
      carry = if partial < a || sum < partial { 1UL } else { 0UL }
      words.unsafe_set(index, sum)
    }
    return Some(
      ref_finish(
        left.negative(),
        bin_coeff_from_words(words, count),
        target,
        precision,
        false,
      ),
    )
  }
  // opposite signs: the larger aligned magnitude minus the smaller
  let mut comparison = if left_top != right_top {
    if left_top > right_top {
      1
    } else {
      -1
    }
  } else {
    0
  }
  let mut index = count - 1
  while comparison == 0 && index >= 0 {
    let a = ref_aligned_word(left_words, left_len, left_shift, index)
    let b = ref_aligned_word(right_words, right_len, right_shift, index)
    if a != b {
      comparison = if a > b { 1 } else { -1 }
    }
    index -= 1
  }
  if comparison == 0 {
    return None
  }
  let negative = if comparison > 0 { left.negative() } else { right.negative() }
  let mut borrow = 0UL
  for index in 0..<count {
    let left_word = ref_aligned_word(left_words, left_len, left_shift, index)
    let right_word = ref_aligned_word(
      right_words, right_len, right_shift, index,
    )
    let a = if comparison > 0 { left_word } else { right_word }
    let b = if comparison > 0 { right_word } else { left_word }
    let partial = a - b
    let difference = partial - borrow
    borrow = if a < b || partial < borrow { 1UL } else { 0UL }
    words.unsafe_set(index, difference)
  }
  Some(
    ref_finish(
      negative,
      bin_coeff_from_words(words, count),
      target,
      precision,
      false,
    ),
  )
}

///|
fn add_test_float(
  random : FastCoeffRandom,
  precision : Int32,
  width : Int32,
  exponent : Int32,
  negative : Bool,
) -> Binary {
  Binary::make_coeff(
    fast_coeff_value(random, width),
    exponent,
    precision,
    negative~,
  )
}

///|
/// The same value moved so that its top bit is `top`.
fn add_test_with_top(value : Binary, top : Int32) -> Binary {
  let bits = value.coefficient_bits()
  Binary::make_coeff(
    value.coefficient_(),
    top - bits,
    value.precision_(),
    negative=value.negative(),
  )
}

///|
fn add_test_width(random : FastCoeffRandom, precision : Int32) -> Int32 {
  match random.below(5) {
    0 => 1 + random.below(precision)
    1 => precision - random.below(3)
    _ => precision
  }
}

///|
/// A pair with the exponent gap `gap` between the top bits (`gap` may be
/// negative), operands of precision `precision` and a precision a few bits
/// lower for the other.
fn add_test_pair_gap(
  random : FastCoeffRandom,
  precision : Int32,
  gap : Int32,
) -> (Binary, Binary) {
  let left_top = random.below(600) - 300
  let left = add_test_float(
    random,
    precision,
    add_test_width(random, precision),
    left_top,
    random.below(2) == 0,
  )
  let other_precision = if random.below(3) == 0 {
    Int32::max(2, precision - 1 - random.below(40))
  } else {
    precision
  }
  let right = add_test_float(
    random,
    other_precision,
    add_test_width(random, other_precision),
    0,
    random.below(2) == 0,
  )
  let actual_left_top = left.exponent2_() + left.coefficient_bits()
  (left, add_test_with_top(right, actual_left_top - gap))
}

///|
/// Cancellation: the same top bit, the same leading limbs, a difference of
/// a few units in the last place (or of one bit).
fn add_test_pair_cancel(
  random : FastCoeffRandom,
  precision : Int32,
) -> (Binary, Binary) {
  let left = add_test_float(
    random,
    precision,
    precision,
    random.below(200) - 100,
    false,
  )
  let coefficient = left.coefficient_()
  let delta = match random.below(4) {
    0 => Coeff::one()
    1 => Coeff::from_uint64(2UL + random.next() % 1000UL)
    2 =>
      fast_coeff_value(random, 1 + random.below(Int32::max(1, precision / 2)))
    _ => Coeff::zero()
  }
  let other = if random.below(2) == 0 {
    coefficient.add(delta)
  } else {
    match coefficient.sub_checked(delta) {
      Ok(value) => if value.is_zero() { coefficient } else { value }
      Err(_) => coefficient
    }
  }
  let right = Binary::make_coeff(
    other,
    left.exponent2_(),
    precision,
    negative=!left.negative(),
  )
  (left, right)
}

///|
/// A tie: the right operand is one half unit in the last place of the left
/// operand's precision (so the sum is exactly half way, with an even or an
/// odd neighbour depending on the last bit).
fn add_test_pair_tie(
  random : FastCoeffRandom,
  precision : Int32,
) -> (Binary, Binary) {
  let left = add_test_float(
    random,
    precision,
    precision,
    random.below(200) - 100,
    random.below(2) == 0,
  )
  let top = left.exponent2_() + left.coefficient_bits()
  let right = Binary::make_coeff(
    Coeff::one(),
    top - precision - 1,
    precision,
    negative=random.below(2) == 0,
  )
  (left, right)
}

///|
/// A tie broken by a sticky bit: the right operand is half a unit in the last
/// place of the left operand's precision plus an amount below the window of
/// the pass (its coefficient is `2^m + 1`), so the sum is just above and the
/// difference just below the tie.
fn add_test_pair_deep_tie(
  random : FastCoeffRandom,
  precision : Int32,
) -> (Binary, Binary) {
  let left = add_test_float(
    random,
    precision,
    precision,
    random.below(200) - 100,
    random.below(2) == 0,
  )
  let top = left.exponent2_() + left.coefficient_bits()
  let m = 3 + random.below(40)
  let right = Binary::make_coeff(
    Coeff::one().shift_left(m).add(Coeff::one()),
    top - precision - 1 - m,
    precision,
    negative=random.below(2) == 0,
  )
  (left, right)
}

///|
fn add_test_check(left : Binary, right : Binary) -> Int32 raise {
  assert_true(left.coefficient_().is_odd() && right.coefficient_().is_odd())
  let context = BinaryContext::new(precision=max_precision(left, right))
  let general = left.add_ctx(right, context).0
  let reference = ref_add(left, right)
  let actual = binary_coeff_fast_add(left, right)
  let mut some = 0
  match actual {
    Some(result) => {
      some += 1
      assert_true(fast_test_same(result, general))
    }
    None => assert_true(general.is_zero())
  }
  match reference {
    Some(expected) =>
      match actual {
        Some(result) => assert_true(fast_test_same(result, expected))
        None => abort("the pass declined what the reference answered")
      }
    None => ()
  }
  // the subtraction of the same operands
  let negated = right.neg()
  let difference = left.sub_ctx(right, context).0
  match binary_coeff_fast_add(left, negated) {
    Some(result) => assert_true(fast_test_same(result, difference))
    None => assert_true(difference.is_zero())
  }
  assert_true(fast_test_same(left.add(right), general))
  some
}

///|
fn add_test_run(seed : UInt64, precision : Int32, pairs : Int32) -> Unit raise {
  let random = { coeff_state: seed + precision.to_uint64(), }
  let gaps = [
    0,
    1,
    63,
    64,
    65,
    precision - 1,
    precision,
    precision + 1,
    precision + 2,
    2 * precision,
    4 * precision + 17,
    100000,
  ]
  let mut some = 0
  for gap in gaps {
    for _ in 0..<pairs {
      let signed_gap = if random.below(2) == 0 { gap } else { -gap }
      let (left, right) = add_test_pair_gap(random, precision, signed_gap)
      some += add_test_check(left, right)
    }
  }
  for _ in 0..<pairs {
    let (left, right) = add_test_pair_cancel(random, precision)
    some += add_test_check(left, right)
  }
  for _ in 0..<pairs {
    let (left, right) = add_test_pair_tie(random, precision)
    some += add_test_check(left, right)
  }
  for _ in 0..<pairs {
    let (left, right) = add_test_pair_deep_tie(random, precision)
    some += add_test_check(left, right)
  }
  assert_true(some > pairs * 10)
}

///|
// oracle: B
// source: add_ctx general route and ref_add (the 0.11 word loops kept in the test, with ref_add_wide: Coeff operations): a different algorithm from the route under test. The general route is itself checked against exact arithmetic on the inputs this test draws from (precisions from 2 to 8192, all five directions, ties, carries between words, borrow, cancellation, far operands, exact quotients, perfect squares) by the tests "add, mul, div and sqrt are rounded once, exactly: rows from exact arithmetic" and "add, mul, div and sqrt without a context: the ties-to-even rows" of arith_rows_check_wbtest.mbt (rows of arith_rows_wbtest.mbt from tools/generate_arith_rows.py: Python fractions and math.isqrt, library-ran: no); the exponent-range edges of binary16, binary32 and binary64 are rows there for add, mul and div. Operands of 129 to 256 bits with gaps up to 100000 and exact ties. The previous path is a second B oracle on the same inputs, not an A one.
// shares: both routes call binary_inexact_flags for the flags of an exact result and the Binary constructors (finite_normalized, bin_repr_word) to build the value, which the differential does not check and the table does through the flags and the printed value; the rounding decision is written twice, in the word, pair or limb finish of the fast route and in binary_apply_round_bits behind binary_round_dyadic / binary_round_rational / binary_round_sqrt in the general route, so it is not shared; fast_test_same compares value, precision label, sign and exponent
// primitives: Coeff::add, Coeff::sub_checked, Coeff::mul, Coeff::shift_left, binary_round_dyadic, binary_round_rational, binary_round_sqrt: level A on the same operations and widths in arith_rows_wbtest.mbt and, up to 128 bits, in the TestFloat gate
test "aligned add pass equals the previous path and add_ctx, 129 to 256 bits" {
  for precision in [129, 192, 256] {
    add_test_run(0xADD0001UL, precision, 2000)
  }
}

///|
// oracle: B
// source: add_ctx general route and ref_add (the 0.11 word loops kept in the test, with ref_add_wide: Coeff operations): a different algorithm from the route under test. The general route is itself checked against exact arithmetic on the inputs this test draws from (precisions from 2 to 8192, all five directions, ties, carries between words, borrow, cancellation, far operands, exact quotients, perfect squares) by the tests "add, mul, div and sqrt are rounded once, exactly: rows from exact arithmetic" and "add, mul, div and sqrt without a context: the ties-to-even rows" of arith_rows_check_wbtest.mbt (rows of arith_rows_wbtest.mbt from tools/generate_arith_rows.py: Python fractions and math.isqrt, library-ran: no); the exponent-range edges of binary16, binary32 and binary64 are rows there for add, mul and div. Operands of 512 and 1024 bits with gaps up to 100000 and exact ties. The previous path is a second B oracle on the same inputs, not an A one.
// shares: both routes call binary_inexact_flags for the flags of an exact result and the Binary constructors (finite_normalized, bin_repr_word) to build the value, which the differential does not check and the table does through the flags and the printed value; the rounding decision is written twice, in the word, pair or limb finish of the fast route and in binary_apply_round_bits behind binary_round_dyadic / binary_round_rational / binary_round_sqrt in the general route, so it is not shared; fast_test_same compares value, precision label, sign and exponent
// primitives: Coeff::add, Coeff::sub_checked, Coeff::mul, Coeff::shift_left, binary_round_dyadic, binary_round_rational, binary_round_sqrt: level A on the same operations and widths in arith_rows_wbtest.mbt and, up to 128 bits, in the TestFloat gate
test "aligned add pass equals the previous path and add_ctx, 512 and 1024 bits" {
  for precision in [512, 1024] {
    add_test_run(0xADD0002UL, precision, 2000)
  }
}

///|
// oracle: B
// source: add_ctx general route and ref_add (the 0.11 word loops kept in the test, with ref_add_wide: Coeff operations): a different algorithm from the route under test. The general route is itself checked against exact arithmetic on the inputs this test draws from (precisions from 2 to 8192, all five directions, ties, carries between words, borrow, cancellation, far operands, exact quotients, perfect squares) by the tests "add, mul, div and sqrt are rounded once, exactly: rows from exact arithmetic" and "add, mul, div and sqrt without a context: the ties-to-even rows" of arith_rows_check_wbtest.mbt (rows of arith_rows_wbtest.mbt from tools/generate_arith_rows.py: Python fractions and math.isqrt, library-ran: no); the exponent-range edges of binary16, binary32 and binary64 are rows there for add, mul and div. Operands of 2048 bits with gaps up to 100000 and exact ties. The previous path is a second B oracle on the same inputs, not an A one.
// shares: both routes call binary_inexact_flags for the flags of an exact result and the Binary constructors (finite_normalized, bin_repr_word) to build the value, which the differential does not check and the table does through the flags and the printed value; the rounding decision is written twice, in the word, pair or limb finish of the fast route and in binary_apply_round_bits behind binary_round_dyadic / binary_round_rational / binary_round_sqrt in the general route, so it is not shared; fast_test_same compares value, precision label, sign and exponent
// primitives: Coeff::add, Coeff::sub_checked, Coeff::mul, Coeff::shift_left, binary_round_dyadic, binary_round_rational, binary_round_sqrt: level A on the same operations and widths in arith_rows_wbtest.mbt and, up to 128 bits, in the TestFloat gate
test "aligned add pass equals the previous path and add_ctx, 2048 bits" {
  add_test_run(0xADD0003UL, 2048, 2000)
}

///|
// oracle: B
// source: add_ctx general route and ref_add (the 0.11 word loops kept in the test, with ref_add_wide: Coeff operations): a different algorithm from the route under test. The general route is itself checked against exact arithmetic on the inputs this test draws from (precisions from 2 to 8192, all five directions, ties, carries between words, borrow, cancellation, far operands, exact quotients, perfect squares) by the tests "add, mul, div and sqrt are rounded once, exactly: rows from exact arithmetic" and "add, mul, div and sqrt without a context: the ties-to-even rows" of arith_rows_check_wbtest.mbt (rows of arith_rows_wbtest.mbt from tools/generate_arith_rows.py: Python fractions and math.isqrt, library-ran: no); the exponent-range edges of binary16, binary32 and binary64 are rows there for add, mul and div. Operands of 8192 bits with gaps up to 100000 and exact ties. The previous path is a second B oracle on the same inputs, not an A one.
// shares: both routes call binary_inexact_flags for the flags of an exact result and the Binary constructors (finite_normalized, bin_repr_word) to build the value, which the differential does not check and the table does through the flags and the printed value; the rounding decision is written twice, in the word, pair or limb finish of the fast route and in binary_apply_round_bits behind binary_round_dyadic / binary_round_rational / binary_round_sqrt in the general route, so it is not shared; fast_test_same compares value, precision label, sign and exponent
// primitives: Coeff::add, Coeff::sub_checked, Coeff::mul, Coeff::shift_left, binary_round_dyadic, binary_round_rational, binary_round_sqrt: level A on the same operations and widths in arith_rows_wbtest.mbt and, up to 128 bits, in the TestFloat gate
test "aligned add pass equals the previous path and add_ctx, 8192 bits" {
  add_test_run(0xADD0004UL, 8192, 2000)
}

///|
fn add_window_operand(c : BigInt, e : Int32, p : Int32) -> Binary {
  Binary::make(BinCoeff::parse(c.to_string()).unwrap(), e, p)
}

///|
// oracle: A
// source: With H = 2^(p-1), x = 10H + 8 and y = H + 2^q - 7, the sum is
// 11H + 2^q + 1. Subtracting H + 2^q + 7 from x gives 9H - 2^q + 1.
// Both round down by exactly one at p bits. The kept low bit at q takes
// a carry or borrow into the first word, or lies beyond it when q = 64.
// shares: Core BigInt supplies the literal coefficients. BinCoeff::parse and
// Binary::make build exact values. Binary::identical compares their representations.
test "wide sums carry and borrow into the last bit of a word and the next" {
  for p in [131, 512, 832, 896, 2048] {
    let x = add_window_operand((5N << (p - 3)) + 1N, 3, p)
    let down = BinaryContext::new(precision=p, rounding=RoundTowardNegative)
    for q in [63, 64] {
      let y = (1N << (p - 1)) + (1N << q)
      let (sum, sf) = x.add_ctx(add_window_operand(y - 7N, 0, p), down)
      let (diff, df) = x.sub_ctx(add_window_operand(y + 7N, 0, p), down)
      let high = p - 1 - q
      assert_true(sum.identical(add_window_operand((11N << high) + 1N, q, p)))
      assert_true(diff.identical(add_window_operand((9N << high) - 1N, q, p)))
      assert_true(sf.inexact() && df.inexact())
    }
  }
}

///|
// oracle: B
// source: Core BigInt forms each exact signed sum before LegacyBigIntBinary::make
// divides by the precision grid and compares twice the remainder to its divisor.
// The exact normalized bit length determines inexactness independently.
// shares: add_window_operand constructs exact inputs. legacy_shadow_assert_equal
// reads the result sign, coefficient, exponent and precision. cc_modes lists the directions.
// primitives: Core BigInt shifts, addition and division are independent of the
// coefficient window. The hand-derived carry and borrow results above cover its low edge.
test "wide sums match exact integers across normalization and rounding boundaries" {
  for p in [129, 192, 512, 832, 833, 899, 2048] {
    let high = 1N << (p - 1)
    let x = (5N << (p - 3)) + 1N
    let y = high + 3N
    let (_, a) = legacy_shadow_magnitude(p, p - 6)
    let (_, b) = legacy_shadow_magnitude(p + 1, p - 1)
    let short = (high >> 80) + 1N
    for
      row in [
        (x, x, 0, p),
        (x, y, 1, p),
        (x, y, 3, p + 2),
        (x, y, 3, p - 1),
        (x, high + 1N, 3, p),
        (x, short, 1, p),
        (x, short, 5, p),
        ((a << 1) + 1N, (b << 1) + 1N, 15, p),
        ((b << 1) + 1N, (a << 1) + 1N, 37, p + 4),
        ((high << 1) - 1N, y, 3, p),
        (high + 1N, y, 3, p),
        (x, y, 63, p),
        (x, y, 64, p),
        (x, y, 65, p),
      ] {
      let (a, b, delta, target) = row
      let left = add_window_operand(a, delta, p)
      let right = add_window_operand(b, 0, p)
      for subtract in [false, true] {
        let magnitude = if subtract {
          (a << delta) - b
        } else {
          (a << delta) + b
        }
        let inexact = !magnitude.is_zero() &&
          magnitude.bit_length() - magnitude.ctz() > target
        for negative in [false, true] {
          let exact = if negative { -magnitude } else { magnitude }
          let u = if negative { left.neg() } else { left }
          let v = if negative { right.neg() } else { right }
          for mode in cc_modes {
            let expected = LegacyBigIntBinary::make(
              exact,
              0,
              target,
              mode~,
              negative_zero=mode == RoundTowardNegative,
            )
            let context = BinaryContext::new(precision=target, rounding=mode)
            let (got, flags) = if subtract {
              u.sub_ctx(v, context)
            } else {
              v.add_ctx(u, context)
            }
            legacy_shadow_assert_equal(got, expected)
            assert_eq(flags.inexact(), inexact)
            assert_false(
              flags.overflow() ||
              flags.underflow() ||
              flags.division_by_zero() ||
              flags.invalid_operation() ||
              flags.not_computed(),
            )
            if mode == RoundTiesToEven && target == p {
              legacy_shadow_assert_equal(
                if subtract {
                  u.sub(v)
                } else {
                  u.add(v)
                },
                expected,
              )
            }
          }
        }
      }
    }
  }
}

///|
// oracle: A
// source: With h = 2^(p-1), the first two exact magnitudes are 9h+33
//   and 3h-3. Their p-bit spacings are 8 and 2. At 8h-1 and 8h+1 the
//   spacings are 4 and 8. The final two sums are exact, one odd and
//   one divisible by eight. The two directed bounds differ exactly
//   when one or more bits are discarded.
// shares: Core BigInt builds the coefficients. add_window_operand makes
//   the exact inputs and bounds. Binary::identical checks their forms.
test "wide sums resolve a leading carry or borrow and preserve exact low bits" {
  for p in [192, 257, 512, 2048, 8192] {
    let h = 1N << (p - 1)
    let quarter = h >> 2
    let down = BinaryContext::new(precision=p, rounding=RoundTowardNegative)
    let up = BinaryContext::new(precision=p, rounding=RoundTowardPositive)
    for
      row in [
        (2N * h - 1N, 2, h + 37N, false, 9N * h + 32N, 9N * h + 40N),
        (h + 1N, 2, h + 7N, true, 3N * h - 4N, 3N * h - 2N),
        (7N * quarter - 1N, 2, h + 3N, false, 8N * h - 4N, 8N * h),
        (7N * quarter - 1N, 2, h + 5N, false, 8N * h, 8N * h + 8N),
        (
          quarter + 1N,
          2,
          quarter + 3N,
          false,
          h + quarter + 7N,
          h + quarter + 7N,
        ),
        (h + 5N, 0, quarter + 3N, false, h + quarter + 8N, h + quarter + 8N),
      ] {
      let x = add_window_operand(row.0, row.1, p)
      let y = add_window_operand(row.2, 0, p)
      let (lo, lf) = if row.3 { x.sub_ctx(y, down) } else { x.add_ctx(y, down) }
      let (hi, hf) = if row.3 { x.sub_ctx(y, up) } else { x.add_ctx(y, up) }
      assert_true(lo.identical(add_window_operand(row.4, 0, p)))
      assert_true(hi.identical(add_window_operand(row.5, 0, p)))
      assert_eq(lf.inexact(), row.4 != row.5)
      assert_eq(hf.inexact(), row.4 != row.5)
    }
  }
}

///|
// oracle: A
// source: In units of 2^-191 the sum is 19*2^188 - 2^64 + 2,
//   so a top carry costs no precision. The negative difference has
//   magnitude 27*2^188 + 5. At 192 bits it lies halfway between
//   the endings 4 and 6, with the even grid index at 4.
// shares: add_window_operand builds the exact dyadics from BigInt
//   literals and Binary::identical compares their representations.
test "wide sums distinguish a lost zero from a negative midpoint" {
  let a = add_window_operand((1N << 192) - (1N << 64) + 1N, -191, 229)
  let b = add_window_operand((3N << 188) + 1N, -191, 264)
  let (sum, sf) = a.add_ctx(b, BinaryContext::new(precision=192))
  let exact = add_window_operand((19N << 187) - (1N << 63) + 1N, -190, 192)
  assert_true(sum.identical(exact))
  assert_true(sf.equal(BinaryFlags::new()))
  let x = add_window_operand((12N << 188) + 1N, -190, 245).neg()
  let y = add_window_operand((3N << 188) + 3N, -191, 241)
  for mode in cc_modes {
    let ctx = BinaryContext::new(precision=192, rounding=mode)
    let (diff, df) = x.sub_ctx(y, ctx)
    let magnitude = match mode {
      RoundTiesToAway | RoundTowardNegative =>
        add_window_operand((27N << 187) + 3N, -190, 192)
      _ => add_window_operand((27N << 186) + 1N, -189, 192)
    }
    assert_true(diff.identical(magnitude.neg()))
    assert_true(df.inexact())
  }
  let (wide, wf) = x.sub_ctx(y, BinaryContext::new(precision=276))
  assert_true(
    wide.identical(add_window_operand((27N << 188) + 5N, -191, 276).neg()),
  )
  assert_true(wf.equal(BinaryFlags::new()))
}

///|
// oracle: A
// source: h = 2^129. The exact sum is 11h + 27 with spacing 8.
// Rounding down leaves (11*2^126 + 3)*8, a three-word coefficient.
// Rounding up gives (11*2^124 + 1)*32, exactly two words.
// shares: add_window_operand builds exact dyadics from integers.
// Binary::identical compares each result with its expected datum.
test "directed addition can cross the two-word boundary on a carry" {
  let x = add_window_operand((5N << 127) + 1N, 3, 130)
  let y = add_window_operand((1N << 129) + 19N, 0, 130)
  let down : Binary? = binary_coeff_fast_add_signed(
    x,
    y,
    false,
    130,
    mode=RoundTowardNegative,
  )
  let up : Binary? = binary_coeff_fast_add_signed(
    x,
    y,
    false,
    130,
    mode=RoundTowardPositive,
  )
  assert_true(
    down.unwrap().identical(add_window_operand((11N << 126) + 3N, 3, 130)),
  )
  assert_true(
    up.unwrap().identical(add_window_operand((11N << 124) + 1N, 5, 130)),
  )
}

///|
// oracle: B
// source: Core BigInt computes exact signed sums at a common exponent.
// LegacyBigIntBinary::make divides the magnitude by the destination
// spacing and compares twice the remainder with the divisor. Exact
// integer length and divisibility determine the inexact flag.
// shares: add_window_operand builds exact inputs. legacy_shadow_assert_equal
// reads the sign, coefficient, precision and exponent. cc_modes lists the modes.
// primitives: Core BigInt shifts, integer arithmetic and division are independent
// of the word and pair kernels. arith_rows_wbtest.mbt checks the rounding
// directions and ties against Python fractions (level A).
test "aligned short sums match exact integers at word and sign boundaries" {
  for p in [2, 24, 53, 62, 63, 64, 65, 71, 113, 127, 128] {
    let h = 1N << (p - 1)
    let full = 2N * h - 1N
    let low = h + 1N
    let edged = if p > 65 { h + (1N << 64) - 1N } else { full }
    for (a, b) in [(low, full), (full, full), (edged, low)] {
      for d in [0, 1, 2, 3, 9, 10, 11, 61, 62, 63, 64, 65, 126, 127] {
        let left = add_window_operand(a, d, p)
        let right = add_window_operand(b, 0, p)
        for subtract in [false, true] {
          let exact = if subtract { (a << d) - b } else { (a << d) + b }
          let magnitude = if exact < 0N { -exact } else { exact }
          let inexact = !magnitude.is_zero() &&
            magnitude.bit_length() - magnitude.ctz() > p
          for mode in cc_modes {
            let ctx = BinaryContext::new(precision=p, rounding=mode)
            let expected = LegacyBigIntBinary::make(
              exact,
              0,
              p,
              mode~,
              negative_zero=mode == RoundTowardNegative,
            )
            let (actual, flags) = if subtract {
              left.sub_ctx(right, ctx)
            } else {
              left.add_ctx(right, ctx)
            }
            legacy_shadow_assert_equal(actual, expected)
            assert_eq(flags.inexact(), inexact)
            let endpoint = left.add_endpoint(right, p, mode, subtract~)
            legacy_shadow_assert_equal(endpoint, expected)
            let other = if subtract { right.neg() } else { right }
            legacy_shadow_assert_equal(
              other.add_endpoint(left, p, mode, subtract=false),
              expected,
            )
            if mode == RoundTiesToEven {
              legacy_shadow_assert_equal(other.add(left), expected)
              legacy_shadow_assert_equal(
                if subtract {
                  left.sub(right)
                } else {
                  left.add(right)
                },
                expected,
              )
            }
          }
        }
      }
    }
  }
}

///|
// oracle: B
// source: Divide the low word by a power of two as an exact integer.
// Compare twice the remainder with the divisor, then count factors of two
// in the rounded quotient. A zero quotient or a carry out of the word
// leaves the position unknown to a one-word observer.
// shares: cc_modes enumerates the five modes. low and mask are the inputs.
// primitives: Core BigInt division, remainder, ctz and comparisons are
// independent of the UInt64 mask. arith_rows_wbtest.mbt supplies level A
// signed and directed rounding cases from exact rational arithmetic.
test "a sum's last retained bit matches integer rounding at every low cut" {
  for d in 0..<64 {
    let unit = 1N << d
    let bit = 1UL << d
    let mask = bit - 1UL
    let half = bit >> 1
    for high in [0UL, bit, bit << 1, mask.lnot()] {
      for low in [0UL, (half - 1UL) & mask, half, (half + 1UL) & mask, mask] {
        let word = high | low
        let v = BigInt::from_uint64(word)
        let kept = v / unit
        let rem = v % unit
        for mode in cc_modes {
          for negative in [false, true] {
            let up = match mode {
              RoundTiesToEven =>
                2N * rem > unit || (2N * rem == unit && kept % 2N == 1N)
              RoundTiesToAway => 2N * rem >= unit
              RoundTowardZero => false
              RoundTowardPositive => !negative && rem > 0N
              RoundTowardNegative => negative && rem > 0N
            }
            let rounded = if up { kept + 1N } else { kept }
            let expected = if rounded.is_zero() {
              64
            } else {
              Int32::min(64, d + rounded.ctz())
            }
            assert_eq(binary_sum_position(word, mask, mode, negative), expected)
          }
        }
      }
    }
  }
}

///|
// oracle: B
// source: An odd coefficient of width a is shifted to width n, then
// one is added or subtracted. Every magnitude is odd and exceeds
// 128 bits. Core BigInt computes it exactly. The shadow rounds by
// integer division and a comparison of twice the remainder.
// shares: add_window_operand builds the two exact inputs, cc_modes
// enumerates directions, and legacy_shadow_assert_equal reads the datum.
// primitives: Core BigInt arithmetic and division are independent of
// the three-word shift. arith_rows_wbtest.mbt checks directions against
// exact fractions at level A.
test "the pair alignment limit depends on the shifted operand alone" {
  let one = add_window_operand(1N, 0, 128)
  for width in [1, 63, 64, 65, 127, 128] {
    let a = (1N << width) - 1N
    for n in [190, 191, 192] {
      let d = n - width
      let x = add_window_operand(a, d, 128)
      for (left, s) in [(x, 1N), (x.neg(), -1N)] {
        for flip in [false, true] {
          let exact = s * (a << d) + (if flip { -1N } else { 1N })
          for p in [1, 53, 64, 65, 127, 128] {
            for mode in cc_modes {
              let result : (Binary, BinaryFlags)? = binary_pair_add_signed_with(
                left, one, flip, p, mode,
              )
              if n == 192 {
                assert_true(result is None)
                continue
              }
              let expected = LegacyBigIntBinary::make(exact, 0, p, mode~)
              let (value, flags) = result.unwrap()
              legacy_shadow_assert_equal(value, expected)
              assert_true(flags.inexact())
              if p == 128 {
                let endpoint = left.add_endpoint(one, p, mode, subtract=flip)
                legacy_shadow_assert_equal(endpoint, expected)
              }
            }
          }
        }
      }
    }
  }
}

///|
// oracle: A
// source: Let H=2^128 and m=3H/2+3. In m*2^d +/- H the spacing
// is 2^d. For d<=128 the exact change on the grid is H/2^d.
// At d=132 or 320 the change is less than half a step. Only a
// directed mode that points away from m changes that endpoint.
// shares: The raw FinBig stores H as three limbs, skipping
// normalization. endpoint_integer constructs exact grid values,
// cc_modes enumerates modes and identical checks the representation.
test "wide sums distinguish an empty discarded tail from a wholly dropped operand" {
  let h = 1N << 128
  let m = h + (h >> 1) + 3N
  let y = Binary(
    @binary_kernel.BinRepr::FinBig(
      negative=false,
      coefficient=@binary_kernel.bin_coeff_view([0UL, 0UL, 1UL], 3),
      exponent2=0,
      precision=129,
    ),
  )
  for d in [64, 67, 68, 128, 132, 320] {
    let x = endpoint_integer(m, d, 129)
    for sub in [false, true] {
      for mode in cc_modes {
        let step = if d <= 128 {
          h >> d
        } else if sub {
          if mode == RoundTowardNegative || mode == RoundTowardZero {
            1N
          } else {
            0N
          }
        } else if mode == RoundTowardPositive {
          1N
        } else {
          0N
        }
        let q = if sub { m - step } else { m + step }
        let expected = endpoint_integer(q, d, 129)
        let answer : (Binary, BinaryFlags)? = binary_coeff_fast_add_signed(
          x,
          y,
          sub,
          129,
          mode~,
        )
        let (got, flags) = answer.unwrap()
        assert_true(
          x.add_endpoint(y, 129, mode, subtract=sub).identical(expected),
        )
        assert_true(got.identical(expected))
        assert_eq(flags.inexact(), d > 128)
      }
    }
  }
}

///|
// oracle: A
// source: The raw coefficient 2^194+1 has 195 bits despite its
// 129-bit label. The unaligned window must decline before cutting
// the leading operand. At precision 129, x-1 is exact and x+1 is
// 2 above 2^194 on a grid spaced by 2^66.
// shares: The raw FinBig bypasses normalization. endpoint_integer
// builds exact operands and grid neighbors. Binary::identical checks
// the full representation after fallback.
test "an over-wide internal coefficient cannot cut the main window operand" {
  let x = Binary(
    @binary_kernel.BinRepr::FinBig(
      negative=false,
      coefficient=@binary_kernel.bin_coeff_view([1UL, 0UL, 0UL, 4UL], 4),
      exponent2=0,
      precision=129,
    ),
  )
  let one = endpoint_integer(1N, 0, 129)
  let lo = endpoint_integer(1N, 194, 129)
  let hi = endpoint_integer((1N << 128) + 1N, 66, 129)
  let direct : Binary? = binary_coeff_fast_add_signed(x, one, false, 129)
  assert_true(direct is None)
  assert_true(x.add(one).identical(lo))
  assert_true(x.sub(one).identical(lo))
  for mode in cc_modes {
    let expected = if mode == RoundTowardPositive { hi } else { lo }
    assert_true(
      one.add_endpoint(x, 129, mode, subtract=false).identical(expected),
    )
    assert_true(x.add_endpoint(one, 129, mode, subtract=true).identical(lo))
  }
}
