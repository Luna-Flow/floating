///|
fn pb_bin(x : Double) -> @binary.Binary {
  @binary.Binary::from_double(x)
}

///|
fn pb_box(lo : Double, hi : Double) -> Interval {
  Interval::from_bounds(pb_bin(lo), pb_bin(hi))
}

///|
/// A decimal constant parsed at `precision` bits (the parse error is a test failure).
fn pb_const(text : String, precision : Int32) -> @binary.Binary {
  match @binary.Binary::from_string(text, precision~) {
    Ok(value) => value
    Err(_) => abort("constant does not parse: " + text)
  }
}

///|
/// `lo <= value < next_up(lo)`: the pair is the directed enclosure of `value` at 53 bits.
fn pb_adjacent(
  lo : @binary.Binary,
  hi : @binary.Binary,
  value : @binary.Binary,
) -> Bool {
  let ctx = @binary.BinaryContext::new(precision=53)
  lo.compare(value) <= 0 &&
  hi.compare(value) >= 0 &&
  hi.compare(lo.next_up_ctx(ctx).0) == 0
}

///|
// oracle: A
// source: x^3 = 2 has the real root 2^(1/3) = 1.2599210498948731647672106072782283505702514647015... (CPython decimal, 80 digits: exp(ln(2) / 3)); the hull of the preimage of the point 2 under x^3 is the pair of adjacent 53-bit floats around it; x^3 = 8 and x^5 in [32, 243] and x^-3 = 8 and x^-2 = 4 are worked by hand (2, [2, 3], 1/2, +-1/2)
// shares: pb_const (Binary::from_string) and Binary::next_up_ctx build and compare the values; pown_rev is the code under test
test "pown_rev: the roots of a point are the adjacent floats around the real root" {
  let r = pb_box(2.0, 2.0).pown_rev(3)
  assert_true(
    pb_adjacent(
      r.lo_,
      r.hi_,
      pb_const("1.2599210498948731647672106072782283505702514647015", 200),
    ),
  )
  assert_true(pb_box(8.0, 8.0).pown_rev(3) == pb_box(2.0, 2.0))
  assert_true(pb_box(32.0, 243.0).pown_rev(5) == pb_box(2.0, 3.0))
  assert_true(pb_box(8.0, 8.0).pown_rev(-3) == pb_box(0.5, 0.5))
  assert_true(pb_box(4.0, 4.0).pown_rev(-2) == pb_box(-0.5, 0.5))
  // the negative odd root is the mirror image of the positive one
  let m = pb_box(-2.0, -2.0).pown_rev(3)
  assert_true(
    m.hi_.neg().compare(r.lo_) == 0 && m.lo_.neg().compare(r.hi_) == 0,
  )
}

///|
// oracle: A
// source: x^4 = 3 has the real roots +-3^(1/4); the hull of the preimage is [-RU(3^(1/4)), RU(3^(1/4))]; with the exact rational power of 3 (the fourth power of a 53-bit float has at most 212 bits, a 300-bit product is exact) the upper end satisfies hi^4 > 3 and the float below it has a fourth power below 3; cosh x = 2 has x = +-acosh 2 = +-1.31695789692481670862504634730796844402698197146751... (CPython decimal: ln(2 + sqrt(3)))
// shares: Binary::mul_ctx at 300 bits (exact products), pb_const; pown_rev and cosh_rev are the code under test
test "pown_rev and cosh_rev: even roots and acosh of a point are one unit wide" {
  let ctx = @binary.BinaryContext::new(precision=300)
  let fourth = fn(x : @binary.Binary) {
    let s = x.mul_ctx(x, ctx).0
    s.mul_ctx(s, ctx).0
  }
  let r = pb_box(3.0, 3.0).pown_rev(4)
  assert_true(r.lo_.neg().compare(r.hi_) == 0)
  assert_true(fourth(r.hi_).compare(pb_bin(3.0)) > 0)
  let below = r.hi_.next_down_ctx(@binary.BinaryContext::new(precision=53)).0
  assert_true(fourth(below).compare(pb_bin(3.0)) < 0)
  let c = pb_box(2.0, 2.0).cosh_rev()
  let target = pb_const(
    "1.3169578969248167086250463473079684440269819714675164797684722569", 200,
  )
  assert_true(c.lo_.neg().compare(c.hi_) == 0)
  assert_true(c.hi_.compare(target) >= 0)
  assert_true(
    c.hi_.next_down_ctx(@binary.BinaryContext::new(precision=53)).0.compare(
      target,
    ) <
    0,
  )
}

///|
// oracle: A
// source: asin(1/4) = 0.2526802551420786534856574369937109722521937330968..., asin(3/4) = 0.8480620789814810080529443389984180800733662132631..., acos(3/4) = 0.7227342478134156111783773526413333620252184864244..., acos(1/4) = 1.3181160716528179657456642546460404698463909665907... (CPython decimal, 80 digits, atan series); sinRev([1/4, 3/4]) on the prior [0, 1] is [asin 1/4, asin 3/4] and cosRev([1/4, 3/4]) on the prior [0, 2] is [acos 3/4, acos 1/4], each end rounded outward to 53 bits
// shares: pb_const and Binary::next_up_ctx; sin_rev and cos_rev are the code under test
test "sin_rev and cos_rev: each end is the directed rounding of its own arcsine" {
  let s = pb_box(0.25, 0.75).sin_rev(x=pb_box(0.0, 1.0))
  assert_true(
    pb_adjacent(
      s.lo_,
      s.lo_.next_up_ctx(@binary.BinaryContext::new(precision=53)).0,
      pb_const("0.25268025514207865348565743699371097225219373309683", 200),
    ),
  )
  let ctx = @binary.BinaryContext::new(precision=53)
  let a25 = pb_const(
    "0.25268025514207865348565743699371097225219373309683", 200,
  )
  let a75 = pb_const(
    "0.84806207898148100805294433899841808007336621326311", 200,
  )
  assert_true(
    s.lo_.compare(a25) <= 0 && s.lo_.next_up_ctx(ctx).0.compare(a25) > 0,
  )
  assert_true(
    s.hi_.compare(a75) >= 0 && s.hi_.next_down_ctx(ctx).0.compare(a75) < 0,
  )
  let c = pb_box(0.25, 0.75).cos_rev(x=pb_box(0.0, 2.0))
  let b75 = pb_const(
    "0.72273424781341561117837735264133336202521848642444", 200,
  )
  let b25 = pb_const("1.3181160716528179657456642546460404698463909665907", 200)
  assert_true(
    c.lo_.compare(b75) <= 0 && c.lo_.next_up_ctx(ctx).0.compare(b75) > 0,
  )
  assert_true(
    c.hi_.compare(b25) >= 0 && c.hi_.next_down_ctx(ctx).0.compare(b25) < 0,
  )
}

///|
fn pb_big(digits : String) -> @binary.BinCoeff {
  let mut acc = @binary.BinCoeff::from_uint64(0UL)
  for ch in digits {
    acc = coeff_add(
      coeff_mul(acc, @binary.BinCoeff::from_uint64(10UL)),
      @binary.BinCoeff::from_uint64((ch.to_int() - 48).to_uint64()),
    )
  }
  acc
}

///|
let pb_pi_digits : String = "31415926535897932384626433832795028841971693993751058209749445923078164062862092"

///|
/// Index `k` of `k pi / 2` nearest above (`ceil`) or below the integer `v`, from integer arithmetic on
/// the 80 digits of pi: `2 v / pi = 2 v 10^79 / P`.
fn pb_quarter_index(v : Int64, ceil : Bool) -> SignedBinCoeff {
  let negative = v < 0L
  let magnitude = if negative {
    (-(v + 1L)).reinterpret_as_uint64() + 1UL
  } else {
    v.reinterpret_as_uint64()
  }
  let scale = pb_big("1" + "0".repeat(79))
  let numerator = coeff_mul(
    coeff_mul(
      @binary.BinCoeff::from_uint64(2UL),
      @binary.BinCoeff::from_uint64(magnitude),
    ),
    scale,
  )
  let (q, r) = coeff_div_rem(numerator, pb_big(pb_pi_digits))
  let inexact = !coeff_is_zero(r)
  let bump = if negative { !ceil } else { ceil }
  signed_coeff_from_parts(
    negative,
    if bump && inexact {
      coeff_increment(q)
    } else {
      q
    },
  )
}

///|
// oracle: A
// source: the number of quarter turns k with k pi / 2 inside [lo, hi] is ceil(2 lo / pi) ..= floor(2 hi / pi); computed here in integer arithmetic from the 80 digits of pi (CPython decimal) for integer bounds from 4 to 10^15
// shares: coeff_div_rem, coeff_mul, signed_coeff_from_parts (the exact-integer helpers of the package); trig_critical_indices and trig_quotient_round are the code under test
test "trig_critical_indices: the quarter-turn range of integer boxes" {
  let bounds : Array[(Int64, Int64)] = [
    (4L, 5L),
    (1L, 2L),
    (-1000L, 123456789L),
    (101L, 102L),
    (-7L, -1L),
    (1000000L, 1000002L),
    (-1000000000000000L, 1000000000000000L),
    (0L, 3L),
  ]
  for b in bounds {
    let x = Interval::from_bounds(
      @binary.Binary::from_double(b.0.to_double()),
      @binary.Binary::from_double(b.1.to_double()),
    )
    let (first, last) = trig_critical_indices(x)
    assert_true(signed_coeff_compare(first, pb_quarter_index(b.0, true)) == 0)
    assert_true(signed_coeff_compare(last, pb_quarter_index(b.1, false)) == 0)
  }
}

///|
// oracle: A
// source: sin has its maximum 1 at pi/2 + 2 pi n and its minimum -1 at 3 pi/2 + 2 pi n: [1.5, 1.6] contains pi/2 = 1.5707963..., [4.7, 4.8] contains 3 pi/2 = 4.71238898..., [101.5, 102.5] contains 65 pi/2 = 102.1018...; the hull ends are then exactly +-1
// shares: Interval::from_bounds; sin and cos are the code under test
test "sin: a box that contains a critical point reaches +-1 exactly" {
  assert_true(pb_box(1.5, 1.6).sin().hi_.compare(pb_bin(1.0)) == 0)
  assert_true(pb_box(4.7, 4.8).sin().lo_.compare(pb_bin(-1.0)) == 0)
  assert_true(pb_box(101.5, 102.5).sin().hi_.compare(pb_bin(1.0)) == 0)
  assert_true(pb_box(-0.1, 0.1).cos().hi_.compare(pb_bin(1.0)) == 0)
}

///|
// oracle: A
// source: x^y over a box of positive bases: the corner holding the minimum and the one holding the maximum worked by hand for each sign class of the exponent and each side of 1: [2,3]^[2,3] = [4,27]; [2,4]^[-2,-1] = [1/16, 1/2]; [1/4,1/2]^[1,2] = [1/16, 1/2]; [1/2,2]^[-2,3] = [1/8, 8] (exponent straddling 0: min at (1/2, 3) and (2, -2), max at (1/2, -2) and (2, 3)); [9,9]^[1/2,1/2] = [3,3]
// shares: pb_box; pow and try_pow are the code under test
test "pow: the corner that holds each extreme, by sign class of the exponent" {
  assert_true(pb_box(2.0, 3.0).pow(pb_box(2.0, 3.0)) == pb_box(4.0, 27.0))
  assert_true(pb_box(2.0, 4.0).pow(pb_box(-2.0, -1.0)) == pb_box(0.0625, 0.5))
  assert_true(pb_box(0.25, 0.5).pow(pb_box(1.0, 2.0)) == pb_box(0.0625, 0.5))
  assert_true(pb_box(0.5, 2.0).pow(pb_box(-2.0, 3.0)) == pb_box(0.125, 8.0))
  assert_true(pb_box(9.0, 9.0).pow(pb_box(0.5, 0.5)) == pb_box(3.0, 3.0))
  // exponent straddling 0, each of the four corners decides one end: [2,4]^[-1,1] has its minimum
  // at (4, -1) = 1/4 (not at (2, 1) = 2) and its maximum at (4, 1) = 4; [1/4,1/2]^[-1,1] has its
  // minimum at (1/4, 1) = 1/4 and its maximum at (1/4, -1) = 4 (not at (1/2, 1) = 1/2)
  assert_true(pb_box(2.0, 4.0).pow(pb_box(-1.0, 1.0)) == pb_box(0.25, 4.0))
  assert_true(pb_box(0.25, 0.5).pow(pb_box(-1.0, 1.0)) == pb_box(0.25, 4.0))
  // base below 1 and exponent below 0: min at (xh, yh), max at (xl, yl)
  assert_true(pb_box(0.25, 0.5).pow(pb_box(-2.0, -1.0)) == pb_box(2.0, 16.0))
  // base above 1, exponent above 0: min at (xl, yl), max at (xh, yh)
  assert_true(pb_box(2.0, 4.0).pow(pb_box(1.0, 2.0)) == pb_box(2.0, 16.0))
}

///|
// oracle: A
// source: the cache returns what the computation returned for the same key and computes again for another working precision, another key or another precision of an operand; the counter is the number of computations
// shares: nothing but PowCache and PowEnc (the code under test)
test "PowCache: one computation per key" {
  let cache = PowCache::new()
  let mut count = 0
  let a = pb_bin(3.0)
  let b = pb_bin(5.0)
  let enc = fn(w : Int32) {
    count += 1
    {
      lo: pb_bin(w.to_double()),
      lo_open: false,
      hi: pb_bin(w.to_double()),
      hi_open: false,
      clamped: false,
    }
  }
  let e1 = cache.enclosure(0, a, b, 64, fn() { enc(64) })
  let e2 = cache.enclosure(0, a, b, 64, fn() { enc(64) })
  assert_true(count == 1 && e1.lo.compare(e2.lo) == 0)
  let _ = cache.enclosure(0, a, b, 128, fn() { enc(128) })
  assert_true(count == 2)
  let _ = cache.enclosure(1, a, b, 64, fn() { enc(65) })
  let _ = cache.enclosure(0, b, a, 64, fn() { enc(66) })
  assert_true(count == 4)
  let again = cache.enclosure(0, a, b, 128, fn() { enc(999) })
  assert_true(count == 4 && again.lo.compare(pb_bin(128.0)) == 0)
  let start = cache.start(0, a, b, 53, fn() { 117 })
  let start2 = cache.start(0, a, b, 53, fn() { 118 })
  let start3 = cache.start(0, a, b, 54, fn() { 119 })
  assert_true(start == 117 && start2 == 117 && start3 == 119)
}

///|
// oracle: A
// source: the end 1 * (pi / 2) + 0 = pi / 2 = 1.5707963267948966192313216916397514420985846996875529104874722961539... (CPython decimal); every enclosure contains it and the one at twice the working precision is narrower; asking again for a precision returns the stored enclosure
// shares: pb_const; rev_end_enclosure, RevEnd and RevContext are the code under test; certified_pi_interval builds the pi enclosure
test "rev_end_enclosure: one enclosure per working precision, narrower at the next" {
  let zero = @binary.Binary::zero(precision=1)
  let end : RevEnd = {
    m2: signed_coeff_from_int(1),
    sigma: 1,
    alpha: AlphaZero,
    s: zero,
    alpha_enc: Interval::exact(zero),
    rungs: [],
  }
  let rc : RevContext = {
    w0: 64,
    half_pi0: certified_pi_interval(64) * Interval::exact(pb_bin(0.5)),
    cap: 12,
  }
  let half_pi = pb_const(
    "1.5707963267948966192313216916397514420985846996875529104874722961539", 300,
  )
  let e0 = rev_end_enclosure(end, 64, rc)
  let e0_again = rev_end_enclosure(end, 64, rc)
  assert_true(end.rungs.length() == 1)
  assert_true(
    e0.lo_.compare(e0_again.lo_) == 0 && e0.hi_.compare(e0_again.hi_) == 0,
  )
  let e1 = rev_end_enclosure(end, 128, rc)
  assert_true(end.rungs.length() == 2)
  assert_true(e0.lo_.compare(half_pi) <= 0 && e0.hi_.compare(half_pi) >= 0)
  assert_true(e1.lo_.compare(half_pi) <= 0 && e1.hi_.compare(half_pi) >= 0)
  assert_true(e1.width().compare(e0.width()) < 0)
}

///|
// oracle: A
// source: cutting a directed decimal text to fewer significant digits: the dropped digits are zero (nothing to do), nonzero toward zero (truncate), nonzero away from zero (add one unit in the last place, with carry and a new decade after 99..9), worked by hand; the sign is kept
// shares: nothing; decimal_text_cut is the code under test
test "decimal_text_cut: truncation, rounding away, carry and a new decade" {
  assert_true(decimal_text_cut("1.2345e+3", 3, false) == "1.23e+3")
  assert_true(decimal_text_cut("1.2345e+3", 3, true) == "1.24e+3")
  assert_true(decimal_text_cut("1.2300e+3", 3, true) == "1.23e+3")
  assert_true(decimal_text_cut("9.999e+2", 2, true) == "1.0e+3")
  assert_true(decimal_text_cut("9.999e+2", 2, false) == "9.9e+2")
  assert_true(decimal_text_cut("1.0991e-5", 3, true) == "1.10e-5")
  assert_true(decimal_text_cut("-9.99e-5", 2, true) == "-1.0e-4")
  assert_true(decimal_text_cut("-9.99e-5", 2, false) == "-9.9e-5")
  assert_true(decimal_text_cut("9.9e+0", 1, true) == "1e+1")
  assert_true(decimal_text_cut("4.5e+0", 1, false) == "4e+0")
  assert_true(decimal_text_cut("1.5e+0", 3, true) == "1.5e+0")
}

///|
// oracle: A
// source: the contract of the portable text (IEEE 1788-2015 13.3 and the comment of `endpoint_text`): the text of a lower end read back downward is at most one ulp below the end and at most the end; with one digit fewer the same test fails (minimality); the independent formatter is `to_decimal_string_ctx` of `binary` for the digit count
// shares: Binary::from_string_ctx and to_decimal_string_ctx (the formatter and parser of `binary`); endpoint_text is the code under test
test "endpoint_text: the shortest outward text within one ulp" {
  let ctx_down = @binary.BinaryContext::new(
    precision=53,
    rounding=@binary.BinaryRoundingMode::RoundTowardNegative,
  )
  let ctx_up = @binary.BinaryContext::new(
    precision=53,
    rounding=@binary.BinaryRoundingMode::RoundTowardPositive,
  )
  let values = [
    pb_bin(0.1),
    pb_bin(1.0 / 3.0),
    pb_bin(123456.789),
    pb_bin(1.0e23),
    pb_bin(5.0e-324),
    pb_bin(2.0 / 3.0),
  ]
  for x in values {
    for upward in [false, true] {
      let ctx = if upward { ctx_up } else { ctx_down }
      let text = endpoint_text(x, upward, 53)
      let (r, _) = @binary.Binary::from_string_ctx(text, ctx).unwrap()
      let near = if upward {
        r.compare(x) == 0 || r.next_down_ctx(ctx).0.compare(x) <= 0
      } else {
        r.compare(x) == 0 || r.next_up_ctx(ctx).0.compare(x) >= 0
      }
      assert_true(near)
      // outward: the read-back is not on the wrong side of the value
      assert_true(if upward { r.compare(x) >= 0 } else { r.compare(x) <= 0 })
      // minimality: the text at one digit fewer is not close enough
      let digits = count_digits(text)
      if digits > 1 {
        let (shorter, _) = x.to_decimal_string_ctx(digits - 1, ctx)
        let (r2, _) = @binary.Binary::from_string_ctx(shorter, ctx).unwrap()
        let near2 = if upward {
          r2.compare(x) == 0 || r2.next_down_ctx(ctx).0.compare(x) <= 0
        } else {
          r2.compare(x) == 0 || r2.next_up_ctx(ctx).0.compare(x) >= 0
        }
        assert_true(!near2)
      }
    }
  }
}

///|
fn count_digits(text : String) -> Int32 {
  let mut n = 0
  let mut in_mantissa = true
  for ch in text {
    if ch == 'e' {
      in_mantissa = false
    }
    if in_mantissa && ch >= '0' && ch <= '9' {
      n += 1
    }
  }
  // the digits of the mantissa without leading zeros (a text such as 0.001 has fewer significant ones)
  let mut leading = 0
  let mut seen = false
  for ch in text {
    if ch == 'e' {
      break
    }
    if ch >= '1' && ch <= '9' {
      seen = true
    }
    if !seen && ch == '0' {
      leading += 1
    }
  }
  n - leading
}

///|
// oracle: A
// source: the quotient 2 value / pi worked by hand for the deliberately coarse enclosure [3, 4] of pi, so that the two pi bounds give different integers: 2 * 1.5 / 4 = 3/4 (floor 0, ceiling 1) and 2 * 1.5 / 3 = 1; for -1.5 the values are -3/4 (divide by 4) and -1 (divide by 3). A lower bound of the quotient divides a nonnegative value by the larger pi and a negative one by the smaller; an upper bound the other way
// shares: signed_coeff_from_int, signed_coeff_compare (exact-integer helpers); trig_quotient_round is the code under test
test "trig_quotient_round: the pi bound that decides the last bit" {
  let pi_lower = pb_bin(3.0)
  let pi_upper = pb_bin(4.0)
  let check = fn(
    v : Double,
    upper : Bool,
    ceil : Bool,
    expected : Int32,
  ) raise {
    let r = trig_quotient_round(pb_bin(v), pi_lower, pi_upper, upper~, ceil~)
    assert_true(signed_coeff_compare(r, signed_coeff_from_int(expected)) == 0)
  }
  // positive value: lower bound uses pi_upper (3/4), upper bound uses pi_lower (1)
  check(1.5, false, false, 0)
  check(1.5, false, true, 1)
  check(1.5, true, false, 1)
  check(1.5, true, true, 1)
  // negative value: lower bound uses pi_lower (-1), upper bound uses pi_upper (-3/4)
  check(-1.5, false, false, -1)
  check(-1.5, false, true, -1)
  check(-1.5, true, false, -1)
  check(-1.5, true, true, 0)
}
