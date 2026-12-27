///|
/// Deterministic pseudo-random value of exactly `bits` bits (top bit set).
fn bin_coeff_sqrt_test_value(bits : Int32, seed : UInt64) -> BigInt {
  let mut state = seed * 6364136223846793005UL + 1442695040888963407UL
  let mut value = 0N
  let mut produced = 0
  while produced < bits {
    state = state * 6364136223846793005UL + 1442695040888963407UL
    value = (value << 32) | BigInt::from_uint64(state >> 32)
    produced += 32
  }
  let trimmed = value >> (produced - bits)
  trimmed | (1N << (bits - 1))
}

///|
fn bin_coeff_check_nearest(
  value : BigInt,
  scale : Int32,
  precision : Int32,
) -> Unit raise {
  let n = value << scale
  let root = bin_coeff_test_integer_sqrt_floor(n)
  let twice = 2N * root + 1N
  let up = 4N * n > twice * twice
  let expected = if root.bit_length() == precision {
    if up {
      root + 1N
    } else {
      root
    }
  } else {
    let tail = if up { 3N } else if n == root * root { 0N } else { 1N }
    4N * root + tail
  }
  let words = bin_words_sqrt_scaled_rounded(
    bin_coeff_test_from_bigint(value),
    scale,
    precision,
  )
  bin_coeff_test_assert_matches(
    bin_coeff_from_words(words, words.length()),
    expected,
  )
}

///|
// oracle: B
// source: Newton's floor root on core BigInt and a squared midpoint
// comparison. Exercise both block shapes, shifts, exact squares, both
// sides of each rounding boundary and a carry out of the highest limb.
// shares: Coeff input conversion and decimal output comparison.
// primitives: core BigInt multiplication, division and shifts.
test "nearest array root at word boundaries and with guard bits" {
  for p in [128, 129, 191, 192, 193, 255, 256, 257, 320, 384, 512, 2048, 8192] {
    let value = bin_coeff_sqrt_test_value(p, p.to_uint64())
    for scale in [p - 1, p] {
      bin_coeff_check_nearest(value, scale, p)
      bin_coeff_check_nearest(value, scale, p - 1)
    }
  }
  for p in [192, 256, 320, 512] {
    for r in [(1N << p) - 1N, (1N << (p - 1)) + 5N] {
      let square = r * r
      for n in [square, square + r, square + r + 1N, square + 2N * r] {
        bin_coeff_check_nearest(n, 0, p)
      }
    }
  }
}

///|
// oracle: B
// source: N = (h X + q)^2 + u X + a0 - q^2, h = X/2. The quotient
// estimate is q before capping. The first three rows retain, raise
// and lower the estimate. Then check a near midpoint, a carry,
// a borrow, a capped quotient and the four inclusive bounds.
// shares: word conversion and the recursive step under test.
// primitives: core BigInt arithmetic and the Newton oracle above.
test "nearest root shortcut decisions and exact remainder fallbacks" {
  let x = 1N << 128
  let h = x >> 1
  let large = 7N * (x >> 3)
  let unit = x >> 30
  let three_quarters = 3N * (x >> 2)
  let q_near = three_quarters + 1N
  let u_near = x >> 4
  let rows = [
    (1N, 0N, 0N, true),
    (1N, three_quarters, 0N, true),
    (large + 1N, 0N, 0N, true),
    (1N, h, 0N, false),
    ((1N << 64) - 1N, three_quarters, 0N, false),
    (large, 0N, 0N, false),
    (x, 0N, 0N, false),
    // With q = 1, D = u X + a0 - 1. At u = h the two
    // neighbours of the upper midpoint have D = s and s+1.
    (1N, h, 2N, false),
    (1N, h, 3N, false),
    // At q_near, q^2 - s = X^2/16 + 3X/4. D = -s and -s+1
    // straddle the lower midpoint, with the same leading bits.
    (q_near, u_near, three_quarters, false),
    (q_near, u_near, three_quarters + 1N, false),
    // A = root_top. For q = 1, partial_top - square = floor(u / unit).
    // The first row attains high = A with all ignored u and a0 bits set.
    // The last two are just below and at low = A+1.
    (1N, h - 1N, x - 1N, true),
    (1N, h + 4N * unit - 1N, 0N, false),
    (1N, h + 4N * unit, 0N, true),
    // At q_near and u_near, partial_top - square = -A. Vary u by whole
    // units to hit high = -A-1 and low = -A and their inner
    // neighbours where the shortcut cannot decide.
    (q_near, u_near - 2N * unit, 0N, true),
    (q_near, u_near - unit, 0N, false),
    (q_near, u_near + 2N * unit, 0N, false),
    (q_near, u_near + 3N * unit, 0N, true),
    // Maximal 30-bit square prefix. No increment is required.
    (x - 1N, x - 1N, x - 1N, true),
  ]
  for row in rows {
    let (q, u, a0, quick) = row
    let n = (h * h * x + 2N * h * q + u) * x + a0
    let source = bin_coeff_words_shifted(bin_coeff_test_from_bigint(n), 0, 8)
    let before = source.copy()
    let (words, rest) = bin_coeff_sqrt_words_recursive(
      source,
      0,
      8,
      nearest_only=true,
    )
    assert_eq(rest.length() == 0, quick)
    let floor = bin_coeff_test_integer_sqrt_floor(n)
    let residual = n - floor * floor
    let expected = if quick && residual > floor { floor + 1N } else { floor }
    bin_coeff_test_assert_matches(bin_coeff_from_words(words, 4), expected)
    if !quick {
      bin_coeff_test_assert_matches(bin_coeff_from_words(rest, 5), residual)
    }
    bin_coeff_check_nearest(n, 0, 256)
    // The in-place finisher must be free to overwrite every output
    // word without changing the radicand or another call's result.
    let value = bin_coeff_from_words(source, 8)
    let first = bin_words_sqrt_scaled_rounded(value, 0, 256)
    let second = bin_words_sqrt_scaled_rounded(value, 0, 256)
    assert_false(physical_equal(first, source))
    assert_false(physical_equal(second, source))
    assert_false(physical_equal(first, second))
    assert_eq(first, second)
    assert_eq(source, before)
  }
  // An odd number of root words makes R = 2^64 X. A nonzero
  // quotient with a large u must still round upward.
  let narrow = 1N << 64
  let n = (h * h * narrow + 2N * h + 3N * (x >> 2)) * narrow
  let source = bin_coeff_words_shifted(bin_coeff_test_from_bigint(n), 0, 6)
  let (words, rest) = bin_coeff_sqrt_words_recursive(
    source,
    0,
    6,
    nearest_only=true,
  )
  assert_eq(rest.length(), 0)
  bin_coeff_test_assert_matches(bin_coeff_from_words(words, 3), h * narrow + 2N)
}

///|
fn bin_coeff_sqrt_test_check(value_big : BigInt) -> Unit raise {
  let value = bin_coeff_test_from_bigint(value_big)
  let root_big = bin_coeff_test_integer_sqrt_floor(value_big)
  let remainder_big = value_big - root_big * root_big
  // The production dispatch, the divide-and-conquer path and the restoring
  // reference must agree with the BigInt oracle.
  let paths = [
    bin_coeff_sqrt_rem_kernel(value),
    bin_coeff_sqrt_rem_divide_conquer(value),
    bin_coeff_sqrt_rem_restoring(value),
  ]
  if value.bit_length() > 256 {
    let array = bin_coeff_sqrt_rem_words_recursive(value)
    bin_coeff_test_assert_matches(array.0, root_big)
    bin_coeff_test_assert_matches(array.1, remainder_big)
  }
  for path in paths {
    bin_coeff_test_assert_matches(path.0, root_big)
    bin_coeff_test_assert_matches(path.1, remainder_big)
  }
  if value.bit_length() <= 512 {
    let fixed = bin_coeff_sqrt_rem_fixed_width(value)
    bin_coeff_test_assert_matches(fixed.0, root_big)
    bin_coeff_test_assert_matches(fixed.1, remainder_big)
  }
}

///|
// oracle: B
// source: the floor square root by Newton iteration on core BigInt written in the test (bin_coeff_test_integer_sqrt_floor) and the remainder n - root^2, against the kernel, divide-and-conquer, restoring, word-recursive and fixed-width paths
// shares: bin_coeff_sqrt_test_value and bin_coeff_test_from_bigint build the operands; the comparison goes through the decimal text
// primitives: core BigInt (moonbitlang/core) multiplication and division are an implementation independent of the kernel; Coeff::parse, Coeff::to_string (the comparison goes through the decimal text, so a fault that is the same in both would pass; the text of powers of the radix is written out in the radix block)
test "Coeff sqrt divide-and-conquer around the base-case and kernel cutoffs" {
  let sizes = [
    65, 127, 128, 129, 191, 192, 193, 255, 256, 257, 258, 383, 384, 385, 511, 512,
    513, 514, 515, 767, 768, 769, 1023, 1024, 1025, 1026, 1500, 2047, 2048, 2049,
    2050, 4095, 4096, 4097, 320, 321, 448, 449, 576, 577, 640, 641, 1087, 1088, 1089,
    1151, 1152, 1153, 1279, 1280, 1281,
  ]
  for bits in sizes {
    for seed in 1..<4 {
      bin_coeff_sqrt_test_check(
        bin_coeff_sqrt_test_value(bits, seed.to_uint64()),
      )
    }
    // all ones, a single bit, and the neighbours of an exact square
    bin_coeff_sqrt_test_check((1N << bits) - 1N)
    bin_coeff_sqrt_test_check(1N << (bits - 1))
    let root = bin_coeff_sqrt_test_value((bits + 1) / 2, 77UL)
    let square = root * root
    bin_coeff_sqrt_test_check(square)
    bin_coeff_sqrt_test_check(square - 1N)
    bin_coeff_sqrt_test_check(square + 1N)
    bin_coeff_sqrt_test_check(square + 2N * root)
    bin_coeff_sqrt_test_check(square + 2N * root + 1N)
  }
}

///|
// oracle: B
// source: the floor square root by Newton iteration on core BigInt written in the test (bin_coeff_test_integer_sqrt_floor) and the remainder n - root^2, against the kernel, divide-and-conquer, restoring, word-recursive and fixed-width paths
// shares: bin_coeff_sqrt_test_value and bin_coeff_test_from_bigint build the operands; the comparison goes through the decimal text
// primitives: core BigInt (moonbitlang/core) multiplication and division are an implementation independent of the kernel; Coeff::parse, Coeff::to_string (the comparison goes through the decimal text, so a fault that is the same in both would pass; the text of powers of the radix is written out in the radix block)
test "Coeff sqrt divide-and-conquer random data" {
  for index in 0..<200 {
    let bits = 129 + index * 37 % 1400
    bin_coeff_sqrt_test_check(
      bin_coeff_sqrt_test_value(bits, (1000 + index).to_uint64()),
    )
  }
}
