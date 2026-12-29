///|
fn audit_dyadic53(n : UInt64, exponent : Int32) -> @binary.Binary {
  @binary.Binary::make(@binary.BinCoeff::from_uint64(n), exponent, 53)
}

///|
fn audit_only_inexact(flags : @binary.BinaryFlags) -> Bool {
  flags.inexact() &&
  !flags.underflow() &&
  !flags.overflow() &&
  !flags.division_by_zero() &&
  !flags.invalid_operation() &&
  !flags.not_computed()
}

///|
// oracle: A
// source: 2^54 = 3*6004799503160661 + 1 and 2^55 = 5*7205759403792793 + 3.
//   For d = 2^53-1, 2^105 = d*2^52 + 2^52. Twice the remainder exceeds
//   the divisor only in the last two cases. Negation reverses the bounds.
// shares: BinCoeff::from_uint64 and Binary::make build exact dyadics.
//   Binary::neg, Interval::from_bounds, identical and flag accessors
//   construct the reflected bounds and compare the results.
test "53-bit quotients agree with exact integer remainders" {
  let one = audit_dyadic53(1UL, 0)
  for
    (d, q, e, up) in [
      (3UL, 6004799503160661UL, -54, false),
      (5UL, 7205759403792793UL, -55, true),
      (9007199254740991UL, 4503599627370496UL, -105, true),
    ] {
    let y = audit_dyadic53(d, 0)
    let lo = audit_dyadic53(q, e)
    let hi = audit_dyadic53(q + 1UL, e)
    let nearest = if up { hi } else { lo }
    let denominator = @interval.Interval::from_bounds(y, y)
    for negative in [false, true] {
      let x = if negative { one.neg() } else { one }
      let want = if negative { nearest.neg() } else { nearest }
      let lower = if negative { hi.neg() } else { lo }
      let upper = if negative { lo.neg() } else { hi }
      assert_true(x.div(y).identical(want))
      let numerator = @interval.Interval::from_bounds(x, x)
      let hull = @interval.Interval::from_bounds(lower, upper)
      assert_true(numerator.div(denominator).identical(hull))
      for
        (mode, expected) in [
          (@binary.BinaryRoundingMode::RoundTiesToEven, want),
          (RoundTiesToAway, want),
          (RoundTowardPositive, upper),
          (RoundTowardNegative, lower),
          (RoundTowardZero, if negative { upper } else { lower }),
        ] {
        let ctx = @binary.BinaryContext::new(precision=53, rounding=mode)
        let (result, flags) = x.div_ctx(y, ctx)
        assert_true(result.identical(expected))
        assert_true(audit_only_inexact(flags))
      }
    }
  }
}

///|
// oracle: A
// source: For k = 6369051672525772, (2k+1)^2 < 2^107 < (2k+2)^2,
//   so sqrt(2) rounds up. For h = 2^53-1, (2^54-2)*2^52 = h^2+h,
//   strictly between h^2 and (h+1/2)^2. Its root rounds down even
//   though the next higher representable value is a power of two.
// shares: BinCoeff::from_uint64 and Binary::make construct exact inputs
//   and neighbours. Interval::from_bounds, identical and flag accessors
//   build and inspect the public results.
test "53-bit square roots agree with squared midpoints" {
  let last = 9007199254740991UL
  for
    (x, q, e, up) in [
      (audit_dyadic53(1UL, 1), 6369051672525772UL, -52, true),
      (audit_dyadic53(last, 1), last, -26, false),
    ] {
    let lo = audit_dyadic53(q, e)
    let hi = audit_dyadic53(q + 1UL, e)
    let nearest = if up { hi } else { lo }
    assert_true(x.sqrt().identical(nearest))
    let point = @interval.Interval::from_bounds(x, x)
    let hull = @interval.Interval::from_bounds(lo, hi)
    assert_true(point.sqrt().identical(hull))
    for
      (mode, expected) in [
        (@binary.BinaryRoundingMode::RoundTiesToEven, nearest),
        (RoundTiesToAway, nearest),
        (RoundTowardPositive, hi),
        (RoundTowardNegative, lo),
        (RoundTowardZero, lo),
      ] {
      let ctx = @binary.BinaryContext::new(precision=53, rounding=mode)
      let (result, flags) = x.sqrt_ctx(ctx)
      assert_true(result.identical(expected))
      assert_true(audit_only_inexact(flags))
    }
  }
}
