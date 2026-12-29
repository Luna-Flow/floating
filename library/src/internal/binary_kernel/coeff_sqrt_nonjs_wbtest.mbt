///|
// oracle: B
// source: N = h² + r, 0 <= r <= 2h determines h and r. The upper
// quotient requires the exact halved remainder and the reciprocal
// floor((B³-1)/top)-B. The q=3 case with r=2B-9 forces x=0, e=2.
// shares: bin_coeff_test_from_bigint and bin_limbs_big convert words.
// primitives: core BigInt multiplication, division, shifts and addition.
test "the digit root prefix carries an exact half remainder and a parity bit" {
  let b = 1N << 64
  for n in [2, 3, 4, 5, 8, 15, 16, 17, 31, 32] {
    let h = if n == 3 {
      (1N << 191) + 3N
    } else {
      bin_coeff_sqrt_test_value(n * 64, (309 + n).to_uint64())
    }
    let top = h >> (64 * (n - 2))
    let inverse = ((1N << 192) - 1N) / top - b
    for r in [0N, 1N, 2N * b - 9N, h - 1N] {
      for offset in [2, 3] {
        let source = bin_coeff_test_from_bigint(((h * h + r) << 64) + 19N).words
        let root = FixedArray::make(n + 1, 11UL)
        let work = FixedArray::make(n + offset + 1, 17UL)
        assert_true(
          bin_coeff_sqrt_half_prefix(source, 1, n, root, work, offset),
        )
        assert_eq(source[0], 19UL)
        assert_eq(root[n], 11UL)
        assert_eq(work[n + offset], 17UL)
        assert_eq(bin_limbs_big(root, 0, n), h)
        assert_eq(BigInt::from_uint64(work[0]), inverse)
        assert_eq(BigInt::from_uint64(work[1]), r & 1N)
        assert_eq(
          bin_limbs_big(work, offset, n),
          (1N << (64 * n)) - 1N - (r >> 1),
        )
      }
    }
  }
}

///|
// oracle: A
// source: the high pair rooted at B²/2 with r=B chooses q=1,
// yielding a negative residual of -1. The pair B^4-1 instead has
// r=2h, so the trial quotient is B and cannot fit a single digit.
// shares: bin_coeff_test_from_bigint builds the input words.
test "the digit root prefix declines a negative remainder and a wide trial" {
  for high in [(1N << 254) + (1N << 64), (1N << 256) - 1N] {
    let source = bin_coeff_test_from_bigint(high << 128).words
    let root = FixedArray::make(3, 0UL)
    let work = FixedArray::make(5, 0UL)
    assert_false(bin_coeff_sqrt_half_prefix(source, 0, 3, root, work, 2))
  }
}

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
// oracle: B
// source: for nonnegative integers s and r the identity N = s^2 + r with r <= 2s determines both uniquely. Include the largest upper remainder 2h (capped digit), negative partial remainders and both possible top bits.
// shares: bin_coeff_test_from_bigint and bin_coeff_sqrt_big convert operands and results at the boundaries only.
// primitives: core BigInt addition, shifts, multiplication and comparison.
test "normalized root base handles both word lengths and capped digits" {
  let b = 1N << 64
  for h in [b >> 1, (b >> 1) + 1N, 3N * (b >> 2), b - 1N] {
    for r in [0N, 1N, h - 1N, h, 2N * h - 1N, 2N * h] {
      let top = h * h + r
      let s = FixedArray::make(1, 0UL)
      let t = FixedArray::make(2, 0UL)
      bin_coeff_sqrt_base(bin_coeff_test_from_bigint(top).words, 0, 2, s, t)
      bin_coeff_test_assert_matches(bin_coeff_from_words(s, 1), h)
      bin_coeff_test_assert_matches(bin_coeff_from_words(t, 2), r)
      for a1 in [0N, 1N, b >> 1, b - 1N] {
        for a0 in [0N, 1N, b - 1N] {
          let x = (top << 128) + (a1 << 64) + a0
          let source = bin_coeff_test_from_bigint((x << 64) + 17N)
          let root = FixedArray::make(2, 0UL)
          let rem = FixedArray::make(3, 0UL)
          bin_coeff_sqrt_base(source.words, 1, 4, root, rem)
          bin_coeff_sqrt_assert_pair(
            x,
            bin_coeff_sqrt_big(bin_coeff_from_words(root, 2)),
            bin_coeff_sqrt_big(bin_coeff_from_words(rem, 3)),
          )
        }
      }
    }
  }
}

///|
// oracle: B
// source: N = (s+1)²-1 has exact root s and remainder 2s. With low
// block X-1 the trial is capped at X-1. With X/2-1 and at least two
// low words the trial X/2 needs a borrow across all its zero words.
// Check the returned reciprocal as floor((B³-1)/leading_pair)-B.
// shares: conversions to and from kernel words, scratch length.
// primitives: core BigInt multiplication, shifts and Euclidean division.
test "recursive root keeps the leading divisor pair through caps and borrows" {
  let b = 1N << 64
  for w in [3, 4, 5, 7, 8, 13, 16, 32, 64] {
    let k = w / 2
    let x = 1N << (64 * k)
    let y = 1N << (64 * (w - k))
    for h in [y >> 1, 5N * (y >> 3) + 11N, y - 1N] {
      let pair = h >> (64 * (w - k - 2))
      let inverse = ((1N << 192) - 1N) / pair - b
      for q in [0N, (x >> 1) - 1N, x - 1N] {
        let s = h * x + q
        let nat = s * s + 2N * s
        let source = bin_coeff_test_from_bigint(nat).words
        let root = FixedArray::make(w, 0UL)
        let rem = FixedArray::make(w + 1, 0UL)
        let work = FixedArray::make(w + bin_coeff_words_scratch_len(k), 0UL)
        assert_false(
          bin_coeff_sqrt_into(source, 0, 2 * w, root, rem, work, false),
        )
        assert_eq(BigInt::from_uint64(work[0]), inverse)
        bin_coeff_test_assert_matches(bin_coeff_from_words(root, w), s)
        bin_coeff_test_assert_matches(bin_coeff_from_words(rem, w + 1), 2N * s)
        let rounded = bin_words_sqrt_scaled_rounded(
          bin_coeff_test_from_bigint(nat),
          0,
          64 * w,
        )
        bin_coeff_test_assert_matches(
          bin_coeff_from_words(rounded, rounded.length()),
          s + 1N,
        )
      }
    }
  }
}

///|
// oracle: B
// source: evaluate ((2r+bit) X + a0 - q²) mod B^(w+1) as an
// integer. Include a borrow across the entire upper block, an odd
// width with a full extra word, and shared source and remainder.
// shares: bin_coeff_test_from_bigint and bin_limbs_big convert words.
// primitives: core BigInt addition, subtraction, shifts and products.
test "fused square root residual preserves the upper words through borrows" {
  for w in [3, 4, 5, 6, 8, 9, 17, 32, 64] {
    let k = w / 2
    let x = 1N << (64 * k)
    let y = 1N << (64 * (w - k))
    let modulus = 1N << (64 * (w + 1))
    for r in [0N, 1N, y >> 1, y - 1N] {
      for a0 in [0N, 1N, x - 1N] {
        for q in [1N, (x >> 1) + 1N, x - 1N] {
          let sq = q * q
          let scratch = bin_coeff_test_from_bigint(x * x + sq).words
          for bit in [0UL, 1UL] {
            let input = (a0 + x) * modulus + r
            let buf = bin_coeff_test_from_bigint(input).words.copy()
            let high = r * 2N + BigInt::from_uint64(bit)
            let want = modulus + high * x + a0 - sq
            bin_coeff_sqrt_difference(buf, w + 1, buf, scratch, w, k, bit)
            assert_eq(bin_limbs_big(buf, 0, w + 1), want % modulus)
            assert_eq(bin_limbs_big(buf, w + 1, k + 1), x + a0)
          }
        }
      }
    }
  }
}

///|
// oracle: B, S
// source: Construct N=s²+r with 0 <= r <= 2s so the lower floor is s. The nearest result increments iff r > s. The upper ceiling increments twice iff r + delta > 2s + 1. S requires ambiguous midpoint and square prefixes to decline and both exact decisions to be reached.
// shares: bin_coeff_test_from_bigint and bin_coeff_test_assert_matches convert integers. The expected endpoints use no division or root kernel.
// primitives: core BigInt products, shifts, comparisons and additions.
test "guarded short root projections at integer and midpoint boundaries" {
  let mut nearest = 0
  let mut gap1 = 0
  let mut gap2 = 0
  for p in [192, 256, 320, 512, 1024, 2048, 8192] {
    let unit = 1N << p
    let crossing = 5N * (unit >> 3) + (1N << 64) - 1N
    for s in [5N * (unit >> 3) + 17N, 7N * (unit >> 3) - 3N, crossing] {
      let square = s * s
      let delta = 1N << (square.bit_length() / 2)
      let edge = 2N * s + 1N - delta
      for
        r in [
          0N,
          s >> 1,
          s,
          s + 1N,
          3N * (s >> 1),
          2N * s,
          edge - 1N,
          edge,
          edge + 1N,
        ] {
        let x = bin_coeff_test_from_bigint(square + r)
        let source = bin_coeff_words_shifted(x, 0, p / 32)
        let words = FixedArray::make(p / 64, 0UL)
        let close = bin_coeff_sqrt_project(source, words, -1L)
        if r == s || r == s + 1N {
          assert_eq(close, -1)
        }
        if close == 0 {
          nearest += 1
          bin_coeff_test_assert_matches(
            bin_coeff_from_words(words, words.length()),
            if r > s {
              s + 1N
            } else {
              s
            },
          )
        }
        let bounds = bin_coeff_sqrt_adjacent(x, 0)
        if s == crossing && r == 3N * (s >> 1) {
          assert_true(bounds is Some(_))
        }
        if r == 0N || r == edge || r == edge + 1N || r == edge - 1N {
          assert_true(bounds is None)
        }
        if bounds is Some((low, high)) {
          bin_coeff_test_assert_matches(low, s)
          if r > edge {
            gap2 += 1
            bin_coeff_test_assert_matches(high, s + 2N)
          } else {
            gap1 += 1
            bin_coeff_test_assert_matches(high, s + 1N)
          }
        }
      }
    }
  }
  assert_true(nearest > 0 && gap1 > 0 && gap2 > 0)
  for scale in [-1, 255, 256, 65536, 2147483647] {
    assert_true(bin_coeff_sqrt_adjacent(Coeff::one(), scale) is None)
  }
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
