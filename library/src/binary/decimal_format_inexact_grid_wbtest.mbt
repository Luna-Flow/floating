// `to_decimal_string_ctx`: classes the #942 tests left out (negative values,
// subnormal doubles, 0.1 around its exact length of 55 digits and around the
// 2^20-bit route switch at 314,573 to 314,575 digits), in all five rounding
// modes. Expected values were derived with Python `decimal` (exact integer
// arithmetic, one rounding per mode) and written here by hand; none is
// computed from the library. IEEE 754-2019 7.6: inexact iff the result
// differs from the infinitely precise one; 5.12.2: trailing zeros past the
// last digit.
//
// 0.1 = 3602879701896397 * 2^-55 = 0.1000000000000000055511151231257827021181583404541015625
// (55 significant digits). 2^-1074 = 4.94...e-324 (751 digits, ends 3447265625),
// 3 * 2^-1074 = 1.48...e-323 (752 digits, ends 0341796875).
// Mode order everywhere: ties-to-even, ties-to-away, toward zero, toward +inf,
// toward -inf.

///|
fn grid_check(
  x : Binary,
  digits : Int32,
  expected : Array[String],
  inexact : Bool,
) -> Unit raise {
  for i, m in inexact_modes {
    let (s, f) = x.to_decimal_string_ctx(digits, inexact_ctx(m))
    assert_eq(s, expected[i])
    assert_eq(f.inexact(), inexact)
  }
}

///|
fn grid_same(s : String) -> Array[String] {
  [s, s, s, s, s]
}

///|
// oracle: A
// source: Python decimal, 0.1 = 3602879701896397 * 2^-55; at 54 digits the dropped digit is exactly 5 (a tie), so the five modes differ; from 55 digits the result is exact
// shares: Binary::from_double builds the operand; to_decimal_string_ctx is the code under test
test "to_decimal_string_ctx grid: 0.1 and -0.1 at 54 to 57 digits" {
  let p = "1.00000000000000005551115123125782702118158340454101562"
  let q = "1.00000000000000005551115123125782702118158340454101563"
  let x = Binary::from_double(0.1)
  grid_check(
    x,
    54,
    [p + "e-1", q + "e-1", p + "e-1", q + "e-1", p + "e-1"],
    true,
  )
  let y = Binary::from_double(-0.1)
  grid_check(
    y,
    54,
    [
      "-" + p + "e-1",
      "-" + q + "e-1",
      "-" + p + "e-1",
      "-" + p + "e-1",
      "-" + q + "e-1",
    ],
    true,
  )
  let full = "1.000000000000000055511151231257827021181583404541015625"
  for z in ["", "0", "00"] {
    let d = 55 + z.length()
    grid_check(x, d, grid_same(full + z + "e-1"), false)
    grid_check(y, d, grid_same("-" + full + z + "e-1"), false)
  }
}

///|
// oracle: A
// source: Python decimal, the exact expansion of 0.1 has 55 digits, so every digit count from 314573 to 314575 (either side of the 2^20-bit route switch) gives the 55 digits followed by zeros, inexact clear, in every mode, for both signs
// shares: Binary::from_double builds the operand; to_decimal_string_ctx is the code under test
test "to_decimal_string_ctx grid: 0.1 and -0.1 at 314573 to 314575 digits" {
  let head = "1.000000000000000055511151231257827021181583404541015625"
  for sign in ["", "-"] {
    let x = Binary::from_double(if sign == "" { 0.1 } else { -0.1 })
    for d in [314573, 314574, 314575] {
      for m in inexact_modes {
        let (s, f) = x.to_decimal_string_ctx(d, inexact_ctx(m))
        assert_false(f.inexact())
        assert_eq(s.length(), sign.length() + d + 1 + 3)
        assert_true(
          inexact_zero_padded(s, sign + head, 55 + sign.length(), "e-1"),
        )
      }
    }
  }
}

///|
// oracle: A
// source: Python decimal, 2^-1074 (the smallest subnormal double) and 3 * 2^-1074 and their negatives: 17 digits rounds (inexact, the modes differ in the last digit), the full 751 or 752 digits is exact, one digit fewer is inexact, more digits pad with zeros
// shares: Binary::from_double builds the operands; to_decimal_string_ctx is the code under test
test "to_decimal_string_ctx grid: subnormal doubles, both signs" {
  // (value, 17-digit results per mode, significant digits, head, tail, exponent text)
  let rows : Array[(Double, Array[String], Int32, String, String, String)] = [
    (
      4.9406564584124654e-324,
      [
        "4.9406564584124654e-324", "4.9406564584124654e-324", "4.9406564584124654e-324",
        "4.9406564584124655e-324", "4.9406564584124654e-324",
      ],
      751,
      "4.940656458412465441765687928682213723650598",
      "3447265625",
      "e-324",
    ),
    (
      1.4821969375237396e-323,
      [
        "1.4821969375237396e-323", "1.4821969375237396e-323", "1.4821969375237396e-323",
        "1.4821969375237397e-323", "1.4821969375237396e-323",
      ],
      752,
      "1.482196937523739632529706378604664117095179",
      "0341796875",
      "e-323",
    ),
  ]
  for r in rows {
    let (v, at17, sig, head, tail, ex) = r
    for neg in [false, true] {
      let x = Binary::from_double(if neg { -v } else { v })
      let sgn = if neg { "-" } else { "" }
      // 17 digits: per-mode literals; the negative value swaps the two directed modes
      let exp17 = at17.map(fn(t) { sgn + t })
      if neg {
        let t = exp17[3]
        exp17[3] = exp17[4]
        exp17[4] = t
      }
      grid_check(x, 17, exp17, true)
      for d in [sig - 1, sig, sig + 1, 1000, 314574] {
        for m in inexact_modes {
          let (s, f) = x.to_decimal_string_ctx(d, inexact_ctx(m))
          assert_eq(f.inexact(), d < sig)
          assert_eq(s.length(), sgn.length() + d + 1 + ex.length())
          assert_true(s.has_prefix(sgn + head))
          assert_true(s.has_suffix(ex))
          if d >= sig {
            let body = s[0:s.length() - ex.length()].to_owned()
            assert_true(body.has_suffix(tail + String::make(d - sig, '0')))
          }
        }
      }
    }
  }
}
