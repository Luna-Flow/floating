// The word route of `add_ctx` / `sub_ctx` against the general route
// (`add_ctx_general`: `Coeff`s and `binary_round_dyadic`): the same value (the same
// representation, the precision label included) and the same flags, for every
// rounding mode, both tininess rules, contexts of 1 to 62 bits, one-word operands
// of 1 to 64 bits with exponents near zero, far apart and near the limits of the
// fast routes.

///|
fn wf_next(state : Ref[UInt64]) -> UInt64 {
  let mut x = state.val
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  state.val = x
  x
}

///|
fn wf_operand(state : Ref[UInt64]) -> Binary {
  let bits = 1 + (wf_next(state) % 64UL).to_int()
  let mut word = wf_next(state)
  if bits < 64 {
    word = word & ((1UL << bits) - 1UL)
  }
  word = word | (1UL << (bits - 1))
  let exponent = match wf_next(state) % 6UL {
    0UL => (wf_next(state) % 130UL).to_int() - 65
    1UL => (wf_next(state) % 40UL).to_int() - 20
    2UL => binary_fast_exponent_limit - (wf_next(state) % 70UL).to_int()
    3UL => -binary_fast_exponent_limit + (wf_next(state) % 70UL).to_int()
    _ => (wf_next(state) % 300UL).to_int() - 150
  }
  let precisions = [24, 53, 64, 113, 200]
  finite_normalized(
    wf_next(state) % 2UL == 0UL,
    bin_coeff_inline(0UL, word),
    exponent,
    precisions[(wf_next(state) % 5UL).to_int()],
  )
}

///|
/// An operand whose leading bit lies within 70 bits of the leading bit of `a`
/// (the pairs the word route takes), or an independent one.
fn wf_partner(state : Ref[UInt64], a : Binary) -> Binary {
  if wf_next(state) % 5UL == 0UL {
    return wf_operand(state)
  }
  let bits = 1 + (wf_next(state) % 64UL).to_int()
  let mut word = wf_next(state)
  if bits < 64 {
    word = word & ((1UL << bits) - 1UL)
  }
  word = word | (1UL << (bits - 1))
  let top = a.exact_top() + (wf_next(state) % 141UL).to_int() - 70
  finite_normalized(
    wf_next(state) % 2UL == 0UL,
    bin_coeff_inline(0UL, word),
    top - (bits - 1),
    53,
  )
}

///|
// oracle: B
// source: add_ctx_general (Coeff addition, then binary_round_dyadic), value, representation and flags, every rounding direction and both tininess rules, contexts of 1 to 62 bits: a different algorithm from the route under test. The general route is itself checked against exact arithmetic on the inputs this test draws from (precisions from 2 to 8192, all five directions, ties, carries between words, borrow, cancellation, far operands, exact quotients, perfect squares) by the tests "add, mul, div and sqrt are rounded once, exactly: rows from exact arithmetic" and "add, mul, div and sqrt without a context: the ties-to-even rows" of arith_rows_check_wbtest.mbt (rows of arith_rows_wbtest.mbt from tools/generate_arith_rows.py: Python fractions and math.isqrt, library-ran: no); the exponent-range edges of binary16, binary32 and binary64 are rows there for add, mul and div.
// shares: Coeff arithmetic and binary_round_dyadic (the general route)
// primitives: Coeff::add, Coeff::sub_checked, Coeff::mul, Coeff::shift_left, binary_round_dyadic, binary_round_rational, binary_round_sqrt: level A on the same operations and widths in arith_rows_wbtest.mbt and, up to 128 bits, in the TestFloat gate
test "the word route of add_ctx and sub_ctx equals the general route" {
  let state = Ref(0x9e3779b97f4a7c15UL)
  let modes = [
    BinaryRoundingMode::RoundTiesToEven,
    BinaryRoundingMode::RoundTiesToAway,
    BinaryRoundingMode::RoundTowardZero,
    BinaryRoundingMode::RoundTowardPositive,
    BinaryRoundingMode::RoundTowardNegative,
  ]
  let precisions = [1, 2, 3, 5, 11, 24, 53, 61, 62]
  let mut taken = 0
  let mut inexact = 0
  let mut skipped = 0
  for _ in 0..<20000 {
    let a = wf_operand(state)
    let b = wf_partner(state, a)
    let precision = precisions[(wf_next(state) % 9UL).to_int()]
    let mode = modes[(wf_next(state) % 5UL).to_int()]
    let tininess = if wf_next(state) % 2UL == 0UL {
      TininessDetection::BeforeRounding
    } else {
      TininessDetection::AfterRounding
    }
    let context = BinaryContext::new(precision~, rounding=mode, tininess~)
    for flip in [false, true] {
      match binary_ctx_add_words(a, b, flip, context) {
        Some((value, flags)) => {
          let (expected, expected_flags) = a.add_ctx_general(
            if flip {
              b.neg()
            } else {
              b
            },
            context,
          )
          if !value.identical(expected) || flags != expected_flags {
            abort(
              "\{a} \{if flip { "-" } else { "+" }} \{b} p=\{precision}: word \{value} \{flags.inexact()}, general \{expected} \{expected_flags.inexact()}",
            )
          }
          taken += 1
          if flags.inexact() {
            inexact += 1
          }
        }
        None => skipped += 1
      }
    }
  }
  println(
    "word route cases \{taken}, inexact \{inexact}, general route \{skipped}",
  )
  assert_true(taken > 10000 && inexact > 3000)
}

///|
// oracle: B
// source: add_ctx_general against the public add_ctx and sub_ctx (the public function dispatches to the word route and otherwise to add_ctx_general): a different algorithm from the route under test. The general route is itself checked against exact arithmetic on the inputs this test draws from (precisions from 2 to 8192, all five directions, ties, carries between words, borrow, cancellation, far operands, exact quotients, perfect squares) by the tests "add, mul, div and sqrt are rounded once, exactly: rows from exact arithmetic" and "add, mul, div and sqrt without a context: the ties-to-even rows" of arith_rows_check_wbtest.mbt (rows of arith_rows_wbtest.mbt from tools/generate_arith_rows.py: Python fractions and math.isqrt, library-ran: no); the exponent-range edges of binary16, binary32 and binary64 are rows there for add, mul and div.
// shares: both routes call binary_inexact_flags for the flags of an exact result and the Binary constructors (finite_normalized, bin_repr_word) to build the value, which the differential does not check and the table does through the flags and the printed value; the rounding decision is written twice, in the word, pair or limb finish of the fast route and in binary_apply_round_bits behind binary_round_dyadic / binary_round_rational / binary_round_sqrt in the general route, so it is not shared; fast_test_same compares value, precision label, sign and exponent
// primitives: Coeff::add, Coeff::sub_checked, Coeff::mul, Coeff::shift_left, binary_round_dyadic, binary_round_rational, binary_round_sqrt: level A on the same operations and widths in arith_rows_wbtest.mbt and, up to 128 bits, in the TestFloat gate
test "add_ctx and sub_ctx are unchanged on the public path" {
  // through the public functions the word route and the general route agree
  let state = Ref(0x2545f4914f6cdd1dUL)
  for _ in 0..<5000 {
    let a = wf_operand(state)
    let b = wf_operand(state)
    let context = BinaryContext::new(precision=53)
    let (sum, sum_flags) = a.add_ctx(b, context)
    let (expected, expected_flags) = a.add_ctx_general(b, context)
    assert_true(sum.identical(expected) && sum_flags == expected_flags)
    let (difference, difference_flags) = a.sub_ctx(b, context)
    let (expected, expected_flags) = a.add_ctx_general(b.neg(), context)
    assert_true(
      difference.identical(expected) && difference_flags == expected_flags,
    )
  }
}

///|
// oracle: B
// source: mul_ctx_general (Coeff product, then binary_round_dyadic), value, representation and flags, every direction and tininess rule: a different algorithm from the route under test. The general route is itself checked against exact arithmetic on the inputs this test draws from (precisions from 2 to 8192, all five directions, ties, carries between words, borrow, cancellation, far operands, exact quotients, perfect squares) by the tests "add, mul, div and sqrt are rounded once, exactly: rows from exact arithmetic" and "add, mul, div and sqrt without a context: the ties-to-even rows" of arith_rows_check_wbtest.mbt (rows of arith_rows_wbtest.mbt from tools/generate_arith_rows.py: Python fractions and math.isqrt, library-ran: no); the exponent-range edges of binary16, binary32 and binary64 are rows there for add, mul and div.
// shares: both routes call binary_inexact_flags for the flags of an exact result and the Binary constructors (finite_normalized, bin_repr_word) to build the value, which the differential does not check and the table does through the flags and the printed value; the rounding decision is written twice, in the word, pair or limb finish of the fast route and in binary_apply_round_bits behind binary_round_dyadic / binary_round_rational / binary_round_sqrt in the general route, so it is not shared; fast_test_same compares value, precision label, sign and exponent
// primitives: Coeff::add, Coeff::sub_checked, Coeff::mul, Coeff::shift_left, binary_round_dyadic, binary_round_rational, binary_round_sqrt: level A on the same operations and widths in arith_rows_wbtest.mbt and, up to 128 bits, in the TestFloat gate
test "the word route of mul_ctx equals the general route" {
  let state = Ref(0x5851f42d4c957f2dUL)
  let modes = [
    BinaryRoundingMode::RoundTiesToEven,
    BinaryRoundingMode::RoundTiesToAway,
    BinaryRoundingMode::RoundTowardZero,
    BinaryRoundingMode::RoundTowardPositive,
    BinaryRoundingMode::RoundTowardNegative,
  ]
  let precisions = [1, 2, 3, 5, 11, 24, 53, 61, 62]
  let mut taken = 0
  let mut inexact = 0
  for _ in 0..<20000 {
    let a = wf_operand(state)
    let b = wf_operand(state)
    let context = BinaryContext::new(
      precision=precisions[(wf_next(state) % 9UL).to_int()],
      rounding=modes[(wf_next(state) % 5UL).to_int()],
      tininess=if wf_next(state) % 2UL == 0UL {
        TininessDetection::BeforeRounding
      } else {
        TininessDetection::AfterRounding
      },
    )
    match binary_ctx_mul_words(a, b, context) {
      Some((value, flags)) => {
        let (expected, expected_flags) = a.mul_ctx_general(b, context)
        if !value.identical(expected) || flags != expected_flags {
          abort(
            "\{a} * \{b} p=\{context.precision}: word \{value}, general \{expected}",
          )
        }
        taken += 1
        if flags.inexact() {
          inexact += 1
        }
      }
      None => ()
    }
  }
  println("mul word route cases \{taken}, inexact \{inexact}")
  assert_true(taken > 15000 && inexact > 8000)
}

///|
// oracle: B
// source: div_ctx_general (Coeff division, then binary_round_rational), value, representation and flags, every direction and tininess rule: a different algorithm from the route under test. The general route is itself checked against exact arithmetic on the inputs this test draws from (precisions from 2 to 8192, all five directions, ties, carries between words, borrow, cancellation, far operands, exact quotients, perfect squares) by the tests "add, mul, div and sqrt are rounded once, exactly: rows from exact arithmetic" and "add, mul, div and sqrt without a context: the ties-to-even rows" of arith_rows_check_wbtest.mbt (rows of arith_rows_wbtest.mbt from tools/generate_arith_rows.py: Python fractions and math.isqrt, library-ran: no); the exponent-range edges of binary16, binary32 and binary64 are rows there for add, mul and div.
// shares: both routes call binary_inexact_flags for the flags of an exact result and the Binary constructors (finite_normalized, bin_repr_word) to build the value, which the differential does not check and the table does through the flags and the printed value; the rounding decision is written twice, in the word, pair or limb finish of the fast route and in binary_apply_round_bits behind binary_round_dyadic / binary_round_rational / binary_round_sqrt in the general route, so it is not shared; fast_test_same compares value, precision label, sign and exponent
// primitives: Coeff::add, Coeff::sub_checked, Coeff::mul, Coeff::shift_left, binary_round_dyadic, binary_round_rational, binary_round_sqrt: level A on the same operations and widths in arith_rows_wbtest.mbt and, up to 128 bits, in the TestFloat gate
test "the word route of div_ctx equals the general route" {
  let state = Ref(0x2545f4914f6cdd1dUL)
  let modes = [
    BinaryRoundingMode::RoundTiesToEven,
    BinaryRoundingMode::RoundTiesToAway,
    BinaryRoundingMode::RoundTowardZero,
    BinaryRoundingMode::RoundTowardPositive,
    BinaryRoundingMode::RoundTowardNegative,
  ]
  let precisions = [1, 2, 3, 5, 11, 24, 53, 59, 60]
  let mut taken = 0
  let mut inexact = 0
  for _ in 0..<20000 {
    let a = wf_operand(state)
    let b = wf_operand(state)
    let context = BinaryContext::new(
      precision=precisions[(wf_next(state) % 9UL).to_int()],
      rounding=modes[(wf_next(state) % 5UL).to_int()],
      tininess=if wf_next(state) % 2UL == 0UL {
        TininessDetection::BeforeRounding
      } else {
        TininessDetection::AfterRounding
      },
    )
    match binary_ctx_div_words(a, b, context) {
      Some((value, flags)) => {
        let (expected, expected_flags) = a.div_ctx_general(b, context)
        if !value.identical(expected) || flags != expected_flags {
          abort(
            "\{a} / \{b} p=\{context.precision}: word \{value}, general \{expected}",
          )
        }
        taken += 1
        if flags.inexact() {
          inexact += 1
        }
      }
      None => ()
    }
  }
  println("div word route cases \{taken}, inexact \{inexact}")
  assert_true(taken > 3000 && inexact > 1000)
}

///|
// oracle: A, S
// source: A by exact arithmetic with x = 1 + 2^-63 and y = -1, rounding down at 62 bits. The spacings above 1 and 2 are 2^-61 and 2^-60. S checks that each operation takes the one-word route.
// shares: Binary constructors encode the written dyadics. Binary::identical and BinaryFlags equality compare the results.
test "one-word arithmetic reads the full word and applies the operand signs" {
  let x = Binary::make(BinCoeff::from_uint64(0x8000000000000001UL), -63, 64)
  let y = Binary::from_int(-1)
  let ctx = BinaryContext::new(precision=62, rounding=RoundTowardNegative)
  let (sum, sf) = binary_ctx_add_words(x, y, false, ctx).unwrap()
  let (difference, df) = binary_ctx_add_words(x, y, true, ctx).unwrap()
  let (product, pf) = binary_ctx_mul_words(x, y, ctx).unwrap()
  assert_true(sum.identical(Binary::make(BinCoeff::one(), -63, 62)))
  assert_true(difference.identical(Binary::from_int(2, precision=62)))
  let rounded = Binary::make(
    BinCoeff::from_uint64(0x2000000000000001UL),
    -61,
    62,
    negative=true,
  )
  assert_true(product.identical(rounded))
  assert_true(sf == BinaryFlags::new())
  assert_true(df == BinaryFlags::from_bits(binary_flag_inexact))
  assert_true(pf == BinaryFlags::from_bits(binary_flag_inexact))
}

///|
// oracle: S
// source: the one-word routes require two finite nonzero words and a default-range context of at most 62 bits. Only selection of the route is checked.
// shares: Binary and BinaryContext constructors supply the inputs.
test "one-word routes reject both operand orders and unsuitable contexts" {
  let one = Binary::from_int(1)
  let ctx = BinaryContext::new(precision=62)
  for
    other in [
      Binary::zero(),
      Binary::negative_zero(),
      Binary::inf(),
      Binary::inf(negative=true),
      Binary::quiet_nan(),
      Binary::signaling_nan(),
      Binary::make_coeff(Coeff::one().shift_left(64).add(Coeff::one()), 0, 65),
      Binary::make_coeff(Coeff::one().shift_left(128).add(Coeff::one()), 0, 129),
    ] {
    for (a, b) in [(one, other), (other, one)] {
      assert_true(binary_ctx_add_words(a, b, false, ctx) is None)
      assert_true(binary_ctx_add_words(a, b, true, ctx) is None)
      assert_true(binary_ctx_mul_words(a, b, ctx) is None)
    }
  }
  for
    other_ctx in [
      BinaryContext::new(precision=63),
      BinaryContext::new(precision=11, e_max=15),
    ] {
    let two = Binary::from_int(2)
    assert_true(binary_ctx_add_words(one, two, false, other_ctx) is None)
    assert_true(binary_ctx_add_words(one, two, true, other_ctx) is None)
    assert_true(binary_ctx_mul_words(one, two, other_ctx) is None)
  }
}

///|
// oracle: A, S
// source: In the binade [1/4, 1/2), the gap is 2^(-p-1). Dividing
// 2^(p+1) by 3 leaves a nonzero remainder. The two quotient neighbors
// are therefore the floor and its successor in these units. Check that
// each private endpoint route accepts the inputs, and rejects special
// values and exponents outside the fast range.
// shares: endpoint_integer encodes exact dyadics. Binary constructors
// and identical build and compare the operands and expected values.
test "private endpoint division accepts all widths and declines exceptions" {
  for p in [2, 53, 60, 61, 64, 65, 128, 129, 512] {
    let one = Binary::one(precision=p)
    let three = Binary::from_int(3, precision=p)
    let n = (1N << (p + 1)) / 3N
    let lo = endpoint_integer(n, -p - 1, p)
    let hi = endpoint_integer(n + 1N, -p - 1, p)
    let down = binary_fast_div_endpoint(one, three, p, RoundTowardNegative)
    let up = binary_fast_div_endpoint(one, three, p, RoundTowardPositive)
    assert_true(down.unwrap().identical(lo))
    assert_true(up.unwrap().identical(hi))
    let far = Binary::make(BinCoeff::one(), binary_fast_exponent_limit + 1, p)
    for other in [Binary::zero(precision=p), Binary::inf(precision=p), far] {
      assert_true(
        binary_fast_div_endpoint(one, other, p, RoundTowardNegative) is None,
      )
      assert_true(
        binary_fast_div_endpoint(other, one, p, RoundTowardPositive) is None,
      )
    }
  }
}

///|
// oracle: A, S
// source: 3/(1/4) = 12. With p = 2 and e_max = 2, rounding down
// overflows to 6. Only the default range can take this word route.
// shares: endpoint_integer constructs input dyadics and expected values.
// The flag accessors and identical check the contextual result.
test "word quotient keeps bounded contexts on the general route" {
  let x = endpoint_integer(3N, 0, 2)
  let y = endpoint_integer(1N, -2, 2)
  let bounded = BinaryContext::new(
    precision=2,
    e_max=2,
    rounding=RoundTowardNegative,
  )
  assert_true(binary_ctx_div_words(x, y, bounded) is None)
  let (answer, flags) = x.div_ctx(y, bounded)
  assert_true(answer.identical(endpoint_integer(3N, 1, 2)))
  assert_true(flags.inexact())
  assert_true(flags.overflow())
  let direct = x.div_endpoint(y, 2, RoundTowardNegative)
  assert_true(direct.identical(endpoint_integer(3N, 2, 2)))
}

///|
// oracle: B
// source: directed mul_ctx and div_ctx use integer product and quotient
//   kernels with guard bits. sqrt_ctx uses the bracketed integer square
//   root. Inputs include neighbours of powers of two and shifts above 64.
// shares: bin_repr_word constructs the operands and identical checks the result.
// primitives: the integer routes of mul_ctx, div_ctx and sqrt_ctx have exact
//   independent answers in arith_rows_check_wbtest.mbt.
test "53-bit endpoint residuals agree with integer rounding in both directions" {
  let state = Ref(0x172907f13b5d8e23UL)
  let cap = 1UL << 53
  let edge = [
    1UL,
    3UL,
    5UL,
    (cap >> 1) - 1UL,
    (cap >> 1) + 1UL,
    cap - 3UL,
    cap - 1UL,
  ]
  for i in 0..<10000 {
    let a = if i < 49 {
      edge[i / 7]
    } else {
      ((wf_next(state) & (cap - 1UL)) >> (i % 53)) | 1UL
    }
    let b = if i < 49 {
      edge[i % 7]
    } else {
      (wf_next(state) & (cap - 1UL)) | 1UL
    }
    let x = bin_repr_word(false, a, i % 31 - 15, 53)
    let y = bin_repr_word((i & 1) != 0, b, i % 19 - 9, 53)
    for mode in finish_test_modes {
      let ctx = BinaryContext::new(precision=53, rounding=mode)
      assert_true(x.sqrt_endpoint(53, mode).identical(x.sqrt_ctx(ctx).0))
      assert_true(x.div_endpoint(y, 53, mode).identical(x.div_ctx(y, ctx).0))
      assert_true(x.mul_endpoint(y, 53, mode).identical(x.mul_ctx(y, ctx).0))
      if mode == RoundTiesToEven {
        assert_true(x.mul(y).identical(x.mul_ctx(y, ctx).0))
        assert_true(x.div(y).identical(x.div_ctx(y, ctx).0))
      }
    }
  }
}
