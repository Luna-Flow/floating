///|
/// Exact (a * 2^128 + b) * 2^e, where a and b are hexadecimal.
fn prefix_div_input(a : String, b : String, e : Int32) -> @binary.Binary {
  let hex = a + "0".repeat(32 - b.length()) + b
  let c = @binary.BinCoeff::parse(hex, radix=16).unwrap()
  @binary.Binary::make(c, e, c.bit_length())
}

///|
/// lo and hi are the adjacent magnitudes, equal for an exact quotient.
/// The two Boolean choices select hi for the two nearest modes.
fn prefix_div_choices(
  x : @binary.Binary,
  y : @binary.Binary,
  p : Int32,
  lo : String,
  hi : String,
  even_hi : Bool,
  away_hi : Bool,
) -> Unit raise {
  let modes : Array[@binary.BinaryRoundingMode] = [
    RoundTiesToEven,
    RoundTiesToAway,
    RoundTowardZero,
    RoundTowardPositive,
    RoundTowardNegative,
  ]
  for sx in [false, true] {
    for sy in [false, true] {
      let a = if sx { x.neg() } else { x }
      let b = if sy { y.neg() } else { y }
      let negative = sx != sy
      let choose = [even_hi, away_hi, false, !negative, negative]
      for i in 0..<modes.length() {
        let ctx = @binary.BinaryContext::new(precision=p, rounding=modes[i])
        let (q, flags) = div_ctx(a, b, ctx)
        let magnitude = if choose[i] { hi } else { lo }
        assert_eq(
          q.to_hex(),
          if negative {
            "-" + magnitude
          } else {
            magnitude
          },
        )
        assert_eq(q.precision(), p)
        assert_eq(flags.inexact(), lo != hi)
        assert_false(
          flags.overflow() || flags.underflow() || flags.not_computed(),
        )
        assert_false(flags.invalid_operation() || flags.division_by_zero())
      }
    }
  }
}

///|
// oracle: A
// source: Cancel D = 2^128+3. At p=53 the integer divisions
//   (5*2^52)/3 and (3*2^53)/5 leave remainders 2 and 1 respectively.
//   Scaling by 2^(-16) or 2^16 only changes the displayed exponents.
// shares: Public constructors build the inputs. All answers are literals.
test "wide division rounds interior quotients in all five directions" {
  let x = prefix_div_input("5", "f", -7)
  let y = prefix_div_input("3", "9", 9)
  prefix_div_choices(x, y, 1, "0x1p-16", "0x1p-15", true, true)
  prefix_div_choices(y, x, 1, "0x1p15", "0x1p16", false, false)
  prefix_div_choices(
    x, y, 53, "0xd555555555555p-67", "0x1aaaaaaaaaaaabp-68", true, true,
  )
  prefix_div_choices(
    y, x, 53, "0x13333333333333p-37", "0x4cccccccccccdp-35", false, false,
  )
}

///|
// oracle: A
// source: 1 +/- 2/D for D = 2^128+3 lies strictly within half a step
//   of 1. The steps on the two sides differ by a factor of two.
//   With D = 2^192-1 both leading words are all ones in (D-2)/D.
// shares: Public constructors build the inputs. All answers are literals.
test "wide division distinguishes exact quotients from matching prefixes" {
  let d = prefix_div_input("1", "3", 0)
  let prev = "0x1fffffffffffffp-53"
  let next = "0x10000000000001p-52"
  for p in [1, 53] {
    prefix_div_choices(d, d, p, "0x1p0", "0x1p0", false, false)
  }
  let a = prefix_div_input("1", "1", 0)
  let b = prefix_div_input("1", "5", 0)
  prefix_div_choices(a, d, 53, prev, "0x1p0", true, true)
  prefix_div_choices(b, d, 53, "0x1p0", next, false, false)
  let u = prefix_div_input("f".repeat(16), "f".repeat(31) + "d", 0)
  let v = prefix_div_input("f".repeat(16), "f".repeat(32), 0)
  prefix_div_choices(u, v, 53, prev, "0x1p0", true, true)
}

///|
// oracle: A
// source: For D = 2^128+3 take ((2^p+1)D + t)/(D*2^p), t = -2, 0, 2.
//   The midpoint rounds to 2 at p=1 and to 1 at p=53 under ties-to-even.
// shares: Public constructors build the inputs. All answers are literals.
test "wide division resolves both sides of a midpoint and a carry to two" {
  let d1 = prefix_div_input("1", "3", 1)
  let d53 = prefix_div_input("1", "3", 53)
  for
    (low, last, above, at_least_half) in [
      ("7", "1", false, false),
      ("9", "3", false, true),
      ("b", "5", true, true),
    ] {
    let a = prefix_div_input("3", low, 0)
    let b = prefix_div_input("20000000000001", "6000000000000" + last, 0)
    prefix_div_choices(a, d1, 1, "0x1p0", "0x1p1", at_least_half, at_least_half)
    prefix_div_choices(
      b, d53, 53, "0x1p0", "0x10000000000001p-52", above, at_least_half,
    )
  }
}

///|
// oracle: A
// source: cancel D=2^128+3. For p=1, e_max=2, 7/2 rounds to 4 and
//   7 rounds out of range. The normal threshold is 1/2. Rounding
//   5/12 up to 1/2 makes tininess depend on the detection mode.
// shares: public constructors build the inputs.
test "wide division at the upper and lower context limits" {
  let ctx = @binary.BinaryContext::new(precision=1, e_max=2)
  let d = prefix_div_input("1", "3", 0)
  let (four, f) = div_ctx(prefix_div_input("7", "15", -1), d, ctx)
  assert_eq(four.to_hex(), "0x1p2")
  assert_true(f.inexact() && !f.overflow())
  let (inf, g) = div_ctx(prefix_div_input("7", "15", 0), d, ctx)
  assert_eq(inf.to_hex(), "inf")
  assert_true(g.inexact() && g.overflow())
  for before in [false, true] {
    let tiny = @binary.BinaryContext::new(
      precision=1,
      e_max=2,
      tininess=if before { BeforeRounding } else { AfterRounding },
    )
    let (half, h) = div_ctx(
      prefix_div_input("5", "f", -2),
      prefix_div_input("3", "9", 0),
      tiny,
    )
    assert_eq(half.to_hex(), "0x1p-1")
    assert_true(h.inexact())
    assert_eq(h.underflow(), before)
  }
}

///|
// oracle: A
// source: IEEE 754-2019 sections 6 and 7. In binary16 the smallest positive
//   step is 2^-24. Its negative half rounds to -0. The value (5/3)*2^16 overflows.
// shares: Public constructors build the operands only.
test "wide division preserves special values and the binary16 limits" {
  let c = @binary.BinaryContext::binary16()
  let d = prefix_div_input("1", "3", 0)
  let (z, t) = div_ctx(prefix_div_input("1", "3", -25).neg(), d, c)
  assert_eq(z.to_hex(), "-0x0p0")
  assert_true(t.underflow() && t.inexact())
  let (h, o) = div_ctx(
    prefix_div_input("5", "f", 16),
    prefix_div_input("3", "9", 0),
    c,
  )
  assert_eq(h.to_hex(), "inf")
  assert_true(o.overflow() && o.inexact())
  let (inf, f) = div_ctx(d, @binary.Binary::negative_zero(), c)
  assert_eq(inf.to_hex(), "-inf")
  assert_true(f.division_by_zero() && !f.inexact())
  let (nan, g) = div_ctx(@binary.Binary::signaling_nan(), d, c)
  assert_true(nan.is_quiet_nan() && g.invalid_operation())
  let (zero, exact) = div_ctx(d, @binary.Binary::inf(negative=true), c)
  assert_eq(zero.to_hex(), "-0x0p0")
  assert_eq(exact, @binary.BinaryFlags::new())
}
