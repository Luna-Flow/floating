///|
// oracle: A
// source: GNU MPFR 4.2.2, testdata/binary/mpfr-4.2.2-elementary.txt,
//   rows 543 (cube root), 563 (seventh root) and 669 (exponent 1/8).
//   The three binary coefficients in decimal are the integers 0x9797b7,
//   0x2bf54731a227d and 0x9b124f. None of the exact roots is dyadic.
// shares: Binary::make constructs the dyadic inputs. The string and
//   flag accessors read the result without evaluating a root or a power.
test "positive root degrees and a unit fraction retain their magnitude" {
  let dyadic = (m, e) => {
    @binary.Binary::make(@binary.BinCoeff::from_uint64(m), e, 528)
  }
  let ctx = @binary.BinaryContext::new(precision=24)
  let ctx53 = @binary.BinaryContext::new(precision=53)
  let x = dyadic(1701UL, -7)
  let y = dyadic(2363UL, -8)
  let z = dyadic(297UL, -6)
  for
    row in [
      (x.try_rootn_ctx(3, ctx).unwrap(), "9934775p-22"),
      (y.try_rootn_ctx(7, ctx53).unwrap(), "773319382671997p-49"),
      (z.try_pow_ctx(dyadic(1UL, -3), ctx).unwrap(), "10162767p-23"),
    ] {
    let ((value, flags), expected) = row
    assert_eq(value.to_string(), expected)
    assert_true(flags.inexact())
    assert_false(flags.invalid_operation() || flags.division_by_zero())
    assert_false(flags.overflow() || flags.underflow() || flags.not_computed())
  }
}

///|
// oracle: A
// source: Integer arithmetic. The first root of eight is eight,
//   the reciprocal first root is 1/8 and every nonzero degree of one is one.
// shares: Binary constructors, to_string and BinaryFlags::new
test "signed unit degrees and the most negative degree stay exact" {
  let ctx = @binary.BinaryContext::new(precision=3)
  let eight = @binary.Binary::from_int(8)
  let one = @binary.Binary::one()
  for row in [(eight, 1, "1p3"), (eight, -1, "1p-3"), (one, -2147483648, "1p0")] {
    let (x, n, expected) = row
    let (value, flags) = x.try_rootn_ctx(n, ctx).unwrap()
    assert_eq(value.to_string(), expected)
    assert_true(flags == @binary.BinaryFlags::new())
  }
}
