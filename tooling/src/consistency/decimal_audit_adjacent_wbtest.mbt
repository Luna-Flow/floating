///|
// oracle: A
// source: By hand from the adjacent-value definitions (IEEE 754-2019
//   5.3.1 and GDA 1.70, pages 34-35). With p = 3, Emin = -1, Emax = 2,
//   the positive finite values run from 10^-3 to 999. Beyond 999 the
//   neighbors are 999 and infinity, with signs reversed below -999.
//   A numeric next-plus or next-minus never signals.
// shares: Decimal::from_string for inputs and to_string for observations in each package
test "decimal neighbors of out-of-range operands stay in the destination format" {
  let ieee = @decimal.DecimalContext::new(precision=3, e_max=2)
  let gda = @decimal_gda.GdaContext::new(precision=3, e_min=-1, e_max=2)
  for
    row in [
      ("2E+3", "999", "inf"),
      ("-2E+3", "-inf", "-999"),
      ("9E+2147483646", "999", "inf"),
      ("-9E+2147483646", "-inf", "-999"),
      ("999.1", "999", "inf"),
      ("-999.1", "-inf", "-999"),
      ("0E-99", "-0.001", "0.001"),
      ("-0E-99", "-0.001", "0.001"),
      ("0E-3", "-0.001", "0.001"),
    ] {
    let (text, below, above) = row
    let x = @decimal.Decimal::from_string(text).unwrap()
    let y = @decimal_gda.Decimal::from_string(text).unwrap()
    let minus = @decimal_gda.next_minus(y, gda)
    let plus = @decimal_gda.next_plus(y, gda)
    assert_eq(minus.value().to_string(), below)
    assert_eq(plus.value().to_string(), above)
    assert_true(minus.raised() == @decimal_gda.GdaFlags::new())
    assert_true(plus.raised() == @decimal_gda.GdaFlags::new())
    let (down, down_flags) = x.next_down_ctx(ieee)
    let (up, up_flags) = x.next_up_ctx(ieee)
    assert_eq(down.to_string(), below)
    assert_eq(up.to_string(), above)
    assert_true(down_flags == @decimal.DecimalFlags::new())
    assert_true(up_flags == @decimal.DecimalFlags::new())
    if !y.is_zero() {
      let toward = @decimal_gda.next_toward(
        y,
        @decimal_gda.Decimal::zero(),
        gda,
      )
      assert_eq(
        toward.value().to_string(),
        if text.has_prefix("-") {
          above
        } else {
          below
        },
      )
      assert_true(toward.raised() == @decimal_gda.GdaFlags::new())
    }
  }
}

///|
// oracle: A
// source: At precision 3, the representable numbers around 1 are
//   0.999, 1.00 and 1.01. Around 2 the spacing is 0.01 on either side.
//   Negation exchanges the two directions. Trailing zeros do not alter
//   either spacing, and the last nonzero digit in 1.000...1 places the
//   operand strictly between 1.00 and 1.01.
// shares: Decimal::from_string reads the operands, to_string prints the results
test "decimal neighbor spacing at powers of ten is independent of trailing zeros" {
  let ieee = @decimal.DecimalContext::new(precision=3, e_max=9)
  let gda = @decimal_gda.GdaContext::new(precision=3, e_min=-8, e_max=9)
  for shift in [0, 3, 8, 9, 17, 18, 19, 5000] {
    let zeros = "0".repeat(shift)
    let one = if shift == 0 { "1" } else { "1." + zeros }
    for
      (text, expected) in [
        (one, "0.999"),
        ("2." + zeros + "0", "1.99"),
        ("1.00" + zeros + "1", "1.00"),
      ] {
      let precision = shift + 4
      let x = @decimal.Decimal::from_string(text, precision~).unwrap()
      let y = @decimal_gda.Decimal::from_string(text, precision~).unwrap()
      assert_eq(x.next_down_ctx(ieee).0.to_string(), expected)
      assert_eq(x.neg().next_up_ctx(ieee).0.to_string(), "-" + expected)
      assert_eq(@decimal_gda.next_minus(y, gda).value().to_string(), expected)
      assert_eq(
        @decimal_gda.next_plus(y.neg(), gda).value().to_string(),
        "-" + expected,
      )
    }
  }
}

///|
// oracle: A
// source: Exact integer arithmetic. For p digits and Emax = p - 1,
//   the maximum finite number is (10^p - 1) * 10^0. The coefficient is
//   p nines, also where p spans many base-10^9 units.
// shares: Decimal::inf for inputs and to_string for observations in each package
test "decimal inward neighbors of infinity have all p digits set to nine" {
  for p in [18, 19, 34, 999, 1000, 10000] {
    let ieee = @decimal.DecimalContext::new(precision=p, e_max=p - 1)
    let gda = @decimal_gda.GdaContext::new(
      precision=p,
      e_max=p - 1,
      e_min=2 - p,
    )
    let nines = "9".repeat(p)
    let (top, top_flags) = @decimal.Decimal::inf().next_down_ctx(ieee)
    let (bottom, bottom_flags) = @decimal.Decimal::inf(negative=true).next_up_ctx(
      ieee,
    )
    assert_eq(top.to_string(), nines)
    assert_eq(bottom.to_string(), "-" + nines)
    assert_true(top_flags == @decimal.DecimalFlags::new())
    assert_true(bottom_flags == @decimal.DecimalFlags::new())
    let hi = @decimal_gda.next_minus(@decimal_gda.Decimal::inf(), gda)
    let lo = @decimal_gda.next_plus(
      @decimal_gda.Decimal::inf(negative=true),
      gda,
    )
    assert_eq(hi.value().to_string(), nines)
    assert_eq(lo.value().to_string(), "-" + nines)
    assert_true(hi.raised() == @decimal_gda.GdaFlags::new())
    assert_true(lo.raised() == @decimal_gda.GdaFlags::new())
  }
}

///|
// oracle: A
// source: Integer arithmetic. At seven digits the spacing near 1234567
//   is one. The predecessor is 1234566 if every fractional digit is zero,
//   or 1234567 for a positive fraction. Negation reverses the neighbors.
// shares: Decimal::from_string and to_string for input and output in each package
test "decimal neighbors distinguish exact zeros from a remote nonzero digit" {
  let ieee = @decimal.DecimalContext::decimal32()
  let gda = @decimal_gda.GdaContext::decimal32()
  for shift in [1, 8, 9, 10, 11, 12, 17, 18, 19, 5000] {
    let whole = "1234567." + "0".repeat(shift - 1)
    for (digit, predecessor) in [("0", "1234566"), ("1", "1234567")] {
      let input = whole + digit
      for
        (text, below, above) in [
          (input, predecessor, "1234568"),
          ("-" + input, "-1234568", "-" + predecessor),
        ] {
        let x = @decimal.Decimal::from_string(text, precision=7 + shift).unwrap()
        let y = @decimal_gda.Decimal::from_string(text, precision=7 + shift).unwrap()
        let (down, df) = x.next_down_ctx(ieee)
        let (up, uf) = x.next_up_ctx(ieee)
        assert_eq(down.to_string(), below)
        assert_eq(up.to_string(), above)
        assert_true(df == @decimal.DecimalFlags::new())
        assert_true(uf == @decimal.DecimalFlags::new())
        let minus = @decimal_gda.next_minus(y, gda)
        let plus = @decimal_gda.next_plus(y, gda)
        assert_eq(minus.value().to_string(), below)
        assert_eq(plus.value().to_string(), above)
        assert_true(minus.raised() == @decimal_gda.GdaFlags::new())
        assert_true(plus.raised() == @decimal_gda.GdaFlags::new())
      }
    }
  }
}
