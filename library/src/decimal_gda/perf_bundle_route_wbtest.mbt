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
fn route_operand(state : Ref[UInt64], precision : Int32, exponent_base : Int32, tight : Bool) -> Decimal {
  let special = add_plain_next(state) % 24UL
  if special == 0UL {
    let texts = ["0", "-0", "0E+7", "0E-9", "NaN", "sNaN", "Infinity", "-Infinity"]
    return to_number(
      texts[(add_plain_next(state) % 8UL).to_int()],
      GdaContext::new(precision=400),
    ).value()
  }
  let counts = [1, 2, precision - 1, precision, precision + 1, 2 * precision + 1]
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
    if tight { 100 - count } else { 999999 - count }
  } else if edge == 1UL {
    if tight { -100 - precision } else { -999999 - precision }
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
      "multiply differs: \{lhs.to_sci_string()} * \{rhs.to_sci_string()} precision \{ctx.precision_} extended \{ctx.extended_} clamp \{ctx.clamp_}",
    )
  }
}

///|
fn route_run(seed : UInt64, per_context : Int32, precisions : Array[Int32]) -> Int32 raise {
  let state = Ref(seed)
  let mut checked = 0
  for precision in precisions {
    let gaps = [
      0, 1, -1, 2, 8, 9, 10, 18, 19, 20, precision - 1, precision, precision + 1,
      2 * precision, -(precision - 1), -precision, -(precision + 1), -(2 * precision),
      -19, -20, 37, -37,
    ]
    for mode in add_plain_modes {
      for extended in [true, false] {
        for tight in [false, true] {
          for clamp in [false, true] {
            if clamp && !tight {
              continue
            }
            let traps = if (checked / 7) % 5 == 0 {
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
test "add, subtract and multiply lanes equal the general route on the class-boundary grid (p 1 to 19)" {
  let checked = route_run(0x9E3779B97F4A7C15UL, 90, [1, 2, 3, 5, 9, 17, 18, 19])
  assert_true(checked > 20000)
}

///|
test "add, subtract and multiply lanes equal the general route on the class-boundary grid (p 34 to 40)" {
  let checked = route_run(0xC2B2AE3D27D4EB4FUL, 90, [34, 36, 37, 40])
  assert_true(checked > 10000)
}
