///|
// oracle: A
// source: 2^15 / 2^16 is the only chunk of x = 1/2. At F = 22,000,000 and n <= 1,000,000 its first omitted exponential term is at least 2^(F-n)/n! > 2^1,000,000 fixed-point units since each factor in n! is below 2^20.
// shares: Coeff::from_uint64 creates the numerator. This test never constructs the splitting tree.
test "the first omitted term must be small enough for the stage slack" {
  let chunk = Coeff::from_uint64(32768UL)
  assert_true(fixed_split_terms(chunk, 16, 22_000_000) is None)
  assert_true(
    burst_split_stage(chunk, 16, 22_000_000, burst_no_mutation) is None,
  )
  assert_true(
    burst_trig_split_stage_real(chunk, 16, 22_000_000, burst_trig_no_mutation)
    is None,
  )
}

///|
// oracle: A
// source: for an s-bit chunk, the term bound is sum floor(log2(i)) over 1..n. At n = 1,000,000 the first 19 complete groups contribute sum k*2^k for 0<=k<19 and the partial group contributes 19*(1000000-2^19+1), giving 17,951,445. One term earlier the sum is 19 smaller. A chunk one bit shorter gains another n bits.
// shares: Coeff::one supplies the numerator. Counts and thresholds were worked out from the integer sums independently of the library.
test "the last allowed term count is accepted exactly when sufficient" {
  let one = Coeff::one()
  assert_true(fixed_split_terms(one, 1, 17_951_426) == Some(999_999))
  assert_true(fixed_split_terms(one, 1, 17_951_445) == Some(1_000_000))
  assert_true(fixed_split_terms(one, 1, 17_951_446) is None)
  assert_true(fixed_split_terms(one, 2, 18_951_445) == Some(1_000_000))
  assert_true(fixed_split_terms(one, 2, 18_951_446) is None)
}
