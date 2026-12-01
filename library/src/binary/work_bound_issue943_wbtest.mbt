///|
// oracle: A
// source: `binary_precision_max` = 268,435,456 (binary/context.mbt; the manual): a context precision of 268,435,456 is the largest accepted, 268,435,457 and 0 are refused by `BinaryContext::new` with an abort; an argument below 1 is an invalid argument and gives the domain error of `BinaryContext::try_new`; the failure of a precision above the bound is the certification failure of stage EnclosurePropagation and reason RefinementBudgetExhausted (`certified_bound_failure`, #928)
// shares: binary_directed_precision_in_range and Binary::directed_pair are the code under test
test "directed pair refuses a precision above binary_precision_max (#943)" {
  assert_true(binary_directed_precision_in_range(268435456))
  assert_true(binary_directed_precision_in_range(1))
  assert_true(!binary_directed_precision_in_range(268435457))
  assert_true(!binary_directed_precision_in_range(0))
  assert_true(!binary_directed_precision_in_range(2147483647))
  for precision in [0, -1, -2147483648] {
    for
      pair in [
        Binary::from_int(2).try_exp_directed_pair(precision),
        Binary::from_int(2).try_ln_directed_pair(precision),
      ] {
      match pair {
        Err(error) => assert_true(error.is_domain_error())
        Ok(_) => abort("accepted precision \{precision}")
      }
    }
  }
  for precision in [268435457, 536870912, 2147483647] {
    for
      pair in [
        Binary::from_int(2).try_exp_directed_pair(precision),
        Binary::from_int(2).try_ln_directed_pair(precision),
      ] {
      match pair {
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
        Ok(_) => abort("accepted precision \{precision}")
      }
    }
  }
}

///|
// oracle: A
// source: `binary_precision_max` = 268,435,456; the unit AGM enclosure is returned at its work precision, and `Binary::with_precision` aborts above the bound, so a work precision above it must decline (None) before any computation; the value 1.5 is in the AGM range (1 + 2^-k, 2]
// shares: binary_ln_unit_agm_bounds is the code under test
test "ln AGM enclosure declines a work precision above binary_precision_max (#943)" {
  let value = Binary::from_int(3).scaleb_ctx(
      Binary::from_int(-1),
      BinaryContext::new(precision=8),
    ).0
  assert_true(binary_ln_agm_work_in_range(268435456))
  assert_true(binary_ln_agm_work_in_range(64))
  assert_true(!binary_ln_agm_work_in_range(268435457))
  assert_true(!binary_ln_agm_work_in_range(2147483647))
  for work in [268435457, 536870912, 2147483647] {
    assert_true(binary_ln_unit_agm_bounds(value, work) is None)
  }
}
