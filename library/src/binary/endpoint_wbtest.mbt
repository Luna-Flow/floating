///|
fn endpoint_integer(c : BigInt, e : Int32, p : Int32) -> Binary {
  Binary::make(BinCoeff::parse(c.to_string()).unwrap(), e, p)
}

///|
// oracle: A
// source: H = 2^(p-1), x = 10H + 8, y = H + 3. Both results have
// spacing 8. The sum 11H + 11 is 3 above 11H + 8 and the difference
// 9H + 5 is 5 above 9H. Both input coefficients have p bits.
// shares: BigInt, BinCoeff::parse and Binary::make build exact operands
// and endpoints. Binary::identical compares their representations.
test "endpoint sums and differences bracket exact integers" {
  for p in [4, 53, 128, 129, 512] {
    let h = 1N << (p - 1)
    let x = endpoint_integer(5N * (h >> 2) + 1N, 3, p)
    let y = endpoint_integer(h + 3N, 0, p)
    for subtract in [false, true] {
      let low = if subtract { 9N * h } else { 11N * h + 8N }
      let down = x.add_endpoint(y, p, RoundTowardNegative, subtract~)
      let up = x.add_endpoint(y, p, RoundTowardPositive, subtract~)
      assert_true(down.identical(endpoint_integer(low >> 3, 3, p)))
      assert_true(up.identical(endpoint_integer((low >> 3) + 1N, 3, p)))
    }
  }
}

///|
fn endpoint_check(x : Binary, y : Binary, p : Int32) -> Unit raise {
  let modes : Array[BinaryRoundingMode] = [
    RoundTowardNegative,
    RoundTowardPositive,
    RoundTowardZero,
    RoundTiesToEven,
    RoundTiesToAway,
  ]
  for mode in modes {
    let ctx = BinaryContext::new(precision=p, rounding=mode)
    for subtract in [false, true] {
      let want = if subtract {
        x.sub_ctx(y, ctx).0
      } else {
        x.add_ctx(y, ctx).0
      }
      let got = x.add_endpoint(y, p, mode, subtract~)
      assert_eq(got.precision(), p)
      assert_eq(got.is_sign_minus(), want.is_sign_minus())
      assert_true(got.classify() == want.classify())
      assert_true(got.identical(want))
    }
  }
}

///|
// oracle: S
// source: add_ctx and sub_ctx in the default exponent range specify the
// endpoint value. Exercise ties, carry into a new binade, cancellation,
// unequal precisions, far gaps, signed zeros, range limits and NaNs.
// shares: the pair and coefficient kernels, context fallback and Binary
// representation. This checks dispatch and value-only rounding.
test "endpoint values match contextual results including signed zeros" {
  for p in [53, 62, 63, 64, 65, 127, 128, 129, 512] {
    let x = endpoint_integer((1N << p) - 1N, 1 - p, p)
    let y = Binary::make(BinCoeff::one(), -p, p)
    endpoint_check(x.neg(), y, p)
    endpoint_check(y, x, p)
    endpoint_check(x, x, p)
    endpoint_check(x, y, p - 1)
    endpoint_check(x, y, p + 1)
    endpoint_check(x, Binary::make(BinCoeff::one(), -p - 96, 24), p)
  }
  let tiny = Binary::make(BinCoeff::one(), binary_value_e_min - 52, 53)
  let huge = Binary::make(BinCoeff::one(), binary_value_e_max, 53)
  endpoint_check(tiny, tiny.neg(), 53)
  endpoint_check(huge, huge, 53)
  endpoint_check(Binary::negative_zero(), Binary::zero(), 53)
  endpoint_check(Binary::inf(), Binary::inf(negative=true), 53)
  endpoint_check(Binary::one(), Binary::signaling_nan(negative=true), 53)
}
