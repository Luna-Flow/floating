///|
// oracle: A
// source: exact arithmetic in B=10^18. (B-1)*B+(B-1)=B^2-1, so one
// rounding carry gives B and leaves 36 as the digit count. B-(B-1)=1.
// In the half cases the retained coefficients 12 and 13 round to 12
// and 14. At 0.001 ulp above the tie the retained 12 must round up.
// shares: dec_coeff_from_decimal_digits_repr parses inputs and
// DecCoeff::to_string renders the result. No library arithmetic supplies
// the expected values.
test "signed aligned words keep the carry, borrow, ties and exact width" {
  let rows : Array[
    (
      String,
      Bool,
      String,
      Bool,
      Int32,
      Int32,
      DecCoeffRounding,
      String,
      Bool,
      Int32,
      Bool,
    ),
  ] = [
    (
      "999999999999999999",
      false,
      "999999999999999999",
      false,
      18,
      18,
      HalfEven,
      "1000000000000000000",
      false,
      36,
      true,
    ),
    (
      "999999999999999999",
      false,
      "1",
      true,
      -18,
      18,
      HalfEven,
      "1",
      true,
      1,
      false,
    ),
    (
      "1",
      false,
      "999999999999999999",
      true,
      18,
      18,
      HalfEven,
      "1",
      false,
      1,
      false,
    ),
    ("12", false, "5", false, 1, 2, HalfEven, "12", false, 3, true),
    ("13", true, "5", true, 1, 2, HalfEven, "14", true, 3, true),
    ("501", false, "12", false, -3, 2, HalfEven, "13", false, 5, true),
    ("4", true, "101", false, 3, 2, Floor, "39", true, 4, true),
    ("1000", true, "1", true, 0, 3, ZeroFiveUp, "101", true, 4, true),
    ("25", false, "75", false, 0, 2, HalfEven, "10", false, 3, false),
  ]
  for row in rows {
    let (x, nx, y, ny, gap, precision, mode, coeff, negative, digits, inexact) = row
    let sum = dec_coeff_sum_rounded(
      dec_coeff_from_decimal_digits_repr(x).unwrap(),
      nx,
      dec_coeff_from_decimal_digits_repr(y).unwrap(),
      ny,
      gap,
      precision,
      mode,
    )
    assert_eq(sum.magnitude.to_string(), coeff)
    assert_eq(sum.negative, negative)
    assert_eq(sum.digits, digits)
    assert_eq(sum.inexact, inexact)
  }
}

///|
fn aligned_sum_power10(digits : Int32) -> BigInt {
  let mut power = 1N
  for _ in 0..<digits {
    power = power * 10N
  }
  power
}

///|
/// Form the exact signed integer at the lower exponent before any
/// rounding. Neither the leading-word guard nor the carry loop is shared.
fn check_aligned_sum(
  high : BigInt,
  low : BigInt,
  padding : Int32,
  precision : Int32,
) -> Unit raise {
  let h = dec_coeff_from_bigint_repr(high)
  let l = dec_coeff_from_bigint_repr(low)
  let aligned = high * aligned_sum_power10(padding)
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
  for subtract in [false, true] {
    let signed = if subtract { aligned - low } else { aligned + low }
    let exact = if signed < 0N { -signed } else { signed }
    let digits = exact.to_string().length()
    let divisor = aligned_sum_power10(Int32::max(0, digits - precision))
    let q = exact / divisor
    let r = exact % divisor
    let twice = 2N * r
    for hneg in [false, true] {
      let lneg = hneg != subtract
      let negative = hneg != (signed < 0N)
      for mode in modes {
        let up = match mode {
          HalfEven => twice > divisor || (twice == divisor && q % 2N == 1N)
          HalfUp => twice >= divisor
          HalfDown => twice > divisor
          Down => false
          Ceiling => !negative
          Floor => negative
          Up => true
          ZeroFiveUp => q % 5N == 0N
        }
        let expected = if r != 0N && up { q + 1N } else { q }
        let a = dec_coeff_sum_rounded(
          h, hneg, l, lneg, padding, precision, mode,
        )
        let b = dec_coeff_sum_rounded(
          l,
          lneg,
          h,
          hneg,
          -padding,
          precision,
          mode,
        )
        for result in [a, b] {
          assert_eq(result.magnitude.to_bigint(), expected)
          assert_eq(result.magnitude.digits10(), expected.to_string().length())
          assert_eq(result.digits, digits)
          assert_eq(result.inexact, r != 0N)
          if exact != 0N {
            assert_eq(result.negative, negative)
          }
        }
      }
    }
  }
  assert_eq(h.to_bigint(), high)
  assert_eq(l.to_bigint(), low)
}

///|
// oracle: B
// source: Signed integer alignment and exact quotient and remainder.
// Vary all partial-word shifts, both midpoint parities, the discarded
// digits around half, long carry and borrow chains and retained 0 or 5.
// shares: dec_coeff_from_bigint_repr and to_bigint convert operands and
// results. The independent calculation in check_aligned_sum uses no
// coefficient operation for an expected value.
// primitives: core BigInt arithmetic and decimal rendering.
test "short decimal alignment preserves signs, ties and exact width" {
  let unit = aligned_sum_power10(33)
  for d in 1..<9 {
    let f = aligned_sum_power10(d)
    let half = f / 2N
    for tail in [0N, 1N, half - 1N, half, half + 1N, f - 1N] {
      let low = 9N * unit + tail
      check_aligned_sum(6N * unit, low, d, 34)
      check_aligned_sum(6N * unit - 1N, low, d, 34)
      check_aligned_sum(6N * unit + 5N, low, d, 34)
    }
  }
}

///|
// oracle: B
// source: Compare exact BigInt alignment on both sides of the compact
// and limb boundaries, on a full-word shift and on leading digits that
// grow, cancel to one, or carry through a full coefficient on rounding.
// shares: dec_coeff_from_bigint_repr and to_bigint for conversion only.
// primitives: core BigInt arithmetic and decimal rendering.
test "decimal alignment handles cancellation and changes of width" {
  for p in [18, 19, 27, 28, 34, 36, 37, 100, 117, 118, 1000] {
    let unit = aligned_sum_power10(p - 1)
    let max = 10N * unit - 1N
    check_aligned_sum(6N * unit, max, 1, p)
    check_aligned_sum(6N * unit - 1N, max, 8, p)
    check_aligned_sum(unit, max, 1, p)
    check_aligned_sum(max, max, 1, p)
    check_aligned_sum(9N * unit, max, 1, p)
  }
  let unit = aligned_sum_power10(33)
  check_aligned_sum(unit, unit, 0, 34)
  check_aligned_sum(unit, 3N * unit, 0, 34)
  check_aligned_sum(6N * unit, 3N * unit + 1N, 9, 34)
  check_aligned_sum(6N * unit, unit - 1N, 2, 34)
  check_aligned_sum(unit - 1N, 6N * unit, 2, 34)
  check_aligned_sum(6N * unit, 99N * unit + 1N, 1, 34)
}

///|
// oracle: A
// source: each row is n * 10^16 = q * d + r with 0 < r < d.
// The nearest integer to n*10^16/d, or to n*10^15/d for a 17-digit
// quotient, was found by exact integer division in Python. Both signs
// of the estimate error occur at each step of the two-digit division.
// shares: only Small constructs the input and DecCoeff::to_string reads
// the output. The expected quotient and its width are literal integers.
test "word quotients correct trial digits on either side of the answer" {
  let rows : Array[(UInt64, UInt64, String, Int32)] = [
    (7908885778129369UL, 6972479617085911UL, "1134300308135547", 19),
    (8523768864258071UL, 1473360609686988UL, "5785256377981305", 19),
    (8671680096255537UL, 4004135060528557UL, "2165681218333043", 19),
    (5294079329845276UL, 5740799232152117UL, "9221850679248760", 18),
    (4163643830667619UL, 9060601417336753UL, "4595328321915598", 18),
  ]
  for row in rows {
    let (n, d, expected, digits) = row
    let result = dec_coeff_quotient_rounded(
      Small(n),
      18,
      Small(d),
      16,
      false,
      HalfEven,
    )
    assert_eq(result.magnitude.to_string(), expected)
    assert_eq(result.digits, digits)
    assert_true(result.inexact)
  }
}

///|
// oracle: A
// source: 1/2^59 terminates after 59 places so its short remainder
// is nonzero but it must request the exact route. 1/3 is strictly above
// 0.33. For a negative value only rounding toward minus infinity raises
// the retained 33 to 34.
// shares: Small constructs the integer coefficients, DecCoeff::to_string
// reads the answer and is_zero checks the request for the exact route.
test "word quotients distinguish eventual termination from inexactness" {
  let finite = dec_coeff_quotient_rounded(
    Small(1UL),
    35,
    Small(576460752303423488UL),
    16,
    false,
    HalfEven,
  )
  assert_true(finite.magnitude.is_zero())
  for row in [(DecCoeffRounding::Floor, "34"), (Ceiling, "33")] {
    let result = dec_coeff_quotient_rounded(
      Small(1UL),
      4,
      Small(3UL),
      2,
      true,
      row.0,
    )
    assert_eq(result.magnitude.to_string(), row.1)
  }
}

///|
// oracle: A
// source: the exact positive ratio 1 - 1/(10^17-1) lies above the
// midpoint 1 - 5*10^-17 and below one. At precision 16 its last
// retained digit carries into the leading place.
// shares: Small constructs the coefficients and to_string reads
// the rounded magnitude.
test "word quotients carry into the next decade" {
  let result = dec_coeff_quotient_rounded(
    Small(99999999999999998UL),
    18,
    Small(99999999999999999UL),
    16,
    false,
    HalfEven,
  )
  assert_eq(result.magnitude.to_string(), "10000000000000000")
  assert_eq(result.digits, 18)
  assert_true(result.inexact)
}

///|
// oracle: A
// source: Euclidean division at each edge of the first and last
// complete intervals of length d in [0,10^9). The last quotient is
// 10^(9-cut)-1 because all divisors are powers of ten.
// shares: only the function being checked. The expected quotients use
// ordinary integer division and a divisor built by multiplication.
test "decimal limb quotients at every cut agree with integer division" {
  let mut d = 1
  for cut in 1..<=8 {
    d *= 10
    let last = 1000000000 - d
    for x in [0, 1, d - 1, d, d + 1, last - 1, last, last + 1, 999999999] {
      assert_eq(dec_coeff_limb_div_pow10(x.reinterpret_as_uint(), cut), x / d)
    }
  }
}

///|
// oracle: A
// source: for M = ceil(2^64/d), M*d = 2^64 + e where 0 <= e < d.
// If e*(10^9-1) fits one word then x*e < 2^64 for every limb x.
// The quotient error is strictly less than 1/d, even at x mod d = d-1.
// shares: the table supplies M. Both halves of its exact product with
// d are checked against the defining inequalities.
#cfg(target="native")
test "decimal reciprocals satisfy the exact quotient error bound" {
  let mut d = 1UL
  for cut in 1..<=8 {
    d *= 10UL
    let reciprocal = dec_coeff_inverse_power[cut]
    assert_eq(reciprocal.mul_hi(d), 1UL)
    let e = reciprocal * d
    assert_true(e < d)
    assert_eq(e.mul_hi(999999999UL), 0UL)
  }
}

///|
// oracle: A
// source: (10^18-1)*10^18 = (10^17+3)*9999999999999999690 + 930.
// This quotient exceeds 2^63. Its last digit is zero, so the small
// remainder cannot round the retained 18 digits up. Multiplying by
// another 100 for the two omitted guard places gives 21 digits.
// shares: Small constructs the coefficients and to_string reads the
// rounded magnitude.
test "a 19-digit quotient crosses the signed word boundary" {
  let result = dec_coeff_quotient_rounded(
    Small(999999999999999999UL),
    20,
    Small(100000000000000003UL),
    18,
    false,
    HalfEven,
  )
  assert_eq(result.magnitude.to_string(), "999999999999999969")
  assert_eq(result.digits, 21)
  assert_true(result.inexact)
}

///|
// oracle: A
// source: 108086391056891904 = 3*2^55. After cancellation the
// quotient is 1/2^55 and terminates after 55 places. Its remainder
// at scale 33 is nonzero but is divisible by 3.
// shares: Small constructs the coefficients and is_zero reads the
// request to return to the general route.
test "a common factor allows a terminating quotient beyond the guard places" {
  let result = dec_coeff_quotient_rounded(
    Small(3UL),
    35,
    Small(108086391056891904UL),
    16,
    false,
    HalfEven,
  )
  assert_true(result.magnitude.is_zero())
  assert_false(result.inexact)
}

///|
// oracle: A
// source: The exact value is q*10^k+r for 0 <= r < 10^k. Ties go to
// the even integer. 10^18-1 checks the carry into a third limb.
// shares: pow10 and BigInt construct exact inputs. Coefficient conversion
// and dec_coeff_copy_limbs supply independent buffers for the two routes.
test "rounding reads the discarded block before writing any quotient limbs" {
  for shift in 1..<38 {
    let d = pow10(shift)
    let h = d / 2N
    for q in [12N, 13N, 999999999999999999N, 1000000000000000000N] {
      let lower = q * d
      for r in [0N, 1N, h - 1N, h, h + 1N, d - 1N] {
        let src = dec_coeff_from_bigint_repr(lower + r)
        let increment = r > h || (r == h && q % 2N == 1N)
        let expected = if increment { q + 1N } else { q }
        let (split, inexact) = dec_coeff_round_div_pow10(
          src,
          shift,
          false,
          HalfEven,
        )
        let (owned, lost) = dec_coeff_round_div_pow10_owned(
          dec_coeff_copy_limbs(src),
          src.digits10(),
          shift,
          false,
          HalfEven,
        )
        assert_eq(split.to_bigint(), expected)
        assert_eq(owned.to_bigint(), expected)
        assert_eq(inexact, r != 0N)
        assert_eq(lost, r != 0N)
        assert_eq(dec_coeff_discards_nonzero(src, shift), r != 0N)
      }
    }
  }
}

///|
// oracle: A
// source: each pair consists of coprime equal-width integers. After removing
// factors of 2 and 5 each divisor still has a nontrivial factor. Dividing
// x * 10^p (or x * 10^(p-1) for x > y) directly gives the kept integer and
// the exact remainder. These ratios cannot hit a midpoint.
// shares: pow10, BigInt and coefficient conversion supply the exact data.
// The reference does not use the guarded quotient or its decimal rounding.
test "scaled quotients round across normalization and carry boundaries" {
  for width in [34, 35, 37] {
    let t = pow10(width)
    // At width 35, p = 33 and divisor t-1 the combined multiplier
    // equals 10^9. At width 34 and p = 36, scaling (t-1) by 100
    // leaves the high limb below 10^9, while (t+1) gains a limb.
    for
      pair in [
        // At p = width, x*10^p/y = x + 1/2 + 1/(2*y). Truncating
        // the two guard places would invent a tie at the even x.
        (t / 2N, t - 1N),
        (t - 2N, t - 1N),
        (t - 1N, t - 2N),
        (t + 1N, 2N * t + 3N),
        (2N * t + 3N, t + 1N),
      ] {
      let (x, y) = pair
      let n = dec_coeff_from_bigint_repr(x)
      let d = dec_coeff_from_bigint_repr(y)
      for p in [16, 18, 19, 27, 33, 34, 35, 36, 37] {
        let extra = if x < y { 2 } else { 3 }
        let scaled = x * pow10(p + 2 - extra)
        let q = scaled / y
        let r = scaled % y
        assert_true(r != 0N && r * 2N != y)
        let expected = if r * 2N > y { q + 1N } else { q }
        let result = dec_coeff_quotient_rounded(n, p + 2, d, p, false, HalfEven)
        assert_eq(result.magnitude.to_bigint(), expected)
        assert_eq(result.digits, p + extra)
        assert_true(result.inexact)
        assert_eq(n.to_bigint(), x)
        assert_eq(d.to_bigint(), y)
      }
    }
  }
}
