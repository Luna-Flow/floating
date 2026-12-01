///|
// oracle: S
// source: the three tests of the route choice and the constant `binary_ctx_div_exact_first_bits` (63), one cell per side of each test; hand-enumerated
// shares: nothing
test "the exact-first route of a quotient: the cells of its predicate, and plain division never takes it" {
  // (exact_first, scale, dividend_bits, divisor_bits) -> route
  assert_eq(binary_div_exact_first_route(true, 1, 192, 64), 1) // gap 128
  assert_eq(binary_div_exact_first_route(true, 1, 127, 64), 1) // gap 63, the constant
  assert_eq(binary_div_exact_first_route(true, 1, 126, 64), 2) // gap 62
  assert_eq(binary_div_exact_first_route(true, 1, 64, 64), 2) // gap 0
  assert_eq(binary_div_exact_first_route(true, 1, 63, 64), 0) // dividend narrower
  assert_eq(binary_div_exact_first_route(true, 0, 192, 64), 0) // scale 0
  assert_eq(binary_div_exact_first_route(true, -1, 192, 64), 0)
  assert_eq(binary_div_exact_first_route(false, 1, 192, 64), 0) // plain division
  assert_eq(binary_div_exact_first_route(false, 1, 100, 64), 0)
  assert_eq(binary_div_exact_first_route(false, 1, 64, 64), 0)
  assert_eq(binary_ctx_div_exact_first_bits, 63)
}
