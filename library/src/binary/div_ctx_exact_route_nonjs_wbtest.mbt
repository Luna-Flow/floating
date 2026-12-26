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

///|
// oracle: A
// source: integer arithmetic by hand with CPython (the dividend N, the divisor D, the expected quotient N / D when it is exact and below 2^64, and the gap N.bit_length() - D.bit_length() passed to the helper); the candidate rows follow the Newton inverse modulo 2^64 computed in Python, library-ran: no
// shares: BinCoeff::parse and to_kernel build the operands
test "the low-word quotient: exact quotients of 1 to 63 bits, and the candidates that the width filter or the product rejects" {
  let rows : Array[(String, String, String, Int32, UInt64?)] = [
    (
      "quotient 1",
      "1002091647748241930219385873477210150927",
      "1002091647748241930219385873477210150927",
      0,
      Some(1UL),
    ),
    (
      "40-bit exact",
      "781768769160862906194440034909247290648242671609209",
      "1002091647748241930219385873477210150927",
      40,
      Some(780136997367UL),
    ),
    (
      "62-bit exact",
      "2392823034605198410373090099671280788092881037160989843714",
      "1002091647748241930219385873477210150927",
      61,
      Some(2387828538419625182UL),
    ),
    (
      "63-bit exact at gap 62",
      "4621332041103442713442492395549573241628957753017527380823",
      "1002091647748241930219385873477210150927",
      62,
      Some(4611686018427400249UL),
    ),
    (
      "inexact, candidate passes the width filter, rejected by the product",
      "2392823034605198410373090099671280788134093659157270583629",
      "1002091647748241930219385873477210150927",
      61,
      None,
    ),
    (
      "zero low limb of the dividend",
      "1606938044258990275541962092341162602522202993782792835301376",
      "1002091647748241930219385873477210150927",
      71,
      None,
    ),
    ("even divisor", "12", "6", 1, None),
    (
      "inexact, candidate fails the width filter",
      "781768769160862906194440034909247290648242671609210",
      "1002091647748241930219385873477210150927",
      40,
      None,
    ),
  ]
  for row in rows {
    let (label, n_text, d_text, gap, expected) = row
    let n = BinCoeff::parse(n_text).unwrap().to_kernel()
    let d = BinCoeff::parse(d_text).unwrap().to_kernel()
    assert_eq(n.bit_length() - d.bit_length(), gap, msg=label)
    assert_eq(binary_div_low_word_quotient(n, d, gap), expected, msg=label)
  }
}

///|
// oracle: A
// source: integer identities. D = 2^320 + 37 is odd and greater than 1, so D divides D*q but neither D*q + 2 nor D*q + 2^(64*(k+1)). The latter leaves every word of the low test unchanged.
// shares: core BigInt constructs the integers independently. BinCoeff::parse and to_kernel convert the inputs and the expected quotient.
test "exact div_ctx low words: all-ones quotients and a remainder above the inspected words" {
  let one = BigInt::from_int(1)
  let d = (one << 320) + BigInt::from_int(37)
  let coeff = fn(x : BigInt) {
    BinCoeff::parse(x.to_string()).unwrap().to_kernel()
  }
  let divisor = coeff(d)
  for k in 1..<=4 {
    let q = (one << (64 * k)) - one
    let n = d * q
    let dividend = coeff(n)
    assert_eq(dividend.bit_length() - divisor.bit_length(), 64 * k - 1)
    let exact = binary_div_low_words_quotient(dividend, divisor, k).unwrap()
    assert_eq(exact.compare(coeff(q)), 0)
    for extra in [one << 1, one << (64 * (k + 1))] {
      assert_true(
        binary_div_low_words_quotient(coeff(n + extra), divisor, k) is None,
      )
    }
  }
}

///|
// oracle: A
// source: integer identities. The odd divisor D > 1 divides D*q but cannot divide a power of two. Adding 2^(64*(k+1)) leaves every inspected word unchanged. A quotient with bit 64*k+h set exceeds the permitted width.
// shares: core BigInt constructs the integers independently. BinCoeff::parse and to_kernel convert the inputs and the expected quotient.
test "exact div_ctx low words: partial high words, full windows and misleading prefixes" {
  let one = BigInt::from_int(1)
  let d = (BigInt::from_int(3) << 511) + (one << 128) - one
  let coeff = fn(x : BigInt) {
    BinCoeff::parse(x.to_string()).unwrap().to_kernel()
  }
  let divisor = coeff(d)
  // (gap, complete words, permitted bits in the next word)
  let rows = [
    (63, 1, 0),
    (64, 1, 1),
    (119, 1, 56),
    (120, 2, 0),
    (127, 2, 0),
    (128, 2, 1),
    (192, 3, 1),
    (255, 4, 0),
    (256, 4, 1),
    (320, 5, 1),
    (384, 6, 1),
    (503, 7, 56),
    (504, 8, 0),
    (511, 8, 0),
  ]
  for (gap, k, h) in rows {
    let q = (one << gap) + (one << 61) - one
    let n = d * q
    let probe = fn(value : BigInt) {
      binary_div_low_words_quotient(coeff(value), divisor, k, top_bits=h)
    }
    assert_eq(coeff(n).bit_length() - divisor.bit_length(), gap)
    assert_eq(probe(n).unwrap().compare(coeff(q)), 0)
    assert_true(probe(n + (one << 1)) is None)
    assert_true(probe(n + (one << (64 * (k + 1)))) is None)
    assert_true(probe(d * ((one << (64 * k + h)) + one)) is None)
  }
}
