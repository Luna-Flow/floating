///|
fn check_pi_fraction(
  rounded : Result[(Binary, BinaryFlags), @def.ArithmeticError],
  expected : String,
) -> Unit raise {
  let (value, flags) = rounded.unwrap()
  assert_eq(value.to_hex(), expected)
  assert_eq(value.precision(), 128)
  assert_eq(flags.to_testfloat_bits(), 1)
  assert_false(flags.not_computed())
}

///|
// oracle: A
// source: IEEE 754-2019 9.2.1 gives the angles at the endpoints and
//   infinities. Python Decimal at 165 digits evaluated Machin's formula,
//   16 atan(1/5) - 4 atan(1/239), and rounded each multiple of pi to a
//   128-bit significand toward the specified infinity. All are irrational.
// shares: the constructors supply inputs, to_hex and flag accessors read outputs
test "directed rounding of signed pi fractions retains the outer endpoint" {
  let down = BinaryContext::new(precision=128, rounding=RoundTowardNegative)
  let up = BinaryContext::new(precision=128, rounding=RoundTowardPositive)
  let pos = Binary::inf()
  let neg = Binary::inf(negative=true)
  let one = Binary::one()
  check_pi_fraction(
    one.neg().try_acos_ctx(down),
    "0xc90fdaa22168c234c4c6628b80dc1cd1p-126",
  )
  check_pi_fraction(
    one.try_asin_ctx(up),
    "0x6487ed5110b4611a62633145c06e0e69p-126",
  )
  check_pi_fraction(
    one.neg().try_asin_ctx(down),
    "-0x6487ed5110b4611a62633145c06e0e69p-126",
  )
  check_pi_fraction(
    pos.try_atan_ctx(down),
    "0xc90fdaa22168c234c4c6628b80dc1cd1p-127",
  )
  check_pi_fraction(
    neg.try_atan_ctx(up),
    "-0xc90fdaa22168c234c4c6628b80dc1cd1p-127",
  )
  check_pi_fraction(
    neg.try_atan2_ctx(pos, down),
    "-0x6487ed5110b4611a62633145c06e0e69p-127",
  )
  check_pi_fraction(
    pos.try_atan2_ctx(neg, up),
    "0x96cbe3f9990e91a79394c9e8a0a5159dp-126",
  )
  check_pi_fraction(
    neg.try_atan2_ctx(neg, up),
    "-0x25b2f8fe6643a469e4e5327a28294567p-124",
  )
}
