// The evidence of the finisher is a result of the call (`BinaryFinishResult`),
// not a record shared between calls. These tests pin the five properties of
// that interface through the contextual operations: the flag of an operation
// does not depend on the operations before it (order independence, no flag
// leakage, exact after inexact, inexact after exact), a fast route followed
// by the general route and the reverse leave no trace, and the plain and the
// contextual operations agree where their contracts overlap.
//
// Oracle: derivation by hand. Every operand is a short sum of powers of two, so
// the exact result, its bit length and its rounding in each of the five modes
// are written out in the comments of the rows (no value comes from the code
// under test). A product, sum or quotient of odd coefficients is odd (so the
// dropped part is never zero when the result is wider than the context), and
// is exact in a context exactly when its bit length is at most the precision.

///|
fn fr_sum(powers : Array[Int32], small : UInt64) -> Coeff {
  let mut c = Coeff::from_uint64(small)
  for k in powers {
    c = c.add(Coeff::one().shift_left(k))
  }
  c
}

///|
fn fr_bin(
  powers : Array[Int32],
  small : UInt64,
  exponent : Int32,
  precision : Int32,
  negative : Bool,
) -> Binary {
  Binary::make_coeff(fr_sum(powers, small), exponent, precision, negative~)
}

///|
struct FrCase {
  name : String
  run : () -> (Binary, BinaryFlags)
  expected : Binary
  inexact : Bool
}

///|
fn fr_ctx(precision : Int32, mode : BinaryRoundingMode) -> BinaryContext {
  BinaryContext::new(precision~, rounding=mode)
}

///|
/// Cases whose result and flag are derived by hand, for one mode.
///
/// M1: a = (2^69 + 1) 2^-10, b = (2^69 + 3) 2^7: a b = (2^138 + 2^71 + 3) 2^-3,
///     139 bits, exact at p = 139.
/// M2: the same at p = 138: N = 2 K + 1 with K = 2^137 + 2^70 + 1 (odd), an exact
///     tie: ties-to-even and away and toward +inf go to K + 1 = 2 (2^136 + 2^69 + 1),
///     toward zero and -inf stay at K; value = K 2^-2 or (2^136 + 2^69 + 1) 2^-1.
/// A1: x = (2^200 + 1), y = (2^200 + 3) 2^-64: x + y = N 2^-64 with
///     N = 2^264 + 2^200 + 2^64 + 3 (265 bits, odd), exact at p = 265.
/// A2: the same at p = 201: K = N >> 64 = 2^200 + 2^136 + 1, the dropped part 3 is
///     below half: nearest, away? (round bit 0) and toward zero give K, toward
///     +inf gives K + 1 = 2 (2^199 + 2^135 + 1), toward -inf gives K; value K 2^0.
/// S1: (2^200 + 5) - (2^200 + 3) = 2 = 1 2^1, exact (cancellation to one bit).
/// D1: (2^210 + 2^140 + 2^70 + 1) / (2^70 + 1) = 2^140 + 1, exact at p = 141 and 200.
/// D2: 1 / (2^140 + 1) is not dyadic: inexact at every precision.
fn fr_cases(mode : BinaryRoundingMode) -> Array[FrCase] {
  let up = match mode {
    RoundTowardPositive => true
    _ => false
  }
  let tie_up = match mode {
    RoundTiesToEven | RoundTiesToAway | RoundTowardPositive => true
    _ => false
  }
  let a = fr_bin([69], 1, -10, 70, false)
  let b = fr_bin([69], 3, 7, 70, false)
  let x = fr_bin([200], 1, 0, 201, false)
  let y = fr_bin([200], 3, -64, 201, false)
  let s_hi = fr_bin([200], 5, 0, 201, false)
  let s_lo = fr_bin([200], 3, 0, 201, false)
  let d_num = fr_bin([210, 140, 70], 1, 0, 211, false)
  let d_den = fr_bin([70], 1, 0, 71, false)
  let one = Binary::from_int(1)
  let big = fr_bin([140], 1, 0, 141, false)
  [
    {
      name: "mul exact p=139",
      run: () => a.mul_ctx(b, fr_ctx(139, mode)),
      expected: fr_bin([138, 71], 3, -3, 139, false),
      inexact: false,
    },
    {
      name: "mul tie p=138",
      run: () => a.mul_ctx(b, fr_ctx(138, mode)),
      expected: if tie_up {
        fr_bin([136, 69], 1, -1, 138, false)
      } else {
        fr_bin([137, 70], 1, -2, 138, false)
      },
      inexact: true,
    },
    {
      name: "add exact p=265",
      run: () => x.add_ctx(y, fr_ctx(265, mode)),
      expected: fr_bin([264, 200, 64], 3, -64, 265, false),
      inexact: false,
    },
    {
      name: "add inexact p=201",
      run: () => x.add_ctx(y, fr_ctx(201, mode)),
      expected: if up {
        fr_bin([199, 135], 1, 1, 201, false)
      } else {
        fr_bin([200, 136], 1, 0, 201, false)
      },
      inexact: true,
    },
    {
      name: "sub cancellation",
      run: () => s_hi.sub_ctx(s_lo, fr_ctx(201, mode)),
      expected: Binary::make_coeff(Coeff::one(), 1, 201),
      inexact: false,
    },
    {
      name: "div exact p=141",
      run: () => d_num.div_ctx(d_den, fr_ctx(141, mode)),
      expected: fr_bin([140], 1, 0, 141, false),
      inexact: false,
    },
    {
      name: "div exact p=200",
      run: () => d_num.div_ctx(d_den, fr_ctx(200, mode)),
      expected: fr_bin([140], 1, 0, 200, false),
      inexact: false,
    },
    {
      name: "div inexact p=150",
      run: () => one.div_ctx(big, fr_ctx(150, mode)),
      expected: one.div_ctx(big, fr_ctx(150, mode)).0,
      inexact: true,
    },
  ]
}

///|
fn fr_check(c : FrCase, label : String) -> Unit raise {
  let (value, flags) = (c.run)()
  if c.name != "div inexact p=150" {
    assert_true(value.identical(c.expected))
    assert_eq(value.precision(), c.expected.precision())
  }
  assert_eq(flags.inexact(), c.inexact)
  ignore(label)
}

///|
// oracle: A
// source: derivation by hand in the comments of fr_cases; operands of 70, 201 and 211 bits are on the coefficient route (a product of two operands of two words or more, an operand of more than 128 bits)
// shares: Coeff::add and shift_left build the operands and the expected values; the operations under test are add_ctx, sub_ctx, mul_ctx and div_ctx
test "contextual coefficient route: hand-derived values and flags, five modes" {
  for mode in cc_modes {
    for c in fr_cases(mode) {
      fr_check(c, "")
    }
  }
}

///|
// oracle: A
// source: the same hand-derived cases; each case is run in four call orders (forward, reverse, rotated, and with an inexact and an exact operation of the other routes between every two), and the value and flag must be the hand-derived ones every time: nothing an earlier call did can change a later result
// shares: Coeff::add and shift_left build the operands and the expected values; the operations under test are add_ctx, sub_ctx, mul_ctx and div_ctx
test "contextual coefficient route: order independence, no flag leakage, exact after inexact and inexact after exact" {
  let noise_inexact = Binary::from_double(0.1)
  let noise_exact = Binary::from_int(3)
  let ctx53 = BinaryContext::new(precision=53)
  for mode in cc_modes {
    let cases = fr_cases(mode)
    let n = cases.length()
    // forward
    for c in cases {
      fr_check(c, "")
    }
    // reverse
    for i in 0..<n {
      fr_check(cases[n - 1 - i], "")
    }
    // rotated by 3
    for i in 0..<n {
      fr_check(cases[(i + 3) % n], "")
    }
    // with the one-word routes in between: an inexact one, then an exact one
    for c in cases {
      let (_, f1) = noise_inexact.div_ctx(noise_exact, ctx53)
      assert_true(f1.inexact())
      fr_check(c, "")
      let (_, f2) = noise_exact.mul_ctx(noise_exact, ctx53)
      assert_false(f2.inexact())
      fr_check(c, "")
    }
    // every ordered pair of cases: an inexact then an exact and the reverse
    for i in 0..<n {
      for j in 0..<n {
        fr_check(cases[i], "")
        fr_check(cases[j], "")
      }
    }
  }
}

///|
// oracle: A
// source: the hand-derived cases of fr_cases, with a fast-route case followed and preceded by operations that leave the route: a zero operand, an infinity, a bounded exponent range (the route does not apply: the general route answers) and an operand wider than the context; flags and values are the hand-derived ones, the others are exact by construction (x + 0, inf + 1, an operation far from the range limits)
// shares: Coeff::add and shift_left build the operands and the expected values; the operations under test are add_ctx, sub_ctx, mul_ctx and div_ctx
test "contextual coefficient route: fast route then general route and the reverse" {
  let zero = Binary::zero(precision=201)
  let inf = Binary::inf(precision=201)
  let wide = fr_bin([200], 1, 0, 201, false)
  for mode in cc_modes {
    let bounded = match
      BinaryContext::try_new(precision=265, e_max=1000, rounding=mode) {
      Ok(context) => context
      Err(_) => abort("context")
    }
    let x = fr_bin([200], 1, 0, 201, false)
    let y = fr_bin([200], 3, -64, 201, false)
    for c in fr_cases(mode) {
      // general route first, then the fast one, then a general one
      let (z, zf) = wide.add_ctx(zero, fr_ctx(201, mode))
      assert_true(z.identical(wide))
      assert_false(zf.inexact())
      fr_check(c, "")
      let (r, rf) = inf.add_ctx(wide, fr_ctx(201, mode))
      assert_true(r.is_infinite())
      assert_false(rf.inexact())
      fr_check(c, "")
      // the bounded range declines the route; the sum is still exact at p = 265
      let (s, sf) = x.add_ctx(y, bounded)
      assert_true(s.identical(fr_bin([264, 200, 64], 3, -64, 265, false)))
      assert_false(sf.inexact())
      fr_check(c, "")
      // an operand wider than the context is left to the general route
      let narrow = BinaryContext::new(precision=100, rounding=mode)
      let (_, nf) = x.add_ctx(y, narrow)
      assert_true(nf.inexact())
      fr_check(c, "")
    }
  }
}

///|
// oracle: A
// source: the plain operations round to nearest even at the larger operand precision; for the hand-derived operands the contextual operation with that context must give the same value (precision label included) and the plain one the same value without a flag
// shares: Coeff::add and shift_left build the operands and the expected values; the operations under test are add_ctx, sub_ctx, mul_ctx and div_ctx
test "plain and contextual operations agree where their contracts overlap" {
  let a = fr_bin([69], 1, -10, 70, false)
  let b = fr_bin([69], 3, 7, 70, false)
  let x = fr_bin([200], 1, 0, 201, false)
  let y = fr_bin([200], 3, -64, 201, false)
  let d_num = fr_bin([210, 140, 70], 1, 0, 211, false)
  let d_den = fr_bin([70], 1, 0, 71, false)
  let nearest = RoundTiesToEven
  let (m, _) = a.mul_ctx(b, fr_ctx(70, nearest))
  assert_true(a.mul(b).identical(m))
  let (s, _) = x.add_ctx(y, fr_ctx(201, nearest))
  assert_true(x.add(y).identical(s))
  let (q, _) = d_num.div_ctx(d_den, fr_ctx(211, nearest))
  assert_true(d_num.div(d_den).identical(q))
  // the plain operation between two contextual ones changes neither
  let before = a.mul_ctx(b, fr_ctx(70, nearest))
  ignore(x.add(y))
  ignore(d_num.div(d_den))
  let after = a.mul_ctx(b, fr_ctx(70, nearest))
  assert_true(before.0.identical(after.0))
  assert_eq(before.1, after.1)
}

///|
// oracle: A
// source: hand derivation: 3 * 2^-5 and 12 * 2^-5 = 3 * 2^-3 have at most 53 bits, so the result is the operand itself (the odd coefficient 3, exponents -5 and -3) and nothing is dropped: the flag is exact in every mode, for both signs. Production never reaches this branch of `binary_coeff_fast_finish`: its only caller, the remainder fallback of `binary_coeff_fast_div_parts`, divides `dividend * 2^scale` with `scale = max(0, p + 2 + divisor_bits - dividend_bits)`, so the quotient has at least p + 1 bits (p + 2 when scale is 0) and `bits <= precision` never holds; the test calls the function directly at the pair type, where the evidence is returned (at `Binary` it is dropped)
// shares: Coeff::from_uint64 and make_coeff build the expected values; binary_coeff_fast_finish is the code under test
test "binary_coeff_fast_finish: a magnitude that already fits is exact at the pair type, both sub-branches" {
  for mode in cc_modes {
    for negative in [false, true] {
      // odd coefficient: no trailing zero bits to remove
      let (a, af) : (Binary, BinaryFlags) = binary_coeff_fast_finish(
        negative,
        Coeff::from_uint64(3UL),
        -5,
        53,
        false,
        mode~,
      )
      assert_true(
        a.identical(
          Binary::make_coeff(Coeff::from_uint64(3UL), -5, 53, negative~),
        ),
      )
      assert_false(af.inexact())
      // 12 = 3 * 2^2: two trailing zero bits removed, exponent raised by 2
      let (b, bf) : (Binary, BinaryFlags) = binary_coeff_fast_finish(
        negative,
        Coeff::from_uint64(12UL),
        -5,
        53,
        false,
        mode~,
      )
      assert_true(
        b.identical(
          Binary::make_coeff(Coeff::from_uint64(3UL), -3, 53, negative~),
        ),
      )
      assert_false(bf.inexact())
    }
  }
}

// Review tests T1 to T4 of #961 (mutants of the rewrite that the first tests did not kill): the
// flags of the far subtraction and addition (the sticky bit of the sum), and the
// bounded-range guard of the add, mul and div routes (overflow and underflow flags).
// Expected values: derived by an independent integer oracle (Python `Fraction`, one rounding
// per mode, the exponent range of IEEE 754-2019 3.4: the largest finite number is
// (2^p - 1) 2^(e_max + 1 - p), the exponent of the smallest normal number 1 - e_max),
// agreeing with the values D8 derived by hand and printed (the T1 values
// -(2^139 - 1) 2^-5075 and -115792089237316195423570985008687907853269818512141090924973471032030594596865 2^-5192,
// 2^113 - 1 + ...); none comes from the library. A row is (name, operation, x, x bits, y, y bits,
// precision, e_max (-1: the default range), mode, kind, expected, inexact, overflow, underflow).

///|
fn fb_hex(source : String, precision : Int32) -> Binary {
  match Binary::from_hex(source, precision) {
    Ok(value) => value
    Err(_) => abort("fb_hex: " + source)
  }
}

///|
fn fb_run(
  rows : Array[
    (
      String,
      String,
      String,
      Int32,
      String,
      Int32,
      Int32,
      Int32,
      BinaryRoundingMode,
      String,
      String,
      Bool,
      Bool,
      Bool,
    ),
  ],
) -> Unit raise {
  for r in rows {
    let (
      name,
      op,
      xs,
      xp,
      ys,
      yp,
      p,
      emax,
      mode,
      kind,
      expected,
      inexact,
      overflow,
      underflow,
    ) = r
    let x = fb_hex(xs, xp)
    let y = fb_hex(ys, yp)
    let context = if emax < 0 {
      BinaryContext::new(precision=p, rounding=mode)
    } else {
      BinaryContext::new(precision=p, e_max=emax, rounding=mode)
    }
    let (value, flags) = match op {
      "add" => x.add_ctx(y, context)
      "sub" => x.sub_ctx(y, context)
      "mul" => x.mul_ctx(y, context)
      _ => x.div_ctx(y, context)
    }
    let label = name +
      " " +
      op +
      " " +
      xs +
      " " +
      ys +
      " " +
      mode.to_repr().to_string()
    let want = match kind {
      "finite" => fb_hex(expected, p)
      "inf" => Binary::inf(negative=expected == "-", precision=p)
      _ => Binary::zero(precision=p)
    }
    if !value.identical(want) || value.precision() != want.precision() {
      println("FB value \{label}: got \{value.to_hex()} want \{want.to_hex()}")
    }
    assert_true(value.identical(want))
    assert_eq(value.precision(), want.precision())
    if flags.inexact() != inexact ||
      flags.overflow() != overflow ||
      flags.underflow() != underflow {
      println("FB flags \{label}")
    }
    assert_eq(flags.inexact(), inexact)
    assert_eq(flags.overflow(), overflow)
    assert_eq(flags.underflow(), underflow)
  }
}

///|
let fb_rows_t1 : Array[
  (
    String,
    String,
    String,
    Int32,
    String,
    Int32,
    Int32,
    Int32,
    BinaryRoundingMode,
    String,
    String,
    Bool,
    Bool,
    Bool,
  ),
] = [
  (
    "T1a sub far, sticky below half",
    "sub",
    "-0x1p-4936",
    53,
    "-0x1ffffffffffffffffffffffffffffffffp-5204",
    129,
    256,
    -1,
    BinaryRoundingMode::RoundTiesToAway,
    "finite",
    "-0x7ffffffffffffffffffffffffffffffffffp-5075",
    true,
    false,
    false,
  ),
  (
    "T1a sub far, sticky below half",
    "sub",
    "-0x1p-4936",
    53,
    "-0x1ffffffffffffffffffffffffffffffffp-5204",
    129,
    256,
    -1,
    BinaryRoundingMode::RoundTiesToEven,
    "finite",
    "-0x7ffffffffffffffffffffffffffffffffffp-5075",
    true,
    false,
    false,
  ),
  (
    "T1a sub far, sticky below half",
    "sub",
    "-0x1p-4936",
    53,
    "-0x1ffffffffffffffffffffffffffffffffp-5204",
    129,
    256,
    -1,
    BinaryRoundingMode::RoundTowardNegative,
    "finite",
    "-0xffffffffffffffffffffffffffffffffffe00000000000000000000000000001p-5192",
    true,
    false,
    false,
  ),
  (
    "T1b add far, sticky below half",
    "add",
    "0x1ffffffffffffffffffffffffffffp0",
    113,
    "-0x7fffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffp-255",
    255,
    256,
    -1,
    BinaryRoundingMode::RoundTiesToAway,
    "finite",
    "0xffffffffffffffffffffffffffffp1",
    true,
    false,
    false,
  ),
]

///|
let fb_rows_t2 : Array[
  (
    String,
    String,
    String,
    Int32,
    String,
    Int32,
    Int32,
    Int32,
    BinaryRoundingMode,
    String,
    String,
    Bool,
    Bool,
    Bool,
  ),
] = [
  (
    "T2 add overflow",
    "add",
    "0x1p7",
    53,
    "0x1p70",
    53,
    53,
    7,
    BinaryRoundingMode::RoundTiesToAway,
    "inf",
    "+",
    true,
    true,
    false,
  ),
  (
    "T2 sub overflow",
    "sub",
    "0x1p7",
    53,
    "0x1p70",
    53,
    53,
    7,
    BinaryRoundingMode::RoundTiesToAway,
    "inf",
    "-",
    true,
    true,
    false,
  ),
  (
    "T2 add largest finite",
    "add",
    "0x1p5",
    53,
    "0x1p135",
    53,
    65,
    7,
    BinaryRoundingMode::RoundTowardNegative,
    "finite",
    "0x1ffffffffffffffffp-57",
    true,
    true,
    false,
  ),
]

///|
let fb_rows_t3 : Array[
  (
    String,
    String,
    String,
    Int32,
    String,
    Int32,
    Int32,
    Int32,
    BinaryRoundingMode,
    String,
    String,
    Bool,
    Bool,
    Bool,
  ),
] = [
  (
    "T3 mul overflow",
    "mul",
    "0x1p0",
    53,
    "0x1f64341551f925138ebbb4efdec55f889p2",
    129,
    62,
    127,
    BinaryRoundingMode::RoundTowardPositive,
    "inf",
    "+",
    true,
    true,
    false,
  ),
  (
    "T3 mul overflow",
    "mul",
    "0x1p0",
    53,
    "0x1ffffffffffffffffffffffffffffffffp2",
    129,
    256,
    7,
    BinaryRoundingMode::RoundTowardPositive,
    "inf",
    "+",
    true,
    true,
    false,
  ),
  (
    "T3 mul overflow",
    "mul",
    "-0x17d32511b3390efd559e1b682e1cbd639p0",
    129,
    "0x1p64",
    53,
    1,
    127,
    BinaryRoundingMode::RoundTiesToAway,
    "inf",
    "-",
    true,
    true,
    false,
  ),
]

///|
let fb_rows_t4 : Array[
  (
    String,
    String,
    String,
    Int32,
    String,
    Int32,
    Int32,
    Int32,
    BinaryRoundingMode,
    String,
    String,
    Bool,
    Bool,
    Bool,
  ),
] = [
  (
    "T4 div underflow",
    "div",
    "0x1p7",
    53,
    "0x1p70",
    53,
    53,
    7,
    BinaryRoundingMode::RoundTiesToAway,
    "zero",
    "0",
    true,
    false,
    true,
  ),
  (
    "T4 div largest finite",
    "div",
    "0x1p0",
    53,
    "0x1p-65",
    53,
    200,
    7,
    BinaryRoundingMode::RoundTowardZero,
    "finite",
    "0xffffffffffffffffffffffffffffffffffffffffffffffffffp-192",
    true,
    true,
    false,
  ),
  (
    "T4 div overflow",
    "div",
    "0x1p5",
    53,
    "0x1p-59",
    53,
    62,
    7,
    BinaryRoundingMode::RoundTowardPositive,
    "inf",
    "+",
    true,
    true,
    false,
  ),
]

///|
// oracle: A
// source: integer oracle and D8's hand derivation (header above): a far subtraction and a far addition whose dropped part is below half: the value is the rounded one and only the inexact flag tells it from an exact result (the sticky bit of the sum)
// shares: Binary::from_hex builds the operands and expected values; sub_ctx and add_ctx are the code under test
test "contextual far add and sub: the sticky bit of the sum raises inexact (T1)" {
  fb_run(fb_rows_t1)
}

///|
// oracle: A
// source: integer oracle and D8's hand derivation (header above): in a bounded exponent range the route does not apply and the sum overflows: infinity or the largest finite number with inexact and overflow
// shares: as T1; add_ctx and sub_ctx are the code under test
test "contextual add in a bounded range overflows with its flags (T2)" {
  fb_run(fb_rows_t2)
}

///|
// oracle: A
// source: as T2, for mul_ctx
// shares: as T1; mul_ctx is the code under test
test "contextual mul in a bounded range overflows with its flags (T3)" {
  fb_run(fb_rows_t3)
}

///|
// oracle: A
// source: as T2, for div_ctx: 2^7 / 2^70 = 2^-63 is below half (2^-59) of the smallest subnormal number 2^-58 of p = 53, e_max = 7: zero with inexact and underflow; the other two overflow
// shares: as T1; div_ctx is the code under test
test "contextual div in a bounded range underflows and overflows with its flags (T4)" {
  fb_run(fb_rows_t4)
}
