///|
// oracle: B
// source: ln(10) = 6 atanh(1/3) + 2 atanh(1/9). At scale 10^36,
//   each of forty terms loses less than one unit by truncation and
//   the remaining tail is bounded by 10^36 * (9/8) / 3^81 < 1.
// shares: aligned_sum_power10 multiplies integers only. The two words
//   of dec_exp_ln10 supply the value under test.
// primitives: core BigInt arithmetic.
test "the fixed logarithm brackets both sides of its last place" {
  let scale = aligned_sum_power10(36)
  let mut lo = 0N
  for (weight, d) in [(6N, 3N), (2N, 9N)] {
    let mut power = d
    for i in 0..<40 {
      lo += weight * (scale / (power * BigInt::from_int(2 * i + 1)))
      power *= d * d
    }
    assert_true(9N * scale < 8N * power)
  }
  let hi = lo + 8N * 41N
  let l = BigInt::from_uint64(dec_exp_ln10.high) * 100000000000000N +
    BigInt::from_uint64(dec_exp_ln10.low)
  assert_eq(lo / 100000000N, l)
  assert_eq(hi / 100000000N, l)
}

///|
/// Bound exp(n/d) for 0 < n/d <= 10 by summing the positive
/// series directly. At term 161 all subsequent ratios are below
/// 1/2. For a negative argument invert both endpoints outward.
#cfg(target="native")
fn exp_small_oracle(
  n : BigInt,
  d : BigInt,
  negative : Bool,
) -> (BigInt, BigInt) {
  let scale = aligned_sum_power10(80)
  let mut lower = scale
  let mut upper = scale
  let mut a = scale
  let mut b = scale
  for i in 1..<=160 {
    let divisor = d * BigInt::from_int(i)
    a = a * n / divisor
    b = (b * n + divisor - 1N) / divisor
    lower += a
    upper += b
  }
  upper += b
  if negative {
    (scale * scale / upper, (scale * scale + lower - 1N) / lower)
  } else {
    (lower, upper)
  }
}

///|
// oracle: B
// source: a direct 160-term integer enclosure of exp, on the original
//   decimal input without logarithms or squaring. Require the two
//   endpoints to agree on the retained integer and its side of half.
// shares: sqrt_diff_next chooses operands. aligned_sum_power10 uses
//   only integer multiplication. Small is the input/output format.
// primitives: core BigInt arithmetic and integer rendering.
#cfg(target="native")
test "small exponentials agree with direct integer enclosures in every mode" {
  let modes : Array[DecCoeffRounding] = [
    HalfEven,
    HalfUp,
    HalfDown,
    Down,
    Ceiling,
    Floor,
    Up,
    ZeroFiveUp,
  ]
  let seed = Ref(8143UL)
  let rows : Array[(UInt64, Int32)] = [
    (1UL, 0),
    (1UL, 1),
    (1UL, 2),
    (10UL, 0),
    (230258509299404568UL, 17),
    (230258509299404569UL, 17),
    (999999999999999999UL, 17),
    (298161578714UL, 14),
    (298161578714UL, 15),
    (92233720368547758UL, 20),
  ]
  for _ in 0..<48 {
    rows.push((1UL + sqrt_diff_next(seed) % 999999999999999999UL, 17))
  }
  for (n, shift) in rows {
    for negative in [false, true] {
      let (lower, upper) = exp_small_oracle(
        BigInt::from_uint64(n),
        aligned_sum_power10(shift),
        negative,
      )
      let digits = lower.to_string().length()
      for p in 1..<=18 {
        let scale = aligned_sum_power10(digits - p)
        let q = lower / scale
        let lo = lower % scale
        let hi = upper % scale
        assert_eq(upper / scale, q)
        assert_true(lo > 0N && (hi * 2N < scale || lo * 2N > scale))
        for mode in modes {
          let up = match mode {
            HalfEven | HalfUp | HalfDown => lo * 2N > scale
            Down | Floor => false
            Up | Ceiling => true
            ZeroFiveUp => q % 5N == 0N
          }
          let rounded = if up { q + 1N } else { q }
          let carry = rounded == aligned_sum_power10(p)
          let expected = if carry { rounded / 10N } else { rounded }
          guard dec_coeff_exp_compact(
              Small(n),
              -shift,
              negative,
              p,
              mode,
              -999999,
              999999,
            )
            is Some((Small(actual), exponent)) else {
            fail("unexpected fallback at \{n}e-\{shift} with p=\{p}")
          }
          assert_eq(actual, expected.to_uint64())
          assert_eq(exponent, digits - p - 80 + (if carry { 1 } else { 0 }))
        }
      }
    }
  }
}

///|
// oracle: A
// source: CPython decimal exp with 90 and 160 places, then half-even to
//   16 places. Both string conversions agree. x=10^-28 is too close
//   to the decade boundary to certify. exp(10) and exp(-10) have
//   adjusted exponents 4 and -5, outside the narrow test ranges.
// shares: Small reads and writes word coefficients.
#cfg(target="native")
test "small exponential range limits and undecided cells" {
  for
    (negative, expected, e) in [
      (false, 8806818225662834UL, 4327),
      (true, 1135483865314747UL, -4358),
    ] {
    guard dec_coeff_exp_compact(
        Small(999999999999999999UL),
        -14,
        negative,
        16,
        HalfEven,
        -999999,
        999999,
      )
      is Some((Small(actual), exponent)) else {
      fail("expected an ordinary result")
    }
    assert_eq(actual, expected)
    assert_eq(exponent, e)
  }
  for
    (x, e, negative, p, emin, emax) in [
      (0UL, 0, false, 16, -99, 99),
      (1UL, -28, false, 18, -99, 99),
      (1UL, -29, true, 18, -99, 99),
      (1UL, 4, false, 16, -999999, 999999),
      (1UL, 1, false, 16, -3, 3),
      (1UL, 1, true, 16, -3, 3),
      (1UL, 0, false, 19, -99, 99),
    ] {
    assert_true(
      dec_coeff_exp_compact(Small(x), e, negative, p, HalfEven, emin, emax)
      is None,
    )
  }
}

///|
// oracle: A
// source: Small is canonical only below 10^18. At exponent -15,
//   10^19 and UInt64.max_value reach or exceed the 10^4 input bound.
// shares: no coefficient conversion constructs the intentionally
//   noncanonical words.
test "compact exponential rejects noncanonical words before reduction" {
  for
    x in [
      1000000000000000000UL, 10000000000000000000UL, 0xffff_ffff_ffff_ffffUL,
    ] {
    for exponent in [-28, -16, -15, -14] {
      assert_true(dec_exp_fixed_input(x, exponent) is None)
      for negative in [false, true] {
        assert_true(
          dec_coeff_exp_compact(
            Small(x),
            exponent,
            negative,
            16,
            HalfEven,
            -999999,
            999999,
          )
          is None,
        )
      }
    }
  }
}
