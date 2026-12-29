///|
/// The six original fields of the public debug representation.
#derive(Debug)
priv struct GdaDebugFields {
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
      assert_eq(value.is_signed(), negative)
      assert_eq(value.is_finite(), class == FpClass::Finite)
      assert_eq(value.is_infinite(), class == FpClass::Infinity)
      assert_eq(value.is_nan(), class == FpClass::NaN)
      assert_eq(value.is_qnan(), class == FpClass::NaN && !signaling)
      assert_eq(value.is_snan(), signaling)
      assert_eq(value.coefficient(), coefficient)
      assert_eq(value.exponent10(), exponent)
      assert_eq(value.precision(), 40)
      let fields : GdaDebugFields = {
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
        let b = a.copy_negate()
        for c in [a, b] {
          assert_true(c.is_finite() && !c.is_nan() && !c.is_infinite())
          assert_eq(c.precision(), p)
          assert_eq(c.exponent10(), e)
          assert_eq(c.coefficient(), 7N)
        }
        assert_eq(a.is_signed(), negative)
        assert_eq(b.is_signed(), !negative)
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
      let infinity = Decimal::inf_with_sign(
        if negative {
          Sign::Negative
        } else {
          Sign::Positive
        },
        precision=p,
      )
      assert_true(infinity.is_infinite() && !infinity.is_nan())
      assert_eq(infinity.precision(), p)
      assert_eq(infinity.exponent10(), 0)
      assert_eq(infinity.coefficient(), 0N)
      assert_eq(infinity.is_signed(), negative)
      for signaling in [false, true] {
        let nan = make_special_repr(
          FpClass::NaN,
          negative,
          DecCoeff::Small(0UL),
          p,
          signaling,
        )
        assert_true(nan.is_nan() && !nan.is_infinite())
        assert_eq(nan.is_snan(), signaling)
        assert_eq(nan.is_qnan(), !signaling)
        assert_eq(nan.is_signed(), negative)
        assert_eq(nan.nan_payload(), 0N)
        assert_eq(nan.exponent10(), 0)
        assert_eq(nan.precision(), p)
        assert_eq(nan.copy_negate().is_signed(), !negative)
        assert_eq(nan.with_stored_precision(34).is_snan(), signaling)
      }
    }
  }
}
