// IEEE Std 754-2019 5.4.1 (division) with 4.3.1 and 4.3.2 (re-read from the extracted PDF text in ~/Zotero/storage, 2026-12-01): the quotient is the infinitely precise result rounded once in the direction of the context, nearest ties to even or toward positive, negative or zero; the result carries the inexact flag exactly when it differs from the infinitely precise quotient.
// The rows below divide `N * 2^-7` by `D * 2^3` in a context of the stated precision (default exponent range): quotients of 64 and 65 bits, divisors 3, 2^64 + 1 and an odd 130-bit number, the dividend an exact multiple and that multiple plus or minus 1 (gap 63 to 65: the route of the exact division at scale 0), and two rows of a 40-bit quotient (the low-word test).

///|
// oracle: A
// source: hand-derived rows (N, D, p, mode, expected odd coefficient and exponent, inexact) computed with CPython `fractions.Fraction` by .tmp/fix-964/rows.py (exact rational quotient, floor of the scaled value, the rounding rule of IEEE 754-2019 4.3.1 and 4.3.2 applied by hand), library-ran: no
// shares: BinCoeff::parse and Binary::make build the operands and the expected values
test "div_ctx of exact quotients and their neighbours: hand-derived rows at quotient widths 40, 64 and 65" {
  let rows : Array[
    (String, String, String, Int32, BinaryRoundingMode, String, Int32, Bool),
  ] = [
    (
      "q64*3 exact, p=64 nearest even",
      "45551347594355745255",
      "3",
      64,
      RoundTiesToEven,
      "15183782531451915085",
      -10,
      false,
    ),
    (
      "q65*(2^64+1) exact tie, p=64 nearest even",
      "557974098678084487441215661867998736267",
      "18446744073709551617",
      64,
      RoundTiesToEven,
      "7561959124717755363",
      -8,
      true,
    ),
    (
      "q65*(2^64+1) exact tie, p=64 toward negative",
      "557974098678084487441215661867998736267",
      "18446744073709551617",
      64,
      RoundTowardNegative,
      "15123918249435510725",
      -9,
      true,
    ),
    (
      "q64*d130+1, p=70 toward positive",
      "15215541655993621638196769033747097551921508727156038033796",
      "1002091647748241930219385873477210150927",
      70,
      RoundTowardPositive,
      "971762082012922565441",
      -16,
      true,
    ),
    (
      "q64*d130-1, p=70 toward negative",
      "15215541655993621638196769033747097551921508727156038033794",
      "1002091647748241930219385873477210150927",
      70,
      RoundTowardNegative,
      "971762082012922565439",
      -16,
      true,
    ),
    (
      "q65*3+1, p=64 nearest even",
      "90743509496613064354",
      "3",
      64,
      RoundTiesToEven,
      "7561959124717755363",
      -8,
      true,
    ),
    (
      "q65*3-1, p=64 toward zero",
      "90743509496613064352",
      "3",
      64,
      RoundTowardZero,
      "15123918249435510725",
      -9,
      true,
    ),
    (
      "q64*(2^64+1) exact, p=128 nearest even",
      "280091350428555228126091100911308442445",
      "18446744073709551617",
      128,
      RoundTiesToEven,
      "15183782531451915085",
      -10,
      false,
    ),
    (
      "q40*d130 exact, p=100 nearest even",
      "781768769160862906194440034909247290648242671609209",
      "1002091647748241930219385873477210150927",
      100,
      RoundTiesToEven,
      "780136997367",
      -10,
      false,
    ),
    (
      "q40*3+1, p=100 toward positive",
      "2340410992102",
      "3",
      100,
      RoundTowardPositive,
      "449718360402106882427043097259",
      -69,
      true,
    ),
  ]
  for row in rows {
    let (label, n_text, d_text, p, mode, c_text, e, inexact) = row
    let n = BinCoeff::parse(n_text).unwrap()
    let d = BinCoeff::parse(d_text).unwrap()
    let left = Binary::make(n, -7, n.bit_length())
    let right = Binary::make(d, 3, d.bit_length())
    let expected = Binary::make(BinCoeff::parse(c_text).unwrap(), e, p)
    let (value, flags) = left.div_ctx(
      right,
      BinaryContext::new(precision=p, rounding=mode),
    )
    assert_true(
      value.identical(expected),
      msg="\{label}: \{value.to_hex()} against \{expected.to_hex()}",
    )
    assert_eq(flags.inexact(), inexact, msg=label)
  }
}

///|
// oracle: S
// source: the three tests of the route choice and the constant `binary_ctx_div_exact_first_bits` (63), one cell per side of each test; hand-enumerated
// shares: nothing
test "the exact-first route of a quotient: the cells of its predicate, and plain division never takes it" {
  // (exact_first, scale, dividend_bits, divisor_bits) -> route
  assert_eq(binary_div_exact_first_route(true, 1, 192, 64), 1) // gap 128
  assert_eq(binary_div_exact_first_route(true, 1, 127, 64), 1) // gap 63, the constant
  assert_eq(binary_div_exact_first_route(true, 1, 126, 64), 2) // gap 62
  assert_eq(binary_div_exact_first_route(true, 1, 64, 64), 2) // gap 0
  assert_eq(binary_div_exact_first_route(true, 1, 63, 64), 0) // dividend narrower
  assert_eq(binary_div_exact_first_route(true, 0, 192, 64), 0) // scale 0
  assert_eq(binary_div_exact_first_route(true, -1, 192, 64), 0)
  assert_eq(binary_div_exact_first_route(false, 1, 192, 64), 0) // plain division
  assert_eq(binary_div_exact_first_route(false, 1, 100, 64), 0)
  assert_eq(binary_div_exact_first_route(false, 1, 64, 64), 0)
  assert_eq(binary_ctx_div_exact_first_bits, 63)
}
