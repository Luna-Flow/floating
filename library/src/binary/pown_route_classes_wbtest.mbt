// One test per class of the partition table in
// .tmp/plan-0.12/route-review/graph/binary-pown.md (binary `pown` / `pow_nat`),
// each reaching the class through the public `pown_ctx` and, for positive
// exponents, through `PowNatChecked::pow_nat_checked`.

///|
fn prc_base(negative : Bool, coefficient : UInt64, exponent2 : Int32) -> Binary {
  finite_from_parts(negative, Coeff::from_uint64(coefficient), exponent2, 200)
}

///|
/// The reference: the exact power by repeated multiplication at a precision
/// that holds every bit of it, rounded once (`apply_ctx`, or one division for a
/// negative exponent). Another algorithm than every route under test; it shares
/// `mul_ctx`, `div_ctx` and `apply_ctx`.
fn prc_reference(
  x : Binary,
  n : Int32,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  let m = binary_exponent_magnitude(n).reinterpret_as_int()
  let exact_context = BinaryContext::new(precision=x.coefficient_bits() * m + 2)
  let mut acc = x.apply_ctx(exact_context).0
  for _ in 1..<m {
    acc = acc.mul_ctx(x, exact_context).0
  }
  if n > 0 {
    acc.apply_ctx(context)
  } else {
    Binary::one_raw(precision=context.precision).div_ctx(acc, context)
  }
}

///|
fn prc_is_inf(v : Binary, negative : Bool) -> Bool {
  v.is_infinite() && v.is_sign_minus() == negative
}

///|
fn prc_same(a : (Binary, BinaryFlags), b : (Binary, BinaryFlags)) -> Bool {
  a.0.identical(b.0) && a.1 == b.1
}

///|
fn prc_modes() -> Array[BinaryRoundingMode] {
  [
    BinaryRoundingMode::RoundTiesToEven,
    RoundTiesToAway,
    RoundTowardZero,
    RoundTowardPositive,
    RoundTowardNegative,
  ]
}

///|
/// Both entries on one input against the reference.
fn prc_check_reference(
  x : Binary,
  n : Int32,
  context : BinaryContext,
) -> Unit raise {
  let expected = prc_reference(x, n, context)
  assert_true(prc_same(x.pown_ctx(n, context), expected))
  if n > 0 {
    assert_true(
      prc_same(x.pow_nat_ctx(n.reinterpret_as_uint(), context), expected),
    )
  }
}

///|
// oracle: A
// source: IEEE 754-2019 9.2.1 as quoted in the source comment of binary_pow_ctx: pown(x, 0) is 1 unless x is a signaling NaN, which is invalid (7.2 a); values written by hand
// shares: Binary::identical, the flag accessors
test "pown class C0: zero exponent" {
  let c = BinaryContext::new(precision=24)
  for
    x in [
      prc_base(false, 3UL, 0),
      prc_base(true, 3UL, 0),
      Binary::inf(),
      Binary::negative_zero(),
      Binary::quiet_nan(),
    ] {
    let (v, f) = x.pown_ctx(0, c)
    assert_true(v.identical(Binary::one_raw(precision=24)))
    assert_true(f == BinaryFlags::new())
    let (v2, f2) = x.pow_nat_ctx(0U, c)
    assert_true(v2.identical(v) && f2 == f)
  }
  let (v, f) = Binary::signaling_nan().pown_ctx(0, c)
  assert_true(v.is_nan() && f.invalid_operation())
}

///|
// oracle: A
// source: IEEE 754-2019 9.2.1 and 7.2: a quiet NaN stays quiet without flags, a signaling NaN is an invalid operation; written by hand
// shares: the flag accessors
test "pown class C1: NaN" {
  let c = BinaryContext::new(precision=24)
  for n in [1, 2, 3, -1, -3] {
    let (v, f) = Binary::quiet_nan().pown_ctx(n, c)
    assert_true(v.is_nan() && f == BinaryFlags::new())
    let (v2, f2) = Binary::signaling_nan().pown_ctx(n, c)
    assert_true(v2.is_nan() && v2.is_quiet_nan() && f2.invalid_operation())
  }
  let (v, f) = Binary::signaling_nan().pow_nat_ctx(3U, c)
  assert_true(v.is_nan() && f.invalid_operation())
}

///|
// oracle: A
// source: IEEE 754-2019 9.2.1 pown on infinities: inf^n = inf and inf^-n = +0 with the sign of x for odd n; exact, no flags; values written by hand
// shares: Binary::is_sign_minus, is_negative_zero
test "pown class C2: infinity" {
  let c = BinaryContext::new(precision=24)
  let pinf = Binary::inf()
  let minf = Binary::inf(negative=true)
  assert_true(prc_is_inf(minf.pown_ctx(3, c).0, true))
  assert_true(prc_is_inf(minf.pown_ctx(4, c).0, false))
  assert_true(prc_is_inf(pinf.pown_ctx(3, c).0, false))
  assert_true(minf.pown_ctx(-3, c).0.is_negative_zero())
  assert_true(
    minf.pown_ctx(-4, c).0.is_zero() &&
    !minf.pown_ctx(-4, c).0.is_negative_zero(),
  )
  assert_true(pinf.pown_ctx(-3, c).0.is_zero())
  assert_true(minf.pown_ctx(-3, c).1 == BinaryFlags::new())
  assert_true(prc_is_inf(minf.pow_nat_ctx(3U, c).0, true))
  assert_true(prc_is_inf(minf.pow_nat_ctx(2U, c).0, false))
}

///|
// oracle: A
// source: IEEE 754-2019 9.2.1 and 7.3: 0^-n is a divideByZero infinity with the sign of x for odd n; 0^n is a zero with that sign; values written by hand
// shares: the flag accessors
test "pown class C3: zero" {
  let c = BinaryContext::new(precision=24)
  let pz = Binary::zero()
  let nz = Binary::negative_zero()
  let (v, f) = nz.pown_ctx(-3, c)
  assert_true(prc_is_inf(v, true) && f.division_by_zero())
  let (v, f) = nz.pown_ctx(-2, c)
  assert_true(prc_is_inf(v, false) && f.division_by_zero())
  let (v, f) = pz.pown_ctx(-1, c)
  assert_true(prc_is_inf(v, false) && f.division_by_zero())
  assert_true(nz.pown_ctx(3, c).0.is_negative_zero())
  assert_true(
    !nz.pown_ctx(2, c).0.is_negative_zero() && nz.pown_ctx(2, c).0.is_zero(),
  )
  assert_true(nz.pown_ctx(3, c).1 == BinaryFlags::new())
  assert_true(nz.pow_nat_ctx(3U, c).0.is_negative_zero())
  assert_true(pz.pow_nat_ctx(5U, c).0.is_zero())
}

///|
// oracle: B
// source: prc_reference: the exact power by repeated multiplication, rounded once; a different algorithm from the routes (apply_ctx, mul_ctx, exact power, Ziv)
// shares: mul_ctx, apply_ctx, div_ctx
// primitives: the rounding functions (level A through round_rows_wbtest.mbt, arith_rows_wbtest.mbt)
test "pown classes C4 and C5: exponent 1 and 2, power of two and not" {
  for neg in [false, true] {
    for coefficient in [1UL, 3UL, 9007199254740991UL] {
      for e in [0, -60, 40] {
        for p in [2, 24, 53] {
          for mode in prc_modes() {
            let c = BinaryContext::new(precision=p, rounding=mode)
            let x = prc_base(neg, coefficient, e)
            prc_check_reference(x, 1, c)
            prc_check_reference(x, 2, c)
          }
        }
      }
    }
  }
}

///|
// oracle: A
// source: powers of two are exact: (2^e)^n = 2^(e n), so the rounded result is the exact value or its overflow / tiny image in the context (IEEE 754-2019 7.4, 7.5); values and flags written by hand for e_max = 127, p = 24
// shares: the flag accessors
test "pown class C6: power of two, edges of the range" {
  let rne = BinaryContext::new(precision=24, e_max=127)
  let rtz = BinaryContext::new(
    precision=24,
    e_max=127,
    rounding=RoundTowardZero,
  )
  // 2^40 ^ 4 = 2^160 > 2^127: overflow
  let big = prc_base(false, 1UL, 40)
  let (v, f) = big.pown_ctx(4, rne)
  assert_true(v.is_infinite() && f.overflow() && f.inexact())
  let (v, f) = big.pown_ctx(4, rtz)
  assert_true(v.is_finite() && f.overflow() && f.inexact())
  // 2^-40 ^ 4 = 2^-160: tiny, underflow and inexact; zero to nearest
  let small = prc_base(false, 1UL, -40)
  let (v, f) = small.pown_ctx(4, rne)
  assert_true(v.is_zero() && f.underflow() && f.inexact())
  // reciprocal: (2^40)^-4 is tiny, (2^-40)^-4 overflows
  assert_true(big.pown_ctx(-4, rne).0.is_zero())
  assert_true(small.pown_ctx(-4, rne).0.is_infinite())
  // negative base, odd exponent: the sign survives
  let neg = prc_base(true, 1UL, 3)
  let (v, f) = neg.pown_ctx(5, rne)
  assert_true(v.is_sign_minus() && f == BinaryFlags::new())
  let (v, _) = neg.pown_ctx(-5, rne)
  assert_true(v.is_sign_minus())
  // the same through pow_nat for positive exponents
  assert_true(big.pow_nat_ctx(4U, rne).0.is_infinite())
  assert_true(neg.pow_nat_ctx(5U, rne).0.is_sign_minus())
}

///|
// oracle: B
// source: prc_reference on powers of two with exponents that reach saturation of the Int32 exponent product at default e_max, and the exact-size and Int64 branches
// shares: mul_ctx, apply_ctx, div_ctx
// primitives: binary_round_dyadic and binary_round_rational (level A through round_rows_wbtest.mbt and arith_rows_wbtest.mbt)
test "pown class C6: power of two against the reference" {
  for neg in [false, true] {
    for e in [0, -7, 5, 1000000, -1000000] {
      for n in [3, 7, 17, 40, -3, -7, -17, -40] {
        for mode in prc_modes() {
          let c = BinaryContext::new(precision=24, rounding=mode)
          prc_check_reference(prc_base(neg, 1UL, e), n, c)
        }
      }
    }
  }
  // large exponents: exact, no reference needed; result rounds to the range edge
  let x = prc_base(false, 1UL, 400000000)
  let c = BinaryContext::new(precision=53)
  assert_true(x.pown_ctx(2147483647, c).0.is_infinite())
  assert_true(x.pown_ctx(-2147483648, c).0.is_zero())
  assert_true(x.pow_nat_ctx(4294967295U, c).0.is_infinite())
}

///|
// oracle: B
// source: prc_reference: the exact power rounded once; bases whose size puts the power under the 2048-bit exact-size route
// shares: mul_ctx, apply_ctx, div_ctx
// primitives: binary_round_dyadic and binary_round_rational (level A through round_rows_wbtest.mbt and arith_rows_wbtest.mbt)
test "pown class C7: exact-size route" {
  for neg in [false, true] {
    for coefficient in [3UL, 5UL, 255UL, 9007199254740991UL] {
      for n in [3, 5, 16, 17, 38, 39] {
        for p in [1, 24, 53, 113] {
          for mode in prc_modes() {
            let c = BinaryContext::new(precision=p, rounding=mode)
            prc_check_reference(prc_base(neg, coefficient, -5), n, c)
          }
        }
      }
    }
  }
}

///|
// oracle: A
// source: values certainly outside the range of the context: 3^100 > 2^158 > 2^127 overflows, 3^-100 < 2^-127 is tiny (IEEE 754-2019 7.4, 7.5); flags written by hand; e_max = 127
// shares: the flag accessors
test "pown class C8: certainly out of range" {
  let rne = BinaryContext::new(precision=24, e_max=127)
  let rtz = BinaryContext::new(
    precision=24,
    e_max=127,
    rounding=RoundTowardZero,
  )
  let rtp = BinaryContext::new(
    precision=24,
    e_max=127,
    rounding=RoundTowardPositive,
  )
  let x = prc_base(false, 3UL, 0)
  let (v, f) = x.pown_ctx(100, rne)
  assert_true(v.is_infinite() && f.overflow() && f.inexact())
  let (v, f) = x.pown_ctx(100, rtz)
  assert_true(v.is_finite() && !v.is_infinite() && f.overflow())
  let (v, f) = x.pown_ctx(-100, rne)
  assert_true(v.is_zero() && f.underflow() && f.inexact())
  let (v, f) = x.pown_ctx(-100, rtp)
  assert_true(!v.is_zero() && f.underflow())
  let nx = prc_base(true, 3UL, 0)
  assert_true(
    nx.pown_ctx(101, rne).0.is_sign_minus() &&
    nx.pown_ctx(101, rne).0.is_infinite(),
  )
  assert_true(
    nx.pown_ctx(100, rne).0.is_infinite() &&
    !nx.pown_ctx(100, rne).0.is_sign_minus(),
  )
  assert_true(x.pow_nat_ctx(100U, rne).0.is_infinite())
  // a wide exponent at the default range
  let y = prc_base(false, 255UL, 1000000)
  assert_true(
    y.pown_ctx(5000, BinaryContext::new(precision=53)).0.is_infinite(),
  )
  assert_true(y.pown_ctx(-5000, BinaryContext::new(precision=53)).0.is_zero())
}

///|
// oracle: B
// source: prc_reference: the exact power rounded once; precision 5000 makes the exact power fit (the exact-small route), exponents above the 2048-bit exact-size route
// shares: mul_ctx, apply_ctx
// primitives: binary_round_dyadic and binary_round_rational (level A through round_rows_wbtest.mbt and arith_rows_wbtest.mbt)
test "pown class C9: exact and small" {
  let c = BinaryContext::new(precision=5000)
  prc_check_reference(prc_base(false, 3UL, 0), 1500, c)
  prc_check_reference(prc_base(true, 3UL, -7), 1501, c)
  let wide = finite_from_parts(
    false,
    Coeff::one().shift_left(100).add(Coeff::one()),
    0,
    3100,
  )
  prc_check_reference(wide, 40, c)
  let (_, f) = prc_base(false, 3UL, 0).pown_ctx(1500, c)
  assert_false(f.inexact())
}

///|
// oracle: B
// source: prc_reference: the exact power rounded once, on bases and exponents whose power is inexact (the Ziv loop), positive and negative exponents
// shares: mul_ctx, apply_ctx, div_ctx
// primitives: binary_round_dyadic and binary_round_rational (level A through round_rows_wbtest.mbt and arith_rows_wbtest.mbt)
test "pown class C10: inexact in range" {
  for neg in [false, true] {
    for coefficient in [3UL, 255UL, 9007199254740991UL] {
      for n in [3, 7, 16, 17, 40, 63, -1, -2, -3, -7, -16, -17, -40, -63] {
        for p in [2, 24, 53, 113] {
          for mode in prc_modes() {
            let c = BinaryContext::new(precision=p, rounding=mode)
            prc_check_reference(prc_base(neg, coefficient, -3), n, c)
          }
        }
      }
    }
  }
}

///|
// oracle: B
// source: prc_reference: (2^100 + 1)^21 has 2101 bits and is odd, so at precision 2100 it is an exact midpoint; the Ziv loop cannot decide it and the exact fallback rounds it once
// shares: mul_ctx, apply_ctx
// primitives: binary_round_dyadic and binary_round_rational (level A through round_rows_wbtest.mbt and arith_rows_wbtest.mbt)
test "pown class C11: exact tie falls back to the exact power" {
  let wide = finite_from_parts(
    false,
    Coeff::one().shift_left(100).add(Coeff::one()),
    0,
    3100,
  )
  for
    mode in [
      BinaryRoundingMode::RoundTiesToEven,
      RoundTowardZero,
      RoundTowardPositive,
    ] {
    let c = BinaryContext::new(precision=2100, rounding=mode)
    prc_check_reference(wide, 21, c)
  }
}

///|
// oracle: A
// source: 3^(2^31 - 1) has about 3.4e9 bits, far above 2^(2^30), and 3^-(2^31) is far below the smallest value: overflow and tiny results by magnitude alone (IEEE 754-2019 7.4, 7.5); without the range check the Ziv loop would square a number of a billion bits
// shares: the flag accessors
test "pown class C8: huge exponents are decided by the range check" {
  let c = BinaryContext::new(precision=53)
  let x = prc_base(false, 3UL, 0)
  let (v, f) = x.pown_ctx(2147483647, c)
  assert_true(v.is_infinite() && f.overflow() && f.inexact())
  let (v, f) = x.pown_ctx(-2147483648, c)
  assert_true(v.is_zero() && f.underflow() && f.inexact())
  let (v, _) = x.pow_nat_ctx(4294967295U, c)
  assert_true(v.is_infinite())
}
