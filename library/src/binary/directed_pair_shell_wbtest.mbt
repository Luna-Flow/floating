// `try_exp_directed_pair` and `try_ln_directed_pair` share one shell
// (`Binary::directed_pair`). One test per class of
// `.tmp/plan-0.12/route-review/graph/binary-directed-pair-exp-ln.md`.

///|
fn pair_shell_show(
  r : Result[(Binary, Binary), @def.ArithmeticError],
) -> String {
  match r {
    Ok((low, high)) => low.to_string() + " " + high.to_string()
    Err(_) => "Err"
  }
}

///|
// oracle: A
// source: the directed roundings (toward negative, toward positive) of e^x and ln x at 24 and 53 bits, computed with Python `decimal` at 120 digits and exact integer rounding (`.tmp/plan-0.12/route-review/graph/binary-directed-pair-exp-ln-probe/refpair.py` and `refpair2.py`); no code of this library
// shares: Binary::from_int and from_double build the operands; to_string prints the pair
test "directed pair: one enclosure gives the two directed roundings" {
  let cases : Array[(String, Binary, Int32, String)] = [
    ("exp", Binary::from_int(1), 24, "2850325p-20 11401301p-22"),
    (
      "exp",
      Binary::from_int(1),
      53,
      "6121026514868073p-51 3060513257434037p-50",
    ),
    ("exp", Binary::from_int(-1), 24, "12343985p-25 6171993p-24"),
    (
      "exp",
      Binary::from_int(-1),
      53,
      "6627126856707895p-54 828390857088487p-51",
    ),
    (
      "exp",
      Binary::from_double(0.5),
      53,
      "7425180500362907p-52 1856295125090727p-50",
    ),
    ("ln", Binary::from_int(3), 24, "9215827p-23 2303957p-21"),
    ("ln", Binary::from_int(3), 53, "2473854946935173p-51 4947709893870347p-52"),
    (
      "ln",
      Binary::from_int(10),
      53,
      "5184960683398421p-51 2592480341699211p-50",
    ),
    ("ln", Binary::from_double(0.5), 24, "-1453635p-21 -11629079p-24"),
    (
      "ln",
      Binary::from_double(0.5),
      53,
      "-390207173010335p-49 -6243314768165359p-53",
    ),
    ("exp", Binary::from_int(2), 24, "15495973p-21 7747987p-20"),
    (
      "exp",
      Binary::from_int(2),
      53,
      "8319337573440941p-50 4159668786720471p-49",
    ),
    ("exp", Binary::from_int(-10), 24, "12479437p-38 6239719p-37"),
    (
      "exp",
      Binary::from_int(-10),
      53,
      "3349923541171789p-66 6699847082343579p-67",
    ),
    ("exp", Binary::from_int(10), 24, "5638775p-8 11277551p-9"),
    (
      "exp",
      Binary::from_int(10),
      53,
      "6054588815050079p-38 189205900470315p-33",
    ),
    ("ln", Binary::from_int(7), 24, "16323477p-23 8161739p-22"),
    ("ln", Binary::from_int(7), 53, "8763600222181975p-52 1095450027772747p-49"),
    ("ln", Binary::from_int(100), 24, "9657741p-21 4828871p-20"),
    (
      "ln",
      Binary::from_int(100),
      53,
      "5184960683398421p-50 2592480341699211p-49",
    ),
    ("ln", Binary::from_double(0.125), 24, "-4360905p-21 -8721809p-22"),
    (
      "ln",
      Binary::from_double(0.125),
      53,
      "-1170621519031005p-49 -4682486076124019p-51",
    ),
  ]
  for c in cases {
    let (name, x, p, expected) = c
    let result = if name == "exp" {
      x.try_exp_directed_pair(p)
    } else {
      x.try_ln_directed_pair(p)
    }
    assert_eq(pair_shell_show(result), expected)
  }
}

///|
// oracle: A
// source: IEEE 754-2019 9.2.1: exp(+inf) is +inf, exp(-inf) is +0, exp(+-0) is 1, ln(+inf) is +inf, ln(+-0) is -inf (divideByZero), ln(1) is +0; ln of a negative value is a quiet NaN (invalid): these classes are answered by the two single-direction calls
// shares: to_string prints the pair; the single-direction calls are the code under test
test "directed pair: special values are answered by the two single calls" {
  let p = 53
  assert_eq(pair_shell_show(Binary::inf().try_exp_directed_pair(p)), "inf inf")
  assert_eq(
    pair_shell_show(Binary::inf(negative=true).try_exp_directed_pair(p)),
    "0 0",
  )
  assert_eq(pair_shell_show(Binary::zero().try_exp_directed_pair(p)), "1p0 1p0")
  assert_eq(
    pair_shell_show(Binary::negative_zero().try_exp_directed_pair(p)),
    "1p0 1p0",
  )
  assert_eq(pair_shell_show(Binary::inf().try_ln_directed_pair(p)), "inf inf")
  assert_eq(
    pair_shell_show(Binary::zero().try_ln_directed_pair(p)),
    "-inf -inf",
  )
  assert_eq(pair_shell_show(Binary::from_int(1).try_ln_directed_pair(p)), "0 0")
  // x = 1 held at another own precision is still 1
  assert_eq(
    pair_shell_show(Binary::from_int(1, precision=24).try_ln_directed_pair(p)),
    "0 0",
  )
  match Binary::from_int(-2).try_ln_directed_pair(p) {
    Ok((low, high)) => assert_true(low.is_quiet_nan() && high.is_quiet_nan())
    Err(_) => assert_true(false)
  }
}

///|
// oracle: A
// source: IEEE 754-2019 7.4: an overflowing result rounds to the largest finite value under a rounding toward zero or toward negative (here toward negative for a positive result) and to +inf toward positive; exp(2^30) is far beyond every exponent range, so the pair takes the two single calls, which decide that
// shares: the single-direction calls are the code under test; is_infinite and is_sign_minus read the result
test "directed pair: a result certainly out of range goes to the single calls" {
  let x = Binary::from_int(1073741824)
  match x.try_exp_directed_pair(53) {
    Ok((low, high)) => {
      assert_true(!low.is_infinite() && !low.is_sign_minus())
      assert_true(high.is_infinite() && !high.is_sign_minus())
    }
    Err(_) => assert_true(false)
  }
  // and the two values are what the two single calls return
  let down = BinaryContext::new(
    precision=53,
    rounding=BinaryRoundingMode::RoundTowardNegative,
  )
  let up = BinaryContext::new(
    precision=53,
    rounding=BinaryRoundingMode::RoundTowardPositive,
  )
  match (x.try_exp_directed_pair(53), x.try_exp_ctx(down), x.try_exp_ctx(up)) {
    (Ok((low, high)), Ok((l, _)), Ok((h, _))) =>
      assert_true(low.identical(l) && high.identical(h))
    _ => assert_true(false)
  }
}

///|
// oracle: S
// source: the written contract of the pair (the doc comment of try_exp_directed_pair: it is the pair of values of the two single-direction calls), checked over 80 operands at 5 precisions; self-consistency of the shell with what it wraps, not an independent value claim (the value claims are the first test, level A)
// shares: try_exp_ctx and try_ln_ctx are the reference and share the enclosure kernels binary_exp_bounds, binary_ln_bounds and the inexact-target rounding with the pair
test "directed pair: equals the two single calls" {
  let xs : Array[Binary] = []
  for n in [1, -1, 2, -2, 3, 5, 7, 10, 64, -100, 700, -700, 1000, -1000] {
    xs.push(Binary::from_int(n))
  }
  for
    d in [
      0.1, -0.1, 0.7, 1.0000001, 0.9999999, 3.14159, -0.999999, 709.78, 1.0e-300,
    ] {
    xs.push(Binary::from_double(d))
  }
  for e in [-5, -53, -60, 20, 300] {
    for m in [1, 3, 255] {
      xs.push(Binary::make_coeff(Coeff::from_uint64(m.to_uint64()), e, 53))
    }
  }
  for p in [2, 24, 53, 113, 512] {
    let down = BinaryContext::new(
      precision=p,
      rounding=BinaryRoundingMode::RoundTowardNegative,
    )
    let up = BinaryContext::new(
      precision=p,
      rounding=BinaryRoundingMode::RoundTowardPositive,
    )
    for x in xs {
      match
        (x.try_exp_directed_pair(p), x.try_exp_ctx(down), x.try_exp_ctx(up)) {
        (Ok((low, high)), Ok((l, _)), Ok((h, _))) =>
          assert_true(low.identical(l) && high.identical(h))
        _ => assert_true(false)
      }
      match (x.try_ln_directed_pair(p), x.try_ln_ctx(down), x.try_ln_ctx(up)) {
        (Ok((low, high)), Ok((l, _)), Ok((h, _))) =>
          assert_true(low.identical(l) && high.identical(h))
        _ => assert_true(false)
      }
    }
  }
}
