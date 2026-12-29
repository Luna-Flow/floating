///|
fn endpoint_integer(c : BigInt, e : Int32, p : Int32) -> Binary {
  Binary::make(BinCoeff::parse(c.to_string()).unwrap(), e, p)
}

///|
// oracle: A
// source: H = 2^(p-1), x = 10H + 8, y = H + 3. Both results have
// spacing 8. The sum 11H + 11 is 3 above 11H + 8 and the difference
// 9H + 5 is 5 above 9H. Both input coefficients have p bits.
// shares: BigInt, BinCoeff::parse and Binary::make build exact operands
// and endpoints. Binary::identical compares their representations.
test "endpoint sums and differences bracket exact integers" {
  for p in [4, 53, 128, 129, 512] {
    let h = 1N << (p - 1)
    let x = endpoint_integer(5N * (h >> 2) + 1N, 3, p)
    let y = endpoint_integer(h + 3N, 0, p)
    for subtract in [false, true] {
      let low = if subtract { 9N * h } else { 11N * h + 8N }
      let down = x.add_endpoint(y, p, RoundTowardNegative, subtract~)
      let up = x.add_endpoint(y, p, RoundTowardPositive, subtract~)
      assert_true(down.identical(endpoint_integer(low >> 3, 3, p)))
      assert_true(up.identical(endpoint_integer((low >> 3) + 1N, 3, p)))
    }
  }
}

///|
// oracle: A
// source: B = 2^p. The product (B - 1)(B - 3) = B(B - 4) + 3
// lies strictly between adjacent p-bit multiples of B for p >= 3.
// Negating the product exchanges its lower and upper neighbors.
// shares: endpoint_integer constructs exact inputs and expected bounds.
// Binary::identical compares representations, and neg changes the sign.
test "directed endpoint products bracket dense integer products" {
  for p in [3, 53, 62, 63, 64, 127, 128, 129, 512, 2048] {
    let b = 1N << p
    let x = endpoint_integer(b - 1N, 0, p)
    let y = endpoint_integer(b - 3N, 0, p)
    let lo = endpoint_integer(b - 4N, p, p)
    let hi = endpoint_integer(b - 3N, p, p)
    assert_true(x.mul_endpoint(y, p, RoundTowardNegative).identical(lo))
    assert_true(x.mul_endpoint(y, p, RoundTowardPositive).identical(hi))
    let negative = x.neg()
    let down = negative.mul_endpoint(y, p, RoundTowardNegative)
    let up = negative.mul_endpoint(y, p, RoundTowardPositive)
    assert_true(down.identical(hi.neg()))
    assert_true(up.identical(lo.neg()))
  }
}

///|
// oracle: A
// source: With B=2^128, (B-1)*3 = 3B-3 is halfway between 3B-4 and
// 3B-2 at precision 129. The lower choice has an even retained bit.
// Reversing the sign reverses only the two directed choices. Include
// the exact product of two one-word inputs at the same wide precision.
// shares: endpoint_integer builds exact integers and identical checks
// the full value representation.
test "wide endpoints round a one-word by two-word product halfway case" {
  let p = 129
  let x = endpoint_integer((1N << 128) - 1N, 0, p)
  let three = endpoint_integer(3N, 0, p)
  let five = endpoint_integer(5N, 0, p)
  let lo = endpoint_integer((3N << 126) - 1N, 2, p)
  let hi = endpoint_integer((3N << 127) - 1N, 1, p)
  let exact = endpoint_integer(15N, 0, p)
  let modes : Array[BinaryRoundingMode] = [
    RoundTowardNegative,
    RoundTowardPositive,
    RoundTowardZero,
    RoundTiesToEven,
    RoundTiesToAway,
  ]
  for mode in modes {
    let pos = if mode == RoundTowardPositive || mode == RoundTiesToAway {
      hi
    } else {
      lo
    }
    let neg = if mode == RoundTowardNegative || mode == RoundTiesToAway {
      hi.neg()
    } else {
      lo.neg()
    }
    assert_true(x.mul_endpoint(three, p, mode).identical(pos))
    assert_true(three.mul_endpoint(x.neg(), p, mode).identical(neg))
    assert_true(three.mul_endpoint(five, p, mode).identical(exact))
  }
}

///|
// oracle: A
// source: (2^128 - 1)(2^64 - 1) = (2^129 - 2^65 - 2) * 2^63 + 1.
// Only bit zero of the discarded 63 bits is set. It must still move
// the upper endpoint to the next multiple of 2^63.
// shares: endpoint_integer constructs exact operands and bounds.
// Binary::identical checks the full value representation.
test "wide endpoint products retain a single discarded low bit" {
  let p = 129
  let x = endpoint_integer((1N << 128) - 1N, 0, p)
  let y = endpoint_integer((1N << 64) - 1N, 0, 64)
  let q = (1N << 129) - (1N << 65) - 2N
  let lo = endpoint_integer(q, 63, p)
  let hi = endpoint_integer(q + 1N, 63, p)
  assert_true(x.mul_endpoint(y, p, RoundTowardNegative).identical(lo))
  assert_true(y.mul_endpoint(x, p, RoundTowardPositive).identical(hi))
  let down = x.neg().mul_endpoint(y, p, RoundTowardNegative)
  let up = y.mul_endpoint(x.neg(), p, RoundTowardPositive)
  assert_true(down.identical(hi.neg()))
  assert_true(up.identical(lo.neg()))
}

///|
// oracle: A
// source: For B = 2^p and x = 13B/16 + 1, x^2 is
// (169B/256 + 1)B + 5B/8 + 1. Its p-bit neighbors are consecutive
// multiples of B. The discarded fraction is strictly above one half.
// shares: endpoint_integer builds fresh exact values. Binary::identical
// checks the stored sign, coefficient, exponent and precision.
test "directed squares leave the shared input and the first result intact" {
  for p in [53, 62, 63, 128, 129, 512, 2048] {
    let c = (13N << (p - 4)) + 1N
    let q = (169N << (p - 8)) + 1N
    let x = endpoint_integer(c, 0, p)
    let down = x.mul_endpoint(x, p, RoundTowardNegative)
    let up = x.mul_endpoint(x, p, RoundTowardPositive)
    assert_true(x.identical(endpoint_integer(c, 0, p)))
    assert_true(down.identical(endpoint_integer(q, p, p)))
    assert_true(up.identical(endpoint_integer(q + 1N, p, p)))
  }
}

///|
// oracle: A
// source: IEEE 754-2019 7.2 defines zero times infinity as invalid,
// with a quiet NaN result. For a finite multiplier, section 6.3 gives
// the product sign by exclusive or, including a signed zero product.
// shares: Binary constructors, is_quiet_nan, precision, neg and
// identical. The value and context interfaces are both under test.
test "endpoint multiplication distinguishes negative zero from infinity" {
  let z = Binary::negative_zero(precision=1)
  for p in [1, 62, 63, 128, 129, 512] {
    let inf = Binary::inf(precision=p)
    let one = Binary::one(precision=p)
    let neg = Binary::negative_zero(precision=p)
    let pos = Binary::zero(precision=p)
    let modes : Array[BinaryRoundingMode] = [
      RoundTowardNegative,
      RoundTowardPositive,
    ]
    for mode in modes {
      let ctx = BinaryContext::new(precision=p, rounding=mode)
      let (invalid, flags) = z.mul_ctx(inf, ctx)
      assert_true(flags.invalid_operation())
      for
        got in [
          invalid,
          z.mul_endpoint(inf, p, mode),
          inf.mul_endpoint(z, p, mode),
        ] {
        assert_true(got.is_quiet_nan())
        assert_eq(got.precision(), p)
      }
      assert_true(z.mul_endpoint(one, p, mode).identical(neg))
      assert_true(one.neg().mul_endpoint(z, p, mode).identical(pos))
      assert_true(inf.mul_endpoint(one.neg(), p, mode).identical(inf.neg()))
    }
  }
}

///|
// oracle: A
// source: The two-bit lower neighbor of 3 * 3 = 9 is 8. With e_max = 2
// even 8 overflows and downward rounding gives the largest finite 6.
// Both products are inexact. Multiplication by one is exact.
// shares: endpoint_integer constructs exact inputs and answers.
// Binary::identical and BinaryFlags accessors check the two interfaces.
test "word products retain context flags and bounded overflow" {
  let x = endpoint_integer(3N, 0, 2)
  let eight = endpoint_integer(1N, 3, 2)
  let six = endpoint_integer(3N, 1, 2)
  let ordinary = BinaryContext::new(precision=2, rounding=RoundTowardNegative)
  let narrow = BinaryContext::new(
    precision=2,
    e_max=2,
    rounding=RoundTowardNegative,
  )
  let (lo, lost) = x.mul_ctx(x, ordinary)
  assert_true(lo.identical(eight))
  assert_true(lost.inexact())
  assert_false(lost.overflow())
  let (edge, flags) = x.mul_ctx(x, narrow)
  assert_true(edge.identical(six))
  assert_true(flags.overflow())
  assert_true(flags.inexact())
  let (same, exact) = x.mul_ctx(Binary::one(precision=2), ordinary)
  assert_true(same.identical(x))
  assert_false(exact.inexact())
  assert_true(x.mul_endpoint(x, 2, RoundTowardNegative).identical(eight))
}

///|
fn endpoint_check(x : Binary, y : Binary, p : Int32) -> Unit raise {
  let modes : Array[BinaryRoundingMode] = [
    RoundTowardNegative,
    RoundTowardPositive,
    RoundTowardZero,
    RoundTiesToEven,
    RoundTiesToAway,
  ]
  for mode in modes {
    let ctx = BinaryContext::new(precision=p, rounding=mode)
    assert_true(x.mul_endpoint(y, p, mode).identical(x.mul_ctx(y, ctx).0))
    assert_true(x.div_endpoint(y, p, mode).identical(x.div_ctx(y, ctx).0))
    for subtract in [false, true] {
      let want = if subtract {
        x.sub_ctx(y, ctx).0
      } else {
        x.add_ctx(y, ctx).0
      }
      let got = x.add_endpoint(y, p, mode, subtract~)
      assert_eq(got.precision(), p)
      assert_eq(got.is_sign_minus(), want.is_sign_minus())
      assert_true(got.classify() == want.classify())
      assert_true(got.identical(want))
    }
  }
}

///|
// oracle: S
// source: add_ctx, sub_ctx, mul_ctx and div_ctx in the default range specify the
// endpoint value. Exercise ties, carry into a new binade, cancellation,
// unequal precisions, far gaps, signed zeros, range limits and NaNs.
// shares: the pair and coefficient kernels, context fallback and Binary
// representation. This checks dispatch and value-only rounding.
test "endpoint values match contextual results including signed zeros" {
  for p in [53, 62, 63, 64, 65, 127, 128, 129, 512] {
    let x = endpoint_integer((1N << p) - 1N, 1 - p, p)
    let y = Binary::make(BinCoeff::one(), -p, p)
    endpoint_check(x.neg(), y, p)
    endpoint_check(y, x, p)
    endpoint_check(x, x, p)
    endpoint_check(x, y, p - 1)
    endpoint_check(x, y, p + 1)
    endpoint_check(x, Binary::make(BinCoeff::one(), -p - 96, 24), p)
  }
  let tiny = Binary::make(BinCoeff::one(), binary_value_e_min - 52, 53)
  let huge = Binary::make(BinCoeff::one(), binary_value_e_max, 53)
  endpoint_check(tiny, tiny.neg(), 53)
  endpoint_check(tiny, huge, 53)
  endpoint_check(huge, tiny, 53)
  endpoint_check(huge, huge, 53)
  endpoint_check(Binary::negative_zero(), Binary::zero(), 53)
  endpoint_check(Binary::one(), Binary::negative_zero(), 53)
  endpoint_check(Binary::negative_zero(), Binary::one(), 53)
  endpoint_check(Binary::one(), Binary::inf(negative=true), 53)
  endpoint_check(Binary::inf(), Binary::inf(negative=true), 53)
  endpoint_check(Binary::one(), Binary::signaling_nan(negative=true), 53)
}

///|
// oracle: A
// source: B = 2^p. For p >= 3, (B - 1)/(B - 3) = 1 + 2/(B - 3)
// lies strictly between 1 + 2/B and 1 + 4/B, adjacent p-bit values.
// A negative quotient exchanges the two directed choices. Dividing a
// shared operand by itself must give one without changing earlier results.
// shares: endpoint_integer constructs exact values and identical checks
// their full representations. Negation supplies the signed operands.
test "directed quotients bracket dense ratios without mutating the operands" {
  for p in [3, 53, 60, 61, 64, 65, 127, 128, 129, 512, 2048] {
    let b = 1N << p
    let x = endpoint_integer(b - 1N, 0, p)
    let y = endpoint_integer(b - 3N, 0, p)
    let lo = endpoint_integer((b >> 1) + 1N, 1 - p, p)
    let hi = endpoint_integer((b >> 1) + 2N, 1 - p, p)
    let down = x.div_endpoint(y, p, RoundTowardNegative)
    let up = x.div_endpoint(y, p, RoundTowardPositive)
    let neg = y.neg()
    let neg_down = x.div_endpoint(neg, p, RoundTowardNegative)
    let neg_up = x.div_endpoint(neg, p, RoundTowardPositive)
    let same = x.div_endpoint(x, p, RoundTowardPositive)
    assert_true(x.identical(endpoint_integer(b - 1N, 0, p)))
    assert_true(y.identical(endpoint_integer(b - 3N, 0, p)))
    assert_true(down.identical(lo))
    assert_true(up.identical(hi))
    assert_true(neg_down.identical(hi.neg()))
    assert_true(neg_up.identical(lo.neg()))
    assert_true(same.identical(Binary::one(precision=p)))
  }
}

///|
// oracle: A
// source: with D = 2^255 + 2^193 - 1 the first two ratios are
// 1 - 2/D and 1 - 2^-98 - 1/(D*2^98), less than half a step below
// high. With d = 2^128 - 1 the third is 1 - 2^-127 - 2^-127/d.
// The fourth is 1 - 2^-130 - 2^-130/d, just below the midpoint below 1.
// Finally, t = 2^128 - 5 and u = (11t - 1)/20 give 2^130 u = (4u+11)t - 1.
// Thus u/t is just below the midpoint between (2u+5) and (2u+6) units.
// All are inexact. Below one the step at precision p is 2^-p.
// shares: endpoint_integer constructs the inputs and neighbours, Binary::neg
// supplies signs, binary_inexact_flags constructs the flag mask. identical
// and assert_identical_with_flags compare results.
test "short division brackets values near grid points and midpoints" {
  let wide = (1N << 255) + (1N << 193) - 1N
  let d = (1N << 128) - 1N
  let t = d - 4N
  let u = (11N * t - 1N) / 20N
  let flags = binary_inexact_flags(false)
  for
    (divisor, a, e, input_p, p, units, nearer_high) in [
      (wide, wide - 2N, 0, 256, 158, 1N << 158, true),
      (
        wide,
        wide - ((wide + 1N) >> 98),
        0,
        256,
        256,
        (1N << 256) - (1N << 158),
        true,
      ),
      (d, d - 2N, 0, 129, 129, (1N << 129) - 4N, true),
      (d, 4N * d - 1N, -2, 130, 129, 1N << 129, false),
      (t, u, 0, 129, 129, 2N * u + 6N, false),
    ] {
    let x = endpoint_integer(a, e, input_p)
    let y = endpoint_integer(divisor, 0, input_p)
    let high = endpoint_integer(units, -p, p)
    let low = endpoint_integer(units - 1N, -p, p)
    let nearest = if nearer_high { high } else { low }
    if p == input_p {
      assert_identical(x.div(y), nearest)
      assert_identical(x.neg().div(y), nearest.neg())
    }
    for
      (mode, pos, magnitude) in [
        (BinaryRoundingMode::RoundTiesToEven, nearest, nearest),
        (RoundTiesToAway, nearest, nearest),
        (RoundTowardZero, low, low),
        (RoundTowardPositive, high, low),
        (RoundTowardNegative, low, high),
      ] {
      let context = BinaryContext::new(precision=p, rounding=mode)
      let neg = magnitude.neg()
      assert_identical_with_flags(x.div_ctx(y, context), (pos, flags))
      assert_identical_with_flags(x.neg().div_ctx(y, context), (neg, flags))
      assert_true(x.div_endpoint(y, p, mode).identical(pos))
      assert_true(x.neg().div_endpoint(y, p, mode).identical(neg))
    }
  }
}

///|
// oracle: A
// source: (2^255 + 1) - 2^255 = 1 exactly. The sum 2^256 + 1
// is between 2^256 and 2^256 + 2^128 at 129 bits. At 300 bits
// both answers are exact and must carry the requested precision.
// shares: endpoint_integer builds exact inputs and answers.
// Binary::identical checks the value and precision together.
test "endpoint addition checks the actual widths at the requested precision" {
  let x = endpoint_integer((1N << 255) + 1N, 0, 256)
  let y = endpoint_integer(1N, 255, 256)
  for mode in [BinaryRoundingMode::RoundTowardNegative, RoundTowardPositive] {
    for p in [129, 300] {
      let diff = x.add_endpoint(y, p, mode, subtract=true)
      assert_true(diff.identical(endpoint_integer(1N, 0, p)))
    }
    let wide = x.add_endpoint(y, 300, mode, subtract=false)
    assert_true(wide.identical(endpoint_integer((1N << 256) + 1N, 0, 300)))
  }
  let lo = x.add_endpoint(y, 129, RoundTowardNegative, subtract=false)
  let hi = x.add_endpoint(y, 129, RoundTowardPositive, subtract=false)
  assert_true(lo.identical(endpoint_integer(1N, 256, 129)))
  assert_true(hi.identical(endpoint_integer((1N << 128) + 1N, 128, 129)))
}
