///|
// oracle: A
// source: for x = -1/2 the result is -ln(2). Sum 2 atanh(1/3)
//   through power 203, bounding the tail by 2 / (205 * 3^205 * (1-1/9)).
//   This fixes the rounded 128-bit prefix. At 32768 bits the direct
//   series cannot meet the stopping test by denominator 20001.
// shares: from_double and from_hex construct the exact input and prefix.
//   with_precision rounds the computed result to the checked width.
test "log1p of negative one half clears the series limit" {
  let x = Binary::from_double(-0.5)
  let ctx = BinaryContext::new(precision=32768)
  let (y, flags) = x.try_log1p_ctx(ctx).unwrap()
  let prefix = Binary::from_hex("-0xb17217f7d1cf79abc9e3b39803f2f6afp-128", 128).unwrap()
  assert_true(y.with_precision(128, RoundTiesToEven).identical(prefix))
  assert_true(flags.inexact())
  assert_false(flags.not_computed())
}

///|
// oracle: A
// source: compare 1+x or its reciprocal with exp(t) at the two target
//   neighbours and their midpoint. For t in [0,2^-14], summing terms
//   through t^16/16! leaves at most 2 t^17/17!. The positive answer
//   rounds up across the binade. Both inputs have more than 128 bits.
// shares: from_hex constructs exact inputs and expected values.
//   identical, to_testfloat_bits and not_computed check the result.
test "log1p preserves a half-cell decision when forming one plus x" {
  let ctx = BinaryContext::new(precision=128).with_refinement_limit(Some(1))
  for
    (src, lo, near, hi) in [
      (
        "0x400040002aaac00008888b60b6db6deadeb979d2d0609p-193", "0xffffffffffffffffffffffffffffffffp-143",
        "0x1p-15", "0x1p-15",
      ),
      (
        "-0x7fff800055552aaabbbbb60b62563cfc1fb848328abb5p-194", "-0x80000000000000000000000000001802p-142",
        "-0x80000000000000000000000000001802p-142", "-0x80000000000000000000000000001801p-142",
      ),
    ] {
    let x = Binary::from_hex(src, 192).unwrap()
    for
      (mode, text) in [
        (BinaryRoundingMode::RoundTowardNegative, lo),
        (RoundTiesToEven, near),
        (RoundTowardPositive, hi),
        (RoundTiesToAway, near),
        (RoundTowardZero, if x.is_sign_minus() { hi } else { lo }),
      ] {
      let (y, flags) = x.try_log1p_ctx(ctx.with_rounding(mode)).unwrap()
      assert_true(y.identical(Binary::from_hex(text, 128).unwrap()))
      assert_eq(flags.to_testfloat_bits(), 1)
      assert_false(flags.not_computed())
    }
  }
}

///|
// oracle: A
// source: 2 atanh(x/(2+x)) through power 7. The tail in magnitude
//   is below 2 (2^-22)^9 / (9 (1-2^-44)) on these inputs.
// shares: from_hex constructs the exact operands and expected outputs.
test "log1p retains relative precision on both sides of zero" {
  let ctx = BinaryContext::new(precision=53)
  for
    (src, near) in [
      ("0x1p-22", "0x1fffffc00000abp-75"),
      ("-0x1p-22", "-0x10000020000055p-74"),
    ] {
    let x = Binary::from_hex(src, 53).unwrap()
    let (y, f) = x.try_log1p_ctx(ctx).unwrap()
    assert_true(y.identical(Binary::from_hex(near, 53).unwrap()))
    assert_true(f.inexact())
  }
}

///|
// oracle: A
// source: ln(2) = 2 atanh(1/3), ln(5/4) = 2 atanh(1/9),
//   ln(10) = ln(5/4) + 3 ln(2). Take powers through 203 with
//   the geometric tail bound and divide the rational enclosures.
// shares: from_double and from_hex construct exact operands and outputs.
test "base changes keep the directed enclosure of log1p" {
  let ctx = BinaryContext::new(precision=128)
  let x = Binary::from_double(0.25)
  for
    (pair, text) in [
      (
        x.try_log2p1_ctx(ctx).unwrap(),
        "0xa4d3c25e68dc57f2495fb7fa6d7eda67p-129",
      ),
      (
        x.try_log10p1_ctx(ctx).unwrap(),
        "0xc678c1c4324064d9458fcbef76292e5ep-131",
      ),
      (
        Binary::from_double(-0.5).try_log10p1_ctx(ctx).unwrap(),
        "-0x9a209a84fbcff7988f8959ac0b7c9178p-129",
      ),
    ] {
    assert_true(pair.0.identical(Binary::from_hex(text, 128).unwrap()))
    assert_true(pair.1.inexact())
  }
}

///|
// oracle: A
// source: 4w+64 exceeds Int32 when w = 536870896. The fast path must
//   decline before attempting a precision-dependent shift or allocation.
// shares: from_double constructs an exact input.
test "log1p skips the fixed-point scale at an oversized working precision" {
  let x = Binary::from_double(0.5)
  assert_true(binary_log1p_small_bounds(x, x, x, 536870896) is None)
}
