///|
// oracle: A
// source: Exact integer arithmetic. For each positive divisor d, division
//   of q*d + r by d gives q and r when 0 <= r < d. Neighbors with the
//   same low zero limb check that the other limbs are examined too.
// shares: pow10 builds BigInt powers. dec_coeff_from_bigint_repr and
//   to_bigint convert between BigInt and the representation under test.
test "coefficient division splits only exact powers of ten" {
  for shift in [8, 9, 10, 17, 18, 19, 26, 27, 28, 63, 64, 127, 128, 129, 5000] {
    let power = pow10(shift)
    for d in [power, 2N * power, power + 1000000000N] {
      let divisor = dec_coeff_from_bigint_repr(d)
      for q in [0N, 1N, 1000000001N, 12345678901234567890123456789N] {
        for r in [0N, 1N, d / 2N, d - 1N] {
          let numerator = dec_coeff_from_bigint_repr(q * d + r)
          let (quotient, remainder) = dec_coeff_div_rem_repr(numerator, divisor)
          assert_eq(quotient.to_bigint(), q)
          assert_eq(remainder.to_bigint(), r)
        }
      }
    }
  }
}

///|
// oracle: A
// source: Base-ten positional notation. 10^k has the single nonzero
//   digit 1 followed by k zeros. The predicate excludes k = 0.
// shares: BigInt pow10 constructs the input powers and dec_coeff_from_bigint_repr imports them
test "power of ten recognition checks every limb and excludes one" {
  for n in [0N, 1N, 2N, 1001N, 101000000000000000000N] {
    assert_false(is_power_of_ten_coeff(dec_coeff_from_bigint_repr(n)))
  }
  for k in 1..<=90 {
    let power = pow10(k)
    assert_true(is_power_of_ten_coeff(dec_coeff_from_bigint_repr(power)))
    assert_false(is_power_of_ten_coeff(dec_coeff_from_bigint_repr(power * 2N)))
    assert_false(is_power_of_ten_coeff(dec_coeff_from_bigint_repr(power + 1N)))
  }
}
