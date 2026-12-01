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
// oracle: A
// source: the contract of the context limits, as doc/manual/floating/design/decimal.md states it (`elementary_precision_limit`, `Some(999_999)` by default, `None` for no limit): the default limit is 999,999 digits, a context above it is refused by every elementary function with the context-limit error (reason ResourceLimit), and `None` lifts the limit. "A public pm1 function never aborts at any context precision": with the limit lifted, a context of 80,807,094 digits (work precision 268,435,457 bits, above `binary_precision_max`) is still answered by an error and not an abort, because another refusal comes first; at the default limit the refusal is the limit itself
// shares: the four public pm1 functions, math_context_is_restricted and DecimalContext::with_elementary_precision_limit are the code under test
test "public pm1 functions never abort above the work-precision bound (#943)" {
  let value = Decimal::from_string("1E-999999990").unwrap()
  let default_ctx = DecimalContext::new(precision=1_000_000, e_max=999_999_999)
  let lifted = DecimalContext::new(precision=80_807_094, e_max=999_999_999).with_elementary_precision_limit(
    None,
  )
  let boundary = DecimalContext::new(precision=999_999, e_max=999_999_999)
  assert_true(math_context_is_restricted(default_ctx))
  assert_true(!math_context_is_restricted(boundary))
  assert_true(!math_context_is_restricted(lifted))
  for ctx in [default_ctx, lifted] {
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
}
