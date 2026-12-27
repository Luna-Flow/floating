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
// source: the dyadic endpoints certified in tools/chebyshev_bounds_test.py.
//   Convert the exact rational endpoints to binary, rounding outward at p bits.
// shares: nothing
test "finite dyadic bounds at both ends and at low and high precision" {
  check_endpoints(chebyshev_psi(74UL), "0x223p-3", "0x9dp-1")
  check_endpoints(chebyshev_psi(129UL), "0x77fp-4", "0x10bp-1")
  check_endpoints(chebyshev_theta(599UL), "0x8bdbp-6", "0x243p0")
  check_endpoints(chebyshev_theta(1422UL), "0xa7fbp-5", "0x2bdp1")
  check_endpoints(
    chebyshev_psi(81UL, precision=64),
    "0x4afp-4",
    "0xabp-1",
    precision=64,
  )
  check_endpoints(
    chebyshev_psi(129UL, precision=1),
    "0x1p6",
    "0x1p8",
    precision=1,
  )
  check_endpoints(
    chebyshev_theta(599UL, precision=9),
    "0x117p1",
    "0x91p2",
    precision=9,
  )
  let precision = @binary.binary_precision_max
  check_endpoints(
    chebyshev_theta(1422UL, precision~),
    "0xa7fbp-5",
    "0x2bdp1",
    precision~,
  )
}

///|
// oracle: A
// source: Büthe (arXiv:1511.02032), Theorem 2. Use Python math.isqrt(n << (2*s)),
//   integer quotients and directed rounding.
// shares: nothing
test "directed square root bounds at switches and exact UInt64 centers" {
  check_endpoints(
    chebyshev_psi(130UL),
    "0xee90904f90ee3p-45",
    "0x1196f6fb06f11dp-45",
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
    chebyshev_psi(10000000000000000000UL),
    "0x1158e4607b1753p11",
    "0x1158e460a762adp11",
  )
}

///|
// oracle: A
// source: tools/chebyshev_bounds_test.py certifies the affine majorants of
//   Johnston (arXiv:2109.02249), Proposition 3.1. Use Python integers for
//   n +/- (87*n // 2**33 + offset) and round outward at the chosen precision.
// shares: nothing
test "integer bounds above ten to the nineteenth and across the 65th bit" {
  check_endpoints(
    chebyshev_theta(10000000000000000001UL),
    "0x22b1c8b35ea15p14",
    "0x22b1c8cee652bp14",
  )
  check_endpoints(
    chebyshev_psi(10000000000000000001UL),
    "0x1158e459d60edfp11",
    "0x1158e4674c6b21p11",
  )
  check_endpoints(
    chebyshev_psi(18446744073709551615UL),
    "0x1ffffff6c76cadp11",
    "0x80000024e24d5p13",
  )
  check_endpoints(
    chebyshev_psi(18446743756878477449UL, precision=64),
    "0x7fffffb63b657889p1",
    "0x1p64",
    precision=64,
  )
  check_endpoints(
    chebyshev_psi(18446743756878477450UL, precision=64),
    "0xffffff6c76caf113p0",
    "0x8000000000000001p1",
    precision=64,
  )
  check_endpoints(
    chebyshev_psi(18446743756878477450UL, precision=65),
    "0xffffff6c76caf113p0",
    "0x10000000000000001p0",
    precision=65,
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
// source: the documented binary precision range 1 through 2^28, on all paths.
// shares: nothing
test "precision is validated before selecting a bound" {
  assert_true(chebyshev_theta(0UL, precision=0) is Err(_))
  assert_true(chebyshev_psi(73UL, precision=-1) is Err(_))
  assert_true(chebyshev_theta(599UL, precision=268435457) is Err(_))
  assert_true(chebyshev_psi(74UL, precision=0) is Err(_))
  assert_true(chebyshev_psi(130UL, precision=2147483647) is Err(_))
  assert_true(chebyshev_theta(1423UL, precision=0) is Err(_))
  assert_true(chebyshev_psi(18446744073709551615UL, precision=0) is Err(_))
}
