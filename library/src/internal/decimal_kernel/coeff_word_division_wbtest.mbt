///|
// oracle: A
// source: integer division of 2^122 by each leading word. The quotient
//   of the three leading words divided by the top two, capped at W-1,
//   gives the digit after D3 and before subtracting the full divisor.
// shares: sqrt_diff_next selects inputs. Only BigInt computes the expected values.
test "paired division reciprocal and trial quotient at normalization boundaries" {
  let w = 1000000000000000000UL
  let radix = BigInt::from_uint64(w)
  let seed = Ref(7319UL)
  for i in 0..<1024 {
    let top = match i {
      0 => w / 2UL
      1 => (1UL << 59) - 1UL
      2 => 1UL << 59
      3 => w - 1UL
      _ => w / 2UL + sqrt_diff_next(seed) % (w / 2UL)
    }
    let d = BigInt::from_uint64(top)
    let inverse = dec_coeff_word_inverse(top)
    assert_eq(BigInt::from_uint64(inverse), (1N << 122) / d)
    let second = sqrt_diff_next(seed) % w
    let next = sqrt_diff_next(seed) % w
    let below = sqrt_diff_next(seed) % w
    for upper in [0UL, sqrt_diff_next(seed) % top, top - 1UL, top] {
      let hi = BigInt::from_uint64(upper) * radix + BigInt::from_uint64(next)
      let n = hi * radix + BigInt::from_uint64(below)
      let q = n / (d * radix + BigInt::from_uint64(second))
      let expected = if q >= radix { w - 1UL } else { q.to_uint64() }
      assert_eq(
        dec_coeff_word_trial(upper, next, below, top, second, inverse),
        expected,
      )
    }
  }
}

///|
// oracle: A
// source: n = q*d + r with 0 <= r < d. Odd and even limb counts cover
//   the padding at either end. For r = d-1 and a nonzero low divisor
//   word, the high words can suggest q+1 and require an add-back.
// shares: pow10 builds BigInt powers. dec_coeff_from_bigint_repr and
//   to_bigint convert the inputs and outputs of the division under test.
test "paired division restores scaled remainders and both quotient parities" {
  for limbs in [8, 9, 10, 11, 28, 29, 112, 113] {
    let b = pow10(9 * limbs)
    for d in [b / 2N, b / 2N + 1N, b - 1N, b / 1000000000N + 3N] {
      let divisor = dec_coeff_from_bigint_repr(d)
      for count in [5, 6, 7, 13, 24] {
        let x = pow10(9 * count)
        for q in [x - 1N, x, x + 1N, x / 3N] {
          for r in [0N, 1N, d / 2N, d - 1N] {
            let n = dec_coeff_from_bigint_repr(q * d + r)
            let (quotient, remainder) = dec_coeff_div_rem_knuth_repr(n, divisor)
            assert_eq(quotient.to_bigint(), q)
            assert_eq(remainder.to_bigint(), r)
          }
        }
      }
    }
  }
}

///|
// oracle: B
// source: form q = floor(n*10^shift/d) with the two guard digits,
//   then round from the exact residue n*10^shift - q_kept*d*10^cut.
//   Each denominator ends in a unit prime to ten or has at most eight
//   factors of two and five, so exact quotients have zero residue.
// primitives: core BigInt multiplication, division, comparison and remainder.
// shares: sqrt_diff_next selects inputs, aligned_sum_power10 uses only
//   integer multiplication, and coefficient conversion reads the answer.
test "two-word quotients match exact division across widths and modes" {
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
  let seed = Ref(847UL)
  let w = 1000000000000000000N
  let end = w * w - 1N
  let rows = [
    (end, end),
    (end - 1N, end),
    (end, end / 2N),
    (end, w + 1N),
    (w, end),
    (w, w + 256N),
    (end, w + 390625N),
  ]
  for i in 0..<180 {
    let n = BigInt::from_uint64(sqrt_diff_next(seed)) * w +
      BigInt::from_uint64(sqrt_diff_next(seed))
    let d = BigInt::from_uint64(sqrt_diff_next(seed)) * w +
      BigInt::from_uint64(sqrt_diff_next(seed))
    let n_base = aligned_sum_power10(18 + i % 18)
    let d_base = aligned_sum_power10(18 + (i / 9 + i * 11) % 18)
    rows.push(
      (n_base + n % (9N * n_base), d_base + d % (9N * d_base) / 10N * 10N + 7N),
    )
  }
  for row in rows {
    let (n, d) = row
    let a = dec_coeff_from_bigint_repr(n)
    let b = dec_coeff_from_bigint_repr(d)
    for p in 19..<=36 {
      let shift = p + 2 + d.to_string().length() - n.to_string().length()
      let scaled = n * aligned_sum_power10(shift)
      let digits = (scaled / d).to_string().length()
      let divisor = d * aligned_sum_power10(digits - p)
      let q = scaled / divisor
      let r = scaled % divisor
      for mode in modes {
        for negative in [false, true] {
          let increment = match mode {
            Down => false
            Up => true
            Floor => negative
            Ceiling => !negative
            ZeroFiveUp => q % 5N == 0N
            HalfEven => 2N * r > divisor || (2N * r == divisor && q % 2N == 1N)
            HalfUp => 2N * r >= divisor
            HalfDown => 2N * r > divisor
          }
          let result = dec_coeff_quotient_rounded(
            a, shift, b, p, negative, mode,
          )
          if r == 0N {
            assert_true(result.magnitude.is_zero())
            assert_false(result.inexact)
          } else {
            assert_eq(
              result.magnitude.to_bigint(),
              if increment {
                q + 1N
              } else {
                q
              },
            )
            assert_eq(result.digits, digits)
            assert_true(result.inexact)
          }
        }
      }
    }
  }
}

///|
// oracle: A
// source: (10^18+1)/2^119 and (10^18+1)/5^51 terminate after more
//   than 36 places. A remainder after 36 digits must not mark them inexact.
// shares: conversion from BigInt constructs the inputs and is_zero reads
//   the sentinel that requests exact division.
test "two-word quotients retain the exact route for late termination" {
  for d in [1N << 119, 444089209850062616169452667236328125N] {
    let result = dec_coeff_quotient_rounded(
      dec_coeff_from_bigint_repr(1000000000000000001N),
      55,
      dec_coeff_from_bigint_repr(d),
      36,
      false,
      HalfEven,
    )
    assert_true(result.magnitude.is_zero())
  }
}
