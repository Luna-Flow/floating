///|
// oracle: A
// source: 63^2 + 84^2 = 105^2 and 69^2 + 92^2 = 115^2.
//   At p = 2 both roots are halfway, one with an even lower
//   neighbour and the other with an even upper neighbour.
// shares: from_string decodes the operands exactly, to_string
//   includes the cohort, and the two public hypot APIs are tested.
test "decimal hypot rounds exact roots on both sides of an even neighbour" {
  let small = DecimalContext::new(precision=2).with_refinement_limit(Some(1))
  let want = { ..DecimalFlags::new(), inexact: true, }
  for
    (mode, first, second) in [
      (DecimalRound::HalfEven, "1.0", "1.2"),
      (HalfUp, "1.1", "1.2"),
      (HalfDown, "1.0", "1.1"),
      (Down, "1.0", "1.1"),
      (Ceiling, "1.1", "1.2"),
      (Floor, "1.0", "1.1"),
      (Up, "1.1", "1.2"),
      (ZeroFiveUp, "1.1", "1.1"),
    ] {
    let ctx = small.with_round(mode)
    for (a, b, s) in [("0.63", "-0.84", first), ("-0.92", "0.69", second)] {
      let x = Decimal::from_string(a).unwrap()
      let y = Decimal::from_string(b).unwrap()
      let (v, f) = x.try_hypot_ctx(y, ctx).unwrap()
      assert_eq(v.to_string(), s)
      assert_true(f == want)
      let (u, g) = y.hypot_ctx(x, ctx)
      assert_eq(u.to_string(), s)
      assert_true(g == want)
    }
  }
}

///|
// oracle: A
// source: preferred Q is min(Q(x), Q(y)). The first root is
//   0.5 exactly, the second is sqrt(2) between 1.4 and 1.45.
//   For the remaining cases, 0 < hypot(x,y) - x < y^2/(2x) is
//   strictly smaller than the distance to 1.05, 1 and 99.5
//   respectively. At e_max=1 tininess is tested below 1.
// shares: from_string and to_string, the operation under test is
//   try_hypot_ctx. No binary interval or library square root is used
//   to construct the expected result.
test "decimal hypot retains the operand digits at target boundaries" {
  let ordinary = DecimalContext::new(precision=2)
  let narrow = DecimalContext::new(precision=2, e_max=1)
  let i = { ..DecimalFlags::new(), inexact: true, }
  let exact = DecimalFlags::new()
  let tiny = { ..i, underflow: true, }
  for
    (a, b, c, s, f) in [
      ("0.3000", "0.4", ordinary, "0.50", exact),
      ("1", "1", ordinary, "1.4", i),
      ("1.049999999999999", "1E-8", ordinary, "1.0", i),
      ("1.049999999999999", "1E-80", ordinary, "1.0", i),
      ("0.9999999999999999", "1E-8", narrow, "1.0", tiny),
      ("99.49999999999999", "1E-7", narrow, "99", i),
    ] {
    let x = Decimal::from_string(a).unwrap()
    let y = Decimal::from_string(b).unwrap()
    for (u, v) in [(x, y), (y, x)] {
      let (z, g) = u.try_hypot_ctx(v, c).unwrap()
      assert_eq(z.to_string(), s)
      assert_true(g == f)
    }
  }
}

///|
// oracle: A
// source: the tiny correction is positive and below x^2 for
//   expm1, negative and smaller in magnitude than x^2 for log1p
//   and x^3 for sin. At these positive inputs even the upper bounds
//   lie below 1e-31, 1e-31 and 1e-23, the distances to the decimal
//   midpoints. Negating the sine input reverses the sign.
// shares: from_string parses the exact decimals, to_string reads
//   the answer, and the public elementary functions are under test.
test "decimal tiny corrections stay on the right side of a midpoint" {
  let ctx = DecimalContext::new(precision=2)
  let d = fn(s : String) { Decimal::from_string(s).unwrap() }
  let want = { ..DecimalFlags::new(), inexact: true, }
  for
    (pair, s) in [
      (d("1.049999999999999E-16").expm1_ctx(ctx), "1.0E-16"),
      (d("1.150000000000001E-16").log1p_ctx(ctx), "1.2E-16"),
      (d("1.150000000000001E-8").sin_ctx(ctx), "1.2E-8"),
      (d("-1.150000000000001E-8").sin_ctx(ctx), "-1.2E-8"),
    ] {
    assert_eq(pair.0.to_string(), s)
    assert_true(pair.1 == want)
  }
}

///|
// oracle: A
// source: x + iy = 2 * ((6 + 8i)/10)^1345 has norm 2. The
//   two adjusted exponents differ by four decades even though
//   the larger operand alone rounds inexactly to 2 at p = 1.
// shares: BigInt arithmetic builds the exact inputs. Decimal::make
//   assigns their common exponent. Only try_hypot_ctx is under test.
test "decimal hypot keeps a wide Pythagorean pair exact" {
  let mut a = 2N
  let mut b = 0N
  let mut c = 6N
  let mut d = 8N
  let mut n = 1345
  while n > 0 {
    if n % 2 == 1 {
      let re = a * c - b * d
      b = a * d + b * c
      a = re
    }
    n = n / 2
    let re = c * c - d * d
    d = 2N * c * d
    c = re
  }
  let x = Decimal::make(a, -1345, 1346)
  let y = Decimal::make(b, -1345, 1346)
  assert_eq(adjusted_exponent(x) - adjusted_exponent(y), 4)
  let ctx = DecimalContext::new(precision=1).with_refinement_limit(Some(1))
  for mode in [DecimalRound::HalfEven, Ceiling, Floor] {
    let (z, f) = x.try_hypot_ctx(y, ctx.with_round(mode)).unwrap()
    assert_eq(z.to_string(), "2")
    assert_true(f == DecimalFlags::new())
  }
}

///|
// oracle: A
// source: the open interval (0.99, 1) includes 0.992 and 0.999.
//   Those round differently at p = 2, so this enclosure is inconclusive.
// shares: the private one-sided test is exercised directly.
test "decimal tiny argument declines a bound spanning a rounding threshold" {
  let ctx = DecimalContext::new(precision=2)
  let x = Decimal::from_int(1)
  assert_true(decimal_tiny_argument_result(x, false, -2L, ctx) is None)
}

///|
// oracle: A
// source: each input is 1e-33 from a half-way point. At these
//   positive x, expm1(x)-x > x^2/2 and x-log1p(x) > x^2/(2+2*x).
//   Both exceed 1e-33 but are below x^2 < 2e-32.
// shares: from_string provides the exact input and to_string
//   the result. No exponential or logarithm constructs the oracle.
test "decimal correction can cross a midpoint in the input tail" {
  let ctx = DecimalContext::new(precision=2)
  let x = Decimal::from_string("1.04999999999999999E-16").unwrap()
  let y = Decimal::from_string("1.15000000000000001E-16").unwrap()
  for (z, f) in [x.expm1_ctx(ctx), y.log1p_ctx(ctx)] {
    assert_eq(z.to_string(), "1.1E-16")
    assert_true(f == { ..DecimalFlags::new(), inexact: true, })
  }
}

///|
// oracle: A
// source: 1.05^2 = 1.1025 and (-1.05)^3 = -1.157625. The
//   reciprocal of sqrt(625) is exactly 0.04. Also 1/0.08 = 12.5 and 1/(-25) = -0.04. The preferred
//   exponent floor(Q(x)/n) gives -1 for 4.00 and -2 for 8.0000.
// shares: from_string and to_string read and print exact coefficients.
//   try_rootn_ctx is the operation under test.
test "decimal rootn keeps halfway roots and exact reciprocals" {
  let small = DecimalContext::new(precision=2).with_refinement_limit(Some(1))
  let i = { ..DecimalFlags::new(), inexact: true, }
  let exact = DecimalFlags::new()
  let one = DecimalContext::new(precision=1).with_refinement_limit(Some(1))
  let wide = DecimalContext::new(precision=5)
  for
    (a, n, c, s, f) in [
      ("1.1025", 2, small, "1.0", i),
      ("-1.157625", 3, small, "-1.0", i),
      ("1.1025", 2, small.with_round(HalfUp), "1.1", i),
      ("-1.157625", 3, small.with_round(HalfUp), "-1.1", i),
      ("625", -2, one, "0.04", exact),
      ("625", -2, one.with_round(Ceiling), "0.04", exact),
      ("-15625", -3, one, "-0.04", exact),
      ("0.0064", -2, small, "12", i),
      ("0.0064", -2, small.with_round(HalfUp), "13", i),
      ("0.000400", 2, DecimalContext::new(precision=3, e_max=2), "0.020", exact),
      ("1.00", -2_147_483_647 - 1, small, "1", exact),
      ("4.00", 2, wide, "2.0", exact),
      ("8.0000", 3, wide, "2.00", exact),
    ] {
    let (v, g) = Decimal::from_string(a).unwrap().try_rootn_ctx(n, c).unwrap()
    assert_eq(v.to_string(), s)
    assert_true(g == f)
  }
}

///|
// oracle: A
// source: (1 + 1/1000)^n > 1 + n/1000 > 100 for n=2^31-1.
//   The positive degree gives a number in (1,1.001) and its
//   reciprocal is in (0.999,1). Neither equals one.
// shares: from_int constructs 100, to_string prints the result,
//   rootn_ctx is under test.
test "decimal rootn does not wrap the exponent remainder at Int max" {
  let x = Decimal::from_int(100)
  let ctx = DecimalContext::new(precision=2)
  let i = { ..DecimalFlags::new(), inexact: true, }
  for
    (mode, pos, neg) in [
      (DecimalRound::HalfEven, "1.0", "1.0"),
      (Ceiling, "1.1", "1.0"),
      (Floor, "1.0", "0.99"),
    ] {
    let c = ctx.with_round(mode)
    for (n, s) in [(2_147_483_647, pos), (-2_147_483_647, neg)] {
      let (z, f) = x.rootn_ctx(n, c)
      assert_eq(z.to_string(), s)
      assert_true(f == i)
    }
  }
}

///|
// oracle: A
// source: hypot(0,0.02) is 0.02 exactly, the min of the
//   input exponents (-3) is representable even below 0.1.
//   hypot(0,100) is outside a format whose e_max is 1.
// shares: make constructs the exact operands, to_string
//   prints the cohort. The public operation is tested.
test "decimal hypot with a zero retains an exact subnormal cohort" {
  let ctx = DecimalContext::new(precision=3, e_max=2)
  let zero = Decimal::make(0N, -3, 1)
  let x = Decimal::make(-2N, -2, 1)
  let (v, f) = zero.try_hypot_ctx(x, ctx).unwrap()
  assert_eq(v.to_string(), "0.020")
  assert_true(f == DecimalFlags::new())
  let ctx = DecimalContext::new(precision=8, e_max=1)
  let z = Decimal::make(0N, -50, 1)
  let (v, f) = Decimal::from_int(-100).try_hypot_ctx(z, ctx).unwrap()
  assert_true(v.class == FpClass::Infinity && !v.negative)
  assert_true(f == { ..DecimalFlags::new(), overflow: true, inexact: true, })
}
