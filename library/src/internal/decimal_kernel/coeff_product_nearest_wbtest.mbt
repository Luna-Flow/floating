///|
// oracle: B
// source: multiply the upper and lower bounds on X/d - t m/B
//   by 8 d B P and take the largest allowed operand X < W d.
// shares: the word reciprocal table and the shift under test.
// primitives: core BigInt multiplication, comparison and shifts.
test "nearest product trial bounds include negative and positive errors" {
  let b = 1N << 64
  let w = 1000000000000000000N
  let mut d = 1N
  for k in 1..<=19 {
    d = d * 10N
    let shift = dec_coeff_power10_log2(k) - 2
    assert_true(shift > 0 && shift < 64)
    let p = 1N << shift
    let m = BigInt::from_uint64(dec_coeff_word_reciprocal[k] >> 2)
    let error = b * p - m * d
    assert_true(w * d < b * p && 4N * p <= d && d < 8N * p)
    assert_true(-d < 4N * error && 4N * error <= 3N * d)
    if error < 0N {
      assert_true(-b * p < 8N * w * error)
    } else {
      assert_true(2N * (b * p * p + w * error * d) < d * b * p)
    }
    assert_true(7N * d < 4N * b)
  }
}

///|
// oracle: B
// source: prescribe q and r in X = q * 10^k + r. For a tie,
//   round to the even member of {q, q+1}.
// shares: none.
// primitives: core BigInt arithmetic and binary word extraction.
test "nearest compact product cut compares exact halves and neighboring words" {
  let mut state = 0xd5f6_047d_b209_37bbUL
  let mut d = 1N
  for k in 1..<=19 {
    d = d * 10N
    for i in 0..<128 {
      state = state * 6364136223846793005UL + 1442695040888963407UL
      let q = match i {
        0 => 0UL
        1 => 1UL
        2 => 999999999999999999UL
        3 => 999999999999999998UL
        4 => 0xffff_ffffUL
        5 => 0x1_0000_0000UL
        _ => state % 1000000000000000000UL
      }
      let half = d / 2N
      for r in [0N, 1N, half - 1N, half, half + 1N, d - 1N] {
        let x = BigInt::from_uint64(q) * d + r
        let trial = dec_coeff_product_cut(
          (x >> 64).to_uint64(),
          x.to_uint64(),
          k,
          18 + k,
        )
        let up = r > half || (r == half && q % 2UL == 1UL)
        assert_eq(trial.coefficient, q + (if up { 1UL } else { 0UL }))
        assert_eq(trial.inexact, r != 0N)
      }
    }
  }
}

///|
// oracle: B
// source: exact integer products, their decimal widths and the
//   quotient and remainder at the prescribed cut. A carry past
//   precision and every cut wider than nineteen places must decline.
// shares: none.
// primitives: core BigInt arithmetic and decimal rendering.
test "compact product chooses widths, declines carries and rejects noncanonical words" {
  let inputs = [
    1UL, 3UL, 5UL, 9UL, 99995UL, 4294967295UL, 4294967296UL, 4294967297UL, 1000000000000000UL,
    9999999999999999UL, 100000000000000000UL, 999999999999999999UL,
  ]
  for x in inputs {
    for y in inputs {
      let n = BigInt::from_uint64(x) * BigInt::from_uint64(y)
      let digits = n.to_string().length()
      for p in 1..<=18 {
        let value = dec_coeff_product_nearest(x, y, p)
        let k = Int32::max(0, digits - p)
        let mut d = 1N
        for _ in 0..<k {
          d = d * 10N
        }
        let q = n / d
        let twice = n % d * 2N
        let up = twice > d || (twice == d && q % 2N == 1N)
        let result = if up { q + 1N } else { q }
        if k > 19 || result.to_string().length() > p {
          assert_eq(value.digits, 0)
        } else {
          assert_eq(value.digits, digits)
          assert_eq(value.coefficient, result.to_uint64())
          assert_eq(value.inexact, twice != 0N)
        }
      }
    }
  }
  for x in [0UL, 1000000000000000000UL, 0xffff_ffff_ffff_ffffUL] {
    assert_eq(dec_coeff_product_nearest(x, 5UL, 16).digits, 0)
    assert_eq(dec_coeff_product_nearest(5UL, x, 16).digits, 0)
  }
  for p in [0, 19] {
    assert_eq(dec_coeff_product_nearest(1UL, 1UL, p).digits, 0)
  }
}
