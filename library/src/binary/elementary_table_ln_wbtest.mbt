///|
// oracle: B, S
// source: B: enclose each nonzero log with the original fixed-point series at 128 extra bits. S: every supported high-word window must recover the unique floor from both endpoints. The three zero rows add nothing.
// shares: Coeff arithmetic and fixed_scaled_floor. The reference uses binary_ln_artanh_loop, independent of the integer generator.
// primitives: binary_ln_unit_fixed_bounds is the original untabled enclosure.
test "ln table windows agree with the series" {
  assert_eq(binary_ln_table_words.length(), 44 * 130)
  for level in 0..<3 {
    let k = 3 * (level + 1)
    let zero = FixedArray::make(130, 0UL)
    binary_ln_table_add(zero, level, 0)
    assert_true(bin_coeff_from_words(zero, 130).is_zero())
    for j in 1..<=7 {
      let value = Binary::make_coeff(
        Coeff::from_uint64(((1 << k) + j).to_uint64()),
        -k,
        k + 1,
      )
      let (lo, hi) = binary_ln_unit_fixed_bounds(value, 8448).unwrap()
      for len in 4..<=130 {
        let lower = fixed_scaled_floor(lo, len * 64)
        let upper = fixed_scaled_floor(hi, len * 64)
        assert_eq(lower.compare(upper), 0)
        let row = FixedArray::make(len, 0UL)
        binary_ln_table_add(row, level, j)
        assert_eq(lower.compare(bin_coeff_from_words(row, len)), 0)
      }
    }
  }
}

///|
// oracle: B, S
// source: B: the independent series at 256 more bits encloses the exact log. Test exact reduction points and their two neighbours, covering a zero remainder and nonzero remainders on both sides. S: operands too close to 1, above the unit interval or wider than the work precision must be declined.
// shares: Coeff arithmetic, Binary construction and ordering, and the untabled series for the reference.
// primitives: binary_ln_unit_bounds_series gives the reference, burst_test_contains compares the bounds.
test "ln table rectangle contains the series around reduction boundaries" {
  for work in [192, 576, 2112, 4096, 8256, 8272, 8290] {
    for
      pair in [
        (8, 64, 513),
        (8, 64, 519),
        (9, 64, 512),
        (13, 65, 517),
        (15, 68, 513),
      ] {
      let prefix = Coeff::from_uint64((pair.0 * pair.1 * pair.2).to_uint64()).shift_left(
        work - 19,
      )
      let one = Coeff::one()
      for c in [prefix.sub_checked(one).unwrap(), prefix, prefix.add(one)] {
        let value = Binary::make_coeff(c, 1 - work, work)
        let result = binary_ln_unit_table_bounds(value, work)
        if pair.0 == 8 && pair.1 == 64 && pair.2 == 513 && c.compare(prefix) < 0 {
          assert_true(result is None)
          continue
        }
        let reference = binary_ln_unit_bounds_series(value, work + 256).unwrap()
        assert_true(burst_test_contains(result.unwrap(), reference))
      }
    }
  }
  for
    x in [
      Binary::one_raw(precision=576),
      Binary::from_int_raw(2, precision=576),
      Binary::from_int_raw(-1, precision=576),
      burst_test_value(580, 1, false, 12345UL),
    ] {
    assert_true(binary_ln_unit_table_bounds(x, 576) is None)
  }
}

///|
// oracle: B, S
// source: B: exact full integer multiplication with a final right shift bounds the product from above with at most one unit of difference. S: test the full and triangular routes, aliased output, displaced second operand and long carry chains.
// shares: limb-to-coefficient conversion and limb rows. The reference computes the full product and has no high-column truncation.
// primitives: Coeff multiplication, right shift and subtraction.
test "ln table high product loses at most one integer unit" {
  let mut state = 0x4aa12ef99UL
  for whole in [1, 8, 23, 24, 25, 32, 63, 65, 127, 130, 192, 256] {
    for off in [0, 1, 3] {
      for pattern in [0, 1, 2] {
        let n = whole
        let w = Int32::max(1, whole - off)
        let x = FixedArray::make(n, 0UL)
        let y = FixedArray::make(w + off, 0UL)
        let q = FixedArray::make(w, 0UL)
        for i in 0..<n {
          state = state * 6364136223846793005UL + 1UL
          x[i] = if pattern == 0 { 0xffff_ffff_ffff_ffffUL } else { state }
        }
        for i in 0..<w {
          state = state * 6364136223846793005UL + 1UL
          let t = if pattern == 2 { state } else { 0xffff_ffff_ffff_ffffUL }
          y[i + off] = t
          q[i] = t
        }
        let exact = bin_coeff_from_words(x, n)
          .mul(bin_coeff_from_words(q, w))
          .shift_right(whole * 64)
        let scratch = FixedArray::make(n + w, 0xffff_ffff_ffff_ffffUL)
        let len = binary_ln_table_product(x, x, n, y, off, w, scratch, whole)
        let got = bin_coeff_from_words(x, len)
        assert_true(exact.sub_checked(got).unwrap().bit_length() <= 1)
      }
    }
  }
}

///|
// oracle: S
// source: the first scalar work precision is p+64. The C native table route accepts 192 through 8290 bits inclusive, with the same bounds on later refinements.
// shares: the table enclosure under test. This checks the selection limits.
test "ln table working precision limits" {
  let x = Binary::make_coeff(Coeff::from_uint64(3UL), -1, 2)
  for w in [191, 8291, 16448] {
    assert_true(binary_ln_unit_table_bounds(x, w) is None)
  }
  for w in [192, 4160, 4161, 8256, 8257, 8272, 8290] {
    assert_true(binary_ln_unit_table_bounds(x, w) is Some(_))
  }
}

///|
/// Enclose 2^bits ln(1 + x) for x = a/2^s in (0, 1/4) by the
/// alternating series. The floored powers lose less than two units
/// (one plus 1/4 of the previous deficit), each divided term less than
/// three. Power n vanishes by ceil(bits/2). Its exact value is then
/// below two, so the first omitted term and the tail are below one.
fn ln_table_alternating(a : Int32, s : Int32, bits : Int32) -> (BigInt, BigInt) {
  let zero = BigInt::from_int(0)
  let factor = BigInt::from_int(a)
  let mut power = BigInt::from_int(1) << bits
  let mut total = zero
  let mut n = 0
  while power > zero {
    n += 1
    power = (power * factor) >> s
    let term = power / BigInt::from_int(n)
    total = if n % 2 == 1 { total + term } else { total - term }
  }
  let radius = BigInt::from_int(3 * n + 1)
  (total - radius, total + radius)
}

///|
// oracle: B
// source: 2 atanh(a/(2^(s+1)+a)) = ln(1+a/2^s). The alternating series on core BigInt encloses this log before any rounding to a Binary.
// shares: sites_coeff and series_big convert the kernel inputs and output only. The reference uses the original a and s.
// primitives: core BigInt multiplication, shifts, addition, subtraction and integer division are independent of the coefficient and limb kernels.
test "ln table integer residual bounds before rounding" {
  let one = BigInt::from_int(1)
  for f in [256, 1472, 1536, 8320] {
    // Near the upper reduction limit, an exact whole-word scale step
    // (k = 32), and a nonzero residual whose square rounds down to zero.
    // At f = 1536 the last two inputs have k = 191 and 192. They need
    // five and four terms, hence three blocks and two blocks respectively.
    for (a, s) in [(4095, 21), (1, 31), (3, f / 2 + 1), (1, 190), (1, 191)] {
      let numerator = BigInt::from_int(a)
      let z = (numerator << f) / ((one << (s + 1)) + numerator)
      let (sum, err) = binary_ln_table_sum(sites_coeff(z), f).unwrap()
      let (lo, hi) = ln_table_alternating(a, s, f + 64)
      // 64 guard bits and the factor two in ln(1+x) = 2 atanh(z).
      let lower = series_big(sum)
      let upper = lower + BigInt::from_int(err)
      if lower << 65 > lo || upper << 65 < hi {
        fail("ln residual outside its integer bounds at f=\{f}, a=\{a}, s=\{s}")
      }
    }
  }
}

///|
// oracle: B, S
// source: B: ln((9/8)(1+4095/2^21)) by the core BigInt alternating series on the whole argument minus one. S: the table accepts work 8290 and declines 8291.
// shares: series_big reads the endpoint coefficients. Binary::make_coeff constructs the input, independently of the reference arithmetic.
// primitives: core BigInt integer operations do not call the table, AGM, or coefficient kernels.
test "ln table final precision and fallback enclose a nonzero residual" {
  let numerator = 9 * ((1 << 21) + 4095)
  let value = Binary::make_coeff(
    Coeff::from_uint64(numerator.to_uint64()),
    -24,
    25,
  )
  let table = binary_ln_unit_table_bounds(value, 8290).unwrap()
  assert_true(binary_ln_unit_table_bounds(value, 8291) is None)
  let fallback = binary_ln_unit_bounds(value, 8291, entry=true).unwrap()
  let bits = 8320 + 64
  let (lo, hi) = ln_table_alternating(numerator - (1 << 24), 24, bits)
  for (low, high) in [table, fallback] {
    for endpoint in [low, high] {
      assert_true(
        endpoint.classify() == FpClass::Finite &&
        endpoint.signum() == Sign::Positive,
      )
      assert_true(bits + endpoint.exponent2() >= 0)
    }
    assert_true(
      series_big(low.coefficient_()) << (bits + low.exponent2()) <= lo,
    )
    assert_true(
      series_big(high.coefficient_()) << (bits + high.exponent2()) >= hi,
    )
  }
}

///|
// oracle: A
// source: B=2^64, X=B+3, D=15, d=3. The low quotient word is
// (B-1)/15. The remainder (3-(B-1)) mod B is 4 and contributes 1.
// Adding (B-1)/3 makes both low words all ones before this correction.
// shares: FixedArray literals hold the input and the observed limbs.
test "ln quotient remainder wraps before a carry crosses two words" {
  let sum : FixedArray[UInt64] = [
    0xaaaa_aaaa_aaaa_aaaaUL, 0xffff_ffff_ffff_ffffUL, 0UL,
  ]
  let q : FixedArray[UInt64] = [9UL, 7UL, 0x1111_1111_1111_1111UL, 0UL, 0UL]
  binary_ln_table_add_quotient(sum, q, 2, 3UL, 3UL, 5UL)
  assert_eq(sum[0], 0UL)
  assert_eq(sum[1], 0UL)
  assert_eq(sum[2], 1UL)
}

///|
// oracle: B
// source: For P=2^(64*length-12)-1, independently shift and divide
// each term as a BigInt. Compare every live block before Horner, including
// zero step, one- and two-term tails and the largest denominator 831.
// shares: series_big_of_words reconstructs the result by positional weights.
// primitives: Core BigInt shifts and integer division do not call the limb
// kernels. The literal carry example above checks the low-word correction.
test "ln grouped block contributions equal separate integer floors" {
  let mask = 0xffff_ffff_ffff_ffffUL
  for
    (limbs, length, terms, m, step, j) in [
      (4, 3, 1, 1, 0, 0),
      (8, 8, 5, 1, 0, 0),
      // The next group starts at beta = 3. Lengths 6, 8 and 10 leave
      // exactly zero, one and two steps there, with terms still available.
      (11, 6, 6, 1, 2, 0),
      (11, 7, 6, 1, 2, 0),
      (11, 8, 6, 1, 2, 0),
      (11, 10, 6, 1, 2, 0),
      (24, 21, 13, 3, 2, 2),
      (24, 24, 25, 5, 2, 0),
      (130, 124, 379, 19, 6, 17),
      // At N = 416, m = 19 puts 831 alone in block 21 for j = 16.
      // Synthetic widths 16 and 20 put it second and third respectively.
      (130, 130, 416, 16, 5, 15),
      (130, 130, 416, 20, 6, 15),
      (130, 130, 416, 19, 5, 16),
      (130, 128, 416, 19, 5, 18),
    ] {
    let power = FixedArray::make(limbs, mask)
    power[length - 1] = mask >> 12
    let quotient = FixedArray::make(limbs, mask)
    let blocks = (terms + m - 1) / m
    let sums : Array[FixedArray[UInt64]] = Array::makei(blocks, fn(beta) {
      let width = limbs - beta * step
      let sum = FixedArray::make(width, mask)
      sum[width - 1] = 0UL
      sum
    })
    binary_ln_table_groups(sums, power, length, quotient, terms, m, step, j)
    let p = (1N << (64 * length - 12)) - 1N
    for beta in 0..<blocks {
      let drop = beta * step
      let prior = (1N << (64 * (limbs - drop - 1))) - 1N
      let n = beta * m + j
      let term = if n < terms {
        (p >> (64 * drop)) / BigInt::from_int(2 * n + 1)
      } else {
        0N
      }
      assert_true(series_big_of_words(sums[beta]) == prior + term)
    }
    for i in 0..<limbs {
      assert_eq(power[i], if i == length - 1 { mask >> 12 } else { mask })
    }
  }
}

///|
// oracle: B
// source: With m = 20 and j = 15 the last group has divisors 751, 791,
//   831. Let X be the highest surviving slice of P. The three expected
//   terms are the individual floors of X shifted by 12, 6 and 0 words.
//   In the last term X can have zero group quotient, a quotient ending
//   in two all-one words or an exact division with zero low words.
// shares: series_big_of_words reconstructs the accumulated limbs.
// primitives: core BigInt shifts, remainder and division are independent
//   of the quotient and multiply-add kernels.
test "ln last triple recovers the correction at the largest odd divisor" {
  let d = 751N * 791N * 831N
  let base = 1N << 64
  for q in [0N, (1N << 128) - 1N] {
    // 830 and 831 straddle the first correction. D - 1 gives the
    // largest correction. D advances the quotient and leaves no remainder.
    for tail in [830N, 831N, d - 1N, d] {
      let x = q * d + tail
      let length = if q == 0N { 121 } else { 123 }
      let power = FixedArray::make(130, 0UL)
      for i in 120..<length {
        power[i] = ((x >> (64 * (i - 120))) % base).to_uint64()
      }
      let quotient = FixedArray::make(130, 0xffff_ffff_ffff_ffffUL)
      let sums : Array[FixedArray[UInt64]] = Array::makei(21, fn(beta) {
        FixedArray::make(130 - 6 * beta, 0UL)
      })
      binary_ln_table_groups(sums, power, length, quotient, 416, 20, 6, 15)
      for (beta, bits, odd) in [(18, 768, 751), (19, 384, 791), (20, 0, 831)] {
        let expected = (x << bits) / BigInt::from_int(odd)
        assert_true(series_big_of_words(sums[beta]) == expected)
      }
    }
  }
}
