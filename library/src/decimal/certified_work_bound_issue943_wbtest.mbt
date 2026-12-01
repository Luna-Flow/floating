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
