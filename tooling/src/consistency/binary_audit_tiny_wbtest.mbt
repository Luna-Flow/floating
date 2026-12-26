///|
// oracle: A
// source: Let u = 2^(1-p), the least positive number with e_max = 1. The quotient 2^-p / 3 = u/6 and sqrt(3 * 2^(-2p-2)) = sqrt(3) u / 4 lie below u/2. Only a directed rounding away from zero can yield a nonzero result. Neither value can round to a normal on the unbounded grid.
// shares: Binary::make constructs exact dyadic inputs and expected values. Binary::identical checks the full value including the sign of zero.
test "binary tiny quotients and roots do not need a precision-sized workspace" {
  let one = @binary.BinCoeff::one()
  let three = @binary.BinCoeff::from_uint64(3UL)
  for p in [1, 3, 268435456] {
    let u = @binary.Binary::make(one, 1 - p, p)
    let zero = @binary.Binary::make(@binary.BinCoeff::zero(), 0, p)
    let x = @binary.Binary::make(one, -p, 2)
    let y = @binary.Binary::from_int(3)
    let z = @binary.Binary::make(three, -2 * p - 2, 2)
    for tininess in [@binary.TininessDetection::BeforeRounding, AfterRounding] {
      for
        rounding in [
          @binary.BinaryRoundingMode::RoundTiesToEven,
          RoundTiesToAway,
          RoundTowardZero,
          RoundTowardPositive,
          RoundTowardNegative,
        ] {
        let ctx = @binary.BinaryContext::new(
          precision=p,
          e_max=1,
          rounding~,
          tininess~,
        )
        for
          ((v, f), negative) in [
            (x.div_ctx(y, ctx), false),
            (x.div_ctx(y.neg(), ctx), true),
            (z.sqrt_ctx(ctx), false),
          ] {
          let up = if negative {
            rounding == RoundTowardNegative
          } else {
            rounding == RoundTowardPositive
          }
          let expected = if up { u } else { zero }
          assert_true(
            v.identical(if negative { expected.neg() } else { expected }),
          )
          assert_true(f.inexact() && f.underflow())
          assert_false(
            f.invalid_operation() ||
            f.division_by_zero() ||
            f.overflow() ||
            f.not_computed(),
          )
        }
      }
    }
  }
}

///|
// oracle: A
// source: At p=3 and e_min=0, 1/8 is exactly halfway between zero and the least subnormal, 1/4. Below 1 the unbounded grid ends at 7/8. Its midpoint to 1 is 15/16. The bounded grid rounds 29/32 and 15/16 both to 1, but the former stays tiny on the unbounded grid, while the tie 15/16 rounds to even at 1.
// shares: Binary::make supplies exact dyadics. Integer products are exact in the small test inputs.
test "binary quotient and root retain midpoint and normal boundary flags" {
  let make = fn(n : Int32, e : Int32) {
    @binary.Binary::make(@binary.BinCoeff::from_uint64(n.to_uint64()), e, 16)
  }
  for tininess in [@binary.TininessDetection::BeforeRounding, AfterRounding] {
    for
      rounding in [@binary.BinaryRoundingMode::RoundTiesToEven, RoundTiesToAway] {
      let ctx = @binary.BinaryContext::new(
        precision=3,
        e_max=1,
        rounding~,
        tininess~,
      )
      let tie = if rounding == RoundTiesToEven { 0 } else { 1 }
      for
        (n, e, expected, power, lost, tiny) in [
          (1, -3, tie, -2, true, true),
          (1, -2, 1, -2, false, false),
          (29, -5, 1, 0, true, true),
          (15, -4, 1, 0, true, tininess == BeforeRounding),
        ] {
        let want = @binary.Binary::make(
          @binary.BinCoeff::from_uint64(expected.to_uint64()),
          power,
          3,
        )
        for
          (v, f) in [
            make(3 * n, e).div_ctx(make(3, 0), ctx),
            make(n * n, 2 * e).sqrt_ctx(ctx),
          ] {
          assert_true(v.identical(want))
          assert_eq(f.inexact(), lost)
          assert_eq(f.underflow(), tiny)
          assert_false(
            f.invalid_operation() ||
            f.division_by_zero() ||
            f.overflow() ||
            f.not_computed(),
          )
        }
      }
    }
  }
}
