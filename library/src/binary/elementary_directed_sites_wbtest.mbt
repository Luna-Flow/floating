///|
fn sites_context(precision : Int32) -> BinaryContext {
  binary_working_context(precision)
}

///|
/// `(low, high, below, above)` for a random `p`-bit value `low` in `[1, 4)`:
/// `high` is its successor, `below` and `above` are the midpoint of the two
/// moved by the relative amount `2^-100`, as 300-bit values. Whatever function
/// takes exactly `below` must round to `low`, and exactly `above` to `high`.
fn sites_neighbours(
  precision : Int32,
  exponent : Int32,
) -> (Binary, Binary, Binary, Binary) {
  let low = Binary::make_coeff(
    series_random(precision),
    exponent - precision + 1,
    precision,
  )
  let ulp = Binary::make_coeff(Coeff::one(), exponent - precision + 1, 300)
  let wide = sites_context(300)
  let high = low.add_ctx(ulp, wide).0
  let half = Binary::make_coeff(Coeff::one(), -1, 300)
  let mid = low.add_ctx(ulp.mul_ctx(half, wide).0, wide).0
  let shift = mid.mul_ctx(Binary::make_coeff(Coeff::one(), -100, 300), wide).0
  (low, high, mid.sub_ctx(shift, wide).0, mid.add_ctx(shift, wide).0)
}

///|
// oracle: A
// source: constructed hard-to-round cases written from the mathematics: the argument is built at 300 bits so that the exact value of exp10, log10 or x^(3/2) lies 2^-100 (relative) below or above the midpoint of two neighbouring p-bit numbers, so the correctly rounded result is the lower or the upper neighbour whatever the library does inside; the construction uses the library at 300 bits (log10, exp10, pow) only to place the argument, its error is 2^-290 against the distance 2^-100
// shares: series_random (bin_coeff_from_words, Coeff::shift_left, Coeff::sub_checked) and Binary::make_coeff, add_ctx, sub_ctx, mul_ctx at 300 bits build the midpoints; log10_ctx, exp10_ctx and pow_ctx at 300 bits place the argument (the function under test at a higher precision)
test "exp10, log10 and pow round a value 2^-100 from a midpoint to the right neighbour" {
  let wide = sites_context(300)
  let mut checked = 0
  for precision in [24, 53] {
    let target = sites_context(precision)
    for round in 0..<8 {
      let (low, high, below, above) = sites_neighbours(precision, round % 2)
      // exp10: the argument is log10 of the near-midpoint value
      for pair in [(below, low), (above, high)] {
        let (near, expected) = pair
        let argument = near.log10_ctx(wide).0
        assert_true(argument.exp10_ctx(target).0.compare(expected) == 0)
        // log10: the argument is 10^near, so log10 of it is near
        let power = near.exp10_ctx(wide).0
        assert_true(power.log10_ctx(target).0.compare(expected) == 0)
        // pow(x, 3/2) with x = near^(2/3)
        let two_thirds = Binary::from_int(2, precision=300).div_ctx(
            Binary::from_int(3, precision=300),
            wide,
          ).0
        let base = near.pow_ctx(two_thirds, wide).0
        let three_halves = Binary::from_int(3, precision=2).div_ctx(
            Binary::from_int(2, precision=2),
            sites_context(2),
          ).0
        assert_true(base.pow_ctx(three_halves, target).0.compare(expected) == 0)
        checked += 3
      }
    }
  }
  assert_true(checked == 96)
}

///|
fn sites_coeff(value : BigInt) -> Coeff {
  let words : Array[UInt64] = []
  let base = BigInt::from_int(1) << 64
  let mut rest = value
  while rest > BigInt::from_int(0) {
    words.push((rest % base).to_uint64())
    rest = rest / base
  }
  let array = FixedArray::make(Int32::max(words.length(), 1), 0UL)
  for i, word in words {
    array[i] = word
  }
  bin_coeff_from_words(array, array.length())
}

///|
/// `n / d` (`d > 0`) rounded to `work` bits toward negative or positive
/// infinity, by the integer division of the coefficients, as a wide `Binary`.
fn sites_directed_quotient(
  n : Binary,
  d : Binary,
  work : Int32,
  up : Bool,
) -> Binary {
  let negative = n.is_sign_minus()
  let big_n = series_big(n.coefficient_())
  let big_d = series_big(d.coefficient_())
  if big_n == BigInt::from_int(0) {
    return n
  }
  let shift = Int32::max(
    work + 4 + d.coefficient_().bit_length() - n.coefficient_().bit_length(),
    0,
  )
  let scaled = big_n << shift
  let quotient = scaled / big_d
  let inexact_division = scaled % big_d != BigInt::from_int(0)
  let bits = sites_coeff(quotient).bit_length()
  let drop = bits - work
  let high = quotient >> drop
  let inexact = inexact_division || high << drop != quotient
  // magnitude rounded away from zero when the direction asks for the larger value
  let away = inexact && negative != up
  let magnitude = if away { high + BigInt::from_int(1) } else { high }
  Binary::make_coeff(
    sites_coeff(magnitude),
    n.exponent2() - d.exponent2() - shift + drop,
    300,
    negative~,
  )
}

///|
fn sites_minmax(values : Array[Binary], want_max : Bool) -> Binary {
  let mut best = values[0]
  for v in values[1:] {
    if (want_max && v.compare(best) > 0) || (!want_max && v.compare(best) < 0) {
      best = v
    }
  }
  best
}

///|
// oracle: A
// source: the enclosure of binary_scaled_bounds and binary_quotient_bounds_at written from its definition with independent arithmetic: the four exact products of the outward-rounded scalar and the pair (exact in a 700-bit context), their minimum rounded down and maximum rounded up to the working precision by Binary::with_precision_raw (another routine than the directed mul_ctx), and for the quotient the four exact quotients by integer division of the coefficients on BigInt, rounded to the working precision toward each infinity; each bound is compared on its own, so swapping the two rounding directions, the two ends of the scalar, or the two ends of the pair fails
// shares: series_random (bin_coeff_from_words, Coeff::shift_left, Coeff::sub_checked), Binary::make_coeff, series_big and Binary::mul_ctx at 700 bits (exact for these operand sizes) build the operands and the exact products
test "scaled and quotient bounds are the directed roundings of the exact extremes, bound by bound" {
  let exact = sites_context(700)
  let mut checked = 0
  for work in [88, 117, 200] {
    for sign_case in 0..<6 {
      for round in 0..<4 {
        let scalar_negative = sign_case % 2 == 1
        let scalar = Binary::make_coeff(
          series_random(300),
          round - 300,
          300,
          negative=scalar_negative,
        )
        // a pair of working-precision numbers: both positive, both negative, or straddling zero
        let first = Binary::make_coeff(series_random(work), round - work, work)
        let second = Binary::make_coeff(
          series_random(work),
          round - work + 1,
          work,
        )
        let (small, large) = if first.compare(second) <= 0 {
          (first, second)
        } else {
          (second, first)
        }
        let pair = match sign_case / 2 {
          0 => (small, large)
          1 => (large.neg(), small.neg())
          _ => (small.neg(), large)
        }
        let lower_scalar = scalar.with_precision_raw(
          work,
          BinaryRoundingMode::RoundTowardNegative,
        )
        let upper_scalar = scalar.with_precision_raw(
          work,
          BinaryRoundingMode::RoundTowardPositive,
        )
        let products = [
          pair.0.mul_ctx(lower_scalar, exact).0,
          pair.0.mul_ctx(upper_scalar, exact).0,
          pair.1.mul_ctx(lower_scalar, exact).0,
          pair.1.mul_ctx(upper_scalar, exact).0,
        ]
        let expected_lower = sites_minmax(products, false).with_precision_raw(
          work,
          BinaryRoundingMode::RoundTowardNegative,
        )
        let expected_upper = sites_minmax(products, true).with_precision_raw(
          work,
          BinaryRoundingMode::RoundTowardPositive,
        )
        let (lower, upper) = binary_scaled_bounds(pair, scalar, work)
        assert_true(lower.compare(expected_lower) == 0)
        assert_true(upper.compare(expected_upper) == 0)
        // the quotient of the pair by a positive pair
        let denominator = (
          Binary::make_coeff(series_random(work), -work, work),
          Binary::make_coeff(series_random(work), -work + 1, work),
        )
        let denominator = if denominator.0.compare(denominator.1) <= 0 {
          denominator
        } else {
          (denominator.1, denominator.0)
        }
        let quotients_down = [
          sites_directed_quotient(pair.0, denominator.0, work, false),
          sites_directed_quotient(pair.0, denominator.1, work, false),
          sites_directed_quotient(pair.1, denominator.0, work, false),
          sites_directed_quotient(pair.1, denominator.1, work, false),
        ]
        let quotients_up = [
          sites_directed_quotient(pair.0, denominator.0, work, true),
          sites_directed_quotient(pair.0, denominator.1, work, true),
          sites_directed_quotient(pair.1, denominator.0, work, true),
          sites_directed_quotient(pair.1, denominator.1, work, true),
        ]
        guard binary_quotient_bounds_at(pair, denominator, work)
          is Some((q_lower, q_upper)) else {
          fail("quotient bounds declined")
        }
        assert_true(q_lower.compare(sites_minmax(quotients_down, false)) == 0)
        assert_true(q_upper.compare(sites_minmax(quotients_up, true)) == 0)
        checked += 1
      }
    }
  }
  assert_true(checked == 72)
}
