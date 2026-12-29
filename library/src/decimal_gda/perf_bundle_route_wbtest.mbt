///|
// Class-boundary differential of the normal form of `add`, `subtract` and
// `multiply` (`gda_add_core`, `gda_mul_core`: one gate, the lanes, in the
// extended and in the subset context) against the general route
// (`add_ctx`/`sub_ctx`/`mul_ctx` with `complete_decimal_gda`), which is the
// definition of the behavior. Every outcome is compared in full (value
// representation, flags, status of the next context, trapped or completed).
// The grid: every precision around the limb and lane limits, every rounding
// mode, extended and subset contexts, wide and tight exponent ranges, clamp,
// traps; operands of 1, 2, p-1, p, p+1 and 2p+1 digits (the subset rounds the
// wider ones first), random, all-nines, powers of ten and a power of ten plus
// one (cancellation, #898), exponent gaps around 0, p, 2p and the unit size,
// exponents at the ends of the range, signs, zeros, NaNs and infinities.

///|
fn route_digits(state : Ref[UInt64], count : Int32, kind : Int32) -> String {
  match kind {
    1 => String::make(count, '9')
    2 => "1" + String::make(count - 1, '0')
    3 => if count == 1 { "2" } else { "1" + String::make(count - 2, '0') + "1" }
    4 => {
      let head = Int32::max(1, count / 2)
      add_plain_digits(state, head) + String::make(count - head, '0')
    }
    _ => add_plain_digits(state, count)
  }
}

///|
fn route_operand(
  state : Ref[UInt64],
  precision : Int32,
  exponent_base : Int32,
  tight : Bool,
) -> Decimal {
  let special = add_plain_next(state) % 24UL
  if special == 0UL {
    let texts = [
      "0", "-0", "0E+7", "0E-9", "NaN", "sNaN", "Infinity", "-Infinity",
    ]
    return to_number(
      texts[(add_plain_next(state) % 8UL).to_int()],
      GdaContext::new(precision=400),
    ).value()
  }
  let counts = [
    1,
    2,
    precision - 1,
    precision,
    precision + 1,
    2 * precision + 1,
  ]
  let mut count = counts[(add_plain_next(state) % 6UL).to_int()]
  if count < 1 {
    count = 1
  }
  if count > 90 {
    count = 90
  }
  let kind = (add_plain_next(state) % 5UL).to_int()
  let digits = route_digits(state, count, kind)
  let edge = add_plain_next(state) % 10UL
  let exponent = if edge == 0UL {
    if tight {
      100 - count
    } else {
      999999 - count
    }
  } else if edge == 1UL {
    if tight {
      -100 - precision
    } else {
      -999999 - precision
    }
  } else {
    exponent_base
  }
  add_plain_operand(digits, exponent, add_plain_next(state) % 2UL == 0UL)
}

///|
fn route_check(lhs : Decimal, rhs : Decimal, ctx : GdaContext) -> Unit raise {
  add_plain_check(lhs, rhs, ctx)
  let (value, flags) = lhs.mul_ctx(rhs, ctx.decimal_context())
  let expected = complete_decimal_gda(value, ctx, flags)
  if !add_plain_same_outcome(multiply(lhs, rhs, ctx), expected) {
    fail(
      "multiply differs: \{lhs.to_sci_string()} * \{rhs.to_sci_string()} precision \{ctx.precision()} extended \{ctx.extended()} clamp \{ctx.clamp()}",
    )
  }
}

///|
fn route_run(
  seed : UInt64,
  per_context : Int32,
  precisions : Array[Int32],
) -> Int32 raise {
  let state = Ref(seed)
  let mut checked = 0
  for precision in precisions {
    let gaps = [
      0,
      1,
      -1,
      2,
      8,
      9,
      10,
      18,
      19,
      20,
      precision - 1,
      precision,
      precision + 1,
      2 * precision,
      -(precision - 1),
      -precision,
      -(precision + 1),
      -(2 * precision),
      -19,
      -20,
      37,
      -37,
    ]
    for mode in add_plain_modes {
      for extended in [true, false] {
        for tight in [false, true] {
          for clamp in [false, true] {
            if clamp && !tight {
              continue
            }
            let traps = if checked / 7 % 5 == 0 {
              GdaTrapSet::new().with_signal(Inexact)
            } else {
              GdaTrapSet::new()
            }
            let ctx = GdaContext::new(
              precision~,
              extended~,
              rounding=mode,
              e_min=if tight { -100 } else { -999999 },
              e_max=if tight { 100 } else { 999999 },
              clamp~,
              traps~,
            )
            for _ in 0..<per_context {
              let base = add_plain_range(state, -40, 40)
              let gap = gaps[(add_plain_next(state) % gaps.length().to_uint64()).to_int()]
              let lhs = route_operand(state, precision, base, tight)
              let rhs = route_operand(state, precision, base + gap, tight)
              route_check(lhs, rhs, ctx)
              route_check(rhs, lhs, ctx)
              checked += 2
            }
          }
        }
      }
    }
  }
  checked
}

///|
// oracle: E
// source: the general route add_ctx, sub_ctx, mul_ctx with complete_decimal_gda, the previous behaviour, compared in full (value representation, flags, status of the next context, trapped or completed)
// shares: complete_decimal_gda, add_ctx, sub_ctx, mul_ctx, the operand builder to_number
// underneath: the general route (add_ctx, sub_ctx, mul_ctx, fma_ctx, then complete_decimal_gda) has level A oracles on extended arithmetic without traps: the official decTest corpus (gate stage DECIMAL_GDA) and the CPython rows of plain_operator_rows_wbtest.mbt; the subset arithmetic (extended false) is covered by the corpus rows with extended 0 and the hand-derived tests of perf_bundle_oracle_wbtest.mbt; traps and the chaining of the status have no level A oracle, so those inputs stay level E
test "add, subtract and multiply lanes equal the general route on the class-boundary grid (p 1 to 19)" {
  let checked = route_run(0x9E3779B97F4A7C15UL, 90, [1, 2, 3, 5, 9, 17, 18, 19])
  assert_true(checked > 20000)
}

///|
// oracle: E
// source: the general route add_ctx, sub_ctx, mul_ctx with complete_decimal_gda, the previous behaviour, compared in full (value representation, flags, status of the next context, trapped or completed)
// shares: complete_decimal_gda, add_ctx, sub_ctx, mul_ctx, the operand builder to_number
// underneath: the general route (add_ctx, sub_ctx, mul_ctx, fma_ctx, then complete_decimal_gda) has level A oracles on extended arithmetic without traps: the official decTest corpus (gate stage DECIMAL_GDA) and the CPython rows of plain_operator_rows_wbtest.mbt; the subset arithmetic (extended false) is covered by the corpus rows with extended 0 and the hand-derived tests of perf_bundle_oracle_wbtest.mbt; traps and the chaining of the status have no level A oracle, so those inputs stay level E
test "add, subtract and multiply lanes equal the general route on the class-boundary grid (p 34 to 40)" {
  let checked = route_run(0xC2B2AE3D27D4EB4FUL, 90, [34, 36, 37, 40])
  assert_true(checked > 10000)
}

///|
// oracle: E
// source: the general route mul_ctx with complete_decimal_gda (no range pre-check), the previous behaviour; the four overflow and underflow rows are also written out in perf_bundle_oracle_wbtest.mbt
// shares: complete_decimal_gda, mul_ctx, the operand builder to_number
// underneath: the general route (add_ctx, sub_ctx, mul_ctx, fma_ctx, then complete_decimal_gda) has level A oracles on extended arithmetic without traps: the official decTest corpus (gate stage DECIMAL_GDA) and the CPython rows of plain_operator_rows_wbtest.mbt; the subset arithmetic (extended false) is covered by the corpus rows with extended 0 and the hand-derived tests of perf_bundle_oracle_wbtest.mbt; traps and the chaining of the status have no level A oracle, so those inputs stay level E
test "multiply decides a certain overflow or underflow from the digit counts, boundary classes" {
  let state = Ref(0x2545F4914F6CDD1DUL)
  let mut checked = 0
  for precision in [1, 2, 3, 5, 9] {
    for mode in add_plain_modes {
      for extended in [true, false] {
        for clamp in [false, true] {
          let ctx = GdaContext::new(
            precision~,
            extended~,
            rounding=mode,
            e_min=-100,
            e_max=100,
            clamp~,
          )
          let etiny_value = -100 - precision + 1
          for digits_left in [1, 2, 3, 5, 9] {
            for digits_right in [1, 2, 3, 6] {
              for kind_left in [0, 1] {
                for kind_right in [0, 2, 3] {
                  // exponent sums around both ends of the range, for the
                  // digit counts of the operands
                  for
                    end in [
                      100 - digits_left - digits_right,
                      etiny_value - 1,
                      etiny_value - digits_left - digits_right,
                    ] {
                    for shift in [-3, -2, -1, 0, 1, 2] {
                      let sum = end + shift
                      let left_exponent = sum / 2
                      let lhs = add_plain_operand(
                        route_digits(state, digits_left, kind_left),
                        left_exponent,
                        add_plain_next(state) % 2UL == 0UL,
                      )
                      let rhs = add_plain_operand(
                        route_digits(state, digits_right, kind_right),
                        sum - left_exponent,
                        add_plain_next(state) % 2UL == 0UL,
                      )
                      let (value, flags) = lhs.mul_ctx(
                        rhs,
                        ctx.decimal_context(),
                      )
                      let expected = complete_decimal_gda(value, ctx, flags)
                      if !add_plain_same_outcome(
                          multiply(lhs, rhs, ctx),
                          expected,
                        ) {
                        fail(
                          "multiply differs: \{lhs.to_sci_string()} * \{rhs.to_sci_string()} precision \{precision} extended \{extended} clamp \{clamp}",
                        )
                      }
                      checked += 1
                    }
                  }
                }
              }
            }
          }
        }
      }
    }
  }
  assert_true(checked > 20000)
}

///|
// oracle: E
// source: the general product route, which forms the full coefficient before testing the exponent
// shares: mul_ctx, complete_decimal_gda and add_plain_same_outcome
// underneath: the official decTest corpus is a level A oracle for extended arithmetic without traps. The trap checks here stay level E.
test "wide product exponent precheck preserves both range edges and cancellation" {
  let nines = String::make(100, '9')
  let wide = add_plain_operand(nines, 0, false).coefficient_repr()
  let two = DecCoeff::Small(2UL)
  let traps = GdaTrapSet::new().with_signal(Overflow).with_signal(Underflow)
  for mode in add_plain_modes {
    let ctx = GdaContext::new(
      precision=100,
      rounding=mode,
      e_min=-100,
      e_max=100,
      traps~,
    )
    // Etiny = -199. Include both adjacent outer-band cutoffs, sums
    // beyond Int32, and opposite exponents with a small exact sum.
    for
      (left, right) in [
        (-202, 0),
        (-201, 0),
        (-103, 0),
        (-102, 0),
        (98, 0),
        (99, 0),
        (100, 0),
        (101, 0),
        (-2147483648, -1),
        (2147483647, 1),
        (2147483647, -2147483648),
      ] {
      for coeff in [DecCoeff::Small(0UL), DecCoeff::Small(1UL), wide] {
        let lhs = finite_with_exponent_repr(true, coeff, left, 100)
        let rhs = finite_with_exponent_repr(false, two, right, 100)
        let (value, flags) = lhs.mul_ctx(rhs, ctx.decimal_context())
        let expected = complete_decimal_gda(value, ctx, flags)
        assert_true(add_plain_same_outcome(multiply(lhs, rhs, ctx), expected))
      }
    }
  }
}

///|
// oracle: E
// source: decimal_fma_ctx_impl with precheck=false, the previous behaviour, compared in full
// shares: complete_decimal_gda, decimal_fma_ctx_impl, the operand builder to_number
// underneath: the general route (add_ctx, sub_ctx, mul_ctx, fma_ctx, then complete_decimal_gda) has level A oracles on extended arithmetic without traps: the official decTest corpus (gate stage DECIMAL_GDA) and the CPython rows of plain_operator_rows_wbtest.mbt; the subset arithmetic (extended false) is covered by the corpus rows with extended 0 and the hand-derived tests of perf_bundle_oracle_wbtest.mbt; traps and the chaining of the status have no level A oracle, so those inputs stay level E
test "fma decides a certain overflow from the digit counts, boundary classes" {
  let state = Ref(0x9E3779B97F4A7C21UL)
  let mut checked = 0
  for precision in [1, 2, 3, 5, 9] {
    for mode in add_plain_modes {
      let ctx = GdaContext::new(
        precision~,
        rounding=mode,
        e_min=-100,
        e_max=100,
        clamp=mode == Down,
      )
      for digits_left in [1, 2, 4] {
        for digits_right in [1, 3, 5] {
          for kind in [0, 1, 2] {
            for shift in [-6, -4, -3, -2, -1, 0, 1, 2, 4] {
              let sum = 100 - digits_left - digits_right + 2 + shift
              for
                addend_gap in [
                  -2 * precision - 6,
                  -precision - 4,
                  -precision - 3,
                  -precision - 2,
                  -2,
                  0,
                  2,
                  5,
                ] {
                let lhs = add_plain_operand(
                  route_digits(state, digits_left, kind),
                  sum / 2,
                  add_plain_next(state) % 2UL == 0UL,
                )
                let rhs = add_plain_operand(
                  route_digits(state, digits_right, kind),
                  sum - sum / 2,
                  add_plain_next(state) % 2UL == 0UL,
                )
                let addend = add_plain_operand(
                  route_digits(state, 1 + checked % 3, (kind + checked) % 3),
                  sum + digits_left + digits_right + addend_gap,
                  add_plain_next(state) % 2UL == 0UL,
                )
                let (value, flags) = lhs.decimal_fma_ctx_impl(
                  rhs,
                  addend,
                  ctx.decimal_context(),
                  precheck=false,
                )
                let expected = complete_decimal_gda(value, ctx, flags)
                if !add_plain_same_outcome(fma(lhs, rhs, addend, ctx), expected) {
                  fail(
                    "fma differs: \{lhs.to_sci_string()} * \{rhs.to_sci_string()} + \{addend.to_sci_string()} precision \{precision}",
                  )
                }
                checked += 1
              }
            }
          }
        }
      }
    }
  }
  assert_true(checked > 10000)
}

///|
// oracle: E
// source: the general route add_ctx, sub_ctx with complete_decimal_gda, the previous behaviour, compared in full; the rows of #898 are also written out in perf_bundle_oracle_wbtest.mbt
// shares: complete_decimal_gda, add_ctx, sub_ctx, the operand builder to_number
// underneath: the general route (add_ctx, sub_ctx, mul_ctx, fma_ctx, then complete_decimal_gda) has level A oracles on extended arithmetic without traps: the official decTest corpus (gate stage DECIMAL_GDA) and the CPython rows of plain_operator_rows_wbtest.mbt; the subset arithmetic (extended false) is covered by the corpus rows with extended 0 and the hand-derived tests of perf_bundle_oracle_wbtest.mbt; traps and the chaining of the status have no level A oracle, so those inputs stay level E
test "subset add and subtract at the absorption boundary of a power of ten (#898 class)" {
  let state = Ref(0x1F83D9ABFB41BD6BUL)
  let mut checked = 0
  for precision in [1, 2, 3, 4, 6, 9, 19, 20] {
    for mode in add_plain_modes {
      for extended in [false, true] {
        let ctx = GdaContext::new(precision~, extended~, rounding=mode)
        for high_digits in [1, Int32::max(1, precision - 1), precision] {
          for high_kind in [2, 1, 3] {
            for low_digits in [1, 2, precision] {
              for low_kind in [0, 1, 2] {
                // the addend's adjusted exponent from three above to four
                // below the last retained digit of the sum
                for offset in [3, 2, 1, 0, -1, -2, -3, -4] {
                  let high_adjusted = 20
                  let low_adjusted = high_adjusted - precision + offset
                  let high = add_plain_operand(
                    route_digits(state, high_digits, high_kind),
                    high_adjusted - high_digits + 1,
                    add_plain_next(state) % 2UL == 0UL,
                  )
                  let low = add_plain_operand(
                    route_digits(state, low_digits, low_kind),
                    low_adjusted - low_digits + 1,
                    add_plain_next(state) % 2UL == 0UL,
                  )
                  add_plain_check(high, low, ctx)
                  add_plain_check(low, high, ctx)
                  checked += 2
                }
              }
            }
          }
        }
      }
    }
  }
  assert_true(checked > 20000)
}
