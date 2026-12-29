///|
fn check_endpoints(
  bounds : Result[Interval, @def.ArithmeticError],
  p : Int32,
  lo : String,
  hi : String,
) -> Unit raise {
  let enclosure = bounds.unwrap()
  assert_eq(enclosure.precision(), p)
  assert_eq(enclosure.lower_bound().to_hex(), lo)
  assert_eq(enclosure.upper_bound().to_hex(), hi)
}

///|
// oracle: A
// source: ln(210) and ln(840) from Python Decimal at 165 and 230 digits.
//   At 10^19 use Büthe Theorem 2, Python math.isqrt and integer quotients,
//   rounding each endpoint outward at 53 bits.
// shares: nothing
test "distinct Chebyshev functions through the last finite input" {
  check_endpoints(
    chebyshev_theta(8UL),
    53,
    "0x156370281281e3p-50",
    "0x558dc0a04a079p-48",
  )
  check_endpoints(
    chebyshev_psi(8UL),
    53,
    "0x1aef00e7d1105fp-50",
    "0xd778073e8883p-45",
  )
  let limit = BinCoeff::from_uint64(10000000000000000000UL)
  check_endpoints(
    chebyshev_theta_coeff(limit),
    53,
    "0x8ac723031a5b9p12",
    "0x45639182403dbp13",
  )
  check_endpoints(
    chebyshev_psi_coeff(limit),
    53,
    "0x1158e4607b1753p11",
    "0x1158e460a762adp11",
  )
}

///|
// oracle: A
// source: tools/chebyshev_bounds_test.py certifies the tangent for both
//   functions. The endpoints come from Python integer arithmetic on
//   n +/- (87*n // 2**33 + 123200000000), divided and rounded outward.
// shares: nothing
test "Lee and Nosal bounds above the cutoff and across the 65th bit" {
  for
    (word, p, lo, hi) in [
      (10000000000000000001UL, 53, "0x1158e45a08b8d7p11", "0x1158e46719c129p11"),
      (15000000000000000000UL, 53, "0x1a055688d809fp15", "0x1a055698dbad1p15"),
      (18446743763678477381UL, 64, "0x7fffffb7d0b53c45p1", "0x1p64"),
      (
        18446743763678477382UL, 64, "0xffffff6fa16a788bp0", "0x8000000000000001p1",
      ),
      (
        18446743763678477382UL, 65, "0xffffff6fa16a788bp0", "0x10000000000000001p0",
      ),
      (18446744073709551615UL, 65, "0xffffffb7d0b53p12", "0x8000002417a567ffp1"),
      (18446744073709551615UL, 1, "0x1p63", "0x1p65"),
    ] {
    let n = BinCoeff::from_uint64(word)
    check_endpoints(chebyshev_theta(word, precision=p), p, lo, hi)
    check_endpoints(chebyshev_psi(word, precision=p), p, lo, hi)
    check_endpoints(chebyshev_theta_coeff(n, precision=p), p, lo, hi)
    check_endpoints(chebyshev_psi_coeff(n, precision=p), p, lo, hi)
  }
}

///|
// oracle: A
// source: Python Decimal at 160 and 244 digits with Machin's formula for pi.
//   The last two columns are ceil(R) and floor(1.02 R), where
//   R = sqrt(n) * ln(n) * (ln(n) - ln(ln(n))) / (8*pi) from Lee and
//   Nosal, Theorem 1.2. The 2% allowance applies to these fixtures only.
// shares: Binary constructors, exact subtraction and comparison to read
//   the distances to the two integer endpoints.
test "wide integer bounds cover the analytic radius without excessive widening" {
  for
    (hex, minimum, maximum) in [
      ("10000000000000000", "307553212756", "313704277010"),
      ("1ffffffffffffffff", "449120568332", "458102979698"),
      ("2000000000000002f", "449120568332", "458102979698"),
      ("cafe1234567890abcdef", "110158012426461", "112361172674989"),
      (
        "7fffffffffffffffffffffffffffffff", "3817253390060676492734", "3893598457861890022588",
      ),
      (
        "1000000000000000000000000000000ef", "5485545781853961586969", "5595256697491040818708",
      ),
      (
        "100000000000000000000000000000000003", "421495499827223016696786", "429925409823767477030721",
      ),
      (
        "200000000000000000000000000000000005", "604796524168649557348638", "616892454652022548495610",
      ),
      (
        "400000000000000000000000000000000063", "867721708083788315217316", "885076142245464081521661",
      ),
      (
        "7fffffffffffffffffffffffffffffffffffffffffffffffffff5", "47160519262091249865067211564345780",
        "48103729647333074862368555795632695",
      ),
    ] {
    let n = BinCoeff::parse(hex, radix=16).unwrap()
    let precision = n.bit_length() + 1
    let center = Binary::from_coefficient(n, precision~)
    let floor = Binary::from_string(minimum, precision~).unwrap()
    let ceiling = Binary::from_string(maximum, precision~).unwrap()
    for
      result in [
        chebyshev_theta_coeff(n, precision~),
        chebyshev_psi_coeff(n, precision~),
      ] {
      let bounds = result.unwrap()
      assert_eq(bounds.precision(), precision)
      let left = center.sub(bounds.lower_bound())
      let right = bounds.upper_bound().sub(center)
      assert_true(floor <= left && left <= ceiling)
      assert_true(floor <= right && right <= ceiling)
    }
  }
}

///|
// oracle: A
// source: for this 207-bit integer, independent rational log bounds,
// integer square root and Machin's formula give ceil(R) and floor(1.02 R)
// for the Lee and Nosal radius. At precisions 109 through 111 the center
// shifts by 34, 33 and 32 bits, crossing the radius scale of 33.
// shares: the exact 208-bit center, differences and comparisons use Binary.
test "wide radius and center meet at consecutive scales" {
  let n = BinCoeff::parse("6" + "a".repeat(51), radix=16).unwrap()
  let center = Binary::from_coefficient(n, precision=208)
  let minimum = Binary::from_string(
    "10326360032356754962378091373424771",
    precision=208,
  ).unwrap()
  let maximum = Binary::from_string(
    "10532887233003890061625653200893266",
    precision=208,
  ).unwrap()
  for precision in [109, 110, 111] {
    for
      result in [
        chebyshev_theta_coeff(n, precision~),
        chebyshev_psi_coeff(n, precision~),
      ] {
      let bounds = result.unwrap()
      assert_eq(bounds.precision(), precision)
      let left = center.sub(bounds.lower_bound())
      let right = bounds.upper_bound().sub(center)
      assert_true(minimum <= left && left <= maximum)
      assert_true(minimum <= right && right <= maximum)
    }
  }
}

///|
// oracle: A
// source: Python integers in tools/chebyshev_bounds_test.py. At n=2^138
//   the prefix is 2^60 and the scaled numerator is even. The specified
//   radius is 1 + floor(H), larger than ceil(H) by exactly one.
// shares: the BinCoeff bridge and a shift construct the exact power of two.
test "a negative radius shift retains the extra unit after exact division" {
  let n = BinCoeff::from_kernel(Coeff::one().shift_left(138))
  for
    result in [
      chebyshev_theta_coeff(n, precision=140),
      chebyshev_psi_coeff(n, precision=140),
    ] {
    check_endpoints(
      result, 140, "0x7ffffffffffffffa8f2ce9d3187ba7a36fp3", "0x800000000000000570d3162ce784585c91p3",
    )
  }
}

///|
// oracle: A
// source: Python integer certificates in tools/chebyshev_bounds_test.py.
//   For 2^128 - 2^75 <= n < 2^128 the radius including both truncations
//   is between 2/16 and 3/16 of a 53-bit spacing. Above 2^128 the spacing
//   doubles. Use the outer end of each of the sixteen subintervals.
// shares: Coeff arithmetic and the BinCoeff bridge construct the inputs.
test "outer ends of the sixteen subintervals at a power of two" {
  let power = Coeff::one().shift_left(128)
  for tail in 0..<16 {
    let distance = if tail < 8 { 16 - tail } else { 15 - tail }
    let step = Coeff::from_uint64(distance.to_uint64()).shift_left(71)
    let base = power.sub_checked(step).unwrap()
    let n = BinCoeff::from_kernel(
      if tail < 8 {
        base
      } else {
        base.sub_checked(Coeff::one()).unwrap()
      },
    )
    let lo = if tail < 3 { "0xfffffffffffffp76" } else { "0x1fffffffffffffp75" }
    let hi = if tail > 12 { "0x10000000000001p76" } else { "0x1p128" }
    check_endpoints(chebyshev_theta_coeff(n), 53, lo, hi)
    check_endpoints(chebyshev_psi_coeff(n), 53, lo, hi)
  }
  // One more bit halves the spacing. Even a tail of 3 is now too close.
  let n = power.sub_checked(Coeff::from_uint64(13UL).shift_left(70)).unwrap()
  check_endpoints(
    chebyshev_psi_coeff(BinCoeff::from_kernel(n), precision=54),
    54,
    "0x1fffffffffffffp75",
    "0x1p128",
  )
}

///|
// oracle: A
// source: full Python integer radius and outward rounding. At t=128
//   the radius is between 300 and 301 leading-word units, with margin
//   320. At t=148 and 150 the margins are 2 and 1, respectively.
// shares: Coeff arithmetic and the BinCoeff bridge construct inputs.
test "both adaptive margins and the first positions across a boundary" {
  for
    (bits, p, delta, lo, hi, crossed_lo, crossed_hi) in [
      (
        128, 53, 300UL, "0x1fffffffffffffp75", "0x1p128", "0xfffffffffffffp76", "0x10000000000001p76",
      ),
      (
        128, 53, 320UL, "0x1fffffffffffffp75", "0x1p128", "0x1fffffffffffffp75",
        "0x1p128",
      ),
      (
        148, 61, 2UL, "0x1fffffffffffffffp87", "0x1p148", "0x1fffffffffffffffp87",
        "0x1p148",
      ),
      (
        150, 62, 1UL, "0x3fffffffffffffffp88", "0x1p150", "0x3fffffffffffffffp88",
        "0x1p150",
      ),
      (
        150, 62, 0UL, "0x3fffffffffffffffp88", "0x1p150", "0x1fffffffffffffffp89",
        "0x2000000000000001p89",
      ),
    ] {
    let one = Coeff::one()
    let power = one.shift_left(bits)
    let offset = Coeff::from_uint64(delta).shift_left(bits - 64)
    let left = power.sub_checked(one.shift_left(bits - p)).unwrap().add(offset)
    let right = power.sub_checked(offset.add(one)).unwrap()
    check_endpoints(
      chebyshev_theta_coeff(BinCoeff::from_kernel(left), precision=p),
      p,
      crossed_lo,
      hi,
    )
    check_endpoints(
      chebyshev_psi_coeff(BinCoeff::from_kernel(right), precision=p),
      p,
      lo,
      crossed_hi,
    )
  }
}

///|
// oracle: A
// source: at p=62, e=t-126 and Q=1. On either side of each cut the
//   leading words match. Round the full (C-1, C+2)*2^e across a
//   change in spacing. The second window starts at bit 152 or 192.
// shares: Coeff arithmetic and the BinCoeff bridge construct inputs.
test "a single retained bit changes the unit-radius endpoint" {
  let one = Coeff::one()
  for bits in [278, 318] {
    let gap = bits - 62
    let unit = one.shift_left(gap - 64)
    let low = one.shift_left(bits - 1).add(unit)
    let high = one.shift_left(bits).sub_checked(unit).unwrap()
    for
      (n, lo, hi) in [
        (
          low.sub_checked(one).unwrap(),
          "0x3fffffffffffffffp\{gap - 1}",
          "0x2000000000000001p\{gap}",
        ),
        (low, "0x1p\{bits - 1}", "0x2000000000000001p\{gap}"),
        (
          high.sub_checked(one).unwrap(),
          "0x3fffffffffffffffp\{gap}",
          "0x1p\{bits}",
        ),
        (high, "0x3fffffffffffffffp\{gap}", "0x2000000000000001p\{gap + 1}"),
      ] {
      let x = BinCoeff::from_kernel(n)
      check_endpoints(chebyshev_theta_coeff(x, precision=62), 62, lo, hi)
      check_endpoints(chebyshev_psi_coeff(x, precision=62), 62, lo, hi)
    }
  }
}

///|
// oracle: A
// source: Python integer certificates in tools/chebyshev_bounds_test.py.
//   For t=256 just below 2^256 the magnitude lies between 2^138 and
//   2^139. At center shifts 138 and 139 the scaled radii are 2 and 1.
//   The two midpoint inputs at t=146 and 148 are more than twice the
//   radius away from either outward endpoint.
// shares: Coeff arithmetic and the BinCoeff bridge construct the inputs.
test "scaled unit radius and the last one-word prefix" {
  let one = Coeff::one()
  let power = one.shift_left(256)
  for precision in [53, 54] {
    // Exactly one center unit above a representable value. Subtracting
    // two units crosses it, whereas subtracting one lands on it.
    let base = power.sub_checked(one.shift_left(256 - precision)).unwrap()
    let n = BinCoeff::from_kernel(base.add(one.shift_left(192 - precision)))
    check_endpoints(
      chebyshev_theta_coeff(n, precision~),
      precision,
      "0x1fffffffffffffp203",
      "0x1p256",
    )
  }
  for (e, hi) in [(139, "0x10000000000001p204"), (140, "0x1p256")] {
    let n = BinCoeff::from_kernel(power.sub_checked(one.shift_left(e)).unwrap())
    check_endpoints(chebyshev_psi_coeff(n), 53, "0x1fffffffffffffp203", hi)
  }
  for
    (bits, p, lo, hi) in [
      (146, 60, "0xfffffffffffffffp86", "0x1p146"),
      (148, 61, "0x1fffffffffffffffp87", "0x1p148"),
    ] {
    let n = one
      .shift_left(bits)
      .sub_checked(one.shift_left(bits - p - 1))
      .unwrap()
    check_endpoints(
      chebyshev_psi_coeff(BinCoeff::from_kernel(n), precision=p),
      p,
      lo,
      hi,
    )
  }
}

///|
// oracle: A
// source: for a 53-bit all-ones prefix at t=2^30 the adjacent multiples
//   of 2^(t-53) are the largest finite value and 2^t, which overflows.
// shares: Coeff::from_uint64 builds the two unrounded coefficients.
test "adjacent prefix endpoints at the exponent limit" {
  check_endpoints(
    directed_bounds(
      Coeff::from_uint64(0x1fffffffffffffUL),
      Coeff::from_uint64(0x20000000000000UL),
      1073741771,
      53,
    ),
    53,
    "0x1fffffffffffffp1073741771",
    "inf",
  )
}

///|
// oracle: A
// source: n = 2^4096 +/- 1. The Lee and Nosal radius is between 2^2047
//   and 2^2070. The adjacent representable values on either side of 2^4096
//   are therefore the two outward endpoints at one and 53 bits.
// shares: BinCoeff::parse builds the two inputs.
test "discarded center tails across a power of two" {
  for hex in ["f".repeat(1024), "1" + "0".repeat(1023) + "1"] {
    let n = BinCoeff::parse(hex, radix=16).unwrap()
    check_endpoints(
      chebyshev_theta_coeff(n, precision=1),
      1,
      "0x1p4095",
      "0x1p4097",
    )
    check_endpoints(
      chebyshev_psi_coeff(n),
      53,
      "0x1fffffffffffffp4043",
      "0x10000000000001p4044",
    )
  }
}

///|
// oracle: A
// source: valid endpoint precisions are 1..=2^28. At 2^64 the radius
//   is between 307553212756 and 313704277010, as above. The endpoints
//   are therefore finite at the maximum precision.
// shares: BinCoeff::parse builds the inputs.
test "precision limits on every route" {
  let n = BinCoeff::parse("10000000000000000", radix=16).unwrap()
  for precision in [0, -1, 268435457, 2147483647] {
    assert_true(chebyshev_theta(599UL, precision~) is Err(_))
    assert_true(chebyshev_psi(18446744073709551615UL, precision~) is Err(_))
    assert_true(chebyshev_theta_coeff(n, precision~) is Err(_))
    assert_true(chebyshev_psi_coeff(n, precision~) is Err(_))
  }
  let precision = @binary.binary_precision_max
  let result = chebyshev_theta_coeff(n, precision~).unwrap()
  assert_eq(result.precision(), precision)
  assert_true(result.lower_bound().is_finite())
  assert_true(result.upper_bound().is_finite())
}

///|
// oracle: A
// source: Python integer arithmetic in tools/chebyshev_bounds_test.py.
//   At t=276 and p=61, e=w=151 and Q=1. The interval crosses 2^276,
//   so the spacing above that power is twice the spacing below it.
// shares: BinCoeff::parse builds the input.
test "unit radius after an inconclusive prefix at 61 bits" {
  let n = BinCoeff::parse("f".repeat(69), radix=16).unwrap()
  for
    result in [
      chebyshev_theta_coeff(n, precision=61),
      chebyshev_psi_coeff(n, precision=61),
    ] {
    check_endpoints(
      result, 61, "0x1fffffffffffffffp215", "0x1000000000000001p216",
    )
  }
}

///|
// oracle: A
// source: CPython integers for n=2^bits-1. With e=s-40, Q is the
//   unshifted product (1+isqrt(P))*82105250*B*D. At 2^28 bits,
//   B exceeds 2^32 but B*D fits one word. At 2^28+14 it does not.
// shares: Coeff::to_radix_string reads the result.
test "wide radius combines its logarithms across the one-word limit" {
  // Only the leading word is necessary, even at the maximum precision.
  let head = 0xffff_ffff_ffff_ffffUL
  for
    (bits, s, j, expected) in [
      (268435456, 134217697, 27, "27269cd012f38b5f894ca3800000000"),
      (268435457, 134217698, 28, "1baf0eace648c448fff117c536e1660"),
      (268435470, 134217704, 28, "27269d12241c7a40ad3cc5800000000"),
      (536870898, 268435418, 28, "9c9a733239ee1547bc35bd800000000"),
    ] {
    let radius = wide_radius(head, bits, s, j, s - 40)
    assert_eq(radius.to_radix_string(16), expected)
  }
}
