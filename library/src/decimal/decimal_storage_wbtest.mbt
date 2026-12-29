///|
/// The six original fields of the public debug representation.
#derive(Debug)
priv struct DecimalDebugFields {
  class : FpClass
  negative : Bool
  coefficient : DecCoeff
  exponent10 : Int32
  precision_ : Int32
  signaling_nan : Bool
}

///|
// oracle: A
// source: explicit sign, class, payload, exponent and precision of
//   the literals below and the original six-field debug layout.
// shares: dec_coeff_from_bigint_repr for displaying the expected
//   coefficient only. All expected numeric fields are literal.
test "private decimal classes preserve all public fields and debug output" {
  let rows : Array[(String, FpClass, BigInt, Int32, Bool)] = [
    ("0.00", Finite, 0N, -2, false),
    ("1.20", Finite, 120N, -2, false),
    ("Infinity", Infinity, 0N, 0, false),
    ("NaN", NaN, 0N, 0, false),
    ("sNaN", NaN, 0N, 0, true),
    ("NaN7", NaN, 7N, 0, false),
    ("sNaN7", NaN, 7N, 0, true),
    ("sNaN1000000000000000000", NaN, 1000000000000000000N, 0, true),
    (
      "NaN1000000000000000000000000000000000000",
      NaN,
      1000000000000000000000000000000000000N,
      0,
      false,
    ),
  ]
  for (literal, class, coefficient, exponent, signaling) in rows {
    for negative in [false, true] {
      let text = (if negative { "-" } else { "" }) + literal
      let value = Decimal::from_string(text, precision=40).unwrap()
      assert_true(value.classify() == class)
      assert_eq(value.is_sign_minus(), negative)
      assert_eq(value.is_finite(), class == FpClass::Finite)
      assert_eq(value.is_infinite(), class == FpClass::Infinity)
      assert_eq(value.is_nan(), class == FpClass::NaN)
      assert_eq(value.is_quiet_nan(), class == FpClass::NaN && !signaling)
      assert_eq(value.is_signaling_nan(), signaling)
      assert_eq(value.coefficient(), coefficient)
      assert_eq(value.exponent10(), exponent)
      assert_eq(value.precision(), 40)
      let fields : DecimalDebugFields = {
        class,
        negative,
        coefficient: dec_coeff_from_bigint_repr(coefficient),
        exponent10: exponent,
        precision_: 40,
        signaling_nan: signaling,
      }
      assert_eq(
        @debug.Debug::to_repr(value).to_string(),
        @debug.Debug::to_repr(fields).to_string(),
      )
    }
  }
}

///|
// oracle: A
// source: every positive Int32 precision, including internal working
//   values above the public maximum, is distinct from the special tag.
//   Both Int32 exponent endpoints survive construction and copying.
// shares: only constructors and accessors under test.
test "finite storage retains the entire temporary precision and exponent ranges" {
  for p in [1, 34, 999999999, 1073741824, 2147483647] {
    for e in [-2147483648, -2147483645, -1, 0, 1, 2147483646, 2147483647] {
      for negative in [false, true] {
        let a = finite_with_exponent_repr(negative, DecCoeff::Small(7UL), e, p)
        let b = a.neg()
        for c in [a, b] {
          assert_true(c.is_finite() && !c.is_nan() && !c.is_infinite())
          assert_eq(c.precision(), p)
          assert_eq(c.exponent10(), e)
          assert_eq(c.coefficient(), 7N)
        }
        assert_eq(a.is_sign_minus(), negative)
        assert_eq(b.is_sign_minus(), !negative)
      }
    }
  }
}

///|
// oracle: A
// source: the original six fields of a signed infinity and a diagnostic
//   NaN have a zero exponent. A zero diagnostic remains distinct from
//   infinity for both kinds of NaN, independently of the precision.
// shares: only the private constructors and accessors under test.
test "temporary special values keep full precision and distinguish zero diagnostics" {
  for p in [1, 999999999, 1073741824, 2147483647] {
    for negative in [false, true] {
      let infinity = make_special_repr(
        FpClass::Infinity,
        negative,
        DecCoeff::Small(0UL),
        p,
        false,
      )
      assert_true(infinity.is_infinite() && !infinity.is_nan())
      assert_eq(infinity.precision(), p)
      assert_eq(infinity.exponent10(), 0)
      assert_eq(infinity.coefficient(), 0N)
      assert_eq(infinity.is_sign_minus(), negative)
      for signaling in [false, true] {
        let nan = make_special_repr(
          FpClass::NaN,
          negative,
          DecCoeff::Small(0UL),
          p,
          signaling,
        )
        assert_true(nan.is_nan() && !nan.is_infinite())
        assert_eq(nan.is_signaling_nan(), signaling)
        assert_eq(nan.is_quiet_nan(), !signaling)
        assert_eq(nan.is_sign_minus(), negative)
        assert_eq(nan.nan_payload(), 0N)
        assert_eq(nan.exponent10(), 0)
        assert_eq(nan.precision(), p)
        assert_eq(nan.neg().is_sign_minus(), !negative)
        assert_eq(nan.with_stored_precision(34).is_signaling_nan(), signaling)
      }
    }
  }
}

///|
// oracle: A
// source: With U = 10^36, 18U - (8U+5) = 10U-5 has 37 digits.
// (92U-10) + (8U+5) = 100U-5 is halfway to the next decade.
// Its even neighbor is 10^38, above the largest adjusted exponent 37.
// shares: make constructs exact inputs. Inspect the returned fields
// and all flags directly.
test "decimal values keep the sign and preferred exponent across a width change" {
  let unit = 1000000000000000000000000000000000000N
  let ctx = DecimalContext::new(precision=37, e_max=37)
  let low = Decimal::make(8N * unit + 5N, 0, 37)
  let high = Decimal::make(18N * unit / 10N, 1, 37)
  let large = Decimal::make(92N * unit / 10N - 1N, 1, 37)
  for negative in [false, true] {
    let a = if negative { high.neg() } else { high }
    let b = if negative { low.neg() } else { low }
    let c = if negative { large.neg() } else { large }
    let (difference, exact) = a.sub_ctx(b, ctx)
    assert_eq(difference.is_sign_minus(), negative)
    assert_eq(difference.exponent10(), 0)
    assert_eq(difference.precision(), 37)
    assert_eq(difference.coefficient(), 10N * unit - 5N)
    assert_true(exact == DecimalFlags::new())
    let (sum, flags) = b.add_ctx(c, ctx)
    assert_eq(sum.is_sign_minus(), negative)
    assert_true(sum.is_infinite())
    assert_eq(sum.precision(), 37)
    assert_true(
      flags == { ..DecimalFlags::new(), inexact: true, overflow: true, },
    )
  }
}

///|
// oracle: A
// source: 5*10^9 times (2*10^10 + delta) is 10^20 + delta*5*10^9.
// At precision ten the lower neighbor is a tie rounded up to even.
// All three results have the same cohort and only the middle is exact.
// shares: make supplies the inputs with their original precisions.
test "compact products retain status on both sides of an exact decade" {
  let ctx = DecimalContext::new(precision=10)
  let x = Decimal::make(-5000000000N, 0, 10)
  for delta in [-1N, 0N, 1N] {
    let y = Decimal::make(20000000000N + delta, 0, 11)
    let (product, flags) = x.mul_ctx(y, ctx)
    assert_true(product.is_sign_minus())
    assert_eq(product.precision(), 10)
    assert_eq(product.coefficient(), 1000000000N)
    assert_eq(product.exponent10(), 11)
    assert_true(flags == { ..DecimalFlags::new(), inexact: delta != 0N, })
    assert_true(x.copy().identical(x))
    assert_eq(y.precision(), 11)
  }
}
