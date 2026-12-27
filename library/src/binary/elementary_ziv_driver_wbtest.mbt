// The six budget-shaped Ziv loops (`expm1`, `log1p`, `exp2`, `log2`, `sin`,
// `cos`, `tan`, `sinpi`, `cospi`, `tanpi`) run through `binary_ziv_round`.
// One test per class of
// `.tmp/plan-0.12/route-review/graph/binary-ziv-budget-loops.md`.
//
// `try_trigonometric_limited` exposes the work limit used by the public
// functions. A limit below the initial precision tests both the start
// and `range_if_never=true`. For the pi-scaled caller, a one-round budget
// exposes the next working precision through the failure detail.
//
// `inexact_above=true` of the expm1 caller. Let n = e_max + 1, T = n ln 2 and
// T' = ln(2^n + 1). The exact expm1(x) reaches 2^n exactly when x >= T', and
// T' = T + d with 0 < d = ln(1 + 2^-n) < 2^-n. (IEEE 754-2019 7.4 signals
// overflow when the result rounded as though the exponent range were unbounded
// exceeds the largest finite number: in every direction once the exact value is
// at least 2^n, and for the nearest directions already from the midpoint below
// it; `binary_certified_edge_rounding` decides those cases, and T' is the
// point where the enclosure itself leaves the range.) Lemma: ln q is
// irrational for every rational q > 0, q != 1. Proof: if ln q = r with r
// rational and nonzero, then e^r = q is algebraic, but e^r is transcendental
// for every nonzero algebraic r (Hermite-Lindemann, a case of the
// Lindemann-Weierstrass theorem); ln q = 0 only for q = 1. So T = ln(2^n) and
// T' = ln(2^n + 1) are irrational, and no binary floating-point number (a
// dyadic rational) equals either: this excludes the two points, nothing more.
// The flag changes the result for every float x in [T, T'): `false` decides
// "overflow" from x >= T_high although expm1(x) < 2^n there, `true` requires
// x >= T_high + margin > T'. What is known: no float of at most 2^28 bits
// (binary_precision_max) is known to lie in [T, T'), an interval of width
// below 2^-(2^30); this repository neither exhibits nor excludes one. For T the
// published irrationality measure of ln 2 (below 3.58, Marcovecchio 2009)
// would exclude one, if it holds for all denominators 2^k n with k <= 2^28;
// nothing here checks that, and the caller does not rely on it. The same lemma
// with log10 2 (2^b = 10^a is impossible by unique factorisation) and with
// (2^n + 1)^b = 10^a (odd against even) covers `exp10m1`
// (`elementary_pm1.mbt`). The argument is on the binary design page, section
// "Certified elementary functions", paragraph "Overflow thresholds". At the real
// count the interval [T, T') holds no float known to us, so the choice of the
// caller is pinned at a small count by the last test of this file
// (`binary_expm1_overflow_side` takes the count as a parameter; the caller
// passes the default).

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
// oracle: A
// source: the work limit is 175, above 24+1+96 but below 160+16.
// No enclosure is attempted. Raising the limit to 176 permits one.
// The alternating sine sums through 1/11! and 1/13! bound
// 2^24 sin(1) between 14117540.46 and 14117540.48.
// shares: Binary::one builds the argument. Binary::from_hex reads the
// exact expected dyadic. The failure detail exposes the unused budget.
test "Ziv driver: the input precision sets the trigonometric start" {
  let x = Binary::one(precision=160)
  let ctx = BinaryContext::new(precision=24)
  let op = BinaryTrigonometricOperation::Sin
  guard x.try_trigonometric_limited(op, ctx, 175) is Err(error) else {
    fail("the input precision must set the first working precision")
  }
  let detail = error.certification_failure_detail().unwrap()
  assert_true(
    detail.reason() == @def.CertificationFailureReason::RangeNotCertified,
  )
  assert_eq(detail.refinements(), 0)
  assert_eq(detail.work_precision(), 176)
  let (value, flags) = x.try_trigonometric_limited(op, ctx, 176).unwrap()
  assert_identical(value, Binary::from_hex("0xd76aa4p-24", 24).unwrap())
  assert_true(flags.inexact())
}

///|
// oracle: A
// source: k = ceil(2^188/pi), checked by bounding the Machin formula
// with 44 and 45 alternating arctangent terms. Put x = k * 2^-252. Then
// 2^-64 < pi*x < 2^-64 + 2^-250. Alternating cosine terms give
// 0 < cos(pi*x) - (1-2^-129) < 2^-260. The midpoint separates
// 1 from its 128-bit predecessor. The first working precision is
// max(128+96, 187+32) = 224. The next one is 224+112 = 336.
// shares: Binary::from_hex reads the exact input. The failure detail
// records the next precision. Binary::one is the expected rounded value.
test "Ziv driver: the target precision sets the pi-scaled start" {
  let x = Binary::from_hex(
    "0x517cc1b727220a94fe13abe8fa9a6ee06db14acc9e21c83p-252", 187,
  ).unwrap()
  let ctx = BinaryContext::new(precision=128)
  guard x.try_cospi_ctx(ctx.with_refinement_limit(Some(1))) is Err(error) else {
    fail("the first enclosure must straddle the midpoint")
  }
  let detail = error.certification_failure_detail().unwrap()
  assert_true(
    detail.reason() ==
    @def.CertificationFailureReason::RefinementBudgetExhausted,
  )
  assert_eq(detail.refinements(), 1)
  assert_eq(detail.work_precision(), 336)
  let (value, flags) = x.try_cospi_ctx(ctx).unwrap()
  assert_identical(value, Binary::one(precision=128))
  assert_true(flags.inexact())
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

///|
// oracle: A
// source: exact alternating Taylor sums for sin(x), 22 and 23 terms, with
// x = 0x82ccdad1f484ccfa8096ea1929 * 2^-103. Subtract (2k+1) * 2^-25,
// k = 14312453. The gap in units of 2^-147 lies in (318925, 318926).
// The nearest-even midpoint and the value above it both round to
// (k+1) * 2^-24 = 7156227 * 2^-23. The sharper enclosure suffices at 121.
// shares: Binary::from_string reads the exact decimal input. Binary::to_string
// and BinaryFlags::inexact expose the value and flag.
test "Ziv driver: the tighter sine enclosure decides the even upper neighbor" {
  let x = Binary::from_string(
    "1.0218766713306081378033368712290860470636497267093877615960349942991758354082776349969208240509033203125",
    precision=104,
  ).unwrap()
  let ctx = BinaryContext::new(precision=24).with_refinement_limit(None)
  assert_true(
    x.try_trigonometric_limited(BinaryTrigonometricOperation::Sin, ctx, 120)
    is Err(_),
  )
  for limit in [121, 180, 181] {
    let (value, flags) = x
      .try_trigonometric_limited(BinaryTrigonometricOperation::Sin, ctx, limit)
      .unwrap()
    assert_eq(value.to_string(), "7156227p-23")
    assert_true(flags.inexact())
  }
  let (value, flags) = x.try_sin_ctx(ctx).unwrap()
  assert_eq(value.to_string(), "7156227p-23")
  assert_true(flags.inexact())
}

///|
// oracle: A
// source: x = 3 * 2^-64, p = 130, ulp = 2^-192. The first two sine terms
// give m = x - x^3/6 = x - 4.5 ulps. Alternation gives
// x^5/120 - x^7/5040 < sin(x) - m < x^5/120, strictly between 2^-319
// and 2^-318. Thus the result is x - 4 ulps = (3 * 2^126 - 1) * 2^-190.
// The fixed series at work 226 has 226+20+63 = 309 fractional bits.
// Its error allowance straddles m. Work 339 can resolve the gap.
// shares: Binary::from_hex constructs exact dyadics. The failure detail,
// assert_identical and BinaryFlags::inexact expose the outcomes.
test "Ziv driver: the trigonometric work limit stops the loop at a small value" {
  let x = Binary::from_hex("0x3p-64", 130).unwrap()
  let expected = Binary::from_hex(
    "0xbfffffffffffffffffffffffffffffffp-190", 130,
  ).unwrap()
  let ctx = BinaryContext::new(precision=130).with_refinement_limit(None)
  // The first working precision is 226. The range guard refuses 225.
  match
    x.try_trigonometric_limited(BinaryTrigonometricOperation::Sin, ctx, 225) {
    Ok(_) => assert_true(false)
    Err(error) =>
      match error.certification_failure_detail() {
        Some(detail) => {
          assert_true(
            detail.reason() == @def.CertificationFailureReason::ResourceLimit,
          )
          // The error reports the limit that was passed, not the constant.
          assert_eq(detail.work_precision(), 225)
        }
        None => assert_true(false)
      }
  }
  // At 226 the first enclosure still crosses the midpoint.
  match
    x.try_trigonometric_limited(BinaryTrigonometricOperation::Sin, ctx, 226) {
    Ok(_) => assert_true(false)
    Err(error) =>
      match error.certification_failure_detail() {
        Some(detail) => {
          assert_eq(detail.operation(), "sin")
          assert_true(
            detail.reason() ==
            @def.CertificationFailureReason::RefinementBudgetExhausted,
          )
        }
        None => assert_true(false)
      }
  }
  // The next precision is 339. A limit of 338 still permits only one round.
  assert_true(
    x.try_trigonometric_limited(BinaryTrigonometricOperation::Sin, ctx, 338)
    is Err(_),
  )
  // Limit 339 reaches the second round, which resolves the midpoint.
  match
    x.try_trigonometric_limited(BinaryTrigonometricOperation::Sin, ctx, 339) {
    Ok((value, flags)) => {
      assert_identical(value, expected)
      assert_true(flags.inexact())
    }
    Err(_) => assert_true(false)
  }
  // The public entry uses the 8,000,000-bit limit and reaches the same value.
  match x.try_sin_ctx(ctx) {
    Ok((value, _)) => assert_identical(value, expected)
    Err(_) => assert_true(false)
  }
  assert_eq(binary_trig_work_limit, 8_000_000)
}

///|
// oracle: A
// source: CPython `decimal` at 80 digits: n = 40, T = 40 ln 2 = 27.7258872223978123766..., T' = ln(2^40 + 1) = T + 0.9999999999995 * 2^-40; the binary64 numbers a * 2^-48 for a = 7804143460206700 (the first one at or above T) to a = 7804143460206955 (the last one below T') are the 256 floats of [T, T'), for which expm1(x) < 2^40 (the exact expm1 reaches 2^40 exactly at T'); a = 7804143460206700 + j for j >= 256 is at or above T' (written out by integer arithmetic on the same digits); no code of this library
// shares: finite_from_parts and Coeff::from_uint64 build the argument; binary_expm1_overflow_side is the code under test (the choice `inexact_above=true` of the expm1 caller, with the small count 40 instead of e_max + 1) and binary_exp_overflow_side with its default flags is the comparison
test "expm1 overflow side: inexact_above keeps the floats between T and T' undecided" {
  let count = 40
  let first = 7804143460206700UL
  let mut unsafe_somewhere = false
  for work in [44, 45, 46] {
    for j in 0..<1024 {
      let x = finite_from_parts(
        false,
        Coeff::from_uint64(first + j.to_uint64()),
        -48,
        53,
      )
      let side = binary_expm1_overflow_side(x, work, count~)
      let plain = binary_exp_overflow_side(x, work, count~)
      if j < 256 {
        // expm1(x) < 2^40: "at or above" would be wrong.
        assert_true(side != Some(true))
        if plain == Some(true) {
          unsafe_somewhere = true
        }
      }
    }
  }
  // The comparison (no margin) is wrong for a float of [T, T') at one of the
  // working precisions, so the loop above is not vacuous.
  assert_true(unsafe_somewhere)
  // Far above T' the margin is passed: decided.
  let high = finite_from_parts(
    false,
    Coeff::from_uint64(first + 1023UL),
    -48,
    53,
  )
  assert_true(binary_expm1_overflow_side(high, 46, count~) == Some(true))
}
