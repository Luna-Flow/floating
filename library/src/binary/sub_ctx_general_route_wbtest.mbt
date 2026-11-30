// `sub_ctx` of two finite operands that the word route declines goes straight
// to the general route (`add_ctx_general`); the class dispatch and the word
// route of `add_ctx` are not entered a second time. One test per class of
// `.tmp/plan-0.12/route-review/graph/binary-plain-vs-ctx-arithmetic.md`
// that reaches this arm.
//
// Clauses, quoted from the text of IEEE Std 754-2019 (pdftotext of the PDF):
//   [4.3]  rounding-direction attributes: roundTiesToEven, roundTowardZero,
//          roundTowardPositive, roundTowardNegative.
//   [6.3]  "When the sum of two operands with opposite signs (or the
//          difference of two operands with like signs) is exactly zero, the
//          sign of that sum (or difference) shall be +0 in all
//          rounding-direction attributes except roundTowardNegative; under
//          that attribute, the sign of an exact zero sum (or difference)
//          shall be -0." Also: x + x with like-signed zeros keeps the sign.

///|
fn sub_general_ctx(p : Int32, mode : BinaryRoundingMode) -> BinaryContext {
  BinaryContext::new(precision=p, rounding=mode)
}

///|
// oracle: A
// source: the exact differences written out by hand and rounded under each direction of IEEE 754-2019 4.3: 1 - 2^-200 lies below 1 by less than half a unit of the last place at 53 bits, so it is 1 under round to nearest and toward positive and 1 - 2^-53 toward zero and toward negative; 2^100 - 1 is 2^100 under round to nearest and toward positive and 2^100 - 2^47 toward zero and toward negative
// shares: Binary::make_coeff builds the operands; sub_ctx is the code under test; to_string and the flag accessors print the result
test "sub_ctx general route: far operands and wide operands, every direction" {
  let one = Binary::from_int(1, precision=300)
  let tiny = Binary::make_coeff(Coeff::one(), -200, 300)
  let big = Binary::make_coeff(Coeff::one(), 100, 300)
  let cases : Array[(Binary, Binary, BinaryRoundingMode, String)] = [
    (one, tiny, BinaryRoundingMode::RoundTiesToEven, "1p0"),
    (one, tiny, BinaryRoundingMode::RoundTowardPositive, "1p0"),
    (one, tiny, BinaryRoundingMode::RoundTowardZero, "9007199254740991p-53"),
    (one, tiny, BinaryRoundingMode::RoundTowardNegative, "9007199254740991p-53"),
    (big, one, BinaryRoundingMode::RoundTiesToEven, "1p100"),
    (big, one, BinaryRoundingMode::RoundTowardPositive, "1p100"),
    (big, one, BinaryRoundingMode::RoundTowardZero, "9007199254740991p47"),
    (big, one, BinaryRoundingMode::RoundTowardNegative, "9007199254740991p47"),
  ]
  for c in cases {
    let (a, b, mode, expected) = c
    let (value, flags) = a.sub_ctx(b, sub_general_ctx(53, mode))
    assert_eq(value.to_string(), expected)
    assert_true(flags.inexact())
  }
}

///|
// oracle: A
// source: IEEE 754-2019 6.3: an exact zero difference of two operands of like sign is +0 except under roundTowardNegative, where it is -0 (for the finite pair that the word route declines because of the cancellation)
// shares: Binary::from_int and make_coeff build the operands; sub_ctx is the code under test; to_string and the flag accessors print the result
test "sub_ctx general route: exact cancellation and the sign of zero" {
  let x = Binary::make_coeff(Coeff::from_uint64(3UL), 0, 300)
  let wide = Binary::make_coeff(
    Coeff::from_uint64(3UL).shift_left(70).add(Coeff::one()),
    0,
    300,
  )
  for v in [x, wide, x.neg()] {
    let (value, flags) = v.sub_ctx(
      v,
      sub_general_ctx(24, BinaryRoundingMode::RoundTiesToEven),
    )
    assert_eq(value.to_string(), "0")
    assert_eq(flags, BinaryFlags::new())
    let (value, flags) = v.sub_ctx(
      v,
      sub_general_ctx(24, BinaryRoundingMode::RoundTowardNegative),
    )
    assert_eq(value.to_string(), "-0")
    assert_eq(flags, BinaryFlags::new())
  }
  // zeros: (+0) - (+0) is the exact zero difference of like signs
  let rne = sub_general_ctx(53, BinaryRoundingMode::RoundTiesToEven)
  let rtn = sub_general_ctx(53, BinaryRoundingMode::RoundTowardNegative)
  assert_eq(Binary::zero().sub_ctx(Binary::zero(), rne).0.to_string(), "0")
  assert_eq(Binary::zero().sub_ctx(Binary::zero(), rtn).0.to_string(), "-0")
  // (-0) - (+0) = (-0) + (-0) = -0, (+0) - (-0) = (+0) + (+0) = +0 in every direction
  assert_eq(
    Binary::negative_zero().sub_ctx(Binary::zero(), rne).0.to_string(),
    "-0",
  )
  assert_eq(
    Binary::negative_zero().sub_ctx(Binary::zero(), rtn).0.to_string(),
    "-0",
  )
  assert_eq(
    Binary::zero().sub_ctx(Binary::negative_zero(), rne).0.to_string(),
    "0",
  )
  assert_eq(
    Binary::zero().sub_ctx(Binary::negative_zero(), rtn).0.to_string(),
    "0",
  )
}

///|
// oracle: A
// source: the exact differences written out by hand: x - 0 is x and 0 - x is -x when they fit the precision, and are rounded once otherwise (0 - (2^100 + 1) at 53 bits is -2^100 to nearest, inexact)
// shares: Binary::from_int and make_coeff build the operands; sub_ctx is the code under test; to_string and the flag accessors print the result
test "sub_ctx general route: a zero operand" {
  let ctx = sub_general_ctx(53, BinaryRoundingMode::RoundTiesToEven)
  let five = Binary::from_int(5, precision=300)
  let (value, flags) = five.sub_ctx(Binary::zero(precision=300), ctx)
  assert_eq(value.to_string(), "5p0")
  assert_eq(flags, BinaryFlags::new())
  let (value, flags) = Binary::zero(precision=300).sub_ctx(five, ctx)
  assert_eq(value.to_string(), "-5p0")
  assert_eq(flags, BinaryFlags::new())
  let wide = Binary::make_coeff(
    Coeff::one().shift_left(100).add(Coeff::one()),
    0,
    300,
  )
  let (value, flags) = Binary::zero(precision=300).sub_ctx(wide, ctx)
  assert_eq(value.to_string(), "-1p100")
  assert_true(flags.inexact())
}
