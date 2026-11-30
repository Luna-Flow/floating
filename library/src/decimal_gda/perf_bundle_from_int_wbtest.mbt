///|
// `Decimal::from_int_raw` builds an integer of at most `precision` digits
// directly; the route through `BigInt` and the generic rounding
// (`from_int_raw_reference`) is the reference. Compared in full
// (`add_plain_same_decimal`: class, sign, exponent, coefficient and its storage
// variant, stored precision).

///|
let from_int_values : Array[Int32] = [
  0, 1, -1, 2, 9, -9, 10, -10, 11, 99, 100, 101, 999, -999, 1000, 9999, 10000, 99999,
  100000, 999999, 1000000, 9999999, 10000000, 99999999, 100000000, 999999999, -999999999,
  1000000000, 1999999999, 2000000000, 2147483647, -2147483647, -2147483648, 1234567890,
  -1234567890,
]

///|
let from_int_precisions : Array[Int32] = [
  -3, 0, 1, 2, 3, 4, 5, 8, 9, 10, 11, 12, 18, 19, 34,
]

///|
// oracle: E
// source: the BigInt route of from_int_raw (from_int_raw_reference), the previous implementation, compared in full (class, sign, exponent, coefficient and its storage variant, stored precision)
// shares: BigInt::from_int, decimal_from_integer_parts, finite_with_exponent_repr
// underneath: the BigInt route has level A oracles on these inputs: the hand-derived values of perf_bundle_oracle_wbtest.mbt (from_int of 0, 12345 at precision 3, Int32 minimum at precision 5) and the decTest rows of compare, which read decimal_compare_result
test "from_int_raw direct route equals the BigInt route on the digit-count boundaries" {
  let mut checked = 0
  for n in from_int_values {
    for p in from_int_precisions {
      let direct = Decimal::from_int_raw(n, precision=p)
      let reference = from_int_raw_reference(n, precision=p)
      if !add_plain_same_decimal(direct, reference) {
        fail("from_int_raw differs for \{n} at precision \{p}")
      }
      checked += 1
    }
  }
  assert_eq(checked, from_int_values.length() * from_int_precisions.length())
}

///|
// oracle: E
// source: the BigInt route of from_int_raw (from_int_raw_reference), the previous implementation of decimal_compare_result
// shares: finite_precision_for_default, finite_with_exponent_repr
// underneath: the compare rows of the official decTest corpus (gate stage DECIMAL_GDA, level A) and the hand-derived values of perf_bundle_oracle_wbtest.mbt
test "decimal_compare_result gives -1, 0, 1 as the BigInt route does" {
  let ctx = GdaContext::new(precision=7).decimal_context()
  for v in [-1, 0, 1] {
    let a = decimal_compare_result(v, ctx)
    let b = from_int_raw_reference(
      v,
      precision=finite_precision_for_default(ctx),
    )
    assert_true(add_plain_same_decimal(a, b))
  }
}
