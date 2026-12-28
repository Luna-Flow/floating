///|
// oracle: A
// source: exp(-u) < 2^-u for u > 0, 10^-u < 2^-u and
//   1-tanh(u) < 2^(1-2u). All six true magnitudes are strictly
//   between 1-2^(-p-3) and 1. Their neighbour and the underflow bit
//   therefore follow from the exact grids either side of emin = 0.
// shares: from_double constructs exact inputs and expected dyadics,
//   identical compares the full value including the sign of zero.
test "the context determines the predecessor of one at saturation" {
  for
    (p, normal, tiny) in [
      (1, 0.5, 0.0),
      (4, 0.9375, 0.875),
      (8, 0.99609375, 0.9921875),
    ] {
    for e_max in [1, 2] {
      let prev = if e_max == 1 { tiny } else { normal }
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
            e_max~,
            tininess~,
            rounding~,
          )
          let u = @binary.Binary::from_int(-16)
          for
            (label, negative, pair) in [
              ("tanh+", false, u.neg().try_tanh_ctx(ctx).unwrap()),
              ("tanh-", true, u.try_tanh_ctx(ctx).unwrap()),
              ("expm1", true, u.try_expm1_ctx(ctx).unwrap()),
              (
                "exp2m1",
                true,
                @binary.Binary::from_double(-16.5).try_exp2m1_ctx(ctx).unwrap(),
              ),
              ("exp2m1-integer", true, u.try_exp2m1_ctx(ctx).unwrap()),
              ("exp10m1", true, u.try_exp10m1_ctx(ctx).unwrap()),
            ] {
            let inward = match rounding {
              RoundTowardPositive => negative
              RoundTowardNegative => !negative
              RoundTowardZero => true
              _ => false
            }
            let y = @binary.Binary::from_double(
              if inward {
                prev
              } else {
                1.0
              },
              precision=p,
            )
            let expected = if negative { y.neg() } else { y }
            let underflow = e_max == 1 && (tininess == BeforeRounding || inward)
            let (r, f) = pair
            if !r.identical(expected) ||
              f.underflow() != underflow ||
              !f.inexact() ||
              f.overflow() ||
              f.division_by_zero() ||
              f.invalid_operation() ||
              f.not_computed() {
              fail(
                "\{label} p=\{p} e_max=\{e_max} value=\{r.to_hex()} want=\{expected.to_hex()} underflow=\{f.underflow()} want=\{underflow}",
              )
            }
          }
        }
      }
    }
  }
}
