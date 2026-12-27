///|
/// `rect_sum` on `Coeff` operations: the form it replaced and the JS form
/// (`elementary_fixed_rect_js.mbt`), kept here as the reference.
fn rect_sum_coeff_form(
  coefficients : Array[Coeff],
  powers : Array[Coeff],
  plan : RectPlan,
  f : Int32,
) -> Coeff {
  let m = plan.block
  let mut acc = Coeff::zero()
  let mut beta = plan.blocks - 1
  while beta >= 0 {
    let base = beta * m
    let mut block = coefficients[base].mul(powers[0])
    for j in 1..<m {
      block = block.add(coefficients[base + j].mul(powers[j]))
    }
    if beta == plan.blocks - 1 {
      acc = block
    } else {
      acc = block.add(powers[m].mul(acc).shift_right(f))
    }
    beta -= 1
  }
  acc
}

///|
/// The Horner recurrence of `rect_sum` written from its statement on `BigInt`.
fn rect_sum_big(
  coefficients : Array[Coeff],
  powers : Array[Coeff],
  plan : RectPlan,
  f : Int32,
) -> BigInt {
  let m = plan.block
  let mut acc = BigInt::from_int(0)
  let mut beta = plan.blocks - 1
  while beta >= 0 {
    let mut block = BigInt::from_int(0)
    for j in 0..<m {
      block = block +
        series_big(coefficients[beta * m + j]) * series_big(powers[j])
    }
    acc = if beta == plan.blocks - 1 {
      block
    } else {
      block + ((series_big(powers[m]) * acc) >> f)
    }
    beta -= 1
  }
  acc
}

///|
fn rect_check(
  coefficients : Array[Coeff],
  powers : Array[Coeff],
  plan : RectPlan,
  f : Int32,
  label : String,
) -> Unit raise {
  let got = rect_sum(coefficients, powers, plan, f)
  let by_coeff = rect_sum_coeff_form(coefficients, powers, plan, f)
  let by_big = rect_sum_big(coefficients, powers, plan, f)
  if got.compare(by_coeff) != 0 || series_big(got) != by_big {
    fail(
      "rect_sum mismatch: \{label} f=\{f} m=\{plan.block} blocks=\{plan.blocks}",
    )
  }
}

///|
// oracle: A
// source: the Horner recurrence of rect_sum written from its statement on core BigInt (multiplication, shift, addition of another implementation), operands from a fixed xorshift seed; and E: the Coeff form it replaced; grids: f at and around the limb boundaries (63 to 1088), table coefficients N!/i! for the real plans of k = 4 to 14, a = 0, 1, random, 2^(f-k) - 1, and synthetic plans with all-ones coefficients and powers equal to 2^f, where the sum reaches the capacity bound, and with a zero p_m
// shares: rect_plan, rect_factorial_terms, rect_inverse_factorials and rect_powers build the operands (the coefficients and powers are checked by the BigInt and Coeff forms on the same operands, so a wrong one cannot hide a wrong sum), series_big and series_random (bin_coeff_word, bin_coeff_from_words, Coeff::shift_left, Coeff::sub_checked, Coeff::bit_length) convert to BigInt
test "rect_sum equals the BigInt recurrence and the Coeff form on real and extreme plans" {
  let mut checked = 0
  for f in [63, 64, 65, 127, 128, 129, 192, 256, 320, 1024, 1088] {
    for k in [4, 5, 7, 9, 12, 14] {
      if f <= k + 8 {
        continue
      }
      let plan = rect_plan(rect_factorial_terms(k, f), f)
      let table = rect_inverse_factorials(plan.terms)
      let top = Coeff::one().shift_left(f - k)
      let choices = [
        Coeff::zero(),
        Coeff::one(),
        series_random(Int32::max(f - k - 1, 1)),
        top.sub_checked(Coeff::one()).unwrap(),
      ]
      for a in choices {
        let powers = rect_powers(a, f, plan.block)
        rect_check(table.coefficients, powers, plan, f, "table a")
        checked += 1
      }
    }
    // synthetic: all-ones coefficients, every power 2^f, so every term and every
    // Horner step is as large as the capacity bound allows; the coefficient
    // widths make `bits(c) + f` a multiple of 64, where the capacity has no
    // spare bits from the rounding up to whole limbs
    for coefficient_bits in [64, 128, 300] {
      for (m, blocks) in [(1, 1), (1, 3), (2, 2), (3, 5), (7, 12)] {
        let plan : RectPlan = { terms: m * blocks, block: m, blocks, }
        let ones = Coeff::one()
          .shift_left(coefficient_bits)
          .sub_checked(Coeff::one())
          .unwrap()
        let coefficients = Array::make(m * blocks, ones)
        let powers = Array::make(m + 1, Coeff::one().shift_left(f))
        rect_check(coefficients, powers, plan, f, "all ones, p = 2^f")
        // a zero p_m: the Horner term vanishes
        powers[m] = Coeff::zero()
        rect_check(coefficients, powers, plan, f, "all ones, p_m = 0")
        checked += 2
      }
    }
    // random coefficients of 1 to 700 bits and random powers of at most f bits
    for (m, blocks) in [(1, 1), (1, 3), (2, 2), (3, 5), (7, 12)] {
      let plan : RectPlan = { terms: m * blocks, block: m, blocks, }
      let mixed = Array::makei(m * blocks, fn(i) {
        series_random(1 + i * 97 % 700)
      })
      let random_powers = Array::makei(m + 1, fn(i) {
        if i == 0 {
          Coeff::one().shift_left(f)
        } else {
          series_random(Int32::max(f - i * 3, 1))
        }
      })
      rect_check(mixed, random_powers, plan, f, "random")
      checked += 1
    }
  }
  assert_true(checked > 150)
}

///|
// oracle: A
// source: sums written out by hand in the comments below (carries across the limb boundary and out of the top limb), and a BigInt check of fixed_limbs_add on random limb arrays
// shares: series_big, series_random and bin_coeff_from_words convert and build the operands
test "fixed_limbs_add carries across limbs and stops at the capacity" {
  // 2^64 - 1 + 1 = 2^64: the carry enters limb 1
  let sum = FixedArray::from_array([0xFFFFFFFFFFFFFFFFUL, 0UL, 0UL])
  fixed_limbs_add(sum, FixedArray::from_array([1UL]), 1, 3)
  assert_eq(sum[0], 0UL)
  assert_eq(sum[1], 1UL)
  assert_eq(sum[2], 0UL)
  // (2^128 - 1) + 1 = 2^128: the carry runs through two limbs into the third
  let wide = FixedArray::from_array([
    0xFFFFFFFFFFFFFFFFUL, 0xFFFFFFFFFFFFFFFFUL, 0UL,
  ])
  fixed_limbs_add(wide, FixedArray::from_array([1UL]), 1, 3)
  assert_eq(wide[0], 0UL)
  assert_eq(wide[1], 0UL)
  assert_eq(wide[2], 1UL)
  // an incoming carry plus a full limb: 0xFF..FF + 0xFF..FF = 2^65 - 2
  let both = FixedArray::from_array([
    0xFFFFFFFFFFFFFFFFUL, 0xFFFFFFFFFFFFFFFFUL, 0UL,
  ])
  fixed_limbs_add(
    both,
    FixedArray::from_array([0xFFFFFFFFFFFFFFFFUL, 0xFFFFFFFFFFFFFFFFUL]),
    2,
    3,
  )
  assert_eq(both[0], 0xFFFFFFFFFFFFFFFEUL)
  assert_eq(both[1], 0xFFFFFFFFFFFFFFFFUL)
  assert_eq(both[2], 1UL)
  // random operands against BigInt
  for bits in [1, 63, 64, 65, 128, 200, 500] {
    for _ in 0..<20 {
      let a = series_random(bits)
      let b = series_random(Int32::max(bits - 1, 1))
      let capacity = (bits + 63) / 64 + 1
      let left = FixedArray::make(capacity, 0UL)
      let right = FixedArray::make(capacity, 0UL)
      let a_limbs = (a.bit_length() + 63) / 64
      let b_limbs = (b.bit_length() + 63) / 64
      for i in 0..<a_limbs {
        left[i] = bin_coeff_word(a, i)
      }
      for i in 0..<b_limbs {
        right[i] = bin_coeff_word(b, i)
      }
      fixed_limbs_add(left, right, b_limbs, capacity)
      assert_true(
        series_big(bin_coeff_from_words(left, capacity)) ==
        series_big(a) + series_big(b),
      )
    }
  }
}

///|
/// Reference in core BigInt. Form i! in ascending order, divide N! by
/// each i!, and collect whole blocks before evaluating the nested floors.
fn exp_rect_big(a : BigInt, f : Int32, plan : RectPlan) -> BigInt {
  let m = plan.block
  let unit = 1N << f
  let powers = [unit, a]
  for j in 2..<=m {
    powers.push(powers[(j + 1) / 2] * powers[j / 2] / unit)
  }
  let mut factorial = 1N
  for i in 1..<=plan.terms {
    factorial = factorial * BigInt::from_int(i)
  }
  let blocks = Array::make(plan.blocks, 0N)
  let mut denominator = 1N
  for i in 0..<plan.terms {
    let term = factorial / denominator * powers[i % m]
    blocks[i / m] = blocks[i / m] + term
    denominator = denominator * BigInt::from_int(i + 1)
  }
  let mut sum = 0N
  for i = plan.blocks - 1; i >= 0; i = i - 1 {
    sum = blocks[i] + powers[m] * sum / unit
  }
  sum / factorial
}

///|
// oracle: A
// source: exp_rect_big on core BigInt, using forward factorials, independent
// integer division for every coefficient, the stated balanced power floors
// and one final division. Include 12!/13! and 20!/21!, zero powers, odd
// and even blocks, a single block and a single column, and unaligned f.
// shares: RectPlan is input data. sites_coeff and series_big use
// bin_coeff_from_words, bin_coeff_word and Coeff::bit_length for conversion only.
test "exp Taylor low matches independent integer floors at word boundaries" {
  for
    (f, m, blocks) in [
      (64, 1, 1),
      (128, 3, 3),
      (191, 3, 4),
      (192, 3, 4),
      (192, 1, 13),
      (256, 4, 4),
      (256, 5, 4),
      (320, 20, 1),
      (320, 3, 7),
    ] {
    let plan : RectPlan = { terms: m * blocks, block: m, blocks, }
    for
      a in [
        0N,
        1N,
        (1N << (f / 2)) - 1N,
        (1N << (f - 14)) - 1N,
        (1N << f) / 53N,
        (1N << (f - 4)) - 1N,
      ] {
      let got = binary_exp_taylor_low(sites_coeff(a), f, plan)
      if series_big(got) != exp_rect_big(a, f, plan) {
        fail("exp Taylor floor f=\{f} m=\{m} blocks=\{blocks} a=\{a}")
      }
    }
  }
}

///|
// oracle: A
// source: for a = 0 or 1, p_2 and all later balanced powers vanish,
// so the exact scaled polynomial is 2^f + a at the three table widths.
// At a = 2^(f-14) - 1 use the direct core BigInt reference with the
// required term counts 9, 12 and 16. The enclosure adds 10 units.
// shares: sites_coeff and series_big use bin_coeff_from_words, bin_coeff_word
// and Coeff::bit_length for conversion only.
test "exp Taylor table widths preserve both integer endpoints" {
  for (f, m, blocks) in [(128, 3, 3), (192, 3, 4), (256, 4, 4)] {
    let plan : RectPlan = { terms: m * blocks, block: m, blocks, }
    for a in [0N, 1N, (1N << (f - 14)) - 1N] {
      let expected = if a < 2N {
        (1N << f) + a
      } else {
        exp_rect_big(a, f, plan)
      }
      let (low, high) = binary_exp_taylor_fixed(sites_coeff(a), f, 14)
      assert_true(series_big(low) == expected)
      assert_true(series_big(high) == expected + 10N)
    }
  }
}
