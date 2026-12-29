///|
// Differential test of the limb routes of shift, rotate and the logical
// operations against the digit-array routes they replace (kept here as the
// reference, copied unchanged from the previous `coeff_logical.mbt`). Compared
// in full: the value and the storage variant of the coefficient.

///|
fn logical_ref_digits(coeff : DecCoeff, precision : Int32) -> Array[Int32] {
  logical_coeff_digits_lsd(coeff, precision)
}

///|
fn logical_ref_binary(
  lhs : DecCoeff,
  rhs : DecCoeff,
  precision : Int32,
  op : (Bool, Bool) -> Bool,
) -> DecCoeff {
  let lhs_digits = logical_ref_digits(lhs, precision)
  let rhs_digits = logical_ref_digits(rhs, precision)
  let result_digits : Array[Int32] = []
  for index in 0..<precision {
    let out_digit = op(lhs_digits[index] == 1, rhs_digits[index] == 1)
    result_digits.push(if out_digit { 1 } else { 0 })
  }
  logical_coeff_from_digits_lsd(result_digits)
}

///|
fn logical_ref_shift(
  coefficient : DecCoeff,
  count : Int32,
  precision : Int32,
) -> DecCoeff {
  if coefficient.is_zero() || count == 0 {
    return coefficient
  }
  let digits = logical_ref_digits(coefficient, precision)
  let shifted : Array[Int32] = []
  if count > 0 {
    for index in 0..<precision {
      shifted.push(if index >= count { digits[index - count] } else { 0 })
    }
  } else {
    let shift = -count
    for index in 0..<precision {
      shifted.push(
        if index + shift < precision {
          digits[index + shift]
        } else {
          0
        },
      )
    }
  }
  logical_coeff_from_digits_lsd(shifted)
}

///|
fn logical_ref_rotate(
  coefficient : DecCoeff,
  count : Int32,
  precision : Int32,
) -> DecCoeff {
  if coefficient.is_zero() {
    return coefficient
  }
  let digits = logical_ref_digits(coefficient, precision)
  let mut shift = count % precision
  if shift < 0 {
    shift += precision
  }
  if shift == 0 {
    return coefficient
  }
  let rotated : Array[Int32] = []
  for index in 0..<precision {
    rotated.push(digits[(index - shift + precision) % precision])
  }
  logical_coeff_from_digits_lsd(rotated)
}

///|
fn logical_same(a : DecCoeff, b : DecCoeff) -> Bool {
  match (a, b) {
    (Small(x), Small(y)) => x == y
    (Pair(a, b), Pair(c, d)) => a == c && b == d
    (Limbs(x, dx), Limbs(y, dy)) => dx == dy && x == y
    _ => false
  }
}

///|
fn logical_digits_string(
  state : Ref[UInt64],
  count : Int32,
  binary : Bool,
) -> String {
  let builder = StringBuilder()
  for index in 0..<count {
    let mut x = state.val
    x = x ^ (x << 13)
    x = x ^ (x >> 7)
    x = x ^ (x << 17)
    state.val = x
    let pick = (x % 10UL).to_int()
    let digit = if binary { pick % 2 } else if pick == 0 { 9 } else { pick - 1 }
    // a non-zero leading digit
    let digit = if index == 0 && digit == 0 { 1 } else { digit }
    builder.write_char((48 + digit).unsafe_to_char())
  }
  builder.to_string()
}

///|
fn logical_coeff_of(text : String) -> DecCoeff {
  dec_coeff_from_decimal_digits_repr(text).unwrap()
}

///|
let logical_precisions : Array[Int32] = [
  1, 2, 8, 9, 10, 17, 18, 19, 27, 28, 36, 40,
]

///|
// oracle: E
// source: the digit-array routes (logical_ref_shift, logical_ref_rotate), the previous implementation copied into this file, compared in full (value and storage variant)
// shares: logical_coeff_digits_lsd, logical_coeff_from_digits_lsd, dec_coeff_from_decimal_digits_repr
// underneath: the digit-array routes have level A oracles on these inputs: the shift and rotate rows of the official decTest corpus (gate stage DECIMAL_GDA) and the hand-derived values of perf_bundle_oracle_wbtest.mbt
test "shift and rotate limb routes equal the digit-array routes" {
  let state = Ref(0x9E3779B97F4A7C15UL)
  let mut checked = 0
  for precision in logical_precisions {
    let lengths = [
      1,
      2,
      precision - 1,
      precision,
      precision + 1,
      precision + 10,
    ]
    let counts = [
      -2 * precision - 3,
      -precision - 1,
      -precision,
      -precision + 1,
      -19,
      -10,
      -9,
      -8,
      -1,
      0,
      1,
      8,
      9,
      10,
      19,
      precision - 1,
      precision,
      precision + 1,
      2 * precision + 3,
    ]
    for length in lengths {
      if length < 1 {
        continue
      }
      for _ in 0..<3 {
        let coeff = logical_coeff_of(
          logical_digits_string(state, length, false),
        )
        for count in counts {
          if !logical_same(
              coefficient_shift_digits_repr(coeff, count, precision),
              logical_ref_shift(coeff, count, precision),
            ) {
            fail(
              "shift differs: precision \{precision} length \{length} count \{count} \{coeff.to_string()}",
            )
          }
          if !logical_same(
              coefficient_rotate_digits_repr(coeff, count, precision),
              logical_ref_rotate(coeff, count, precision),
            ) {
            fail(
              "rotate differs: precision \{precision} length \{length} count \{count} \{coeff.to_string()}",
            )
          }
          checked += 2
        }
      }
    }
  }
  assert_true(checked > 5000)
}

///|
// oracle: E
// source: the digit-array routes (logical_ref_shift, logical_ref_rotate), the previous implementation copied into this file
// shares: logical_coeff_digits_lsd, logical_coeff_from_digits_lsd, dec_coeff_from_decimal_digits_repr
// underneath: the digit-array routes have level A oracles on these inputs: the shift and rotate rows of the official decTest corpus (gate stage DECIMAL_GDA) and the hand-derived values of perf_bundle_oracle_wbtest.mbt
test "shift and rotate of trailing-zero and all-nines coefficients" {
  for precision in logical_precisions {
    for
      text in [
        "1", "10", "100000000", "1000000000", "999999999", "9999999999999999999999",
        "1000000000000000000000000000000000000000",
      ] {
      let coeff = logical_coeff_of(text)
      for count in [-precision, -1, 1, 9, precision - 1] {
        assert_true(
          logical_same(
            coefficient_shift_digits_repr(coeff, count, precision),
            logical_ref_shift(coeff, count, precision),
          ),
        )
        assert_true(
          logical_same(
            coefficient_rotate_digits_repr(coeff, count, precision),
            logical_ref_rotate(coeff, count, precision),
          ),
        )
      }
    }
  }
}

///|
// oracle: E
// source: the digit-array route (logical_ref_binary), the previous implementation copied into this file
// shares: logical_coeff_digits_lsd, logical_coeff_from_digits_lsd, dec_coeff_from_decimal_digits_repr
// underneath: the digit-array route has level A oracles on these inputs: the and, or, xor and invert rows of the official decTest corpus (gate stage DECIMAL_GDA) and the hand-derived values of perf_bundle_oracle_wbtest.mbt
test "logical and, or, xor, invert limb route equals the digit-array route" {
  let state = Ref(0x2545F4914F6CDD1DUL)
  let ops : Array[(Bool, Bool) -> Bool] = [
    fn(a, b) { a && b },
    fn(a, b) { a || b },
    fn(a, b) { a != b },
    fn(a, _) { !a },
  ]
  let mut checked = 0
  for precision in logical_precisions {
    for length in [1, precision - 1, precision, precision + 5] {
      if length < 1 {
        continue
      }
      for _ in 0..<4 {
        let lhs = logical_coeff_of(logical_digits_string(state, length, true))
        let rhs = logical_coeff_of(
          logical_digits_string(state, Int32::max(1, length - 2), true),
        )
        for op in ops {
          if !logical_same(
              logical_binary_digits_repr(lhs, rhs, precision, op),
              logical_ref_binary(lhs, rhs, precision, op),
            ) {
            fail("logical differs: precision \{precision} length \{length}")
          }
          checked += 1
        }
      }
    }
  }
  assert_true(checked > 300)
}
