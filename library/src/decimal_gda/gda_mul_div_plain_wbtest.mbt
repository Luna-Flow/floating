///|
// Differential test of the plain paths of `multiply` and `divide` against the
// general route (`mul_ctx` / `div_ctx` with `complete_decimal_gda`), which is
// the previous behavior of both functions, kept here as reference. Outcomes
// are compared in full (value representation, flags, status of the context,
// trapped or completed), see `gda_add_plain_wbtest.mbt` for the helpers.

///|
fn mul_div_plain_check(
  lhs : Decimal,
  rhs : Decimal,
  ctx : GdaContext,
) -> Unit raise {
  let (value, flags) = lhs.mul_ctx(rhs, ctx.decimal_context())
  let expected_mul = complete_decimal_gda(value, ctx, flags)
  let (value, flags) = lhs.div_ctx(rhs, ctx.decimal_context())
  let expected_div = complete_decimal_gda(value, ctx, flags)
  if !add_plain_same_outcome(multiply(lhs, rhs, ctx), expected_mul) {
    fail(
      "multiply differs: \{lhs.to_sci_string()} * \{rhs.to_sci_string()} precision \{ctx.precision()}",
    )
  }
  if !add_plain_same_outcome(divide(lhs, rhs, ctx), expected_div) {
    fail(
      "divide differs: \{lhs.to_sci_string()} / \{rhs.to_sci_string()} precision \{ctx.precision()}",
    )
  }
}

///|
fn mul_div_plain_run(
  low_digits : Int32,
  high_digits : Int32,
  seed : UInt64,
) -> Unit raise {
  let state = Ref(seed)
  let wide = GdaContext::new(precision=400)
  for _ in 0..<add_plain_cases {
    let ctx = add_plain_context(state)
    let left_digits = add_plain_digits(
      state,
      add_plain_range(state, low_digits, high_digits),
    )
    let left_exponent = add_plain_range(state, -60, 60)
    let right_exponent = left_exponent + add_plain_range(state, -45, 45)
    let kind = add_plain_next(state) % 6UL
    let right_digits = if kind == 0UL {
      left_digits
    } else if kind == 1UL {
      // a divisor that makes finite expansions: 2^a 5^b, powers of ten
      let a = add_plain_range(state, 0, 12)
      let b = add_plain_range(state, 0, 8)
      let mut v = "1"
      for _ in 0..<a {
        v = multiply(
            to_number(v, wide).value(),
            to_number("2", wide).value(),
            wide,
          )
          .value()
          .to_string()
      }
      for _ in 0..<b {
        v = multiply(
            to_number(v, wide).value(),
            to_number("5", wide).value(),
            wide,
          )
          .value()
          .to_string()
      }
      v
    } else if kind == 2UL {
      // a short divisor: repeating expansions (1/3, 1/7, 1/9, 22/7)
      add_plain_digits(state, add_plain_range(state, 1, 2))
    } else {
      add_plain_digits(state, add_plain_range(state, low_digits, high_digits))
    }
    let left_negative = add_plain_next(state) % 2UL == 0UL
    let right_negative = add_plain_next(state) % 2UL == 0UL
    let lhs = add_plain_operand(left_digits, left_exponent, left_negative)
    let rhs = add_plain_operand(right_digits, right_exponent, right_negative)
    mul_div_plain_check(lhs, rhs, ctx)
    mul_div_plain_check(rhs, lhs, ctx)
    // an exact quotient: (lhs * rhs) / rhs
    let product = multiply(lhs, rhs, wide).value()
    mul_div_plain_check(product, rhs, ctx)
    mul_div_plain_check(product, lhs, ctx)
  }
}

///|
// oracle: E
// source: the previous behaviour of the operation kept in the test: the general route at the public level, compared in full (value representation, flags raised, status of the next context, trapped or completed)
// shares: complete_decimal_gda, mul_ctx, div_ctx, the helpers of gda_add_plain_wbtest.mbt
// underneath: the general route (add_ctx, sub_ctx, mul_ctx, div_ctx, then complete_decimal_gda) has level A oracles on extended arithmetic without traps: the official decTest corpus (gate stages DECIMAL_GDA: official decTest and official0) and the CPython rows of plain_operator_rows_wbtest.mbt (precision 3, 16, 34); traps, the chaining of the status and the subset arithmetic (extended false) have no level A or B oracle, so those inputs stay level E
test "multiply and divide plain paths equal the general route, 17 to 40 digits" {
  mul_div_plain_run(17, 40, 0x9E3779B97F4A7C15UL)
}

///|
// oracle: E
// source: the previous behaviour of the operation kept in the test: the general route at the public level, compared in full (value representation, flags raised, status of the next context, trapped or completed)
// shares: complete_decimal_gda, mul_ctx, div_ctx, the helpers of gda_add_plain_wbtest.mbt
// underneath: the general route (add_ctx, sub_ctx, mul_ctx, div_ctx, then complete_decimal_gda) has level A oracles on extended arithmetic without traps: the official decTest corpus (gate stages DECIMAL_GDA: official decTest and official0) and the CPython rows of plain_operator_rows_wbtest.mbt (precision 3, 16, 34); traps, the chaining of the status and the subset arithmetic (extended false) have no level A or B oracle, so those inputs stay level E
test "multiply and divide plain paths equal the general route, 1 to 16 digits" {
  mul_div_plain_run(1, 16, 0xD1B54A32D192ED03UL)
}

///|
// oracle: E
// source: the previous behaviour of the operation kept in the test: the general route at the public level, compared in full (value representation, flags raised, status of the next context, trapped or completed)
// shares: complete_decimal_gda, mul_ctx, div_ctx, the helpers of gda_add_plain_wbtest.mbt
// underneath: the general route (add_ctx, sub_ctx, mul_ctx, div_ctx, then complete_decimal_gda) has level A oracles on extended arithmetic without traps: the official decTest corpus (gate stages DECIMAL_GDA: official decTest and official0) and the CPython rows of plain_operator_rows_wbtest.mbt (precision 3, 16, 34); traps, the chaining of the status and the subset arithmetic (extended false) have no level A or B oracle, so those inputs stay level E
test "multiply and divide plain paths equal the general route, 41 to 120 digits" {
  mul_div_plain_run(41, 120, 0x2545F4914F6CDD1DUL)
}

///|
// oracle: E
// source: the previous behaviour of the operation kept in the test: the general route at the public level, compared in full (value representation, flags raised, status of the next context, trapped or completed)
// shares: complete_decimal_gda, mul_ctx, div_ctx, the helpers of gda_add_plain_wbtest.mbt
// underneath: the general route (add_ctx, sub_ctx, mul_ctx, div_ctx, then complete_decimal_gda) has level A oracles on extended arithmetic without traps: the official decTest corpus (gate stages DECIMAL_GDA: official decTest and official0) and the CPython rows of plain_operator_rows_wbtest.mbt (precision 3, 16, 34); traps, the chaining of the status and the subset arithmetic (extended false) have no level A or B oracle, so those inputs stay level E
test "multiply and divide plain paths, carries into the next digit" {
  for precision in [3, 17, 18, 19, 34] {
    for mode in add_plain_modes {
      let ctx = GdaContext::new(precision~, rounding=mode)
      let nines = String::make(precision + 1, '9')
      for other in ["1", "9", "99", "10000000001", "99999999999", "3", "7"] {
        let a = add_plain_operand(nines, 0, false)
        let b = add_plain_operand(other, 0, false)
        mul_div_plain_check(a, b, ctx)
        mul_div_plain_check(b, a, ctx)
        mul_div_plain_check(a.neg(), b, ctx)
        mul_div_plain_check(a, a, ctx)
      }
    }
  }
}

///|
// oracle: E
// source: the previous behaviour of the operation kept in the test: the general route at the public level, compared in full (value representation, flags raised, status of the next context, trapped or completed)
// shares: complete_decimal_gda, mul_ctx, div_ctx, the helpers of gda_add_plain_wbtest.mbt
// underneath: the general route (add_ctx, sub_ctx, mul_ctx, div_ctx, then complete_decimal_gda) has level A oracles on extended arithmetic without traps: the official decTest corpus (gate stages DECIMAL_GDA: official decTest and official0) and the CPython rows of plain_operator_rows_wbtest.mbt (precision 3, 16, 34); traps, the chaining of the status and the subset arithmetic (extended false) have no level A or B oracle, so those inputs stay level E
test "multiply and divide plain paths, chained contexts" {
  let state = Ref(0xBF58476D1CE4E5B9UL)
  for _ in 0..<add_plain_cases {
    let first = add_plain_context(state)
    let mut plain_ctx = first
    let mut general_ctx = first
    let mut acc_plain = add_plain_operand("17", 0, false)
    let mut acc_general = acc_plain
    for _ in 0..<5 {
      let digits = add_plain_digits(state, add_plain_range(state, 1, 45))
      let operand = add_plain_operand(
        digits,
        add_plain_range(state, -30, 30),
        add_plain_next(state) % 2UL == 0UL,
      )
      let divide_it = add_plain_next(state) % 2UL == 0UL
      let outcome = if divide_it {
        divide(acc_plain, operand, plain_ctx)
      } else {
        multiply(acc_plain, operand, plain_ctx)
      }
      let (value, flags) = if divide_it {
        acc_general.div_ctx(operand, general_ctx.decimal_context())
      } else {
        acc_general.mul_ctx(operand, general_ctx.decimal_context())
      }
      let expected = complete_decimal_gda(value, general_ctx, flags)
      if !add_plain_same_outcome(outcome, expected) {
        fail("chained multiply or divide differs")
      }
      acc_plain = outcome.value()
      acc_general = expected.value()
      plain_ctx = outcome.next_context()
      general_ctx = expected.next_context()
    }
  }
}

///|
// oracle: E
// source: the general routes at the public level, comparing the complete outcome at a carry into Emax
// shares: add_plain_check, mul_div_plain_check, add_ctx, sub_ctx, mul_ctx, div_ctx and complete_decimal_gda
// underneath: the official decTest corpus is a level A oracle for extended arithmetic without traps. Trap priority and accumulated flags stay level E.
test "plain rounding at Emax across coefficient storage boundaries" {
  let half = add_plain_operand("5", -1, false)
  let one = add_plain_operand("1", 0, false)
  let three = add_plain_operand("3", 0, false)
  let ten = add_plain_operand("10", 0, false)
  let traps = GdaTrapSet::new().with_signal(Rounded).with_signal(Inexact)
  for precision in [1, 18, 19, 36, 37, 100] {
    let nines = String::make(precision, '9')
    let below = add_plain_operand(nines, 0, false)
    let near = add_plain_operand(nines + "9", -1, false)
    let third = add_plain_operand("2" + nines, 0, false)
    let scaled = add_plain_operand(nines, -1, false)
    for mode in add_plain_modes {
      let ctx = GdaContext::new(
        precision~,
        rounding=mode,
        e_min=-precision,
        e_max=precision,
        traps~,
      )
      // 10^p - 1/2, 10^p - 1/10 and 10^p - 1/3 can round to 10^p.
      // The last product drops only zero digits, so only Rounded traps.
      add_plain_check(below, half, ctx)
      add_plain_check(below.neg(), half.neg(), ctx)
      mul_div_plain_check(near, one, ctx)
      mul_div_plain_check(near.neg(), one, ctx)
      mul_div_plain_check(third, three, ctx)
      mul_div_plain_check(third.neg(), three, ctx)
      mul_div_plain_check(scaled, ten, ctx)
    }
  }
}

///|
// oracle: B
// source: (9 * 10^18 + r) * 10^s times one at precision 1 keeps 9
//   with exponent s+18, or 1 with exponent s+19. The retained 9 is
//   odd and never 0 or 5. All rows discard 18 places. A zero tail
//   traps Rounded alone, a nonzero tail traps Inexact first.
// shares: finite_with_exponent_repr and gda_context_with_flags build
//   inputs only. Both the plain lane and public multiply are checked
//   against the integer expectations, independently of each other.
// primitives: integer comparisons, exponent addition and flag equality
test "one-digit plain product transfers a wide carry and preserves old flags" {
  let traps = GdaTrapSet::new()
    .with_signal(DivisionByZero)
    .with_signal(Overflow)
    .with_signal(Underflow)
    .with_signal(Inexact)
    .with_signal(Rounded)
  let prior = { ..GdaFlags::new(), division_by_zero: true, }
  let one = finite_with_exponent_repr(false, DecCoeff::Small(1UL), 0, 1)
  let half = 500000000000000000UL
  for mode in add_plain_modes {
    let base = GdaContext::new(precision=1, rounding=mode, traps~)
    let ctx = gda_context_with_flags(base, prior)
    // Before rounding the adjusted exponent is Emin, 0 or Emax-1.
    for s in [-1000000017, -18, 999999980] {
      for negative in [false, true] {
        for r in [0UL, half - 1UL, half, half + 1UL, 999999999999999999UL] {
          let x = finite_with_exponent_repr(
            negative,
            DecCoeff::Pair(9UL, r),
            s,
            19,
          )
          let inexact = r != 0UL
          let away = match mode {
            HalfEven | HalfUp => r >= half
            HalfDown => r > half
            Ceiling => !negative
            Floor => negative
            Up => true
            Down | ZeroFiveUp => false
          }
          let carry = inexact && away
          let expected = { ..GdaFlags::new(), rounded: true, inexact, }
          let sticky = { ..expected, division_by_zero: true, }
          let trap : GdaSignal = if inexact { Inexact } else { Rounded }
          guard gda_mul_plain(x, one, ctx, s.to_int64()) is Some(plain) else {
            fail("wide one-digit product missed the plain route")
          }
          for result in [plain, multiply(x, one, ctx)] {
            guard result is Trapped(signal, value, next, raised) else {
              fail("expected a rounding trap")
            }
            guard value.coefficient_repr() is DecCoeff::Small(word) else {
              fail("expected a single digit")
            }
            assert_true(value.is_finite() && value.is_signed() == negative)
            assert_eq(value.precision(), 1)
            assert_eq(word, if carry { 1UL } else { 9UL })
            assert_eq(value.exponent10(), s + (if carry { 19 } else { 18 }))
            assert_true(signal == trap && raised == expected)
            assert_true(next.flags() == sticky && next.traps() == traps)
          }
          assert_true(ctx.flags() == prior)
        }
      }
    }
  }
}
