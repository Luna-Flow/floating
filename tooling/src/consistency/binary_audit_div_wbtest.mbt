///|
// oracle: A
// source: At precision 3 and e_min=-1, 9/8 is halfway from 1 to 5/4 and 3/16 is halfway from 1/8 to 1/4. Ties to even choose the lower magnitude for 9/8 and the higher for 3/16. Only the latter is tiny, even after unbounded rounding. The exact 3/8 has no flags.
// shares: Binary::from_int constructs operands, the magnitude, sign, precision and flags are observed through accessors
test "binary division by signed powers of two rounds on the context grid" {
  for
    mode in [
      @binary.BinaryRoundingMode::RoundTiesToEven,
      RoundTiesToAway,
      RoundTowardZero,
      RoundTowardPositive,
      RoundTowardNegative,
    ] {
    let ctx = @binary.BinaryContext::new(precision=3, e_max=2, rounding=mode)
    for negative in [false, true] {
      let up = mode == RoundTiesToAway ||
        (negative && mode == RoundTowardNegative) ||
        (!negative && mode == RoundTowardPositive)
      for
        (n, d, magnitude, inexact, tiny) in [
          (9, 8, if up { "5p-2" } else { "1p0" }, true, false),
          (
            3,
            16,
            if up || mode == RoundTiesToEven {
              "1p-2"
            } else {
              "1p-3"
            },
            true,
            true,
          ),
          (3, 8, "3p-3", false, false),
        ] {
        let divisor = @binary.Binary::from_int(if negative { -d } else { d })
        let (value, flags) = @binary.Binary::from_int(n).div_ctx(divisor, ctx)
        assert_eq(value.abs().to_string(), magnitude)
        assert_eq(value.is_sign_minus(), negative)
        assert_eq(value.precision(), 3)
        assert_eq(flags.inexact(), inexact)
        assert_eq(flags.underflow(), tiny)
        assert_false(flags.overflow())
      }
    }
  }
}

///|
// oracle: A
// source: For e_max=1 the smallest positive value is 2^(1-p). A result of magnitude 2^(-2147483648) or less is strictly below its midpoint. The midpoint 2^(-p) also rounds outward for ties-away. All these values are tiny even after precision-only rounding.
// shares: Binary::make and from_int construct operands, identical checks signs, precision and the expected power of two
test "tiny dyadic products and quotients stay on the target grid" {
  let one = @binary.BinCoeff::one()
  let high = @binary.Binary::make(one, 1073741823, 4)
  let low = @binary.Binary::make(one, -1073741823, 4)
  let two = @binary.Binary::from_int(2)
  for p in [1, 2, 53] {
    for
      mode in [
        @binary.BinaryRoundingMode::RoundTiesToEven,
        RoundTiesToAway,
        RoundTowardZero,
        RoundTowardPositive,
        RoundTowardNegative,
      ] {
      for tininess in [@binary.TininessDetection::BeforeRounding, AfterRounding] {
        let ctx = @binary.BinaryContext::new(
          precision=p,
          e_max=1,
          rounding=mode,
          tininess~,
        )
        for negative in [false, true] {
          let away = (negative && mode == RoundTowardNegative) ||
            (!negative && mode == RoundTowardPositive)
          let unit = @binary.Binary::make(one, 1 - p, p, negative~)
          let zero = @binary.Binary::make(
            @binary.BinCoeff::zero(),
            0,
            p,
            negative~,
          )
          for exponent in [-1073741825, -1073741826, 1 - p] {
            let a = @binary.Binary::make(one, exponent, 5, negative~)
            let tie = exponent == 1 - p
            let expected = if away || (tie && mode == RoundTiesToAway) {
              unit
            } else {
              zero
            }
            for
              (value, flags) in [
                a.div_ctx(if tie { two } else { high }, ctx),
                a.mul_ctx(
                  if tie {
                    @binary.Binary::make(one, -1, 2)
                  } else {
                    low
                  },
                  ctx,
                ),
              ] {
              assert_true(value.identical(expected))
              assert_true(flags.inexact() && flags.underflow())
              assert_false(
                flags.overflow() ||
                flags.division_by_zero() ||
                flags.invalid_operation() ||
                flags.not_computed(),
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
// source: (2^32 - 1)^2 = 18446744065119617025 and (2^32 - 1)(2^32 + 1) = 18446744073709551615. The square root and quotient have coefficient 4294967295. Both results fit exactly at every tested precision.
// shares: Binary::make constructs operands and expected values, identical checks the full result and BinaryFlags::new the absence of flags
test "compact exact quotients and square roots survive wide contexts" {
  let square = @binary.Binary::make(
    @binary.BinCoeff::from_uint64(18446744065119617025UL),
    -14,
    64,
  )
  let numerator = @binary.Binary::make(
    @binary.BinCoeff::from_uint64(18446744073709551615UL),
    5,
    64,
  )
  let divisor = @binary.Binary::make(
    @binary.BinCoeff::from_uint64(4294967297UL),
    12,
    64,
    negative=true,
  )
  for precision in [65535, 65536, 268435456] {
    let context = @binary.BinaryContext::new(precision~)
    let expected = @binary.Binary::make(
      @binary.BinCoeff::from_uint64(4294967295UL),
      -7,
      precision,
    )
    let (root, root_flags) = square.sqrt_ctx(context)
    let (quotient, div_flags) = numerator.div_ctx(divisor, context)
    assert_true(root.identical(expected))
    assert_true(quotient.identical(expected.neg()))
    assert_true(root_flags == @binary.BinaryFlags::new())
    assert_true(div_flags == @binary.BinaryFlags::new())
  }
}

///|
// oracle: A
// source: With e_max=1 the smallest quantum is u=2^(1-p). The square root of 17 times 2^(-2p-4) is sqrt(17) u/8, strictly between u/2 and u. Dividing 7 times 2^(-p-1) by 3 gives 7u/12 in the same interval. Both values are tiny and inexact.
// shares: Binary::make constructs operands and the expected smallest quantum, identical checks the entire result
test "a nonzero remainder falls through to ordinary wide rounding" {
  let p = 65536
  let context = @binary.BinaryContext::new(precision=p, e_max=1)
  let expected = @binary.Binary::make(@binary.BinCoeff::one(), 1 - p, p)
  let x = @binary.Binary::make(
    @binary.BinCoeff::from_uint64(17UL),
    -2 * p - 4,
    5,
  )
  let y = @binary.Binary::make(@binary.BinCoeff::from_uint64(7UL), -p - 1, 3)
  for
    (value, flags) in [
      x.sqrt_ctx(context),
      y.div_ctx(@binary.Binary::from_int(3), context),
    ] {
    assert_true(value.identical(expected))
    assert_true(flags.inexact() && flags.underflow())
  }
}
