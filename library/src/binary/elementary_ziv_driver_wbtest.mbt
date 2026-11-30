// The six budget-shaped Ziv loops (`expm1`, `log1p`, `exp2`, `log2`, `sin`,
// `cos`, `tan`, `sinpi`, `cospi`, `tanpi`) run through `binary_ziv_round`.
// One test per class of
// `.tmp/plan-0.12/route-review/graph/binary-ziv-budget-loops.md`.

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
