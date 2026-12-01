///|
// oracle: A
// source: CPython `decimal` at 90 digits, exp(n ln x) for x = m 2^-30 with m = 2^30 + t (a 31-bit odd coefficient, x slightly above 1) and an exponent n of 18 to 25 bits, rounded to 24 or 53 bits (round to nearest even, or toward zero) by exact Fraction arithmetic; the rows were found by a search for inputs whose true power lies within 2^-11 to 2^-20 of a unit in the last place of the target from the rounding decision (measured: 2^-11.9 to 2^-19.6 ulp; a midpoint for round to nearest, a representable value for toward zero; relative to the value this is 2^-35 to 2^-40 for the six 24-bit rows and 2^-65 and 2^-72 for the two 53-bit rows), so that the first Ziv round, whose working error is about n/2 units of the working precision, cannot decide them if its error radius is as small as 2^8 working units; the search script (a model of the leading-bit chain at the working precision, in Fractions) is in the description of the pull request that added this block; no code of this library
// shares: finite_from_parts builds the operand and the expected value and identical compares them; BinaryFlags reads the inexact flag; pown_ctx and pow_nat_ctx are the code under test
test "pown: a power within 2^-11 ulp of a rounding decision needs the error radius that grows with the exponent" {
  // (coefficient, exponent2, n, precision, rounding, expected coefficient, expected exponent2)
  let rows : Array[
    (UInt64, Int32, UInt32, Int32, BinaryRoundingMode, UInt64, Int32),
  ] = [
    (1073742007UL, -30, 2000939U, 24, RoundTowardZero, 11797629UL, -23),
    (1073741837UL, -30, 23582453U, 24, RoundTiesToEven, 11160624UL, -23),
    (1073742505UL, -30, 445654U, 53, RoundTiesToEven, 5974642964037469UL, -52),
    (1073741829UL, -30, 6712586U, 24, RoundTiesToEven, 8654959UL, -23),
    (1073741883UL, -30, 514786U, 24, RoundTowardZero, 8629279UL, -23),
    (1073742565UL, -30, 407383U, 24, RoundTiesToEven, 11111867UL, -23),
    (1073741865UL, -30, 1464174U, 53, RoundTiesToEven, 4762560021976225UL, -52),
    (1073742621UL, -30, 469763U, 24, RoundTiesToEven, 11888394UL, -23),
  ]
  for row in rows {
    let (
      coefficient,
      exponent2,
      n,
      precision,
      rounding,
      expected_coefficient,
      expected_exponent2,
    ) = row
    let base = finite_from_parts(
      false,
      Coeff::from_uint64(coefficient),
      exponent2,
      31,
    )
    let expected = finite_from_parts(
      false,
      Coeff::from_uint64(expected_coefficient),
      expected_exponent2,
      precision,
    )
    let context = BinaryContext::new(precision~, rounding~)
    let (value, flags) = base.pown_ctx(n.reinterpret_as_int(), context)
    assert_true(value.identical(expected))
    assert_true(flags.inexact() && !flags.overflow() && !flags.underflow())
    let (value2, flags2) = base.pow_nat_ctx(n, context)
    assert_true(value2.identical(expected) && flags2 == flags)
  }
}
