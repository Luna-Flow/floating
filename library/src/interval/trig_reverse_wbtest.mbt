///|
fn tr_box(
  lo : @binary.Binary,
  hi : @binary.Binary,
  precision : Int32,
) -> Interval {
  Interval::from_bounds(lo, hi, precision~)
}

///|
fn tr_num(x : Double, precision : Int32) -> @binary.Binary {
  @binary.Binary::from_double(x, precision~).with_precision(
    precision,
    @binary.BinaryRoundingMode::RoundTiesToEven,
  )
}

///|
fn tr_up(x : @binary.Binary, precision : Int32) -> @binary.Binary {
  x.next_up_ctx(@binary.BinaryContext::new(precision~)).0
}

///|
fn tr_down(x : @binary.Binary, precision : Int32) -> @binary.Binary {
  x.next_down_ctx(@binary.BinaryContext::new(precision~)).0
}

///|
/// `[RD_p(t), RU_p(t)]` of the enclosure `e` of an irrational `t`.
fn tr_round(
  e : Interval,
  precision : Int32,
) -> (@binary.Binary, @binary.Binary) {
  (
    e.lo_.with_precision(
      precision,
      @binary.BinaryRoundingMode::RoundTowardNegative,
    ),
    e.hi_.with_precision(
      precision,
      @binary.BinaryRoundingMode::RoundTowardPositive,
    ),
  )
}

///|
/// `[RD_p(m pi / 2), RU_p(m pi / 2)]`.
fn tr_pi_multiple(
  m2 : Int32,
  precision : Int32,
) -> (@binary.Binary, @binary.Binary) {
  let pi = ref_pi_interval(400)
  let e = Interval::exact(@binary.Binary::from_int(m2)) *
    (pi * Interval::exact(@binary.Binary::from_double(0.5)))
  tr_round(e, precision)
}

///|
fn tr_same(a : Interval, lo : @binary.Binary, hi : @binary.Binary) -> Bool {
  !a.is_empty() && a.lo_.compare(lo) == 0 && a.hi_.compare(hi) == 0
}

///|
/// A float just above 0 in the unbounded exponent range: 2^-1000000000.
fn tr_tiny(precision : Int32) -> @binary.Binary {
  @binary.Binary::make(
    @binary.BinCoeff::from_uint64(1UL),
    -1000000000,
    precision,
  )
}

///|
let tr_precisions : Array[Int32] = [8, 24, 53, 113]

///|
// oracle: B
// source: the set of sin x = 0 is { k pi } (IEEE 1788-2015 10.5.4, sinRev); the piece ends are RD and RU of pi and 2 pi from the Python Machin value of pi (ref_pi_interval, tools/interval_pi_oracle.py) times an exact integer, rounded to p bits; at 53 bits they are checked against literals worked out in Python integers (RD(pi) = 0x1921fb54442d18p-51, RU(pi) = 0x1921fb54442d19p-51); the expected answers (which prior ends hold a multiple of pi, Empty or the hull) are written out by hand from the position of the end relative to RD(pi), RU(pi) and 0
// shares: ref_pi_interval (Binary::from_hex and with_precision on the Python bounds), Interval multiplication by an exact integer and 0.5 (tr_pi_multiple), with_precision, next_up_ctx and next_down_ctx (tr_up, tr_down) build the inputs; Interval == and the comparisons compare; sin_rev is the code under test
// primitives: pi: pi_reference_wbtest.mbt (Python integers, level A); Interval multiplication by exact values: ITF1788 and the MPFR differential stage; with_precision, next_up_ctx, next_down_ctx: the binary gate (TestFloat and MPFR rows)
test "sin_rev, the corner cases of the comparison of a prior end with a piece end" {
  for p in tr_precisions {
    let zero = tr_num(0.0, p)
    let c = tr_box(zero, zero, p)
    let (pi_lo, pi_hi) = tr_pi_multiple(2, p)
    let (two_pi_lo, two_pi_hi) = tr_pi_multiple(4, p)
    if p == 53 {
      let hex = fn(text : String) {
        @binary.Binary::from_hex(text, 53).unwrap()
      }
      assert_true(pi_lo.compare(hex("0x1921fb54442d18p-51")) == 0)
      assert_true(pi_hi.compare(hex("0x1921fb54442d19p-51")) == 0)
      assert_true(two_pi_lo.compare(hex("0x1921fb54442d18p-50")) == 0)
      assert_true(two_pi_hi.compare(hex("0x1921fb54442d19p-50")) == 0)
    }
    let seven = tr_num(7.0, p)
    let six = tr_num(6.0, p)
    // the set is { k pi }: the prior [RU(pi), 7] holds 2 pi only
    assert_true(
      tr_same(c.sin_rev(x=tr_box(pi_hi, seven, p)), two_pi_lo, two_pi_hi),
    )
    // [RU(pi), 6] holds no multiple of pi
    assert_true(c.sin_rev(x=tr_box(pi_hi, six, p)).is_empty())
    // pi is not a float: neither RD(pi) nor RU(pi) is a point of the set
    assert_true(c.sin_rev(x=tr_box(pi_lo, pi_lo, p)).is_empty())
    assert_true(c.sin_rev(x=tr_box(pi_hi, pi_hi, p)).is_empty())
    // the prior [RD(pi), RU(pi)] holds pi: the hull is [RD(pi), RU(pi)]
    assert_true(tr_same(c.sin_rev(x=tr_box(pi_lo, pi_hi, p)), pi_lo, pi_hi))
    // one unit below and above, at both ends of the prior
    assert_true(
      tr_same(
        c.sin_rev(x=tr_box(tr_down(pi_lo, p), tr_up(pi_hi, p), p)),
        pi_lo,
        pi_hi,
      ),
    )
    assert_true(
      tr_same(c.sin_rev(x=tr_box(tr_down(pi_lo, p), pi_hi, p)), pi_lo, pi_hi),
    )
    assert_true(
      tr_same(c.sin_rev(x=tr_box(pi_lo, tr_up(pi_hi, p), p)), pi_lo, pi_hi),
    )
    // 0 is a float and a point of the set (an exact end)
    assert_true(
      tr_same(
        c.sin_rev(x=tr_box(tr_num(-1.0, p), tr_num(1.0, p), p)),
        zero,
        zero,
      ),
    )
    assert_true(
      tr_same(c.sin_rev(x=tr_box(zero, tr_num(1.0, p), p)), zero, zero),
    )
    assert_true(
      tr_same(c.sin_rev(x=tr_box(tr_num(-1.0, p), zero, p)), zero, zero),
    )
    assert_true(c.sin_rev(x=tr_box(tr_tiny(p), tr_num(1.0, p), p)).is_empty())
    assert_true(
      c.sin_rev(x=tr_box(tr_num(-1.0, p), tr_tiny(p).neg(), p)).is_empty(),
    )
    // the same for the multiple 2 pi and for a negative multiple
    assert_true(
      tr_same(
        c.sin_rev(x=tr_box(two_pi_lo, two_pi_hi, p)),
        two_pi_lo,
        two_pi_hi,
      ),
    )
    assert_true(c.sin_rev(x=tr_box(two_pi_hi, two_pi_hi, p)).is_empty())
    assert_true(
      tr_same(
        c.sin_rev(x=tr_box(pi_hi.neg(), pi_lo.neg(), p)),
        pi_hi.neg(),
        pi_lo.neg(),
      ),
    )
  }
}

///|
// oracle: A, S
// source: the piece ends are the multiples of pi written out: asin(1/2) = pi/6 and pi - pi/6 = 5 pi/6, from ref_pi_ratio (pi by Machin's formula in Python integers, divided exactly by the ratio, rounded outward: tools/interval_pi_oracle.py), rounded to p bits in both directions; the cut cases at 0 and 3, the empty cases, the default prior and the pass-through cases are written out by hand from IEEE 1788-2015 10.5.4 (sinRev); the checks of Entire, Empty and the prior itself have no numeric value (S)
// shares: Interval::from_bounds, Binary::from_double, with_precision and Interval == (to build inputs and round the table values to p bits), ref_pi_ratio (Binary::from_hex and with_precision on the Python bounds), is_entire, is_empty
test "sin_rev: a gap, merging pieces, the default prior and the shortcuts" {
  for p in tr_precisions {
    let half = tr_num(0.5, p)
    let zero = tr_num(0.0, p)
    let one = tr_num(1.0, p)
    // c = [0, 1/2]: pieces [0, pi/6] and [5 pi/6, pi] (and the shifts by 2 pi)
    let c = tr_box(zero, half, p)
    // asin(1/2) = pi/6 and pi - pi/6 = 5 pi/6, from the bounds of pi (Python integers)
    let sixth = ref_pi_ratio(1, 6, 400)
    let (t1_lo, t1_hi) = tr_round(sixth, p)
    let t2 = ref_pi_ratio(5, 6, 400)
    let (t2_lo, t2_hi) = tr_round(t2, p)
    // a prior strictly inside the gap (pi/6, 5 pi/6): Empty
    assert_true(c.sin_rev(x=tr_box(t1_hi, t2_lo, p)).is_empty())
    assert_true(
      c.sin_rev(x=tr_box(tr_num(1.0, p), tr_num(2.0, p), p)).is_empty(),
    )
    // one unit below the piece end t1 at the lower end of the prior: met
    assert_true(tr_same(c.sin_rev(x=tr_box(t1_lo, t2_lo, p)), t1_lo, t1_hi))
    // one unit above the piece start t2 at the upper end of the prior: met
    assert_true(tr_same(c.sin_rev(x=tr_box(t1_hi, t2_hi, p)), t2_lo, t2_hi))
    // the whole of the first period: sin t is in [0, 1/2] for t in [0, pi/6]
    // and in [5 pi/6, pi]; the prior x = [0, 3] cuts the second piece at 3
    // (5 pi/6 = 2.618 < 3 < pi), so the hull of the two pieces is [0, 3].
    // Oracle (level A): the two ends are the written numbers 0 and 3, exact at
    // every precision; no value of the library's pi is involved.
    assert_true(
      tr_same(
        c.sin_rev(x=tr_box(zero, tr_num(3.0, p), p)),
        zero,
        tr_num(3.0, p),
      ),
    )
    // c = [1/2, 1]: the pieces [pi/6, pi/2] and [pi/2, 5 pi/6] share the end pi/2
    let c2 = tr_box(half, one, p)
    let (_, t3_hi) = tr_round(t2, p)
    assert_true(
      tr_same(c2.sin_rev(x=tr_box(zero, tr_num(4.0, p), p)), t1_lo, t3_hi),
    )
    // the default prior is Entire for every c that meets [-1, 1]
    assert_true(c.sin_rev().is_entire())
    assert_true(c2.sin_rev().is_entire())
    // c outside [-1, 1]: Empty; c containing [-1, 1]: the prior itself
    assert_true(tr_box(tr_num(1.5, p), tr_num(2.0, p), p).sin_rev().is_empty())
    assert_true(
      tr_box(tr_num(-3.0, p), tr_num(-1.5, p), p).sin_rev().is_empty(),
    )
    let prior = tr_box(tr_num(0.25, p), tr_num(9.0, p), p)
    assert_true(
      tr_box(tr_num(-2.0, p), tr_num(2.0, p), p).sin_rev(x=prior) == prior,
    )
    assert_true(Interval::empty().sin_rev(x=prior).is_empty())
    assert_true(c.sin_rev(x=Interval::empty()).is_empty())
  }
}

///|
// oracle: B
// source: the multiples of pi in [1, 20000] are pi .. 6366 pi (6366 pi = 19998.8..., 6367 pi = 20002.0...), so the result is [RD(pi), RU(6366 pi)] with RD(pi) = 0x1921fb54442d18p-51 and RU(6366 pi) = 0x1387d83ecbbaccp-38 at 53 bits (Python integers: Machin pi times 6366); for [1, 1e30] only the last multiple below 1e30 matters and the spacing of the floats there (2^47) is far above pi, so the upper end is the float 1e30 itself; the prior far from 0 is checked only for containment in the prior (S)
// shares: ref_pi_interval, Interval multiplication by an exact integer and 0.5 (tr_pi_multiple), with_precision, tr_num (Binary::from_double) build the inputs; the comparisons compare; sin_rev is the code under test
// primitives: pi: pi_reference_wbtest.mbt (Python integers, level A); Interval multiplication by exact values: ITF1788 and the MPFR differential stage; with_precision: the binary gate (TestFloat and MPFR rows)
test "sin_rev: a prior spanning very many periods needs only the pieces at its two ends" {
  let p = 53
  let c = tr_box(tr_num(0.0, p), tr_num(0.0, p), p)
  // multiples of pi in [1, 20000]: pi .. 6366 pi
  let r = c.sin_rev(x=tr_box(tr_num(1.0, p), tr_num(20000.0, p), p))
  let (lo_lo, _) = tr_pi_multiple(2, p)
  let (_, hi_hi) = tr_pi_multiple(2 * 6366, p)
  let hex = fn(text : String) { @binary.Binary::from_hex(text, 53).unwrap() }
  assert_true(lo_lo.compare(hex("0x1921fb54442d18p-51")) == 0)
  assert_true(hi_hi.compare(hex("0x1387d83ecbbaccp-38")) == 0)
  assert_true(tr_same(r, lo_lo, hi_hi))
  // a huge prior: only the last multiple below 1e30 matters, and the spacing of
  // the floats there is far above pi, so the end is the float 1e30 itself
  let huge = tr_num(1.0e30, p)
  let r = c.sin_rev(x=tr_box(tr_num(1.0, p), huge, p))
  assert_true(r.lo_.compare(lo_lo) == 0)
  assert_true(r.hi_.compare(huge) == 0)
  // a prior far from 0
  let far = tr_box(tr_num(1.0e15, p), tr_num(1.0e15 + 8.0, p), p)
  let r2 = c.sin_rev(x=far)
  assert_true(r2.is_empty() || r2.lo_.compare(tr_num(1.0e15, p)) >= 0)
}

///|
// oracle: A, S
// source: the ends are pi, 2 pi (from ref_pi_interval, Python Machin, scaled by an exact integer and rounded to p bits) and acos(1/2) = pi/3 (ref_pi_ratio, the bounds of pi divided exactly by 3); the exact ends 0, 3, 4, 6, 7 and the empty cases are written out by hand from IEEE 1788-2015 10.5.4 (cosRev); the merge case at the end checks only that the result is not Empty (S)
// shares: Interval::from_bounds, Binary::from_double, with_precision, Interval ==, is_entire and is_empty (to build inputs and round the values to p bits); ref_pi_interval and ref_pi_ratio (Binary::from_hex and with_precision on the Python bounds); Interval::exact times an integer and 0.5 (exact at 400 bits) for the multiples of pi/2
test "cos_rev: the corner cases, the pieces and the shortcuts" {
  for p in tr_precisions {
    let zero = tr_num(0.0, p)
    let one = tr_num(1.0, p)
    let minus_one = tr_num(-1.0, p)
    // cos x = -1 at pi + 2 pi k
    let c = tr_box(minus_one, minus_one, p)
    let (pi_lo, pi_hi) = tr_pi_multiple(2, p)
    assert_true(
      tr_same(
        c.cos_rev(x=tr_box(tr_num(3.0, p), tr_num(4.0, p), p)),
        pi_lo,
        pi_hi,
      ),
    )
    assert_true(c.cos_rev(x=tr_box(pi_hi, tr_num(4.0, p), p)).is_empty())
    assert_true(c.cos_rev(x=tr_box(tr_num(3.0, p), pi_lo, p)).is_empty())
    assert_true(
      tr_same(
        c.cos_rev(x=tr_box(tr_down(pi_lo, p), tr_up(pi_hi, p), p)),
        pi_lo,
        pi_hi,
      ),
    )
    // cos x = 1 at 2 pi k: the end 0 is exact
    let c1 = tr_box(one, one, p)
    assert_true(tr_same(c1.cos_rev(x=tr_box(minus_one, one, p)), zero, zero))
    assert_true(tr_same(c1.cos_rev(x=tr_box(zero, one, p)), zero, zero))
    assert_true(c1.cos_rev(x=tr_box(tr_tiny(p), one, p)).is_empty())
    assert_true(c1.cos_rev(x=tr_box(minus_one, tr_tiny(p).neg(), p)).is_empty())
    let (tp_lo, tp_hi) = tr_pi_multiple(4, p)
    assert_true(
      tr_same(
        c1.cos_rev(x=tr_box(tr_num(6.0, p), tr_num(7.0, p), p)),
        tp_lo,
        tp_hi,
      ),
    )
    assert_true(c1.cos_rev(x=tr_box(tr_num(6.0, p), tp_lo, p)).is_empty())
    assert_true(c1.cos_rev(x=tr_box(tp_hi, tr_num(7.0, p), p)).is_empty())
    // c = [0, 1/2]: cos x in [0, 1/2] for x in [pi/3, pi/2] (and its mirrors)
    let half = tr_num(0.5, p)
    let c2 = tr_box(zero, half, p)
    let pi = ref_pi_interval(400)
    // acos(1/2) = pi/3
    let third = ref_pi_ratio(1, 3, 400)
    let (a_lo, a_hi) = tr_round(third, p)
    let (b_lo, b_hi) = tr_pi_multiple(1, p)
    assert_true(
      tr_same(c2.cos_rev(x=tr_box(zero, tr_num(2.0, p), p)), a_lo, b_hi),
    )
    assert_true(c2.cos_rev(x=tr_box(zero, a_lo, p)).is_empty())
    assert_true(tr_same(c2.cos_rev(x=tr_box(zero, a_hi, p)), a_lo, a_hi))
    ignore(b_lo)
    ignore(pi)
    // the default prior, and c outside or around [-1, 1]
    assert_true(c2.cos_rev().is_entire())
    assert_true(tr_box(tr_num(2.0, p), tr_num(3.0, p), p).cos_rev().is_empty())
    let prior = tr_box(tr_num(0.25, p), tr_num(9.0, p), p)
    assert_true(
      tr_box(tr_num(-2.0, p), tr_num(2.0, p), p).cos_rev(x=prior) == prior,
    )
    // pieces that merge at the point where cos = -1 and where cos = 1
    let c3 = tr_box(tr_num(-1.0, p), tr_num(-0.5, p), p)
    let c3r = c3.cos_rev(x=tr_box(tr_num(3.0, p), tr_num(3.2, p), p))
    assert_true(!c3r.is_empty())
  }
}

///|
// oracle: A, S
// source: the ends are k pi/2 (ref_pi_interval, Python Machin, scaled by an exact integer and rounded to p bits) and atan(1) = pi/4 (ref_pi_ratio, the bounds of pi divided exactly by 4); the exact ends 0, 1.2, 3 and the empty cases are written out by hand from IEEE 1788-2015 10.5.4 (tanRev, the pole excluded); the default prior cases check Entire only (S)
// shares: Interval::from_bounds, Binary::from_double, with_precision, Interval ==, is_entire and is_empty (to build inputs and round the values to p bits); ref_pi_interval and ref_pi_ratio (Binary::from_hex and with_precision on the Python bounds); Interval::exact times an integer and 0.5 (exact at 400 bits) for the multiples of pi/2
test "tan_rev: the corner cases, the poles and the default prior" {
  for p in tr_precisions {
    let zero = tr_num(0.0, p)
    let one = tr_num(1.0, p)
    // tan x = 0 at k pi
    let c = tr_box(zero, zero, p)
    let (pi_lo, pi_hi) = tr_pi_multiple(2, p)
    assert_true(
      tr_same(
        c.tan_rev(x=tr_box(tr_num(-1.0, p), tr_num(1.0, p), p)),
        zero,
        zero,
      ),
    )
    assert_true(
      tr_same(
        c.tan_rev(x=tr_box(tr_num(3.0, p), tr_num(4.0, p), p)),
        pi_lo,
        pi_hi,
      ),
    )
    assert_true(c.tan_rev(x=tr_box(pi_hi, tr_num(4.0, p), p)).is_empty())
    assert_true(c.tan_rev(x=tr_box(tr_num(3.0, p), pi_lo, p)).is_empty())
    assert_true(c.tan_rev(x=tr_box(tr_tiny(p), tr_num(1.0, p), p)).is_empty())
    // c = [1, +inf): x in [pi/4 + k pi, pi/2 + k pi), the pole not included
    let c1 = tr_box(one, pos_inf(p), p)
    // atan(1) = pi/4
    let quarter = ref_pi_ratio(1, 4, 400)
    let (q_lo, q_hi) = tr_round(quarter, p)
    let (h_lo, h_hi) = tr_pi_multiple(1, p)
    // a prior just below the pole: met, the end is the prior's own end
    assert_true(
      tr_same(
        c1.tan_rev(x=tr_box(tr_num(1.2, p), h_lo, p)),
        tr_num(1.2, p),
        h_lo,
      ),
    )
    // a prior just above the pole, before the next piece: Empty
    assert_true(c1.tan_rev(x=tr_box(h_hi, tr_num(3.0, p), p)).is_empty())
    // the prior [RD(pi/2), RU(pi/2)] meets the piece below the pole in
    // [RD(pi/2), pi/2), whose hull in the type is [RD(pi/2), RU(pi/2)]
    assert_true(tr_same(c1.tan_rev(x=tr_box(h_lo, h_hi, p)), h_lo, h_hi))
    // the start of the piece is pi/4
    assert_true(
      tr_same(
        c1.tan_rev(x=tr_box(zero, tr_num(1.2, p), p)),
        q_lo,
        tr_num(1.2, p),
      ),
    )
    assert_true(c1.tan_rev(x=tr_box(zero, q_lo, p)).is_empty())
    assert_true(tr_same(c1.tan_rev(x=tr_box(zero, q_hi, p)), q_lo, q_hi))
    // c unbounded below: x in (-pi/2 + k pi, atan b + k pi]
    let c2 = tr_box(neg_inf(p), zero, p)
    assert_true(
      tr_same(
        c2.tan_rev(x=tr_box(tr_num(-1.0, p), tr_num(1.0, p), p)),
        tr_num(-1.0, p),
        zero,
      ),
    )
    // the default prior and Entire
    assert_true(c.tan_rev().is_entire())
    assert_true(c1.tan_rev().is_entire())
    let prior = tr_box(tr_num(0.25, p), tr_num(9.0, p), p)
    assert_true(Interval::entire(precision=p).tan_rev(x=prior) == prior)
    assert_true(Interval::empty().tan_rev(x=prior).is_empty())
  }
}

///|
// oracle: A
// source: written out from IEEE 1788-2015 11.7.1: a reverse operation returns the decoration trv whatever the operands' decorations are, and NaI in any operand gives NaI; sin x = 0 on [0, 1] has the single solution 0, so the result is [0, 0]; sin x = [2, 3] has no solution, so Empty with the decoration trv
// shares: tr_box, tr_num (Binary::from_double and Interval::from_bounds) and DecoratedInterval::new build the inputs; sin_rev, cos_rev and tan_rev are the code under test
test "decorated trigonometric reverse functions are trivially decorated (11.7.1)" {
  let p = 53
  let d = fn(lo : Double, hi : Double, dec : Decoration) {
    DecoratedInterval::new(
      tr_box(tr_num(lo, p), tr_num(hi, p), p),
      decoration=dec,
    )
  }
  let x = d(0.0, 1.0, Dac)
  let r = d(0.0, 0.0, Com).sin_rev(x~)
  assert_true(tr_same(r.interval(), tr_num(0.0, p), tr_num(0.0, p)))
  assert_eq(r.decoration(), Trv)
  assert_eq(d(1.0, 1.0, Com).cos_rev().decoration(), Trv)
  assert_eq(d(0.0, 0.0, Com).tan_rev(x~).decoration(), Trv)
  let empty = d(2.0, 3.0, Com).sin_rev()
  assert_true(empty.is_empty())
  assert_eq(empty.decoration(), Trv)
  let nai = DecoratedInterval::nai()
  assert_true(
    nai.sin_rev().is_nai() && nai.cos_rev().is_nai() && nai.tan_rev().is_nai(),
  )
  assert_true(d(0.0, 0.0, Com).sin_rev(x=nai).is_nai())
}

///|
/// Regression: a prior end with a huge negative exponent was written as a rational
/// with a denominator of 2^1000000000, and the call did not return. These calls
/// must return at once.
// oracle: A
// source: worked by hand from the definitions of sinRev, cosRev and tanRev (IEEE 1788-2015 10.5.4): sin x = 0, tan x = 0 and cos x = 1 hold at 0, and the next solutions are pi and 2 pi, so the prior [-2^-1e9, 2^-1e9] gives [0, 0], and the priors [2^-1e9, 1], [-1, -2^-1e9] and the point 2^-1e9 hold no solution and give Empty
// shares: tr_box, tr_num, tr_tiny (Binary::make) build the inputs; tr_same compares; sin_rev, cos_rev and tan_rev are the code under test
test "regression: a prior end of 2^-1000000000 returns at once" {
  for p in [8, 53] {
    let tiny = tr_tiny(p)
    let zero = tr_num(0.0, p)
    let one = tr_num(1.0, p)
    let c = tr_box(zero, zero, p)
    // sin_rev and tan_rev of 0: the point 0 is in the prior [-2^-1e9, 2^-1e9]
    let around = tr_box(tiny.neg(), tiny, p)
    assert_true(tr_same(c.sin_rev(x=around), zero, zero))
    assert_true(tr_same(c.tan_rev(x=around), zero, zero))
    // a prior [2^-1e9, 1] does not hold 0, nor the next multiple of pi
    assert_true(c.sin_rev(x=tr_box(tiny, one, p)).is_empty())
    assert_true(c.tan_rev(x=tr_box(tiny, one, p)).is_empty())
    // cos x = 1 at 0
    let c1 = tr_box(one, one, p)
    assert_true(tr_same(c1.cos_rev(x=around), zero, zero))
    assert_true(c1.cos_rev(x=tr_box(tiny, one, p)).is_empty())
    // and the same for the upper end of the prior
    assert_true(c.sin_rev(x=tr_box(tr_num(-1.0, p), tiny.neg(), p)).is_empty())
    // a prior that is a single tiny point
    assert_true(c.sin_rev(x=tr_box(tiny, tiny, p)).is_empty())
  }
}

///|
/// Regression: a prior end beyond the limit of the forward trigonometric functions
/// (2^1000000000) must not cost pi at an enormous precision: the limit is decided
/// before any work, the end is kept, and the call returns at once.
// oracle: B
// source: worked by hand from the definitions of sinRev, cosRev and tanRev: a prior end beyond the limit of the forward functions (2^1e9) is kept as it is; the lower end 1 is searched, so the first solution above 1 is pi and its enclosure is [RD(pi), 2^1e9] with RD(pi) = 0x1921fb54442d18p-51 at 53 bits (Python Machin pi, ref_pi_interval); [-2^1e9, 1] gives [-2^1e9, 0] since 0 is the last solution below 1; the infinite end of a half line is kept
// shares: ref_pi_interval, Interval multiplication by an exact integer and 0.5 (tr_pi_multiple), with_precision, tr_box, tr_num, Binary::make build the inputs; tr_same and Interval == compare; sin_rev, cos_rev and tan_rev are the code under test
// primitives: pi: pi_reference_wbtest.mbt (Python integers, level A); Interval multiplication by exact values: ITF1788 and the MPFR differential stage; with_precision: the binary gate (TestFloat and MPFR rows)
test "regression: a prior end of 2^1000000000 returns at once" {
  let p = 53
  let huge = @binary.Binary::make(
    @binary.BinCoeff::from_uint64(1UL),
    1000000000,
    p,
  )
  let huge_three_halves = @binary.Binary::make(
    @binary.BinCoeff::from_uint64(3UL),
    999999999,
    p,
  )
  let zero = tr_num(0.0, p)
  let one = tr_num(1.0, p)
  let c = tr_box(zero, zero, p)
  let (pi_lo, _) = tr_pi_multiple(2, p)
  assert_true(
    pi_lo.compare(@binary.Binary::from_hex("0x1921fb54442d18p-51", 53).unwrap()) ==
    0,
  )
  // both ends beyond the limit: the prior itself
  let both = tr_box(huge, huge_three_halves, p)
  assert_true(tr_same(c.sin_rev(x=both), huge, huge_three_halves))
  assert_true(tr_same(c.tan_rev(x=both), huge, huge_three_halves))
  assert_true(
    tr_same(tr_box(one, one, p).cos_rev(x=both), huge, huge_three_halves),
  )
  // [1, 2^1e9]: the lower end is searched (pi), the upper end is kept
  let upper_huge = tr_box(one, huge, p)
  assert_true(tr_same(c.sin_rev(x=upper_huge), pi_lo, huge))
  assert_true(tr_same(c.tan_rev(x=upper_huge), pi_lo, huge))
  // [-2^1e9, 1]: the upper end is searched (the point 0), the lower end is kept
  let lower_huge = tr_box(huge.neg(), one, p)
  assert_true(tr_same(c.sin_rev(x=lower_huge), huge.neg(), zero))
  assert_true(tr_same(c.tan_rev(x=lower_huge), huge.neg(), zero))
  // an infinite end and a huge one: nothing to compute
  let half_line = tr_box(huge, pos_inf(p), p)
  assert_true(c.sin_rev(x=half_line) == half_line)
}

///|
// oracle: A
// source: by hand, 29/64 < 1/2 - 1/24 < atan(1/2) < 1/2 - 1/24 + 1/160 < 15/32 by the alternating series. The last legal rung at 2^28 is (7/16, 1/2), excluding 9/16 but still straddling 31/64. Both limits are exact at 8 bits.
// shares: tr_num and tr_box build small dyadic fixtures. RevEnd.rungs holds cached bounds. rev_end_compare and rev_end_rounded are under test.
test "reverse trig: use the last legal precision and stop before the next" {
  let num = fn(x) { tr_num(x, 8) }
  let wide = tr_box(num(0.0), num(1.0), 8)
  let last = tr_box(num(0.4375), num(0.5), 8)
  let sentinel = tr_box(num(0.453125), num(0.46875), 8)
  // Only the cache keys are large. Even an unchecked doubling would read a
  // stricter sentinel and fail the assertions without computing a huge pi.
  let rc : RevContext = {
    w0: 262144,
    half_pi0: tr_box(num(1.0), num(2.0), 8),
    cap: 12,
  }
  let end : RevEnd = {
    m2: signed_coeff_from_int(0),
    sigma: 1,
    alpha: AlphaAtan,
    s: num(0.5),
    alpha_enc: wide,
    rungs: [],
  }
  let mut w = rc.w0
  for _ in 0..<10 {
    end.rungs.push((w, wide))
    w = w * 2
  }
  end.rungs.push((268435456, last))
  end.rungs.push((536870912, sentinel))
  end.rungs.push((1073741824, sentinel))
  assert_true(rev_end_compare(end, num(0.5625), rc) is Below)
  assert_true(rev_end_compare(end, num(0.484375), rc) is Undecided)
  assert_true(rev_end_rounded(end, false, 8, rc).compare(num(0.4375)) == 0)
  assert_true(rev_end_rounded(end, true, 8, rc).compare(num(0.5)) == 0)
}

///|
// oracle: A
// source: by hand, the alternating series gives 29/64 < atan(1/2) < 15/32. At p=4 the adjacent bounds are 14/32 and 15/32. Equality with either enclosure endpoint settles the comparison. The wider interval (29/64, 1/2) still contains 15/32 strictly inside.
// shares: tr_num and tr_box build exact dyadic fixtures. RevEnd.rungs records the cached enclosures. rev_end_compare and rev_end_rounded are under test.
test "reverse trig: exclude both endpoints but keep an interior float" {
  let num = fn(x) { tr_num(x, 8) }
  let lo = num(0.4375)
  let hi = num(0.46875)
  let tight = tr_box(lo, hi, 8)
  let rc : RevContext = {
    w0: 64,
    half_pi0: tr_box(num(1.0), num(2.0), 8),
    cap: 1,
  }
  let end : RevEnd = {
    m2: signed_coeff_from_int(0),
    sigma: 1,
    alpha: AlphaAtan,
    s: num(0.5),
    alpha_enc: tight,
    rungs: [(64, tight)],
  }
  assert_true(rev_end_compare(end, lo, rc) is Above)
  assert_true(rev_end_compare(end, hi, rc) is Below)
  assert_true(rev_end_rounded(end, false, 4, rc).compare(lo) == 0)
  assert_true(rev_end_rounded(end, true, 4, rc).compare(hi) == 0)
  assert_true(end.rungs.length() == 1)
  let wide = tr_box(num(0.453125), num(0.5), 8)
  let next = tr_box(num(0.453125), hi, 8)
  let other : RevEnd = {
    ..end,
    alpha_enc: wide,
    rungs: [(64, wide), (128, next)],
  }
  assert_true(rev_end_rounded(other, true, 4, rc).compare(hi) == 0)
}
