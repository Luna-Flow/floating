///|
fn check_endpoints(
  actual : Result[Interval, @def.ArithmeticError],
  lo : String,
  hi : String,
  precision~ : Int32 = 53,
) -> Unit raise {
  let interval = actual.unwrap()
  assert_eq(interval.precision(), precision)
  assert_eq(interval.lower_bound().to_hex(), lo)
  assert_eq(interval.upper_bound().to_hex(), hi)
}

///|
// oracle: A
// source: Python Decimal at 165 and 230 decimal digits, using trial division
//   for theta and math.lcm for psi. The empty product is one. At eight the
//   products are 210 and 840. Round each logarithm down and up at 53 bits.
// shares: nothing
test "empty products and prime powers below the analytic cutoffs" {
  check_endpoints(chebyshev_theta(0UL), "-0x0p0", "0x0p0")
  check_endpoints(chebyshev_psi(1UL), "-0x0p0", "0x0p0")
  check_endpoints(
    chebyshev_theta(8UL),
    "0x156370281281e3p-50",
    "0x558dc0a04a079p-48",
  )
  check_endpoints(
    chebyshev_psi(8UL),
    "0x1aef00e7d1105fp-50",
    "0xd778073e8883p-45",
  )
  check_endpoints(
    chebyshev_psi(73UL),
    "0x12c61583acf3f7p-46",
    "0x258c2b0759e7fp-43",
  )
  check_endpoints(
    chebyshev_theta(598UL),
    "0x8b257eb23da77p-42",
    "0x1164afd647b4efp-43",
  )
}

///|
// oracle: A
// source: Schoenfeld (1976), Theorem 10 (6.2) and (6.3), evaluated with
//   Python Decimal at 165 and 230 digits. Compute pi by Machin's formula
//   and round n minus/plus the radius down/up in binary at the given precision.
// shares: nothing
test "first valid integer for each bound, guard bits and exact UInt64 center" {
  check_endpoints(
    chebyshev_psi(74UL),
    "0x10ea32d1a4a361p-46",
    "0x1415cd2e5b5c9fp-46",
  )
  check_endpoints(
    chebyshev_theta(599UL),
    "0x8bcaff85ae29fp-42",
    "0x9fb5007a51d61p-42",
  )
  check_endpoints(
    chebyshev_psi(81UL, precision=64),
    "0x942b5cbac7ac5007p-57",
    "0xafd4a3453853aff9p-57",
    precision=64,
  )
}

///|
// oracle: A
// source: Büthe (arXiv:1511.02032), Theorem 2, and Johnston (arXiv:2109.02249), Proposition 3.1.
//   Use Python math.isqrt(n << (2*s)), integer quotients and directed rounding.
//   At 129 and 1422 use Schoenfeld with the same oracle as the test above.
// shares: nothing
test "directed square root bounds at switches and exact UInt64 centers" {
  check_endpoints(
    chebyshev_psi(129UL),
    "0x1d94ea8cb08c0fp-46",
    "0x11758ab9a7b9f9p-45",
  )
  check_endpoints(
    chebyshev_psi(130UL),
    "0xee90904f90ee3p-45",
    "0x1196f6fb06f11dp-45",
  )
  check_endpoints(
    chebyshev_theta(1422UL),
    "0x14fbaf06259e57p-42",
    "0x177450f9da61a9p-42",
  )
  check_endpoints(
    chebyshev_theta(1423UL),
    "0xa8ae1af1dc27p-37",
    "0x2c68e932c7f9bp-39",
  )
  check_endpoints(
    chebyshev_theta(9007199254740993UL, precision=113),
    "0xffffffa7c0c97842fd2d9e7debc1p-59",
    "0x1fffffffb7979fb80273d6a96de25p-60",
    precision=113,
  )
  check_endpoints(
    chebyshev_theta(10000000000000000000UL),
    "0x8ac723031a5b9p12",
    "0x45639182403dbp13",
  )
  check_endpoints(
    chebyshev_theta(10000000000000000001UL),
    "0x1158e459aa2d8dp11",
    "0x1158e467784c73p11",
  )
  check_endpoints(
    chebyshev_psi(10000000000000000000UL),
    "0x1158e4607b1753p11",
    "0x1158e460a762adp11",
  )
  check_endpoints(
    chebyshev_psi(10000000000000000001UL),
    "0x8ac722ce0de8fp12",
    "0x8ac7233b05e71p12",
  )
  check_endpoints(
    chebyshev_psi(18446744073709551615UL),
    "0x1ffffff6bfffffp11",
    "0x80000025p33",
  )
  check_endpoints(
    chebyshev_theta(18446744073709551615UL, precision=1),
    "0x1p63",
    "0x1p65",
    precision=1,
  )
}

///|
// oracle: A
// source: the documented binary precision range 1 through 2^28, on both paths.
// shares: nothing
test "precision is validated before either computation" {
  assert_true(chebyshev_theta(0UL, precision=0) is Err(_))
  assert_true(chebyshev_psi(73UL, precision=-1) is Err(_))
  assert_true(chebyshev_theta(599UL, precision=268435457) is Err(_))
  assert_true(chebyshev_psi(74UL, precision=0) is Err(_))
  assert_true(chebyshev_psi(130UL, precision=2147483647) is Err(_))
  assert_true(chebyshev_theta(1423UL, precision=0) is Err(_))
}
