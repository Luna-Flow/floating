///|
fn i895_ctx(rounding : GdaRoundingMode) -> GdaContext {
  GdaContext::new(precision=3, rounding~, e_min=-99, e_max=99, extended=false)
}

///|
fn i895_text(r : Result[GdaOutcome[Decimal], @def.ArithmeticError]) -> String {
  match r {
    Ok(o) => o.value().to_sci_string()
    Err(_) => "Err"
  }
}

///|
// oracle: A
// source: expected values written by hand from GDA 1.70, page 56 (Appendix A, "Operation differences", first item: the operand is rounded to precision digits with the rounding algorithm of the context) and the value of the function on the rounded operand, rounded half even (pages 30, 31, 31, note 1: the rounding setting is not used for the result). Up: 1.2345 -> 1.24, exp(1.24) = 3.4556 -> 3.46 (try_exp gave 3.42, 3.6 ulp away). Down: 1.5555 -> 1.55, ln(1.55) = 0.43825 -> 0.438, log10(1.55) = 0.19033 -> 0.190, exp(1.55) = 4.7115 -> 4.71 (try_* gave 0.445, 0.193, 4.76, beyond 1 ulp). HalfEven row: 1.2345 -> 1.23 (half even), exp(1.23) = 3.4212 -> 3.42, so the forms agree
// shares: Decimal::from_string and Decimal::to_sci_string (the printing of a Decimal)
test "issue 895: try_exp, try_ln and try_log10 round a long operand with the rounding of the context in a subset context" {
  let up = i895_ctx(GdaRoundingMode::Up)
  let down = i895_ctx(GdaRoundingMode::Down)
  let he = i895_ctx(GdaRoundingMode::HalfEven)
  let a = Decimal::from_string("1.2345").unwrap()
  let b = Decimal::from_string("1.5555").unwrap()
  assert_eq(i895_text(try_exp(a, up)), "3.46")
  assert_eq(i895_text(try_ln(b, down)), "0.438")
  assert_eq(i895_text(try_log10(b, down)), "0.190")
  assert_eq(i895_text(try_exp(b, down)), "4.71")
  assert_eq(i895_text(try_exp(a, he)), "3.42")
  // each try_ form agrees with its plain form
  assert_eq(i895_text(try_exp(a, up)), exp(a, up).value().to_sci_string())
  assert_eq(i895_text(try_ln(b, down)), ln(b, down).value().to_sci_string())
  assert_eq(
    i895_text(try_log10(b, down)),
    log10(b, down).value().to_sci_string(),
  )
  assert_eq(
    try_exp(b, down).unwrap().raised().lost_digits(),
    exp(b, down).raised().lost_digits(),
  )
}
