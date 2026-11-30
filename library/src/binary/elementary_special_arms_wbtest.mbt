// Special-value arms of the older elementary family (`exp`, `expm1`, `exp2`,
// `exp10`, `ln`, `log2`, `log10`, `log1p`, `sinh`, `cosh`, `tanh`, `asinh`,
// `acosh`, `atanh`, `atan`, `asin`, `acos`, `sin`, `cos`, `tan`, `rootn`).
// One test per partition class of
// `.tmp/plan-0.12/route-review/graph/binary-nan-special-arms.md`.
//
// Clauses, quoted from the text of IEEE Std 754-2019 (pdftotext of the PDF):
//   [9.2.1] "For the operations cos, cosPi, cosh, exp, exp2, and exp10,
//           f (+-0) is +1 with no exception."
//   [9.2.1] "For the operations exp, exp2, and exp10, f (+inf) is +inf and
//           f (-inf) is +0 with no exception."
//   [9.2.1] "For the operations log, log2, and log10, f (+-0) is -inf and
//           signals the divideByZero exception, and f (1) is +0."
//   [9.2.1] "For the operations log, log2, log10, logp1, log2p1, and log10p1,
//           f (+inf) is +inf with no exception."
//   [7.2 a] invalid operation for a signaling NaN operand; 6.2: a quiet NaN
//           result keeps the sign and payload.

///|
fn special_arm_run(
  name : String,
  x : Binary,
  ctx : BinaryContext,
) -> (Binary, BinaryFlags) {
  match name {
    "exp" => x.exp_ctx(ctx)
    "expm1" => x.expm1_ctx(ctx)
    "exp2" => x.exp2_ctx(ctx)
    "exp10" => x.exp10_ctx(ctx)
    "ln" => x.ln_ctx(ctx)
    "log2" => x.log2_ctx(ctx)
    "log10" => x.log10_ctx(ctx)
    "log1p" => x.log1p_ctx(ctx)
    "sinh" => x.sinh_ctx(ctx)
    "cosh" => x.cosh_ctx(ctx)
    "tanh" => x.tanh_ctx(ctx)
    "asinh" => x.asinh_ctx(ctx)
    "acosh" => x.acosh_ctx(ctx)
    "atanh" => x.atanh_ctx(ctx)
    "atan" => x.atan_ctx(ctx)
    "asin" => x.asin_ctx(ctx)
    "acos" => x.acos_ctx(ctx)
    "sin" => x.sin_ctx(ctx)
    "cos" => x.cos_ctx(ctx)
    "tan" => x.tan_ctx(ctx)
    "rootn3" => x.rootn_ctx(3, ctx)
    "rootn-3" => x.rootn_ctx(-3, ctx)
    "rootn2" => x.rootn_ctx(2, ctx)
    _ => abort("unknown function " + name)
  }
}

///|
let special_arm_names : Array[String] = [
  "exp", "expm1", "exp2", "exp10", "ln", "log2", "log10", "log1p", "sinh", "cosh",
  "tanh", "asinh", "acosh", "atanh", "atan", "asin", "acos", "sin", "cos", "tan",
  "rootn3", "rootn-3", "rootn2",
]

///|
let special_arm_exp_names : Array[String] = ["exp", "exp2", "exp10"]

///|
let special_arm_log_names : Array[String] = ["ln", "log2", "log10"]

///|
fn special_arm_contexts() -> Array[BinaryContext] {
  [
    BinaryContext::new(precision=53),
    BinaryContext::new(precision=24),
    BinaryContext::new(
      precision=113,
      rounding=BinaryRoundingMode::RoundTowardZero,
    ),
  ]
}

///|
// oracle: A, S
// source: A: IEEE 754-2019 7.2 a and 6.2 (a quiet NaN keeps sign and payload, a signaling NaN is invalid and quiet in the result); S: the payload expected is nan_payload_in, which calls binary_convert_nan, so the payload truncation is a consistency claim
// shares: nan_payload_in (calls binary_convert_nan, which the code under test also uses), special_arm_run, the flag accessors
test "special arms: a NaN operand of every older elementary function" {
  for name in special_arm_names {
    for ctx in special_arm_contexts() {
      let qnan = Binary::quiet_nan(
        payload=BinCoeff::from_uint64(9UL),
        negative=true,
      )
      let (value, flags) = special_arm_run(name, qnan, ctx)
      assert_true(value.is_quiet_nan() && value.is_sign_minus())
      assert_eq(
        value.nan_payload().to_string(),
        nan_payload_in(BinCoeff::from_uint64(9UL), ctx.precision()),
      )
      assert_eq(flags, BinaryFlags::new())
      let snan = Binary::signaling_nan(payload=BinCoeff::from_uint64(5UL))
      let (value, flags) = special_arm_run(name, snan, ctx)
      assert_true(value.is_quiet_nan() && !value.is_sign_minus())
      assert_eq(
        value.nan_payload().to_string(),
        nan_payload_in(BinCoeff::from_uint64(5UL), ctx.precision()),
      )
      assert_true(flags.invalid_operation())
    }
  }
}

///|
// oracle: A
// source: IEEE 754-2019 9.2.1: exp, exp2, exp10 of +-0 is 1 with no exception, of +inf is +inf, of -inf is +0
// shares: special_arm_run; to_string and the flag accessors print the result
test "special arms: exp, exp2, exp10 of infinity and zero" {
  for name in special_arm_exp_names {
    for ctx in special_arm_contexts() {
      for zero in [Binary::zero(), Binary::negative_zero()] {
        let (value, flags) = special_arm_run(name, zero, ctx)
        assert_eq(value.to_string(), "1p0")
        assert_eq(flags, BinaryFlags::new())
      }
      let (value, flags) = special_arm_run(name, Binary::inf(), ctx)
      assert_eq(value.to_string(), "inf")
      assert_eq(flags, BinaryFlags::new())
      let (value, flags) = special_arm_run(
        name,
        Binary::inf(negative=true),
        ctx,
      )
      assert_eq(value.to_string(), "0")
      assert_eq(flags, BinaryFlags::new())
    }
  }
}

///|
// oracle: A
// source: IEEE 754-2019 9.2.1: log, log2, log10 of +inf is +inf, of +-0 is -inf with divideByZero, of 1 is +0; the domain (x < 0 including -inf) is invalid by Table 9.1
// shares: special_arm_run; to_string and the flag accessors print the result
test "special arms: ln, log2, log10 of infinity, zero, one and the domain" {
  for name in special_arm_log_names {
    for ctx in special_arm_contexts() {
      let (value, flags) = special_arm_run(name, Binary::inf(), ctx)
      assert_eq(value.to_string(), "inf")
      assert_eq(flags, BinaryFlags::new())
      for zero in [Binary::zero(), Binary::negative_zero()] {
        let (value, flags) = special_arm_run(name, zero, ctx)
        assert_eq(value.to_string(), "-inf")
        assert_true(flags.division_by_zero() && !flags.invalid_operation())
      }
      let (value, flags) = special_arm_run(name, Binary::from_int(1), ctx)
      assert_eq(value.to_string(), "0")
      assert_eq(flags, BinaryFlags::new())
      // x = 1 held at a precision other than the context's
      let (value, flags) = special_arm_run(
        name,
        Binary::from_int(1, precision=24),
        ctx,
      )
      assert_eq(value.to_string(), "0")
      assert_eq(flags, BinaryFlags::new())
      for
        negative in [
          Binary::inf(negative=true),
          Binary::from_int(-1),
          Binary::from_int(-2),
        ] {
        let (value, flags) = special_arm_run(name, negative, ctx)
        assert_true(value.is_quiet_nan())
        assert_true(flags.invalid_operation())
      }
    }
  }
}

///|
// oracle: A
// source: IEEE 754-2019 9.2.1: rootn(+-inf, n) and rootn(+-0, n) for odd and even n, and the invalid cases for -inf with even n and a finite negative with even n
// shares: special_arm_run; to_string and the flag accessors print the result
test "special arms: rootn of infinity and zero" {
  let ctx = BinaryContext::new(precision=53)
  let cases : Array[(String, Binary, String, Bool, Bool)] = [
    ("rootn3", Binary::inf(), "inf", false, false),
    ("rootn3", Binary::inf(negative=true), "-inf", false, false),
    ("rootn2", Binary::inf(), "inf", false, false),
    ("rootn2", Binary::inf(negative=true), "nan", false, true),
    ("rootn-3", Binary::inf(), "0", false, false),
    ("rootn-3", Binary::inf(negative=true), "-0", false, false),
    ("rootn3", Binary::zero(), "0", false, false),
    ("rootn3", Binary::negative_zero(), "-0", false, false),
    ("rootn2", Binary::negative_zero(), "0", false, false),
    ("rootn-3", Binary::zero(), "inf", true, false),
    ("rootn-3", Binary::negative_zero(), "-inf", true, false),
    ("rootn2", Binary::from_int(-2), "nan", false, true),
  ]
  for c in cases {
    let (name, x, expected, divide, invalid) = c
    let (value, flags) = special_arm_run(name, x, ctx)
    assert_eq(value.to_string(), expected)
    assert_eq(flags.division_by_zero(), divide)
    assert_eq(flags.invalid_operation(), invalid)
  }
  // degree 0 is invalid for every operand, a quiet NaN included
  let (value, flags) = Binary::quiet_nan().rootn_ctx(0, ctx)
  assert_true(value.is_quiet_nan() && flags.invalid_operation())
}

///|
// oracle: A
// source: IEEE 754-2019 9.2.1: compound(x, 0) is 1 for a quiet NaN; compound(qNaN, n) is a quiet NaN for n != 0; a signaling NaN is invalid
// shares: to_string and the flag accessors print the result
test "special arms: compound keeps its own NaN rule" {
  let ctx = BinaryContext::new(precision=53)
  let (value, flags) = Binary::quiet_nan().compound_ctx(0, ctx)
  assert_eq(value.to_string(), "1p0")
  assert_eq(flags, BinaryFlags::new())
  let (value, flags) = Binary::quiet_nan().compound_ctx(3, ctx)
  assert_true(value.is_quiet_nan())
  assert_eq(flags, BinaryFlags::new())
  let (value, flags) = Binary::signaling_nan().compound_ctx(0, ctx)
  assert_true(value.is_quiet_nan() && flags.invalid_operation())
}
