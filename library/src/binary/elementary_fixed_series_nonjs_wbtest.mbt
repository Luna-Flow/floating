///|
fn series_big(value : Coeff) -> BigInt {
  let mut result = BigInt::from_int(0)
  let mut i = (value.bit_length() + 63) / 64 - 1
  while i >= 0 {
    result = (result << 64) + BigInt::from_uint64(bin_coeff_word(value, i))
    i -= 1
  }
  result
}

///|
let series_rng : FixedArray[UInt64] = FixedArray::make(1, 0x9E3779B97F4A7C15UL)

///|
fn series_random(bits : Int32) -> Coeff {
  let limbs = (bits + 63) / 64
  let words = FixedArray::make(limbs, 0UL)
  for i in 0..<limbs {
    let mut x = series_rng[0]
    x = x ^ (x << 13)
    x = x ^ (x >> 7)
    x = x ^ (x << 17)
    series_rng[0] = x
    words[i] = x
  }
  let top = (bits - 1) % 64
  let mask = if top == 63 {
    0xFFFFFFFFFFFFFFFFUL
  } else {
    (1UL << (top + 1)) - 1UL
  }
  words[limbs - 1] = (words[limbs - 1] & mask) | (1UL << top)
  bin_coeff_from_words(words, limbs)
}

///|
/// The recurrence of `fixed_series_run` written with `BigInt` from its
/// statement alone: `t_i = floor(floor(t_{i-1} M / 2^shift) / d(i))`, each term
/// added to `sums[i mod classes]`, stopping at the first `t_i < 2^stop_bits`.
fn series_reference(
  term0 : BigInt,
  multiplier : BigInt,
  shift : Int32,
  classes : Int32,
  stop_bits : Int32,
  add_last : Bool,
  max_index : Int32,
  divisor : (Int32) -> UInt64,
) -> (Array[BigInt], BigInt, Int32)? {
  let sums = Array::makei(classes, fn(i) {
    if i == 0 {
      term0
    } else {
      BigInt::from_int(0)
    }
  })
  let stop = BigInt::from_int(1) << stop_bits
  let mut term = term0
  let mut index = 0
  while index < max_index {
    index += 1
    term = ((term * multiplier) >> shift) / BigInt::from_uint64(divisor(index))
    let last = term < stop
    if add_last || !last {
      sums[index % classes] = sums[index % classes] + term
    }
    if last {
      return Some((sums, term, index))
    }
  }
  None
}

///|
// oracle: A
// source: the recurrence of fixed_series_run written from its statement on moonbitlang/core BigInt (multiplication, shift, division of another implementation), operands from a fixed xorshift seed
// shares: bin_coeff_word, bin_coeff_from_words, Coeff::bit_length, Coeff::one, Coeff::zero, Coeff::from_uint64, Coeff::shift_left, Coeff::sub_checked and Coeff::compare, which only build the operands and turn them and the results into BigInt (a wrong one would show as a mismatch of the checked values, since both sides are built from the same operands)
test "fixed_series_run equals the recurrence on BigInt over shifts, classes and sizes" {
  let mut runs = 0
  let mut some = 0
  // the shift hits 0, below, at and above limb boundaries; the multiplier sizes
  // cover zero, a short multiplier, the full width, 2^shift and 2^shift - 1
  for term_bits in [1, 2, 53, 64, 65, 128, 130, 600, 2100] {
    for
      shift in [term_bits - 1, term_bits, 63, 64, 65, 127, 128, term_bits + 33] {
      if shift < 1 {
        continue
      }
      for multiplier_kind in 0..<5 {
        let multiplier = match multiplier_kind {
          0 => Coeff::zero()
          1 => series_random(Int32::max(shift / 3, 1))
          2 => series_random(Int32::max(shift - 1, 1))
          3 => Coeff::one().shift_left(shift)
          _ => Coeff::one().shift_left(shift).sub_checked(Coeff::one()).unwrap()
        }
        let term0 = if term_bits == 1 {
          Coeff::one()
        } else {
          series_random(term_bits)
        }
        for
          (classes, stop_bits, add_last) in [
            (1, 8, true),
            (2, 4, false),
            (4, 8, true),
            (2, 1, true),
            (4, 1, false),
          ] {
          for kind in 0..<2 {
            let divisor : (Int32) -> UInt64 = if kind == 0 {
              fn(i) { i.to_uint64() }
            } else {
              fn(i) { (2UL * i.to_uint64() - 1UL) * (2UL * i.to_uint64()) }
            }
            let max_index = 400
            runs += 1
            let expected = series_reference(
              series_big(term0),
              series_big(multiplier),
              shift,
              classes,
              stop_bits,
              add_last,
              max_index,
              divisor,
            )
            let actual = fixed_series_run(
              term0, multiplier, shift, classes, stop_bits, add_last, max_index,
              divisor,
            )
            match (expected, actual) {
              (None, None) => ()
              (Some((sums, term, index)), Some(run)) => {
                some += 1
                assert_eq(run.index, index)
                assert_true(series_big(run.term) == term)
                for i in 0..<classes {
                  assert_true(series_big(run.sums[i]) == sums[i])
                }
              }
              _ =>
                fail(
                  "series mismatch: term_bits=\{term_bits} shift=\{shift} multiplier_kind=\{multiplier_kind} classes=\{classes} stop=\{stop_bits} add_last=\{add_last} kind=\{kind}",
                )
            }
          }
        }
      }
    }
  }
  assert_true(some > runs / 2)
}

///|
// oracle: A
// source: the contract of fixed_series_run written out (a multiplier above 2^shift, a divisor of 0 or 2^32, and a bound too small give None; the divisor 2^32 - 1 is the largest accepted)
// shares: Coeff::one and Coeff::shift_left build the operands
test "fixed_series_run declines a multiplier above 2^shift, a bad divisor and an exhausted bound" {
  let term = Coeff::one().shift_left(100)
  let above = Coeff::one().shift_left(70).add(Coeff::one())
  assert_true(
    fixed_series_run(term, above, 70, 1, 8, true, 10, fn(i) { i.to_uint64() })
    is None,
  )
  assert_true(
    fixed_series_run(term, Coeff::one(), 1, 1, 8, true, 10, fn(_) { 0UL })
    is None,
  )
  assert_true(
    fixed_series_run(term, Coeff::one(), 1, 1, 8, true, 10, fn(_) {
      4294967296UL
    })
    is None,
  )
  // the largest allowed divisor is 2^32 - 1
  assert_true(
    fixed_series_run(term, Coeff::one(), 1, 1, 8, true, 10, fn(_) {
      4294967295UL
    })
    is Some(_),
  )
  // the recurrence 1000, 750, 281, 70, 13, 1 needs exactly 5 terms to stop (1 < 2): 5 is enough, 4 is not
  let id = fn(i : Int32) { i.to_uint64() }
  assert_true(
    fixed_series_run(
      Coeff::from_uint64(1000UL),
      Coeff::from_uint64(3UL),
      2,
      1,
      1,
      true,
      5,
      id,
    )
    is Some(_),
  )
  assert_true(
    fixed_series_run(
      Coeff::from_uint64(1000UL),
      Coeff::from_uint64(3UL),
      2,
      1,
      1,
      true,
      4,
      id,
    )
    is None,
  )
  // three terms are not enough
  assert_true(
    fixed_series_run(term, Coeff::one(), 1, 1, 8, true, 3, fn(_) { 1UL })
    is None,
  )
}

///|
fn series_hand(
  term0 : Coeff,
  multiplier : Coeff,
  shift : Int32,
  classes : Int32,
  stop_bits : Int32,
  add_last : Bool,
  divisor : (Int32) -> UInt64,
) -> FixedSeries {
  fixed_series_run(
    term0, multiplier, shift, classes, stop_bits, add_last, 400, divisor,
  ).unwrap()
}

///|
// oracle: A
// source: recurrences of 4 to 70 terms worked out by hand (t0, M, shift, d chosen so that each floor is written out: 1000 * 3 / 4 = 750, 750 * 3 / 4 = 562 then / 2 = 281, 281 * 3 / 4 = 210 then / 3 = 70, 70 * 3 / 4 = 52 then / 4 = 13, 13 * 3 / 4 = 9 then / 5 = 1, then 0; 1024 halved and divided by i + 1: 256, 42, 5, 0; 2^70 halved 70 times across the limb boundary)
// shares: Coeff::from_uint64, Coeff::one and Coeff::shift_left build the operands; the expected values are written out as decimal strings and one shift
test "fixed_series_run gives the integers worked out by hand" {
  let id = fn(i : Int32) { i.to_uint64() }
  // t = 1000, 750, 281, 70, 13, 1 (stops: 1 < 2 at index 5)
  let a = series_hand(
    Coeff::from_uint64(1000UL),
    Coeff::from_uint64(3UL),
    2,
    1,
    1,
    true,
    id,
  )
  assert_eq(a.index, 5)
  assert_eq(series_big(a.term).to_string(), "1")
  assert_eq(series_big(a.sums[0]).to_string(), "2115")
  // the stop term left out of the sum
  let b = series_hand(
    Coeff::from_uint64(1000UL),
    Coeff::from_uint64(3UL),
    2,
    1,
    1,
    false,
    id,
  )
  assert_eq(b.index, 5)
  assert_eq(series_big(b.sums[0]).to_string(), "2114")
  // two classes, t = 1024, 256, 42, 5, 0 with d(i) = i + 1 and M / 2^shift = 1 / 2
  let c = series_hand(Coeff::from_uint64(1024UL), Coeff::one(), 1, 2, 2, true, fn(
    i,
  ) {
    (i + 1).to_uint64()
  })
  assert_eq(c.index, 4)
  assert_eq(series_big(c.sums[0]).to_string(), "1066") // 1024 + 42 + 0
  assert_eq(series_big(c.sums[1]).to_string(), "261") // 256 + 5
  // four classes with the first recurrence: indices 1..5 go to 1, 2, 3, 0, 1
  let d = series_hand(
    Coeff::from_uint64(1000UL),
    Coeff::from_uint64(3UL),
    2,
    4,
    1,
    true,
    id,
  )
  assert_eq(series_big(d.sums[0]).to_string(), "1013") // 1000 + 13
  assert_eq(series_big(d.sums[1]).to_string(), "751") // 750 + 1
  assert_eq(series_big(d.sums[2]).to_string(), "281")
  assert_eq(series_big(d.sums[3]).to_string(), "70")
  // 2^70 halved: terms 2^69 .. 2^1, then 2^0 = 1 < 2 stops at index 70; the sum is 2^71 - 1
  let e = series_hand(
    Coeff::one().shift_left(70),
    Coeff::one().shift_left(69),
    70,
    1,
    1,
    true,
    fn(_) { 1UL },
  )
  assert_eq(e.index, 70)
  assert_true(
    e.sums[0].compare(
      Coeff::one().shift_left(71).sub_checked(Coeff::one()).unwrap(),
    ) ==
    0,
  )
}

///|
/// The loop of `fixed_series_run` on `Coeff` operations, the form it replaced
/// and the JS form (`elementary_fixed_series_js.mbt`), kept here as the
/// reference.
fn series_coeff_form(
  term0 : Coeff,
  multiplier : Coeff,
  shift : Int32,
  classes : Int32,
  stop_bits : Int32,
  add_last : Bool,
  max_index : Int32,
  divisor : (Int32) -> UInt64,
) -> FixedSeries? {
  let stop = Coeff::one().shift_left(stop_bits)
  let sums = Array::makei(classes, fn(i) {
    if i == 0 {
      term0
    } else {
      Coeff::zero()
    }
  })
  let mut term = term0
  let mut index = 0
  while index < max_index {
    index += 1
    term = term.mul(multiplier).shift_right(shift)
    let d = divisor(index)
    if d > 1UL {
      term = term.div_rem_checked(Coeff::from_uint64(d)).unwrap().0
    }
    let last = term.compare(stop) < 0
    if add_last || !last {
      sums[index % classes] = sums[index % classes].add(term)
    }
    if last {
      return Some({ sums, term, index, })
    }
  }
  None
}

///|
// oracle: E
// source: the Coeff form of the loop (series_coeff_form, the form fixed_series_run replaced and the JS form), run on the same inputs; every stop_bits from 1 to the width of the start term, so the run stops after each prefix of the term sequence in turn and the sums, the last term and the index are compared term by term
// shares: series_random (bin_coeff_from_words, Coeff::shift_left, Coeff::sub_checked, Coeff::one, Coeff::bit_length) builds the operands for both sides; the Coeff form itself uses Coeff::mul, shift_right, div_rem_checked, add and compare, not the limb loop
// underneath: the BigInt recurrence of the first test in this file (level A)
test "fixed_series_run equals the Coeff form term by term" {
  let mut compared = 0
  for term_bits in [3, 40, 64, 65, 129, 200] {
    for shift in [1, 31, 63, 64, 65, 128, 130] {
      for multiplier_kind in 0..<3 {
        let multiplier = match multiplier_kind {
          0 => series_random(Int32::max(shift - 1, 1))
          1 => Coeff::one().shift_left(shift)
          _ => Coeff::one().shift_left(shift).sub_checked(Coeff::one()).unwrap()
        }
        let term0 = series_random(term_bits)
        for classes in [1, 2, 4] {
          for add_last in [true, false] {
            for stop_bits in 1..<(term_bits + 1) {
              let divisor = fn(i : Int32) { 2UL * i.to_uint64() + 1UL }
              let expected = series_coeff_form(
                term0, multiplier, shift, classes, stop_bits, add_last, 3000, divisor,
              )
              let actual = fixed_series_run(
                term0, multiplier, shift, classes, stop_bits, add_last, 3000, divisor,
              )
              match (expected, actual) {
                (None, None) => ()
                (Some(x), Some(y)) => {
                  compared += 1
                  assert_eq(x.index, y.index)
                  assert_eq(x.term.compare(y.term), 0)
                  for i in 0..<classes {
                    assert_eq(x.sums[i].compare(y.sums[i]), 0)
                  }
                }
                _ =>
                  fail(
                    "Some/None mismatch at term_bits=\{term_bits} shift=\{shift} stop=\{stop_bits}",
                  )
              }
            }
          }
        }
      }
    }
  }
  assert_true(compared > 1000)
}

///|
// oracle: B
// source: the enclosure of binary_sin_cos_fixed_series and binary_exp_small_fixed_bounds at precision p must contain the value of sin_ctx, cos_ctx and exp_ctx at precision 2 p + 20 (another evaluation of the same function at a higher working precision, whose own enclosure is far narrower than the one tested)
// shares: series_random (bin_coeff_from_words, Coeff::shift_left, Coeff::sub_checked, Coeff::one, Coeff::bit_length) and Binary::make_coeff build the operands; Binary::compare and the rounding of the high-precision value to its own precision, which is below the width of the enclosure under test
// primitives: sin_ctx, cos_ctx, exp_ctx (level A: function_boundary_rows_wbtest.mbt and domain_values_trig_wbtest.mbt rows against MPFR)
test "fixed-point enclosures contain the higher-precision value" {
  let mut contained = 0
  for p in [53, 128, 256, 512] {
    let high = binary_working_context(2 * p + 20)
    for e in [-p / 2, -8, -4, -2, -1, 0] {
      let x = Binary::make_coeff(series_random(p), e - p + 1, p)
      for cosine in [false, true] {
        match binary_sin_cos_fixed_series(x, cosine, p) {
          Some((lo, hi)) => {
            let v = if cosine { x.cos_ctx(high).0 } else { x.sin_ctx(high).0 }
            assert_true(lo.compare(v) <= 0 && v.compare(hi) <= 0)
            contained += 1
          }
          None => ()
        }
      }
      let small = Binary::make_coeff(series_random(p), -3 - p, p)
      let negative = small.neg()
      for y in [small, negative] {
        match binary_exp_small_fixed_bounds(y, p) {
          Some((lo, hi)) => {
            let v = y.exp_ctx(high).0
            assert_true(lo.compare(v) <= 0 && v.compare(hi) <= 0)
            contained += 1
          }
          None => ()
        }
      }
    }
  }
  assert_true(contained > 40)
}

///|
let series_rng_b : FixedArray[UInt64] = FixedArray::make(
  1, 0x243F6A8885A308D3UL,
)

///|
fn series_next_b() -> UInt64 {
  let mut x = series_rng_b[0]
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  series_rng_b[0] = x
  x
}

///|
/// limbs of exactly `bits` bits (top bit set when `top_set`), little endian
fn series_words(bits : Int32, kind : Int32) -> FixedArray[UInt64] {
  let limbs = (bits + 63) / 64
  let words = FixedArray::make(limbs, 0UL)
  for i in 0..<limbs {
    words[i] = if kind == 1 { 0xFFFFFFFFFFFFFFFFUL } else { series_next_b() }
  }
  let top = (bits - 1) % 64
  let mask = if top == 63 {
    0xFFFFFFFFFFFFFFFFUL
  } else {
    (1UL << (top + 1)) - 1UL
  }
  words[limbs - 1] = if kind == 1 {
    mask
  } else {
    (words[limbs - 1] & mask) | (1UL << top)
  }
  words
}

///|
fn series_big_of_words(words : FixedArray[UInt64]) -> BigInt {
  let mut r = BigInt::from_int(0)
  let mut i = words.length() - 1
  while i >= 0 {
    r = (r << 64) + BigInt::from_uint64(words[i])
    i -= 1
  }
  r
}

///|
fn series_reference_table(
  t0 : BigInt,
  m : BigInt,
  shift : Int32,
  classes : Int32,
  stop_bits : Int32,
  add_last : Bool,
  max_index : Int32,
  d : Array[UInt64],
) -> (Array[BigInt], BigInt, Int32)? {
  let sums = Array::makei(classes, fn(i) {
    if i == 0 {
      t0
    } else {
      BigInt::from_int(0)
    }
  })
  let stop = BigInt::from_int(1) << stop_bits
  let mut t = t0
  let mut index = 0
  while index < max_index {
    index += 1
    t = ((t * m) >> shift) / BigInt::from_uint64(d[index])
    let last = t < stop
    if add_last || !last {
      sums[index % classes] = sums[index % classes] + t
    }
    if last {
      return Some((sums, t, index))
    }
  }
  None
}

///|
// oracle: A
// source: the recurrence of fixed_series_run written from its statement on core BigInt (multiplication, shift, division of another implementation), operands from a fixed xorshift seed; boundary grids: term widths 1 to 2049 bits (also all ones), shifts at the limb boundaries, multipliers 0, 1, 2^shift, 2^shift - 1, random, half width, divisor tables 1, 2^32 - 1, i, alternating, random; 68640 runs (written by reviewer D8 of PR 944)
// shares: bin_coeff_from_words and bin_coeff_word, which only turn the operands and results between words and Coeff (series_big does the second on the result side)
test "fixed_series_run against the recurrence on boundary grids" {
  let mut runs = 0
  let mut some = 0
  let mut bad = 0
  let max_index = 150
  for term_bits in [1, 2, 63, 64, 65, 127, 128, 129, 191, 192, 193, 640, 2049] {
    let tw = if term_bits == 1 {
      series_words(1, 0)
    } else {
      series_words(term_bits, 0)
    }
    let tw_ones = series_words(term_bits, 1)
    for
      shift in [
        1, 2, 3, 7, 31, 32, 33, 62, 63, 64, 65, 66, 100, 126, 127, 128, 129, 130,
        191, 192, 193, 194,
      ] {
      let pow = BigInt::from_int(1) << shift
      let multipliers : Array[(String, FixedArray[UInt64], BigInt)] = []
      let zero = FixedArray::make(1, 0UL)
      multipliers.push(("zero", zero, BigInt::from_int(0)))
      let one = FixedArray::make(1, 1UL)
      multipliers.push(("one", one, BigInt::from_int(1)))
      let pw = FixedArray::make((shift + 64) / 64, 0UL)
      pw[shift / 64] = 1UL << (shift % 64)
      multipliers.push(("2^shift", pw, pow))
      let pm1 = series_words(shift, 1)
      multipliers.push(("2^shift-1", pm1, series_big_of_words(pm1)))
      let rnd = series_words(shift, 0)
      multipliers.push(("random", rnd, series_big_of_words(rnd)))
      let half = series_words(Int32::max(shift / 2, 1), 0)
      multipliers.push(("half", half, series_big_of_words(half)))
      for mult in multipliers {
        let (_, mw, mbig) = mult
        let mc = bin_coeff_from_words(mw, mw.length())
        for tt in 0..<2 {
          let tword = if tt == 0 { tw } else { tw_ones }
          let t0 = bin_coeff_from_words(tword, tword.length())
          let t0big = series_big_of_words(tword)
          for divkind in 0..<5 {
            let table : Array[UInt64] = Array::make(max_index + 2, 1UL)
            for i in 0..<(max_index + 2) {
              table[i] = match divkind {
                0 => 1UL
                1 => 4294967295UL
                2 => i.to_uint64()
                3 => if i % 2 == 0 { 1UL } else { 4294967295UL }
                _ => series_next_b() % 4294967295UL + 1UL
              }
              if table[i] == 0UL {
                table[i] = 1UL
              }
            }
            for
              setup in [
                (1, 1, true),
                (2, 5, false),
                (4, 1, true),
                (3, 8, false),
              ] {
              let (classes, stop_bits, add_last) = setup
              runs += 1
              let expected = series_reference_table(
                t0big, mbig, shift, classes, stop_bits, add_last, max_index, table,
              )
              let got = fixed_series_run(
                t0,
                mc,
                shift,
                classes,
                stop_bits,
                add_last,
                max_index,
                fn(i) { table[i] },
              )
              match (expected, got) {
                (None, None) => ()
                (Some((sums, t, idx)), Some(g)) => {
                  some += 1
                  let mut ok = idx == g.index && t == series_big(g.term)
                  for c in 0..<classes {
                    if sums[c] != series_big(g.sums[c]) {
                      ok = false
                    }
                  }
                  if !ok {
                    bad += 1
                    println(
                      "series mismatch bits=\{term_bits} shift=\{shift} mult=\{mult.0} ones=\{tt} div=\{divkind} setup=\{classes},\{stop_bits},\{add_last}",
                    )
                  }
                }
                _ => {
                  bad += 1
                  println(
                    "series Some/None mismatch bits=\{term_bits} shift=\{shift} mult=\{mult.0} div=\{divkind}",
                  )
                }
              }
            }
          }
        }
      }
    }
  }
  assert_true(some > runs / 4)
  assert_eq(bad, 0)
}

///|
// oracle: A
// source: the contract of fixed_series_run written out: None for M = 2^shift + 1, a multiplier one limb larger, a divisor 0 (everywhere and at one index only) and 2^32; Some for M = 2^shift and divisor 2^32 - 1; max_index exactly enough against one too few; a zero first term stops at index 1 (written by reviewer D8 of PR 944)
// shares: Coeff::one, Coeff::shift_left, Coeff::add and bin_coeff_from_words build the operands
test "fixed_series_run contract: None and Some at the exact limits" {
  let t0 = bin_coeff_from_words(series_words(100, 0), 2)
  let ok_mult = Coeff::one().shift_left(70)
  let table = fn(i : Int32) -> UInt64 { (i + 1).to_uint64() }
  // M = 2^shift exactly: allowed
  assert_true(
    fixed_series_run(t0, ok_mult, 70, 2, 1, true, 400, table) is Some(_),
  )
  // M = 2^shift + 1: None
  let too_big = ok_mult.add(Coeff::one())
  assert_true(fixed_series_run(t0, too_big, 70, 2, 1, true, 400, table) is None)
  // a larger multiplier by one limb
  assert_true(
    fixed_series_run(
      t0,
      Coeff::one().shift_left(200),
      70,
      2,
      1,
      true,
      400,
      table,
    )
    is None,
  )
  // divisor zero, divisor 2^32, divisor 2^32 - 1 (fine)
  assert_true(
    fixed_series_run(t0, ok_mult, 70, 2, 1, true, 400, fn(_) { 0UL }) is None,
  )
  assert_true(
    fixed_series_run(t0, ok_mult, 70, 2, 1, true, 400, fn(_) { 4294967296UL })
    is None,
  )
  assert_true(
    fixed_series_run(t0, ok_mult, 70, 2, 1, true, 400, fn(i) {
      if i == 5 {
        0UL
      } else {
        2UL
      }
    })
    is None,
  )
  assert_true(
    fixed_series_run(t0, ok_mult, 70, 2, 1, true, 400, fn(_) { 4294967295UL })
    is Some(_),
  )
  // max_index too small: None; exactly enough: Some with that index
  let few = fixed_series_run(t0, ok_mult, 70, 1, 1, true, 400, table)
  match few {
    Some(r) => {
      assert_true(
        fixed_series_run(t0, ok_mult, 70, 1, 1, true, r.index, table) is Some(_),
      )
      assert_true(
        fixed_series_run(t0, ok_mult, 70, 1, 1, true, r.index - 1, table)
        is None,
      )
    }
    None => abort("expected Some")
  }
  // a zero first term stops at the first term
  match fixed_series_run(Coeff::zero(), ok_mult, 70, 2, 1, true, 400, table) {
    Some(r) => assert_eq(r.index, 1)
    None => abort("zero term")
  }
}

///|
// oracle: A, S
// source: exact arithmetic in units M=2^f. Two midpoints M/4, each radius 1, give floor((M/2+1)/M)=0. Replacing the final 1 by the remainder of 7M+3M/4 gives 1. M-1 and 1 with radii 1 give floor((M+1)/M)=1. For A=B=3M and r=s=2^28-1 the result is 6r=1610612730 since r*s<M. S checks ambiguous carries and inputs outside the single-word range decline the shortcut.
// shares: Coeff constructors, shifts, addition and subtraction build operands. The values and branch expectations are written out independently.
test "short cross sums distinguish the product remainder and uncertain carries" {
  let z = Coeff::zero()
  let one = Coeff::one()
  for f in [88, 95, 96, 97, 159, 512, 2113] {
    let m = one.shift_left(f)
    let q = one.shift_left(f - 2)
    let almost = m.sub_checked(one).unwrap()
    let p = Coeff::from_uint64(31UL).shift_left(f - 2)
    assert_true(burst_short_cross(q, q, one, one, f, None) == Some(0UL))
    assert_true(burst_short_cross(q, q, one, one, f, Some(p)) == Some(1UL))
    assert_true(burst_short_cross(almost, one, one, one, f, None) is None)
    assert_true(burst_short_cross(almost, z, one, z, f, None) is None)
    let large = Coeff::from_uint64(268435455UL)
    let triple = Coeff::from_uint64(3UL).shift_left(f)
    assert_true(
      burst_short_cross(triple, triple, large, large, f, None) ==
      Some(1610612730UL),
    )
    let a : BurstBall = { mid: almost, rad: one, }
    let b : BurstBall = { mid: one, rad: one, }
    assert_eq(burst_ball_mul(a, b, f).rad.compare(Coeff::from_uint64(3UL)), 0)
    assert_true(
      burst_short_cross(m, q, one.shift_left(28), one, f, None) is None,
    )
    assert_true(
      burst_short_cross(m.shift_left(2), q, one, one, f, None) is None,
    )
  }
  assert_true(burst_short_cross(one, one, one, one, 87, None) is None)
}
