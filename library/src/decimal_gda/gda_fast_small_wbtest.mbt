///|
struct GdaFastRandom {
  mut fast_state : UInt64
}

///|
fn GdaFastRandom::next(self : GdaFastRandom) -> UInt64 {
  self.fast_state = self.fast_state * 6364136223846793005UL +
    1442695040888963407UL
  self.fast_state >> 11
}

///|
fn GdaFastRandom::below(self : GdaFastRandom, limit : Int32) -> Int32 {
  (self.next() % limit.to_uint64()).to_int()
}

///|
/// A coefficient of `digits` digits (1 to 18): random, all nines, a one with
/// zeros, a five with zeros, or a value just below a power of ten, so that
/// ties, carries and exact results occur.
fn gda_fast_coefficient(random : GdaFastRandom, digits : Int32) -> UInt64 {
  let low = gda_fast_pow10.unsafe_get(digits - 1)
  let span = gda_fast_pow10.unsafe_get(digits) - low
  match random.below(8) {
    0 => gda_fast_pow10.unsafe_get(digits) - 1UL
    1 => low
    2 =>
      low * 5UL % gda_fast_pow10.unsafe_get(digits) +
      (if digits == 1 { 5UL } else { 0UL })
    3 => gda_fast_pow10.unsafe_get(digits) - 1UL - random.next() % 10UL
    _ => low + random.next() % span
  }
}

///|
fn gda_fast_operand_value(random : GdaFastRandom, around : Int32) -> Decimal {
  let digits = match random.below(4) {
    0 => 1 + random.below(4)
    1 => 1 + random.below(18)
    _ => 10 + random.below(9)
  }
  let mut coefficient = gda_fast_coefficient(random, digits)
  if coefficient == 0UL {
    coefficient = 1UL
  }
  let exponent = around +
    random.below(9) -
    4 +
    (if random.below(10) == 0 { random.below(60) - 30 } else { 0 })
  finite_with_exponent_repr(
    random.below(2) == 0,
    DecCoeff::Small(coefficient),
    exponent,
    digits,
  )
}

///|
fn gda_fast_context(random : GdaFastRandom) -> GdaContext {
  let precisions = [1, 2, 3, 5, 7, 9, 15, 16, 17, 18, 19, 34]
  let roundings = [
    GdaRoundingMode::HalfEven,
    HalfUp,
    HalfDown,
    Down,
    Ceiling,
    Floor,
    Up,
    ZeroFiveUp,
  ]
  let wide = random.below(3) != 0
  let e_min = if wide { -999999 } else { -random.below(40) }
  let e_max = if wide { 999999 } else { random.below(40) }
  match
    GdaContext::try_new(
      precision=precisions[random.below(12)],
      rounding=roundings[random.below(8)],
      e_min~,
      e_max~,
      clamp=random.below(4) == 0,
      extended=random.below(8) != 0,
    ) {
    Ok(context) => context
    Err(_) => GdaContext::decimal64()
  }
}

///|
fn gda_fast_same(
  actual : GdaOutcome[Decimal],
  expected : GdaOutcome[Decimal],
) -> Bool {
  actual.value().to_string() == expected.value().to_string() &&
  actual.value().precision() == expected.value().precision() &&
  actual.raised() == expected.raised() &&
  actual.next_context().flags() == expected.next_context().flags() &&
  (match (actual, expected) {
    (Completed(_, _, _), Completed(_, _, _)) => true
    (Trapped(a, _, _, _), Trapped(b, _, _, _)) => a == b
    _ => false
  })
}

///|
fn gda_fast_generic_sum(
  lhs : Decimal,
  rhs : Decimal,
  ctx : GdaContext,
  subtract_rhs : Bool,
) -> GdaOutcome[Decimal] {
  let decimal_context = ctx.decimal_context()
  let (value, flags) = if subtract_rhs {
    lhs.sub_ctx(rhs, decimal_context)
  } else {
    lhs.add_ctx(rhs, decimal_context)
  }
  complete_decimal_gda(value, ctx, flags)
}

///|
// oracle: E
// source: the general route as the reference: `gda_fast_generic_sum` or mul_ctx / div_ctx then complete_decimal_gda, compared with the fast path on random operands of 1 to 18 digits (ties, carries, exact results) and every context shape
// shares: complete_decimal_gda, add_ctx, sub_ctx, mul_ctx, div_ctx
// underneath: the general route (add_ctx, sub_ctx, mul_ctx, div_ctx, then complete_decimal_gda) has level A oracles on extended arithmetic without traps: the official decTest corpus (gate stages DECIMAL_GDA: official decTest and official0) and the CPython rows of plain_operator_rows_wbtest.mbt (precision 3, 16, 34); traps, the chaining of the status and the subset arithmetic (extended false) have no level A or B oracle, so those inputs stay level E
test "fast sum equals the general path" {
  let random = { fast_state: 0x5DEECE66D7UL, }
  let mut fast = 0
  let mut rounded = 0
  for index in 0..<60000 {
    let context = gda_fast_context(random)
    let around = random.below(30) - 15
    let lhs = gda_fast_operand_value(random, around)
    let rhs = gda_fast_operand_value(random, around + random.below(7) - 3)
    let negate_rhs = index % 2 == 1
    let expected = gda_fast_generic_sum(lhs, rhs, context, negate_rhs)
    match gda_fast_sum(lhs, rhs, context, negate_rhs) {
      Some(outcome) => {
        fast += 1
        if expected.raised().rounded {
          rounded += 1
        }
        assert_true(gda_fast_same(outcome, expected))
      }
      None => ()
    }
    let public = if negate_rhs {
      subtract(lhs, rhs, context)
    } else {
      add(lhs, rhs, context)
    }
    assert_true(gda_fast_same(public, expected))
  }
  assert_true(fast > 15000)
  assert_true(rounded > 3000)
}

///|
// oracle: E
// source: the general route as the reference: `gda_fast_generic_sum` or mul_ctx / div_ctx then complete_decimal_gda, compared with the fast path on random operands of 1 to 18 digits (ties, carries, exact results) and every context shape
// shares: complete_decimal_gda, add_ctx, sub_ctx, mul_ctx, div_ctx
// underneath: the general route (add_ctx, sub_ctx, mul_ctx, div_ctx, then complete_decimal_gda) has level A oracles on extended arithmetic without traps: the official decTest corpus (gate stages DECIMAL_GDA: official decTest and official0) and the CPython rows of plain_operator_rows_wbtest.mbt (precision 3, 16, 34); traps, the chaining of the status and the subset arithmetic (extended false) have no level A or B oracle, so those inputs stay level E
test "fast sum of near-equal and cancelling values" {
  let random = { fast_state: 0x1234ABCDEFUL, }
  let mut fast = 0
  for _ in 0..<40000 {
    let context = gda_fast_context(random)
    let lhs = gda_fast_operand_value(random, random.below(10) - 5)
    let delta = finite_with_exponent_repr(
      lhs.is_signed(),
      DecCoeff::Small(1UL + random.next() % 1000UL),
      lhs.exponent10() + random.below(5) - 2,
      4,
    )
    let rhs = if random.below(3) == 0 {
      lhs.neg()
    } else {
      lhs.neg().add(delta)
    }
    let expected = gda_fast_generic_sum(lhs, rhs, context, false)
    match gda_fast_sum(lhs, rhs, context, false) {
      Some(outcome) => {
        fast += 1
        assert_true(gda_fast_same(outcome, expected))
      }
      None => ()
    }
  }
  assert_true(fast > 8000)
}

///|
// oracle: E
// source: the general route as the reference: `gda_fast_generic_sum` or mul_ctx / div_ctx then complete_decimal_gda, compared with the fast path on random operands of 1 to 18 digits (ties, carries, exact results) and every context shape
// shares: complete_decimal_gda, add_ctx, sub_ctx, mul_ctx, div_ctx
// underneath: the general route (add_ctx, sub_ctx, mul_ctx, div_ctx, then complete_decimal_gda) has level A oracles on extended arithmetic without traps: the official decTest corpus (gate stages DECIMAL_GDA: official decTest and official0) and the CPython rows of plain_operator_rows_wbtest.mbt (precision 3, 16, 34); traps, the chaining of the status and the subset arithmetic (extended false) have no level A or B oracle, so those inputs stay level E
test "fast product equals the general path" {
  let random = { fast_state: 0x2545F4914F6CDD1DUL, }
  let mut fast = 0
  let mut rounded = 0
  for _ in 0..<60000 {
    let context = gda_fast_context(random)
    let lhs = gda_fast_operand_value(random, random.below(30) - 15)
    let rhs = gda_fast_operand_value(random, random.below(30) - 15)
    let decimal_context = context.decimal_context()
    let (value, flags) = lhs.mul_ctx(rhs, decimal_context)
    let expected = complete_decimal_gda(value, context, flags)
    match gda_fast_product(lhs, rhs, context) {
      Some(outcome) => {
        fast += 1
        if expected.raised().rounded {
          rounded += 1
        }
        assert_true(gda_fast_same(outcome, expected))
      }
      None => ()
    }
    assert_true(gda_fast_same(multiply(lhs, rhs, context), expected))
  }
  assert_true(fast > 20000)
  assert_true(rounded > 5000)
}

///|
// oracle: E
// source: the general route as the reference: `gda_fast_generic_sum` or mul_ctx / div_ctx then complete_decimal_gda, compared with the fast path on random operands of 1 to 18 digits (ties, carries, exact results) and every context shape
// shares: complete_decimal_gda, add_ctx, sub_ctx, mul_ctx, div_ctx
// underneath: the general route (add_ctx, sub_ctx, mul_ctx, div_ctx, then complete_decimal_gda) has level A oracles on extended arithmetic without traps: the official decTest corpus (gate stages DECIMAL_GDA: official decTest and official0) and the CPython rows of plain_operator_rows_wbtest.mbt (precision 3, 16, 34); traps, the chaining of the status and the subset arithmetic (extended false) have no level A or B oracle, so those inputs stay level E
test "fast quotient equals the general path" {
  let random = { fast_state: 0x9E3779B97F4A7C15UL, }
  let mut fast = 0
  for index in 0..<60000 {
    let context = gda_fast_context(random)
    let rhs = gda_fast_operand_value(random, random.below(30) - 15)
    // every fourth divisor is a power of two or of five, whose quotients have
    // long finite expansions
    let rhs = if index % 4 == 0 {
      let base = if random.below(2) == 0 { 2UL } else { 5UL }
      let mut power = 1UL
      for _ in 0..<random.below(24) {
        if power < 100000000000000000UL / base {
          power = power * base
        }
      }
      finite_with_exponent_repr(
        rhs.is_signed(),
        DecCoeff::Small(power),
        rhs.exponent10(),
        1,
      )
    } else {
      rhs
    }
    let lhs = gda_fast_operand_value(random, random.below(30) - 15)
    let (value, flags) = lhs.div_ctx(rhs, context.decimal_context())
    let expected = complete_decimal_gda(value, context, flags)
    match gda_fast_quotient(lhs, rhs, context) {
      Some(outcome) => {
        fast += 1
        assert_true(gda_fast_same(outcome, expected))
      }
      None => ()
    }
    assert_true(gda_fast_same(divide(lhs, rhs, context), expected))
  }
  assert_true(fast > 15000)
}

///|
// oracle: A
// source: design limits of the fast path, written out from the comments of the source (not a standard: the cut-offs are the implementation's own, a documented limit): a 23-digit operand, a NaN and a zero are outside the fast paths, so each of gda_fast_sum, gda_fast_product and gda_fast_quotient returns None
// shares: Decimal::from_string (reads the operands)
test "fast paths decline what they do not cover" {
  let context = GdaContext::new(precision=16)
  let one = Decimal::from_string("1").unwrap()
  let wide = Decimal::from_string("12345678901234567890123").unwrap()
  assert_true(gda_fast_sum(one, wide, context, false) is None)
  assert_true(gda_fast_product(one, wide, context) is None)
  assert_true(gda_fast_quotient(one, wide, context) is None)
  assert_true(
    gda_fast_sum(one, Decimal::nan(precision=16), context, false) is None,
  )
  assert_true(
    gda_fast_sum(one, Decimal::from_string("0").unwrap(), context, false)
    is None,
  )
  assert_true(gda_fast_sum(one, one.neg(), context, false) is None)
  // an exact quotient is left to the general path
  assert_true(
    gda_fast_quotient(one, Decimal::from_string("4").unwrap(), context) is None,
  )
  let big = GdaContext::new(precision=34)
  assert_true(gda_fast_sum(one, one, big, false) is None)
  let basic = GdaContext::new(precision=16, extended=false)
  assert_true(gda_fast_sum(one, one, basic, false) is None)
  let zero_five = GdaContext::new(precision=16, rounding=ZeroFiveUp)
  assert_true(gda_fast_sum(one, one, zero_five, false) is None)
}

///|
// oracle: A
// source: the division identity n = q * d + r, with q prescribed and
// 0 <= r < d. Core BigInt constructs the input pair independently.
// shares: nothing
test "decimal power division recovers every prescribed quotient at word boundaries" {
  let max = 0xffff_ffff_ffff_ffffUL
  let random = { fast_state: 0x48639152AD5842BCUL, }
  let mut d = 1N
  for k in 1..<=19 {
    d = d * 10N
    for i in 0..<128 {
      let q = match i {
        0 => 0UL
        1 => 1UL
        2 => 0xffff_ffffUL
        3 => 0x1_0000_0000UL
        4 => 0x7fff_ffff_ffff_ffffUL
        5 => 0x8000_0000_0000_0000UL
        6 => max - 1UL
        7 => max
        _ => (random.next() << 11) | (random.next() & 2047UL)
      }
      for r in [0N, 1N, d / 2N - 1N, d / 2N, d / 2N + 1N, d - 1N] {
        let n = BigInt::from_uint64(q) * d + r
        let high = (n >> 64).to_uint64()
        let low = n.to_uint64()
        assert_eq(gda_fast_div_power(high, low, k), q)
        let small = match i {
          0 => 0UL
          1 => 1UL
          2 => 999999999999999999UL
          3 => 999999999999999998UL
          _ => q % 1000000000000000000UL
        }
        let x = BigInt::from_uint64(small) * d + r
        assert_eq(
          gda_fast_div_compact((x >> 64).to_uint64(), x.to_uint64(), k),
          small,
        )
      }
    }
  }
}

///|
// oracle: B
// source: the unrounded integer is prescribed just inside or
//   outside each p+1 digit boundary. One more binary high word
//   tests that the low word alone cannot trigger the shortcut.
// shares: only output accessors and GdaContext construction.
// primitives: core BigInt arithmetic and decimal rendering.
test "compact sum carry recognizes exactly one excess digit" {
  let mut limit = 1N
  for p in 1..<=18 {
    limit = limit * 10N
    let ctx = GdaContext::new(precision=p, rounding=HalfEven)
    for
      x in [
        limit - 1N,
        limit,
        limit + 5N,
        limit + 15N,
        10N * limit - 5N,
        10N * limit - 1N,
        10N * limit,
        (1N << 64) + limit + 5N,
      ] {
      let digits = x.to_string().length()
      let mut d = 1N
      for _ in 0..<(digits - p) {
        d = d * 10N
      }
      let q = x / d
      let r = x % d
      let up = 2N * r > d || (2N * r == d && q % 2N == 1N)
      let rounded = q + (if up { 1N } else { 0N })
      let high = (x >> 64).to_uint64()
      let low = x.to_uint64()
      guard gda_fast_finish(false, high, low, -3, ctx, min_digits=digits)
        is Some(result) else {
        fail("declined a full-width result")
      }
      let carry = rounded == limit
      assert_eq(
        result.value().coefficient(),
        if carry {
          rounded / 10N
        } else {
          rounded
        },
      )
      assert_eq(
        result.value().exponent10(),
        -3 + digits - p + (if carry { 1 } else { 0 }),
      )
      assert_eq(result.raised().inexact(), r != 0N)
      assert_eq(result.raised().rounded(), digits > p)
      assert_true(
        gda_fast_finish(false, high, low, -3, ctx, min_digits=digits + 1)
        is None,
      )
    }
  }
}

///|
// oracle: A
// source: 184467440737095516 * 100 + 16 = 2^64. Adding 51 instead
//   rounds to the next hundred. Subtracting 100 from that next hundred
//   borrows across the binary high word. 10-11 and 11-10 check both signs.
// shares: add_plain_operand parses exact inputs. The requested decimal
//   coefficients, exponents, signs and flags are literal expectations.
test "signed aligned compact addition carries and borrows across a binary word" {
  let ctx = GdaContext::new(precision=18)
  for
    (a, shift, b, subtract, coeff, exponent, negative, inexact) in [
      (
        "184467440737095516", 2, "16", false, 184467440737095516N, 2, false, true,
      ),
      (
        "184467440737095516", 2, "51", false, 184467440737095517N, 2, false, true,
      ),
      (
        "184467440737095517", 2, "100", true, 184467440737095516N, 2, false, false,
      ),
      ("1", 1, "11", true, 1N, 0, true, false),
      ("11", 0, "10", true, 1N, 0, false, false),
    ] {
    let left = add_plain_operand(a, shift, false)
    let right = add_plain_operand(b, 0, subtract)
    for result in [add(left, right, ctx), add(right, left, ctx)] {
      let value = result.value()
      assert_eq(value.coefficient_repr().to_bigint(), coeff)
      assert_eq(value.exponent10(), exponent)
      assert_eq(value.is_signed(), negative)
      assert_eq(result.raised().inexact(), inexact)
      assert_eq(result.raised().rounded(), exponent == 2)
    }
  }
}

///|
// oracle: A
// source: 1/8 = 0.125 and 3/8 = 0.375 are exact ties at two
//   digits. 1/6 and 2/3 have repeating sixes. 28/18 is 1.555...,
//   strictly above the one-digit midpoint. 39/4 rounds to 10.
// shares: add_plain_operand reads the exact integer inputs. Expected
//   coefficients, exponents and conditions are literal.
test "compact quotient distinguishes ties from a nonzero tail at five" {
  let rows : Array[(String, String, Int32, GdaRoundingMode, BigInt, Int32)] = [
    ("1", "8", 2, HalfEven, 12N, -2),
    ("1", "8", 2, HalfUp, 13N, -2),
    ("3", "8", 2, HalfEven, 38N, -2),
    ("3", "8", 2, HalfDown, 37N, -2),
    ("1", "6", 2, HalfEven, 17N, -2),
    ("28", "18", 1, HalfDown, 2N, 0),
    ("39", "4", 1, HalfEven, 1N, 1),
    ("2", "3", 18, HalfEven, 666666666666666667N, -18),
  ]
  for (a, b, precision, rounding, coefficient, exponent) in rows {
    let ctx = GdaContext::new(precision~, rounding~).trap(Inexact)
    for negative in [false, true] {
      let lhs = add_plain_operand(a, 0, negative)
      let rhs = add_plain_operand(b, 0, false)
      guard gda_fast_quotient(lhs, rhs, ctx)
        is Some(Trapped(Inexact, value, next, raised)) else {
        fail("expected a trapped compact quotient")
      }
      assert_eq(value.coefficient_repr().to_bigint(), coefficient)
      assert_eq(value.exponent10(), exponent)
      assert_eq(value.is_signed(), negative)
      assert_true(raised.rounded() && raised.inexact())
      assert_true(next.flags() == raised)
    }
  }
}

///|
// oracle: A
// source: (5 * 10^15) * (2 * 10^15 + n) / 10^16 = 10^15 + n/2.
//   Odd n gives the two midpoint parities. Even n drops only zeros.
//   The fifth product is (10^16 - 1/2) * 10^16 and carries a digit.
//   With d = 10^9 and t = -1, 0, 1, 102 the last four products are
//   (1000d + t)(1405d - t) = (1405000d + 405t)d - t^2.
//   The signed trials give d-1, d, -1 and -10404. The last quotient
//   is even, so a naive unsigned midpoint comparison fails there.
// shares: add_plain_operand reads exact integer inputs. The expected
//   condition, exponent and coefficient are literal.
test "compact products preserve tie parity and Inexact trap priority" {
  let context = GdaContext::new(precision=16, rounding=HalfEven)
    .trap(Rounded)
    .trap(Inexact)
  for
    (a, b, expected, e, inexact) in [
      ("5000000000000000", "2000000000000000", 1000000000000000N, 16, false),
      ("5000000000000000", "2000000000000001", 1000000000000000N, 16, true),
      ("5000000000000000", "2000000000000002", 1000000000000001N, 16, false),
      ("5000000000000000", "2000000000000003", 1000000000000002N, 16, true),
      ("99999999999999995", "1000000000000000", 1000000000000000N, 17, true),
      ("999999999999", "1405000000001", 1404999999999595N, 9, true),
      ("1000000000000", "1405000000000", 1405000000000000N, 9, false),
      ("1000000000001", "1404999999999", 1405000000000405N, 9, true),
      ("1000000000102", "1404999999898", 1405000000041310N, 9, true),
    ] {
    for negative in [false, true] {
      let lhs = add_plain_operand(a, -7, negative)
      let rhs = add_plain_operand(b, 2, false)
      guard multiply(lhs, rhs, context) is Trapped(signal, value, next, raised) else {
        fail("expected a trap on every rounded product")
      }
      assert_true(signal == (if inexact { Inexact } else { Rounded }))
      assert_eq(value.coefficient(), expected)
      assert_eq(value.exponent10(), e - 5)
      assert_eq(value.is_signed(), negative)
      assert_true(raised.rounded() && next.flags().rounded())
      assert_eq(raised.inexact(), inexact)
      assert_eq(next.flags().inexact(), inexact)
    }
  }
}

///|
// oracle: A
// source: With U = 10^36 and V = 10^27, the two sums are
//   10^38 - 10V - 5 and 10^38 - 5. Ties to even carries through
//   three base-10^9 limbs in the first and over Emax in the second.
//   The difference 10^37 - 5 already has exactly 37 digits.
// shares: add_plain_operand constructs operands in a wider context.
test "aligned half-even tails cross several limbs and the upper decade" {
  let ctx = GdaContext::new(
    precision=37,
    rounding=HalfEven,
    e_min=-36,
    e_max=37,
  )
  let u = 1000000000000000000000000000000000000N
  let v = 1000000000000000000000000000N
  let top = 92N * (u / 10N)
  for negative in [false, true] {
    let operand = (x : BigInt, e : Int32) => {
      add_plain_operand(x.to_string(), e, negative)
    }
    let low = operand(8N * u + 5N, 0)
    let sum = add(operand(top - v - 1N, 1), low, ctx)
    assert_eq(sum.value().coefficient(), 10N * u - v)
    assert_eq(sum.value().exponent10(), 1)
    assert_eq(sum.value().is_signed(), negative)
    assert_true(sum.raised().rounded() && sum.raised().inexact())
    assert_false(sum.raised().overflow())
    let overflow = add(low, operand(top - 1N, 1), ctx)
    assert_true(overflow.value().is_infinite())
    assert_eq(overflow.value().is_signed(), negative)
    assert_true(
      overflow.raised().overflow() &&
      overflow.raised().rounded() &&
      overflow.raised().inexact(),
    )
    let diff = subtract(operand(18N * (u / 10N), 1), low, ctx)
    assert_eq(diff.value().coefficient(), 10N * u - 5N)
    assert_eq(diff.value().exponent10(), 0)
    assert_eq(diff.value().is_signed(), negative)
    assert_true(diff.raised() == GdaFlags::new())
  }
}

///|
// oracle: A
// source: All these exact sums and products have high word 5.
//   (10^18 - 1) * 100 + x = 10^20 + (x - 100).
//   5 * 10^9 * (2 * 10^10 + t) = 10^20 + 5 * 10^9 * t.
//   At ten digits t = -1 is a tie with the previous decade.
//   All results drop digits. Only the central cases drop zeros alone.
// shares: add_plain_operand constructs operands in a wider context.
test "a shared high word still distinguishes both sides of 10^20" {
  let p18 = GdaContext::new(precision=18, rounding=HalfEven)
  let p10 = GdaContext::new(precision=10, rounding=HalfEven)
  for negative in [false, true] {
    for
      (x, y, inexact) in [
        ("99", "19999999999", true),
        ("100", "20000000000", false),
        ("101", "20000000001", true),
      ] {
      let a = add_plain_operand("999999999999999999", 2, negative)
      let b = add_plain_operand(x, 0, negative)
      let c = add_plain_operand("5000000000", 0, negative)
      let d = add_plain_operand(y, 0, false)
      for result in [add(a, b, p18), add(b, a, p18)] {
        assert_eq(result.value().coefficient(), 100000000000000000N)
        assert_eq(result.value().exponent10(), 3)
        assert_eq(result.value().is_signed(), negative)
        assert_true(result.raised().rounded())
        assert_eq(result.raised().inexact(), inexact)
      }
      for result in [multiply(c, d, p10), multiply(d, c, p10)] {
        assert_eq(result.value().coefficient(), 1000000000N)
        assert_eq(result.value().exponent10(), 11)
        assert_eq(result.value().is_signed(), negative)
        assert_true(result.raised().rounded())
        assert_eq(result.raised().inexact(), inexact)
      }
    }
  }
}
