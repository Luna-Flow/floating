///|
// oracle: A
// source: For 2^(1/9) the leading bit is at 0 and the half-ulp grid is -p, giving the integer 2^(9p+1). For 2^(-1/9) the leading bit is at -1 and the grid is -p-1, giving 2^(9p+8). At p=2^28 both shifts exceed the signed 32-bit limit. The documented resource failure is a quiet NaN with not_computed in the total form.
// shares: Binary::from_int and BinaryContext::new build inputs, the error, flag and value accessors observe the results
test "binary rootn reports an unrepresentable integer workspace" {
  let ctx = @binary.BinaryContext::new(precision=268435456)
  let x = @binary.Binary::from_int(2)
  for degree in [-9, 9] {
    match x.try_rootn_ctx(degree, ctx) {
      Err(error) => {
        let detail = error.certification_failure_detail().unwrap()
        assert_eq(detail.operation(), "rootn")
        assert_true(detail.stage() == @def.CertificationStage::RangeReduction)
        assert_true(
          detail.reason() == @def.CertificationFailureReason::ResourceLimit,
        )
        assert_eq(detail.target_precision(), 268435456)
        assert_eq(detail.refinements(), 0)
      }
      Ok(_) => fail("expected a resource failure")
    }
    let (result, flags) = x.rootn_ctx(degree, ctx)
    assert_true(result.is_quiet_nan() && flags.not_computed())
    assert_false(flags.invalid_operation())
  }
  // An exact ninth root is decided without the large scaled integer.
  let (exact, flags) = @binary.Binary::from_int(512)
    .try_rootn_ctx(9, ctx)
    .unwrap()
  assert_eq(exact.to_string(), "1p1")
  assert_eq(exact.precision(), 268435456)
  assert_true(flags == @binary.BinaryFlags::new())
  // The reciprocal of the exact cube root of eight is exactly one half.
  let (inverse, flags) = @binary.Binary::from_int(8)
    .try_rootn_ctx(-3, ctx)
    .unwrap()
  assert_eq(inverse.to_string(), "1p-1")
  assert_eq(inverse.precision(), 268435456)
  assert_true(flags == @binary.BinaryFlags::new())
}
