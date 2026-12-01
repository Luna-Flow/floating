///|
// oracle: A
// source: the bound of `Interval` is `binary_precision_max` = 268,435,456 bits (binary/context.mbt): 268,435,456 is the largest accepted precision, 268,435,457 and 0 are refused; the failure is stage EnclosurePropagation, reason RefinementBudgetExhausted (`certified_bound_failure`, #928). The working precision of a tiny pm1 argument is `max(64, digits * 3,321,929 / 1,000,000 + 31)` with digits = max(coefficient digits, context precision): 80,807,093 digits give 268,435,456 bits and 80,807,094 give 268,435,457 (computed by hand with Python integers, as in elementary_special_context_wbtest.mbt)
// shares: decimal_certified_work_in_range and decimal_pm1_tiny_scaled are the code under test
test "pm1 tiny shortcut refuses a work precision above binary_precision_max (#943)" {
  assert_true(decimal_certified_work_in_range(268435456))
  assert_true(!decimal_certified_work_in_range(268435457))
  assert_true(!decimal_certified_work_in_range(0))
  assert_true(!decimal_certified_work_in_range(2147483647))
  let value = Decimal::from_string("1E-999999990").unwrap()
  for operation in [Exp2m1, Exp10m1, Log2p1, Log10p1] {
    for digits in [80_807_094, 700_000_000, 999_999_000] {
      let ctx = DecimalContext::new(precision=digits, e_max=999_999_999)
      match decimal_pm1_tiny_scaled(value, operation, ctx) {
        Err(error) => {
          let detail = error.certification_failure_detail().unwrap()
          assert_true(
            detail.stage() == @def.CertificationStage::EnclosurePropagation,
          )
          assert_true(
            detail.reason() ==
            @def.CertificationFailureReason::RefinementBudgetExhausted,
          )
        }
        _ => abort("tiny pm1 at \{digits} digits must be refused")
      }
    }
  }
}

///|
// oracle: S
// source: pins an invariant of the implementation, not a value of the standard. `math_context_is_restricted` refuses every elementary function in a context whose precision is above `elementary_precision_limit` (999,999 digits by default) with the context-limit error (reason ResourceLimit) before `decimal_pm1_tiny_scaled` runs, so a context precision of 80,807,094 digits or more (a work precision above `binary_precision_max`) never reaches the shortcut through the public functions named by #943. The only way through them to a work precision above the bound is an operand of more than 80,807,093 coefficient digits, which no test builds; the whitebox calls above are the tests of the guard
// shares: the four public functions are the code under test
test "pm1 public functions refuse a context of 80,807,094 digits before the shortcut (#943)" {
  let value = Decimal::from_string("1E-999999990").unwrap()
  let ctx = DecimalContext::new(precision=80_807_094, e_max=999_999_999)
  for
    result in [
      value.try_exp2m1_ctx(ctx),
      value.try_exp10m1_ctx(ctx),
      value.try_log2p1_ctx(ctx),
      value.try_log10p1_ctx(ctx),
    ] {
    match result {
      Err(error) =>
        assert_true(
          error.certification_failure_detail().unwrap().reason() ==
          @def.CertificationFailureReason::ResourceLimit,
        )
      Ok(_) => abort("decided")
    }
  }
}
