///|
// oracle: A
// source: `max(128, 4 * max(digits, precision) + 64)` in exact integers (CPython): digits 1 gives 128; 67,108,848 gives 268,435,456 (= binary_precision_max, accepted by an Interval); 67,108,849 gives 268,435,460 (above); 536,870,912 gives 2,147,483,712, which wrapped in Int32 to -2,147,483,584 and so to 128, and is now saturated to 2,147,483,647; 999,999,999 gives 3,999,999,... saturated likewise
// shares: decimal_certified_conservative_work_precision is the code under test; DecimalContext::new builds the contexts
test "conservative work precision is computed in 64 bits and saturated (#943)" {
  let one = Decimal::from_int(1, precision=34)
  let at = fn(digits : Int32) {
    decimal_certified_conservative_work_precision(
      one,
      DecimalContext::new(precision=digits, e_max=999_999_999),
    )
  }
  assert_eq(at(1), 128)
  assert_eq(at(30), 184)
  assert_eq(at(67108848), 268435456)
  assert_eq(at(67108849), 268435460)
  assert_eq(at(536870911), 2147483647)
  assert_eq(at(536870912), 2147483647)
  assert_eq(at(999999999), 2147483647)
}

///|
// oracle: A
// source: the bound of `Interval` is `binary_precision_max` = 268,435,456; a loop whose first working precision is above it attempts nothing and returns the certification failure of stage EnclosurePropagation, reason RefinementBudgetExhausted (`certified_bound_failure`). At 600,000,000 digits the conservative precision 2,400,000,064 exceeds 2^31 - 1 (CPython integers); before #943 it wrapped to 128 and the loop evaluated at 128 bits
// shares: decimal_certified_power_result is the code under test; DecimalContext::new and Decimal::from_int build the operands
test "power loop at a context precision whose work precision wraps in Int32 is refused (#943)" {
  let ctx = DecimalContext::new(precision=600_000_000, e_max=999_999_999)
  match
    decimal_certified_power_result(
      Decimal::from_int(2, precision=34),
      Decimal::from_int(3, precision=34),
      ctx,
    ) {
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
    Ok(_) => abort("decided")
  }
}
