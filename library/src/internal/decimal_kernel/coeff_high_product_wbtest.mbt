///|
// oracle: B
// source: subtract the omitted terms from the full integer product,
//   by taking the low digits of y once for each omitted row of x.
//   No carry recurrence is shared with the implementation.
// shares: dec_coeff_from_bigint_repr converts the inputs only.
// primitives: core BigInt arithmetic.
test "short high columns omit exactly the low triangle and one guard digit" {
  let b = 1000000000N
  for size in [(5, 5), (5, 26), (12, 12), (18, 18), (18, 21)] {
    let (m, n) = size
    let x = aligned_sum_power10(9 * m) - 17N
    let y = aligned_sum_power10(9 * n) - 23N
    guard dec_coeff_from_bigint_repr(x) is DecCoeff::Limbs(a, _) &&
      dec_coeff_from_bigint_repr(y) is DecCoeff::Limbs(c, _) else {
      abort("expected two limb coefficients")
    }
    for k in [0, 2, 3, m - 1, m, m + 2, m + n - 1] {
      let scale = aligned_sum_power10(9 * k)
      let mut place = 1N
      let mut omitted = 0N
      for _ in 0..<Int32::max(0, Int32::min(m, k - 1)) {
        let row = x / place % b
        omitted += row * place * (y % (scale / (place * b)))
        place *= b
      }
      // Start with a nonzero sentinel, including the final carry slot.
      let units = Array::make(m + n - k, 1000000000U)
      dec_coeff_mul_columns_short(a, m, c, n, units, k)
      let mut w = 0N
      for i in 0..<units.length() {
        let u = units[units.length() - 1 - i]
        assert_true(u < 1000000000U)
        w = w * b + BigInt::from_int(u.reinterpret_as_int())
      }
      assert_eq(w, (x * y - omitted) / scale)
      let rows = Int32::max(0, Int32::min(m, k - 1))
      assert_true(w * scale <= x * y)
      assert_true(x * y < (w + BigInt::from_int(rows + 1)) * scale)
    }
  }
}

///|
// oracle: B
// source: x=B^4+B-1, y=B^4+j*B+B-1 and k=2. The guard column
//   contributes floor((B-1)*j/B)=j-1 and the missing low product is
//   (B-1)^2. The true scaled value is W+2-(j+2)/B+1/B^2.
//   Thus j=5000 and j=10000 cross the next half or whole boundary.
//   A separate pair has an exact halfway remainder or is exact.
// shares: dec_coeff_from_bigint_repr and to_bigint for conversion only.
// primitives: core BigInt arithmetic in check_decimal_word_product.
test "ambiguous high products fall back before crossing a decimal half" {
  let b = 1000000000N
  let t = b * b * b * b
  let x = t + b - 1N
  for j in [1, 2, 4999, 5000, 5001, 5002, 9999, 10000, 10001] {
    let y = t + BigInt::from_int(j) * b + b - 1N
    let safe = j == 2 || j == 4999 || j == 5002 || j == 9999
    assert_eq(
      dec_coeff_high_product_safe((j - 1).reinterpret_as_uint(), 1),
      safe,
    )
    check_decimal_word_product(x, y, 51)
    check_decimal_word_product(y, x, 51)
  }
  for tail in [0N, 4999N, 5000N, 5001N, 15000N] {
    check_decimal_word_product(t + b * b, t + tail, 51)
  }
  for rows in 1..<=18 {
    assert_false(dec_coeff_high_product_safe(0U, rows))
    assert_true(dec_coeff_high_product_safe(1U, rows))
    assert_true(
      dec_coeff_high_product_safe((4999 - rows).reinterpret_as_uint(), rows),
    )
    assert_false(
      dec_coeff_high_product_safe((5000 - rows).reinterpret_as_uint(), rows),
    )
  }
}

///|
// oracle: B
// source: complete BigInt products, division and exact remainder in
//   all modes and signs. Include sparse products, equal operands, zero,
//   different lengths, both ends of the short-column range and k=1/2.
// shares: dec_coeff_from_bigint_repr and to_bigint for conversion only.
// primitives: core BigInt arithmetic and decimal rendering.
test "rounded products retain full digits across column and sparse routes" {
  for shape in [(37, 37), (38, 110), (100, 100), (162, 171), (163, 180)] {
    let (a, b) = shape
    let high = aligned_sum_power10(a)
    let low = aligned_sum_power10(b)
    let x = high / 3N + 123N
    let y = low / 7N + 456N
    for p in [1, 17, 34, 51, 100, a + b - 24, a + b - 23, a + b - 22, a + b] {
      check_decimal_word_product(x, y, p)
      check_decimal_word_product(y, x, p)
      check_decimal_word_product(high - 1N, low - 3N, p)
      check_decimal_word_product(high / 10N + 1N, low / 10N + 7N, p)
    }
    check_decimal_word_product(x, x, a)
    check_decimal_word_product(0N, y, b)
  }
}
