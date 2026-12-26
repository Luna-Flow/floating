///|
fn scale_show(result : (Binary, BinaryFlags)) -> String {
  "\{result.0} flags=\{result.1.to_testfloat_bits()}"
}

///|
// oracle: A
// source: written out from IEEE Std 754-2019 5.3.3 (scaleB(x, N) = x * 2^N rounded once, scaleB(+-0, N) = +-0), 7.4 and 7.5 in binary64: 3 * 2^10 exact, 3 * 2^1023 overflows (inf, flags 5), 3 * 2^-1074 is exact (3 units of the smallest subnormal), 3 * 2^-1076 rounds to 2^-1074 with underflow and inexact (flags 3), the counts +-2^31 overflow and underflow to -0 with flags 5 and 3
// shares: scale_show prints value and flag bits; Binary::from_int and negative_zero build the operands; scaleb_ctx is the code under test
test "scaleB rounds once with range handling" {
  let context = BinaryContext::binary64()
  let three = Binary::from_int(3)
  inspect(
    scale_show(three.scaleb_ctx(Binary::from_int(10), context)),
    content=(
      #|3p10 flags=0
    ),
  )
  inspect(
    scale_show(three.scaleb_ctx(Binary::from_int(1023), context)),
    content=(
      #|inf flags=5
    ),
  )
  inspect(
    scale_show(three.scaleb_ctx(Binary::from_int(-1074), context)),
    content=(
      #|3p-1074 flags=0
    ),
  )
  inspect(
    scale_show(three.scaleb_ctx(Binary::from_int(-1076), context)),
    content=(
      #|1p-1074 flags=3
    ),
  )
  inspect(
    scale_show(three.scaleb_ctx(Binary::from_int(2147483647), context)),
    content=(
      #|inf flags=5
    ),
  )
  inspect(
    scale_show(
      three.neg().scaleb_ctx(Binary::from_int(-2147483647 - 1), context),
    ),
    content=(
      #|-0 flags=3
    ),
  )
  inspect(
    scale_show(Binary::negative_zero().scaleb_ctx(Binary::from_int(5), context)),
    content=(
      #|-0 flags=0
    ),
  )
}

///|
// oracle: A
// source: written out from IEEE Std 754-2019 5.3.3 (logB(x) is the exponent of x, logB(1) = +0, logB(+-inf) = +inf, logB(0) = -inf with divideByZero when the result is a floating-point format): logB(10) = 3, logB(0.75) = -1, logB(-1) = 0, logB(2^-1074) = -1074 (printed -537p1), logB(0) = -inf with flags 8, logB(-inf) = +inf
// shares: scale_show prints value and flag bits; Binary::from_double, make, zero and inf build the operands; logb_ctx is the code under test
test "logB returns the leading-bit exponent" {
  let context = BinaryContext::binary64()
  inspect(
    scale_show(Binary::from_double(10.0).logb_ctx(context)),
    content=(
      #|3p0 flags=0
    ),
  )
  inspect(
    scale_show(Binary::from_double(0.75).logb_ctx(context)),
    content=(
      #|-1p0 flags=0
    ),
  )
  inspect(
    scale_show(Binary::from_double(-1.0).logb_ctx(context)),
    content=(
      #|0 flags=0
    ),
  )
  inspect(
    scale_show(Binary::make(BinCoeff::one(), -1074, 53).logb_ctx(context)),
    content=(
      #|-537p1 flags=0
    ),
  )
  inspect(
    scale_show(Binary::zero().logb_ctx(context)),
    content=(
      #|-inf flags=8
    ),
  )
  inspect(
    scale_show(Binary::inf(negative=true).logb_ctx(context)),
    content=(
      #|inf flags=0
    ),
  )
}

///|
/// The count is a floating-point integer: a NaN propagates, an infinite or
/// non-integer count is an invalid operation, and counts of magnitude 2^100
/// take every nonzero binary64 value out of range.

///|
// oracle: A, S
// source: A: written out from IEEE Std 754-2019 5.3.3 and 7.2: scaleB of a NaN count is a quiet NaN, a signaling NaN count is invalid, scaleB(+-inf, N) = +-inf, an overflowing or underflowing integer count gives inf (flags 5) and 0 (flags 3); S: the standard leaves the behaviour for a non-integral second operand language-defined (5.3.3), and the library makes an infinite or non-integer count an invalid operation, as asserted
// shares: scale_show prints value and flag bits; Binary::from_int, inf, nan and signaling_nan build the operands; scaleb_ctx is the code under test
test "scaleB takes its count as a floating-point integer" {
  let context = BinaryContext::binary64()
  let three = Binary::from_int(3)
  let half = Binary::from_int(1).scaleb_ctx(Binary::from_int(-1), context).0
  inspect(half.to_string(), content="1p-1")
  inspect(
    scale_show(three.scaleb_ctx(Binary::from_int(4), context)),
    content=(
      #|3p4 flags=0
    ),
  )
  // NaN count: quiet NaN, no flag; signaling NaN count: invalid operation
  let (quiet, quiet_flags) = three.scaleb_ctx(Binary::quiet_nan(), context)
  assert_true(quiet.is_quiet_nan())
  assert_eq(quiet_flags.to_testfloat_bits(), 0)
  let (signaled, signaled_flags) = three.scaleb_ctx(
    Binary::signaling_nan(),
    context,
  )
  assert_true(signaled.is_quiet_nan())
  assert_eq(signaled_flags.to_testfloat_bits(), 16)
  // an infinite or a non-integer count is invalid, for a zero receiver too
  for count in [Binary::inf(), Binary::inf(negative=true), half] {
    for receiver in [three, Binary::zero()] {
      let (nan, flags) = receiver.scaleb_ctx(count, context)
      assert_true(nan.is_nan())
      assert_eq(flags.to_testfloat_bits(), 16)
    }
  }
  // A count of magnitude 2^100 takes every nonzero binary64 out of range.
  let wide = BinaryContext::new(precision=200)
  let huge = Binary::from_int(1).scaleb_ctx(Binary::from_int(100), wide).0
  assert_true(huge.is_finite())
  inspect(scale_show(three.scaleb_ctx(huge, context)), content="inf flags=5")
  inspect(
    scale_show(three.scaleb_ctx(huge.neg(), context)),
    content="0 flags=3",
  )
  // an infinite receiver and a finite count: the infinity itself
  inspect(
    scale_show(Binary::inf().scaleb_ctx(Binary::from_int(7), context)),
    content="inf flags=0",
  )
}

///|
// oracle: A
// source: integer exponent addition for scaleB. At p=53 the smallest quantum is 2^-1073741874 and the highest power is 2^1073741823, a gap of 2147483697. One step beyond the gap gives overflow or half a quantum, which ties to zero under nearest-even.
// shares: Binary::make, from_double and neg build exact inputs, scale_show prints value and flags
test "scaleB crosses the full exponent span including subnormals" {
  let context = BinaryContext::new(precision=53)
  let low = Binary::make(BinCoeff::one(), -1073741874, 53)
  let high = Binary::make(BinCoeff::one(), 1073741823, 53)
  assert_eq(
    scale_show(low.scaleb_ctx(Binary::from_double(2147483648.0), context)),
    "1p1073741774 flags=0",
  )
  assert_eq(
    scale_show(high.scaleb_ctx(Binary::from_double(-2147483649.0), context)),
    "1p-1073741826 flags=0",
  )
  let beyond = Binary::from_double(2147483698.0)
  assert_eq(scale_show(low.scaleb_ctx(beyond, context)), "inf flags=5")
  assert_eq(scale_show(high.scaleb_ctx(beyond.neg(), context)), "0 flags=3")
  let away = BinaryContext::new(precision=53, rounding=RoundTiesToAway)
  assert_eq(
    scale_show(high.scaleb_ctx(beyond.neg(), away)),
    "1p-1073741874 flags=3",
  )
}

///|
// oracle: A
// source: 2^32 and 2^100 exceed the entire exponent span at p=53. Toward positive infinity, a negative overflow gives -(2^53 - 1) * 2^(1073741823 - 52) and a tiny positive gives the smallest quantum. An integer plus 1/2 is an invalid count by the documented contract.
// shares: Binary::make, from_double and neg build inputs, scale_show prints value and flags
test "scaleB handles huge integer counts only after checking integrality" {
  let context = BinaryContext::new(precision=53, rounding=RoundTowardPositive)
  let low = Binary::make(BinCoeff::one(), -1073741874, 53, negative=true)
  let high = Binary::make(BinCoeff::one(), 1073741823, 53)
  for exponent in [32, 100] {
    let count = Binary::make(BinCoeff::one(), exponent, 53)
    assert_eq(
      scale_show(low.scaleb_ctx(count, context)),
      "-9007199254740991p1073741771 flags=5",
    )
    assert_eq(
      scale_show(high.scaleb_ctx(count.neg(), context)),
      "1p-1073741874 flags=3",
    )
  }
  let (invalid, flags) = low.scaleb_ctx(
    Binary::from_double(4294967296.5),
    context,
  )
  assert_true(invalid.is_quiet_nan())
  assert_eq(flags.to_testfloat_bits(), 16)
}

///|
// oracle: A
// source: The coefficient 2^65536 + 1 contributes 65536 to the leading exponent. At p=2^28 the smallest quantum is 2^-1342177277. Shifting by -1342242814 yields just above half that quantum. At or around -2^31 the magnitude is strictly below half, so only outward rounding can produce the quantum.
// shares: Coeff::shift_left and add, BinCoeff::from_kernel and Binary::make build inputs, Binary::from_double provides exact counts, identical and to_testfloat_bits check results
test "scaleB checks the signed exponent limit before narrowing a wide count" {
  let precision = 268435456
  let c = BinCoeff::from_kernel(
    Coeff::one().shift_left(65536).add(Coeff::one()),
  )
  let nearest = BinaryContext::new(precision~)
  for negative in [false, true] {
    let x = Binary::make(c, 0, precision, negative~)
    let unit = Binary::make(BinCoeff::one(), -1342177277, precision, negative~)
    let zero = Binary::make(BinCoeff::zero(), 0, precision, negative~)
    let outward = BinaryContext::new(
      precision~,
      rounding=if negative { RoundTowardNegative } else { RoundTowardPositive },
    )
    let (above, flags) = x.scaleb_ctx(
      Binary::from_double(-1342242814.0),
      nearest,
    )
    assert_true(above.identical(unit))
    assert_eq(flags.to_testfloat_bits(), 3)
    for count in [-2147483647.0, -2147483648.0, -2147483649.0] {
      let n = Binary::from_double(count)
      let (small, flags) = x.scaleb_ctx(n, nearest)
      assert_true(small.identical(zero))
      assert_eq(flags.to_testfloat_bits(), 3)
      let (rounded, flags) = x.scaleb_ctx(n, outward)
      assert_true(rounded.identical(unit))
      assert_eq(flags.to_testfloat_bits(), 3)
    }
  }
}
