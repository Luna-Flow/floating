///|
// oracle: B
// source: subtract the omitted terms from the full integer product,
//   by taking the low digits of y once for each omitted row of x.
//   No carry recurrence is shared with the implementation.
// shares: dec_coeff_from_bigint_repr converts the inputs only.
// primitives: core BigInt arithmetic.
test "disjoint column ranges restore the full product with a carry merge" {
  let b = 1000000000N
  for
    size in [
      (5, 5),
      (5, 26),
      (12, 12),
      (18, 18),
      (18, 21),
      (19, 19),
      (19, 34),
      (33, 49),
    ] {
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
      let units = FixedArray::make(m + n, 0U)
      let first = Int32::max(0, k - 1)
      dec_coeff_mul_columns(a, c, units, first, m + n - 1)
      let read = () => {
        let mut value = 0N
        for i in 0..<units.length() {
          let u = units[units.length() - 1 - i]
          value = value * b + BigInt::from_int(u.reinterpret_as_int())
        }
        value
      }
      let partial = read()
      assert_eq(partial, x * y - omitted)
      let w = partial / scale
      let rows = Int32::min(m, first)
      assert_true(w * scale <= x * y)
      assert_true(x * y < (w + BigInt::from_int(rows + 1)) * scale)
      if first > 0 {
        dec_coeff_mul_columns(a, c, units, 0, first)
      }
      assert_eq(read(), x * y)
      for limb in units {
        assert_true(limb < 1000000000U)
      }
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
// source: exact integer products and remainders. For k=2 the first
//   pair has a zero guard with a nonzero omitted term. At p=52 only
//   three decimal guard places would remain after dropping two limbs,
//   so j=500 and 1000 straddle the half and whole cut at that scale.
//   For k=3 the final two-row example is below the next whole cut by
//   about 1.669 scaled units before restoration, and above it by 0.038
//   afterwards. Counting only one omitted row would accept it.
// shares: dec_coeff_from_bigint_repr and to_bigint for conversion only.
// primitives: core BigInt arithmetic and decimal rendering.
test "a vanishing guard, a short cut and two hidden rows require full rounding" {
  let b = 1000000000N
  let t = b * b * b * b
  check_decimal_word_product(t + 1N, t + 2N, 51)
  for j in [500N, 1000N] {
    check_decimal_word_product(t + b - 1N, t + j * b + b - 1N, 52)
  }
  let x = 1000000000000000000955930087992566814N
  let y = 1000000000314310860881937561870291676N
  check_decimal_word_product(x, y, 42)
  check_decimal_word_product(y, x, 42)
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

///|
// oracle: B
// source: (10^50 - 1)(10^50 - 3) has 100 digits. Appending 50
//   zeros to each input therefore produces an exactly representable
//   100-digit product after discarding exactly 100 zeros.
// shares: input and output conversion only in check_decimal_word_product.
// primitives: core BigInt arithmetic and decimal rendering.
test "dense operands with trailing zeros preserve exact product flags" {
  let p = aligned_sum_power10(50)
  let x = (p - 1N) * p
  let y = (p - 3N) * p
  check_decimal_word_product(x, y, 100)
  check_decimal_word_product(x, y + 1N, 100)
  check_decimal_word_product(x + 1N, y, 100)
}

///|
// oracle: A
// source: (B^(n+1)-1)(B^n-1) = B^(2n+1)-B^(n+1)-B^n+1.
//   Without column zero, subtract (B-1)^2. Limb 1 is then 2
//   followed by n-2 limbs of B-1. Restoring the carry B-2 must
//   clear all n-1 positions, then increment the next one.
// shares: nothing.
test "restoring one omitted column propagates through a long run of nines" {
  for n in [5, 12, 17, 18, 19, 112] {
    let a = FixedArray::make(n + 1, 999999999U)
    let b = FixedArray::make(n, 999999999U)
    let units = FixedArray::make(2 * n + 1, 0U)
    dec_coeff_mul_columns(a, b, units, 1, 2 * n)
    assert_eq(units[0], 0U)
    assert_eq(units[1], 2U)
    for i in 2..<n {
      assert_eq(units[i], 999999999U)
    }
    assert_eq(units[n], 999999998U)
    assert_false(dec_coeff_high_product_safe(units[2], 1))
    dec_coeff_mul_columns(a, b, units, 0, 1)
    assert_eq(units[0], 1U)
    for i in 1..<n {
      assert_eq(units[i], 0U)
    }
    assert_eq(units[n], 999999999U)
    assert_eq(units[n + 1], 999999998U)
    for i in (n + 2)..<units.length() {
      assert_eq(units[i], 999999999U)
    }
  }
}

///|
// oracle: A
// source: For f+1<n the sum below column f in the all-nines product
//   (B^(n+1)-1)(B^n-1) is 1+(f*(B-1)-1)*B^f. Before the merge,
//   limb f is f+1, the next is B-f. Its residue is exactly 5000-f,
//   the first rejected endpoint. The two-limb carry f*B-f-1 must
//   clear both limbs and every subsequent nine through column n-1.
// shares: nothing.
test "a folded low triangle sends both carry limbs through the high product" {
  for n in [19, 31, 32, 33, 48, 112, 191] {
    let a = FixedArray::make(n + 1, 999999999U)
    let b = FixedArray::make(n, 999999999U)
    for f in [2, 15, 16, n - 2] {
      let units = FixedArray::make(2 * n + 1, 0U)
      dec_coeff_mul_columns(a, b, units, f, 2 * n)
      assert_eq(units[f], (f + 1).reinterpret_as_uint())
      assert_eq(units[f + 1], (1000000000 - f).reinterpret_as_uint())
      assert_false(dec_coeff_high_product_safe(units[f + 1], f))
      dec_coeff_mul_columns(a, b, units, 0, f)
      assert_eq(units[0], 1U)
      for i in 1..<n {
        assert_eq(units[i], 0U)
      }
      assert_eq(units[n], 999999999U)
      assert_eq(units[n + 1], 999999998U)
      for i in (n + 2)..<units.length() {
        assert_eq(units[i], 999999999U)
      }
    }
  }
}

///|
// oracle: B
// source: exact product divided by its decimal scale with all rounding modes.
// shares: input and output conversion only.
// primitives: core BigInt arithmetic in check_decimal_word_product.
test "rounded folded columns retain exact flags across a half and a power of ten" {
  for n in [19, 33, 112] {
    let b = aligned_sum_power10(9 * n)
    let x = b - 1N
    let y = b / 2N
    for rhs in [y - 1N, y, y + 1N, b - 17N] {
      check_decimal_word_product(x, rhs, 9 * n)
    }
    check_decimal_word_product(x, b, 9 * n)
  }
}

///|
// oracle: B
// source: For two dense n-limb coefficients of repeated threes and
//   sixes, the true units digit is eight. A zero low limb proves a
//   triangle was skipped. Compare all signs and roundings independently.
// shares: input and output conversion only.
// primitives: core BigInt arithmetic in check_decimal_word_product.
test "folded columns can certify a rounded product with a nonzero tail" {
  for n in [19, 33, 112, 191] {
    let x = (aligned_sum_power10(9 * n) - 1N) / 3N
    let y = x * 2N
    let a = dec_coeff_from_bigint_repr(x)
    let b = dec_coeff_from_bigint_repr(y)
    let partial = dec_coeff_schoolbook_units(a, b, first=n - 2)
    assert_eq(partial[0], 0U)
    assert_true(dec_coeff_high_product_safe(partial[n - 1], n - 2))
    check_decimal_word_product(x, y, 9 * n)
  }
}
