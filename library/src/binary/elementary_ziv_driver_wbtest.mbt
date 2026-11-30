// The six budget-shaped Ziv loops (`expm1`, `log1p`, `exp2`, `log2`, `sin`,
// `cos`, `tan`, `sinpi`, `cospi`, `tanpi`) run through `binary_ziv_round`.
// One test per class of
// `.tmp/plan-0.12/route-review/graph/binary-ziv-budget-loops.md`.
//
// Not pinned by a test (accepted risk, covered by the old-against-new
// differential run recorded in the pull request): the arguments of the two
// trigonometric callers (`initial`, `work_limit`, `range_if_never=true`) and
// the `initial` of the pi-scaled caller, which a call can only observe through
// an argument whose hardness lies between two start precisions or through a
// reduction of 8,000,000 bits; and `inexact_above=true` of the expm1 caller,
// which decides only for an argument that is exactly on the overflow threshold,
// which no representable argument is.

///|
fn ziv_driver_run(
  name : String,
  x : Binary,
  ctx : BinaryContext,
) -> Result[(Binary, BinaryFlags), @def.ArithmeticError] {
  match name {
    "expm1" => x.try_expm1_ctx(ctx)
    "log1p" => x.try_log1p_ctx(ctx)
    "exp2" => x.try_exp2_ctx(ctx)
    "log2" => x.try_log2_ctx(ctx)
    "sin" => x.try_sin_ctx(ctx)
    "cos" => x.try_cos_ctx(ctx)
    "tan" => x.try_tan_ctx(ctx)
    "sinpi" => x.try_sinpi_ctx(ctx)
    "cospi" => x.try_cospi_ctx(ctx)
    "tanpi" => x.try_tanpi_ctx(ctx)
    _ => abort("unknown function " + name)
  }
}

///|
// oracle: A
// source: the correctly rounded binary64 values (round to nearest even, 53 bits), computed with Python `decimal` at 120 digits (exp, ln, sqrt) and Taylor series for sin, cos with pi from the Machin formula, rounded to 53 bits by exact integer arithmetic (`.tmp/plan-0.12/route-review/graph/binary-ziv-budget-loops-probe/refvals.py`); no code of this library
// shares: ziv_driver_run selects the function; Binary::from_int, from_double and make_coeff build the operands; to_string and the flag accessors print the result
test "Ziv driver: the loop succeeds at the first working precision" {
  let ctx = BinaryContext::new(precision=53)
  let cases : Array[(String, Binary, String)] = [
    ("expm1", Binary::from_int(1), "7738453402365651p-52"),
    ("expm1", Binary::from_double(-0.5), "-1772028374299899p-52"),
    ("log1p", Binary::from_int(1), "6243314768165359p-53"),
    ("exp2", Binary::from_double(0.5), "6369051672525773p-52"),
    ("log2", Binary::from_int(3), "892254565955501p-49"),
    ("sin", Binary::from_int(1), "3789648413623927p-52"),
    ("cos", Binary::from_int(1), "1216652631687587p-51"),
    ("tan", Binary::from_int(1), "3506970424209875p-51"),
    ("sinpi", Binary::from_double(0.3125), "7489212472271267p-53"),
    ("cospi", Binary::from_double(0.3125), "625516473601305p-50"),
    ("tanpi", Binary::from_double(0.3125), "6740113155060833p-52"),
  ]
  for c in cases {
    let (name, x, expected) = c
    match ziv_driver_run(name, x, ctx) {
      Ok((value, flags)) => {
        assert_eq(value.to_string(), expected)
        assert_true(flags.inexact())
        assert_true(!flags.invalid_operation() && !flags.overflow())
      }
      Err(_) => assert_true(false)
    }
    // one attempt is enough: the first working precision is wide (`p + 64`
    // for the four plain loops, wider for the trigonometric ones)
    let one_attempt = BinaryContext::new(precision=53).with_refinement_limit(
      Some(1),
    )
    match ziv_driver_run(name, x, one_attempt) {
      Ok((value, _)) => assert_eq(value.to_string(), expected)
      Err(_) => assert_true(false)
    }
  }
}

///|
/// An input whose result lies within 2^-330 of a rounding midpoint at 53 bits.
fn ziv_driver_hard(name : String) -> Binary {
  let wide = BinaryContext::new(precision=330)
  let one = Binary::from_int(1, precision=330)
  let step = one.scaleb_ctx(Binary::from_int(-53), wide).0
  let m = one.add_ctx(step, wide).0
  match name {
    "exp2" => m.log2_ctx(wide).0
    "expm1" => one.add_ctx(m, wide).0.ln_ctx(wide).0
    "log1p" => m.expm1_ctx(wide).0
    _ => m.exp2_ctx(wide).0
  }
}

///|
// oracle: S
// source: the written contract of the certification failure of this library (a rule of this library, not of the standard): a budget of one attempt on an input within 2^-330 of a rounding midpoint ends in the failure with the operation name, the stage TargetRounding, the reason RefinementBudgetExhausted and the target precision; with an unbounded budget the same call returns a value
// shares: ziv_driver_hard builds the input from the library's own exp2, log2, expm1 and ln at 330 bits (so only the failure shape is checked, not the value); try_*_ctx are the code under test; certification_failure_detail and its accessors read the failure
test "Ziv driver: an exhausted budget reports the target-rounding failure" {
  for name in ["expm1", "log1p", "exp2", "log2"] {
    let x = ziv_driver_hard(name)
    let limited = BinaryContext::new(precision=53).with_refinement_limit(
      Some(1),
    )
    match ziv_driver_run(name, x, limited) {
      Ok(_) => assert_true(false)
      Err(error) =>
        match error.certification_failure_detail() {
          Some(detail) => {
            assert_eq(detail.operation(), name)
            assert_true(
              detail.stage() == @def.CertificationStage::TargetRounding,
            )
            assert_true(
              detail.reason() ==
              @def.CertificationFailureReason::RefinementBudgetExhausted,
            )
            assert_eq(detail.target_precision(), 53)
          }
          None => assert_true(false)
        }
    }
    let unbounded = BinaryContext::new(precision=53).with_refinement_limit(None)
    assert_true(ziv_driver_run(name, x, unbounded) is Ok(_))
  }
}

///|
// oracle: S
// source: the same contract for the trigonometric operations: the range-reduction guard before the loop reports ResourceLimit and the stage RangeReduction for an argument of 2^e with e past the work limit
// shares: Binary::make builds the argument; try_sin_ctx, try_cos_ctx, try_tan_ctx are the code under test
test "Ziv driver: the trigonometric resource guard is unchanged" {
  let x = Binary::make(BinCoeff::one(), 8_100_000, 53)
  for name in ["sin", "cos", "tan"] {
    match ziv_driver_run(name, x, BinaryContext::binary64()) {
      Ok(_) => assert_true(false)
      Err(error) =>
        match error.certification_failure_detail() {
          Some(detail) => {
            assert_eq(detail.operation(), name)
            assert_true(
              detail.reason() == @def.CertificationFailureReason::ResourceLimit,
            )
          }
          None => assert_true(false)
        }
    }
  }
}

///|
// oracle: S
// source: the written contract of the driver (a rule of this library): a budget of three attempts whose enclosure never exists ends as the TargetRounding failure with the reason RefinementBudgetExhausted, and as the RangeReduction failure with the reason RangeNotCertified when `range_if_never` is set (an argument reduction that never produced an enclosure); the failure carries the operation name and the target precision
// shares: binary_ziv_round is the code under test; certification_failure_detail and its accessors read the failure
test "Ziv driver: no enclosure at any attempt, with and without range_if_never" {
  let ctx = BinaryContext::new(precision=53).with_refinement_limit(Some(3))
  match binary_ziv_round("f", ctx, fn(_work) { None }) {
    Ok(_) => assert_true(false)
    Err(error) =>
      match error.certification_failure_detail() {
        Some(detail) => {
          assert_eq(detail.operation(), "f")
          assert_true(detail.stage() == @def.CertificationStage::TargetRounding)
          assert_true(
            detail.reason() ==
            @def.CertificationFailureReason::RefinementBudgetExhausted,
          )
          assert_eq(detail.target_precision(), 53)
        }
        None => assert_true(false)
      }
  }
  match binary_ziv_round("f", ctx, fn(_work) { None }, range_if_never=true) {
    Ok(_) => assert_true(false)
    Err(error) =>
      match error.certification_failure_detail() {
        Some(detail) => {
          assert_eq(detail.operation(), "f")
          assert_true(detail.stage() == @def.CertificationStage::RangeReduction)
          assert_true(
            detail.reason() ==
            @def.CertificationFailureReason::RangeNotCertified,
          )
          assert_eq(detail.target_precision(), 53)
        }
        None => assert_true(false)
      }
  }
  // an enclosure at the last attempt only: not a range failure even with the flag
  let seen : Array[Int32] = []
  let result = binary_ziv_round(
    "f",
    ctx,
    fn(work) {
      seen.push(work)
      if seen.length() == 3 {
        Some((Binary::from_int(1), Binary::from_int(3)))
      } else {
        None
      }
    },
    range_if_never=true,
  )
  assert_eq(seen.length(), 3)
  match result {
    Ok(_) => assert_true(false)
    Err(error) =>
      match error.certification_failure_detail() {
        Some(detail) =>
          assert_true(
            detail.reason() ==
            @def.CertificationFailureReason::RefinementBudgetExhausted,
          )
        None => assert_true(false)
      }
  }
}

///|
// oracle: S
// source: the written contract of the driver: the first working precision is `initial` (default `precision + 64`), each next one grows by max(32, work / 2), the loop stops when the working precision passes `work_limit` or the budget ends; with an unbounded budget, `initial = 100` and `work_limit = 200` the enclosure function is called at 100 and 150 only (225 is past the limit)
// shares: binary_ziv_round is the code under test; the closure records the working precisions it is called at
test "Ziv driver: initial precision and work limit" {
  let ctx = BinaryContext::new(precision=53).with_refinement_limit(None)
  let seen : Array[Int32] = []
  let _ = binary_ziv_round(
    "f",
    ctx,
    fn(work) {
      seen.push(work)
      None
    },
    initial=100,
    work_limit=200,
  )
  assert_eq(seen, [100, 150])
  let seen : Array[Int32] = []
  let _ = binary_ziv_round(
    "f",
    BinaryContext::new(precision=53).with_refinement_limit(Some(3)),
    fn(work) {
      seen.push(work)
      None
    },
  )
  assert_eq(seen, [117, 175, 262])
}

///|
// oracle: A
// source: IEEE 754-2019 7.4: an enclosure whose upper end overflows the range and whose lower end is the largest finite value of the working precision. The argument is at or above the overflow threshold (side `true`): the result overflows (overflow and inexact raised; under roundTowardZero the value is the largest finite number of the format, 7.4). The argument is below the threshold (side `false`): the exact result is the finite number just below 2^(e_max + 1), which rounds toward zero to the largest finite number of the format with inexact only. Side unknown (`None`): not certified, so the budget is exhausted
// shares: binary_ziv_round is the code under test; binary_max_finite builds the enclosure and the expected value
test "Ziv driver: an enclosure past the range, decided by the side of the threshold" {
  let ctx = BinaryContext::new(
    precision=24,
    rounding=BinaryRoundingMode::RoundTowardZero,
  ).with_refinement_limit(Some(2))
  let largest = binary_max_finite(false, ctx)
  let bounds = fn(work : Int32) -> (Binary, Binary)? {
    Some(
      (
        binary_max_finite(false, binary_working_context(work)),
        Binary::inf(precision=work),
      ),
    )
  }
  match binary_ziv_round("f", ctx, bounds, edge_side=fn(_work) { Some(true) }) {
    Ok((value, flags)) => {
      assert_true(value.identical(largest))
      assert_true(flags.overflow() && flags.inexact())
    }
    Err(_) => assert_true(false)
  }
  match
    binary_ziv_round("f", ctx, bounds, edge_side=fn(_work) { Some(false) }) {
    Ok((value, flags)) => {
      assert_true(value.identical(largest))
      assert_true(flags.inexact() && !flags.overflow())
    }
    Err(_) => assert_true(false)
  }
  assert_true(
    binary_ziv_round("f", ctx, bounds, edge_side=fn(_work) { None }) is Err(_),
  )
  // without an edge side the same enclosure is not certified
  assert_true(binary_ziv_round("f", ctx, bounds) is Err(_))
}

///|
// oracle: A
// source: IEEE 754-2019 7.4 and the definition of expm1: with t = 2^30 ln 2 (the overflow threshold of e^x for the exponent range of the library, e_max = 2^30 - 1, up to a term 2^-2^30), expm1(t - 2^-100) is finite and lies below 2^(e_max + 1), so under roundTowardZero it is the largest finite number with inexact and no overflow; expm1(t + 2^-100) exceeds 2^(e_max + 1), so it overflows (the largest finite number under roundTowardZero, with overflow and inexact)
// shares: ln_ctx at 330 bits builds t (an error of 2^-300, far below 2^-100); expm1_ctx is the code under test and reaches the edge rounding through the expm1 call of binary_ziv_round
test "Ziv driver: expm1 near the overflow threshold takes the side from the argument" {
  let wide = BinaryContext::new(precision=330)
  let two = Binary::from_int(2, precision=330)
  let ln2 = two.ln_ctx(wide).0
  let t = ln2.scaleb_ctx(Binary::from_int(30), wide).0
  let delta = Binary::from_int(1, precision=330).scaleb_ctx(
      Binary::from_int(-100),
      wide,
    ).0
  let below = t.sub_ctx(delta, wide).0
  let above = t.add_ctx(delta, wide).0
  for
    mode in [
      BinaryRoundingMode::RoundTowardZero,
      BinaryRoundingMode::RoundTowardNegative,
    ] {
    let ctx = BinaryContext::new(precision=53, rounding=mode)
    let largest = binary_max_finite(false, ctx)
    let (value, flags) = below.expm1_ctx(ctx)
    assert_true(value.identical(largest))
    assert_true(flags.inexact() && !flags.overflow())
    let (value, flags) = above.expm1_ctx(ctx)
    assert_true(value.identical(largest))
    assert_true(flags.inexact() && flags.overflow())
  }
}

///|
// oracle: A
// source: the documented growth rule (each step adds max(32, work / 2), no step past Int32 max) applied by hand in 64-bit arithmetic from 117 = 53 + 64: 41 working precisions fit, the last handed to the enclosure function is 1285020742 and its successor 1927531113 is the representable stop; the old code made 100 calls and passed negative values from the 43rd on
// shares: binary_ziv_round is the code under test; the closure records the working precisions
test "Ziv driver: a counted limit stops before the working precision passes Int32" {
  let ctx = BinaryContext::new(precision=53).with_refinement_limit(Some(100))
  let seen : Array[Int32] = []
  let result = binary_ziv_round("f", ctx, fn(work) {
    seen.push(work)
    None
  })
  assert_eq(seen.length(), 41)
  assert_eq(seen[0], 117)
  assert_eq(seen[1], 175)
  assert_eq(seen[40], 1285020742)
  for i in 1..<seen.length() {
    assert_true(seen[i] > seen[i - 1])
  }
  match result {
    Ok(_) => assert_true(false)
    Err(error) =>
      match error.certification_failure_detail() {
        Some(detail) => {
          assert_eq(detail.refinements(), 41)
          assert_eq(detail.work_precision(), 1927531113)
        }
        None => assert_true(false)
      }
  }
}

///|
// oracle: A
// source: the documented growth rule applied by hand in 64-bit arithmetic, as in the driver test above, for the hand-written loops (the directed pair loop stands for the 17 that use `certified_step_work`): from 117 the enclosure function is called at 41 working precisions, the last 1285020742, and the loop ends without a negative precision
// shares: binary_directed_pair_from_bounds is the code under test; the closure records the working precisions and returns an enclosure that is never unique (1 to 2)
test "hand-written Ziv loop: a counted limit stops before the working precision passes Int32" {
  let downward = BinaryContext::new(
    precision=53,
    rounding=BinaryRoundingMode::RoundTowardNegative,
  ).with_refinement_limit(Some(100))
  let upward = BinaryContext::new(
    precision=53,
    rounding=BinaryRoundingMode::RoundTowardPositive,
  ).with_refinement_limit(Some(100))
  let seen : Array[Int32] = []
  let result = binary_directed_pair_from_bounds(downward, upward, fn(work) {
    seen.push(work)
    Some((Binary::from_int(1), Binary::from_int(2)))
  })
  assert_true(result is None)
  assert_eq(seen.length(), 41)
  assert_eq(seen[0], 117)
  assert_eq(seen[40], 1285020742)
  for i in 1..<seen.length() {
    assert_true(seen[i] > seen[i - 1])
  }
}
