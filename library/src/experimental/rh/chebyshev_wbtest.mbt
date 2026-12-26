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
  check_endpoints(
    chebyshev_theta(9007199254740993UL, precision=113),
    "0x1ffffed03c264d95910aa2c3ad6d9p-60",
    "0x4000025f87b368d4ddeaba78a525p-57",
    precision=113,
  )
  check_endpoints(
    chebyshev_psi(18446744073709551615UL),
    "0x1ffffff63658bdp11",
    "0x80000027269d1p13",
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
}
