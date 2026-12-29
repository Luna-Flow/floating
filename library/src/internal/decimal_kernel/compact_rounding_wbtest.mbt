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
// shares: only the functions being checked. The expected quotient and spill
// use integer division and remainder, with a divisor built by multiplication.
test "decimal limb quotients at every cut agree with integer division" {
  let mut d = 1
  for cut in 1..<=8 {
    d *= 10
    let last = 1000000000 - d
    for x in [0, 1, d - 1, d, d + 1, last - 1, last, last + 1, 999999999] {
      assert_eq(dec_coeff_limb_div_pow10(x.reinterpret_as_uint(), cut), x / d)
      let shifted = dec_coeff_shift_limb(x.reinterpret_as_uint(), cut)
      assert_eq(shifted.quotient, x / d)
      assert_eq(shifted.spill, x % d * (1000000000 / d))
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

///|
// oracle: A
// source: 10^18 and 10^36 are the first two powers of the word radix.
// Both sides of the boundaries and the middle zero limbs are written out.
// shares: nothing
test "decimal word pairs preserve the radix boundaries and zero limbs" {
  let a = dec_coeff_from_decimal_digits_repr("1000000000000000000").unwrap()
  let z = dec_coeff_from_decimal_digits_repr(
    "999999999999999999999999999999999999",
  ).unwrap()
  let top = dec_coeff_from_decimal_digits_repr(
    "1000000000000000000000000000000000000",
  ).unwrap()
  assert_true(a is Pair(1UL, 0UL))
  assert_true(z is Pair(999999999999999999UL, 999999999999999999UL))
  assert_true(top is Limbs(_, 37))
  assert_eq(dec_coeff_copy_limbs(a), [0U, 0U, 1U])
  assert_eq(dec_coeff_copy_limbs(z), [
    999999999U, 999999999U, 999999999U, 999999999U,
  ])
  assert_eq(dec_coeff_copy_limbs(top), [0U, 0U, 0U, 0U, 1U])
  assert_eq(a.to_bigint(), 1000000000000000000N)
  assert_eq(z.to_bigint(), 999999999999999999999999999999999999N)
  assert_eq(top.to_bigint(), 1000000000000000000000000000000000000N)
}

///|
// oracle: B
// source: direct signed BigInt alignment using check_aligned_sum, including
// cancellation, two borrows, all shifts to the fallback and both signs.
// shares: dec_coeff_from_bigint_repr and to_bigint for conversion only.
// primitives: core BigInt arithmetic and decimal rendering.
test "signed word pairs preserve exact width and the discarded suffix" {
  for p in [19, 27, 28, 34, 36] {
    let unit = aligned_sum_power10(p - 1)
    let max = 10N * unit - 1N
    for gap in 0..<=18 {
      let f = aligned_sum_power10(gap)
      check_aligned_sum(max, max, gap, p)
      check_aligned_sum(unit, max, gap, p)
      check_aligned_sum(2N * unit + 1N, 3N * unit + f / 2N, gap, p)
    }
  }
}

///|
// oracle: A
// source: integer division at both ends of the compact word and on
//   both sides of multiples of every decimal divisor through 10^18.
// shares: nothing
test "compact division by powers of ten has no quotient correction error" {
  let w = 1000000000000000000UL
  let mut d = 1UL
  for k in 0..<=18 {
    for q in [0UL, 1UL, w / d / 3UL, w / d - 1UL] {
      for r in [0UL, 1UL, d / 2UL, d - 1UL] {
        let x = q * d + r
        if x < w {
          assert_eq(dec_coeff_div_word_pow10(x, k), x / d)
        }
      }
    }
    d *= 10UL
  }
}

///|
// oracle: A
// source: 10^k and 10^k+1 have k+1 digits. 10^k-1 has k digits
//   for k >= 1. Zero occupies one digit.
// shares: pow10 builds BigInt powers. dec_coeff_from_bigint_repr and
//   dec_coeff_zero construct the inputs.
test "coefficient width limits include carries across both compact forms" {
  assert_true(dec_coeff_zero().exceeds_width(0))
  assert_false(dec_coeff_zero().exceeds_width(1))
  for k in 1..<=54 {
    let power = pow10(k)
    for (x, width) in [(power - 1N, k), (power, k + 1), (power + 1N, k + 1)] {
      let coefficient = dec_coeff_from_bigint_repr(x)
      for
        precision in [0, 1, 17, 18, 19, 35, 36, 37, width - 1, width, width + 1] {
        assert_eq(coefficient.exceeds_width(precision), width > precision)
      }
    }
  }
}

///|
// oracle: B
// source: exact signed BigInt sums at equal exponents and at both
//   boundaries of a p-digit result. The second limb decides on either
//   side of each boundary. Include a full carry and exact cancellation.
// shares: dec_coeff_from_bigint_repr and to_bigint convert inputs and outputs.
// primitives: core BigInt arithmetic and decimal rendering in check_aligned_sum.
test "full width sums handle equal exponents and ambiguous leading limbs" {
  for p in [37, 38, 44, 45, 46, 100, 117] {
    let a = aligned_sum_power10(p - 1)
    let b = 10N * a - 1N
    check_aligned_sum(a, a, 0, p)
    check_aligned_sum(a, b, 0, p)
    check_aligned_sum(b, b - 3N, 0, p)
    check_aligned_sum(4N * a, 6N * a + 5N, 0, p)
    for d in [1, 2, 5, 8] {
      let f = aligned_sum_power10(d)
      let offset = 7N * a / f
      let step = aligned_sum_power10(p - 10)
      for delta in [-step, 0N, step] {
        check_aligned_sum(a + offset + delta, 7N * a + f / 2N, d, p)
        check_aligned_sum(10N * a - offset + delta, 7N * a + 1N, d, p)
      }
    }
  }
}

///|
// oracle: B
// source: exact signed BigInt alignment of dense limbs. Each partial
//   shift includes products above 2^32, and zero or equal shifts cover
//   the boundaries of the carry mask.
// shares: dec_coeff_from_bigint_repr and to_bigint convert inputs and outputs.
// primitives: BigInt arithmetic and decimal rendering in check_aligned_sum.
test "dense full width sums keep all spill bits for partial limb shifts" {
  let mut a = 5N
  let mut b = 7N
  for i in 0..<11 {
    a = a * 1000000000N + (if i % 2 == 0 { 999999999N } else { 314159265N })
    b = b * 1000000000N + (if i % 2 == 0 { 987654321N } else { 999999999N })
  }
  for shift in 0..<=8 {
    check_aligned_sum(a, b, shift, 100)
    check_aligned_sum(b, a, shift, 100)
  }
}

///|
// oracle: B
// source: exact signed sums at 2^64, on either side of a binary carry
//   or borrow, and at the maximum decimal alignment. Each precision
//   uses the guard remainder from integer division in check_aligned_sum.
// shares: coefficient conversion reads inputs and outputs only.
// primitives: core BigInt arithmetic and decimal rendering.
test "aligned compact sums cross binary word and decimal cut boundaries" {
  let top = (1N << 64) / 100N
  let tail = (1N << 64) % 100N
  let max = 999999999999999999N
  for p in [1, 15, 16, 17, 18] {
    for delta in [-1N, 0N, 1N] {
      check_aligned_sum(top, tail + delta, 2, p)
      check_aligned_sum(top + 1N, 100N - tail + delta, 2, p)
      check_aligned_sum(9N, 900000000000000000N + delta, 17, p)
    }
    for d in 0..<=18 {
      check_aligned_sum(max, max - 1N, d, p)
    }
  }
}

///|
// oracle: B
// source: align signed integers directly and divide by the target
//   power of ten. Long cancellations exercise restoration of the
//   fractional word, including zero and either side of one unit.
// shares: input/output conversion only in check_aligned_sum.
// primitives: core BigInt arithmetic and decimal rendering.
test "paired sums restore fractional places after cancellation" {
  let w = aligned_sum_power10(18)
  for p in [19, 20, 26, 34, 35, 36] {
    let limit = aligned_sum_power10(p)
    for d in 0..<=17 {
      let factor = aligned_sum_power10(d)
      check_aligned_sum(limit - 1N, limit - 3N, d, p)
      check_aligned_sum(w + 9N, limit - 1N, d, p)
      if (w + 9N) * factor + 1N < limit {
        for delta in [-1N, 0N, 1N] {
          check_aligned_sum(w + 9N, (w + 9N) * factor + delta, d, p)
        }
      }
    }
  }
}

///|
// oracle: B
// source: with F = 10^padding and H = 10^p - A, add L =
//   (A + t) F + delta. The exact sum is (10^p + t) F + delta,
//   straddling even and odd ties for t = 5, 15. At p = 36
//   the leading column also crosses the word radix.
// shares: input/output conversion only in check_aligned_sum.
// primitives: core BigInt arithmetic and decimal rendering.
test "paired addition carries across a decimal word and preserves sticky tails" {
  let w = aligned_sum_power10(18)
  for p in [19, 20, 26, 34, 35, 36] {
    let limit = aligned_sum_power10(p)
    for padding in [0, 1, 8, 9, 16, 17] {
      let f = aligned_sum_power10(padding)
      let a = w / f + 1N
      for t in [5N, 15N] {
        for delta in [-1N, 0N, 1N] {
          check_aligned_sum(limit - a, (a + t) * f + delta, padding, p)
        }
      }
    }
  }
}

///|
// oracle: A
// source: an exact tie increments only for odd q. A nonzero digit
//   below the cut breaks a tie upward. Include d=10^19, whose largest
//   remainders overflow a word when doubled.
// shares: aligned_sum_power10 uses integer multiplication only.
test "nearest-even word cut retains the strict sides of half" {
  for cut in 1..<=19 {
    let d = aligned_sum_power10(cut)
    let half = d / 2N
    for r in [0N, half - 1N, half, half + 1N, d - 1N] {
      for sticky in [false, true] {
        for q in [0UL, 1UL, 999999999999999998UL, 999999999999999999UL] {
          let up = 2N * r > d || (2N * r == d && (sticky || q % 2UL != 0UL))
          assert_eq(
            dec_coeff_word_increment(
              q,
              r.to_uint64(),
              half.to_uint64(),
              sticky,
              false,
              HalfEven,
            ),
            up,
          )
        }
      }
    }
  }
}
