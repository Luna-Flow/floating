///|
// oracle: A
// source: By hand from the package order for Compare. Signed zeros
//   compare equal, 0 < 1 and the unsigned coefficients order 0 before 1.
// shares: The public zero, negative_zero and one constructors supply inputs
test "ordered dot methods remain callable from a client package" {
  let b = @binary.Binary::negative_zero()
  let b0 = @binary.Binary::zero()
  assert_true(b.op_lt(@binary.Binary::one()))
  assert_true(b.op_le(b0))
  assert_true(b.op_ge(b0))
  assert_false(b.op_gt(b0))
  let c = @binary.BinCoeff::one()
  let c0 = @binary.BinCoeff::zero()
  assert_false(c.op_lt(c0))
  assert_false(c.op_le(c0))
  assert_true(c.op_ge(c0))
  assert_true(c.op_gt(c0))
  let d = @decimal.Decimal::negative_zero()
  let d0 = @decimal.Decimal::zero()
  assert_false(d.op_lt(d0))
  assert_true(d.op_le(d0))
  assert_true(d.op_ge(d0))
  assert_true(@decimal.Decimal::one().op_gt(d))
  let g = @decimal_gda.Decimal::negative_zero()
  let g0 = @decimal_gda.Decimal::zero()
  assert_true(g.op_lt(@decimal_gda.Decimal::one()))
  assert_true(g.op_le(g0))
  assert_true(g.op_ge(g0))
  assert_false(g.op_gt(g0))
}
