///|
fn assert_quotient_bounds(
  quotient : Interval,
  lo : @binary.Binary,
  hi : @binary.Binary,
) -> Unit raise {
  assert_false(quotient.is_empty())
  assert_eq(quotient.precision(), lo.precision())
  assert_identical(quotient.lower_bound(), lo)
  assert_identical(quotient.upper_bound(), hi)
}

///|
// oracle: A
// source: For [1,5] / [3,7] the exact extrema are 1/7 and 5/3.
// At four bits floor(64/7) = 9 and ceil(40/3) = 14. Replacing
// 1 by -1 changes the lower end to -1/3, rounded down to -11/32.
// Negating one operand swaps the ends and reverses the directions.
// A zero divisor endpoint or unbounded numerator extends one side
// to infinity without changing the other finite extremum.
// shares: Binary::from_int, Binary::make and Interval::from_bounds
// construct exact data. Binary::identical checks values and precision.
test "div rounds both selected corners at the larger precision for either divisor sign" {
  let box = fn(a : Int32, b : Int32, p : Int32) {
    Interval::from_bounds(
      @binary.Binary::from_int(a, precision=p),
      @binary.Binary::from_int(b, precision=p),
    )
  }
  let positive = box(1, 5, 3)
  let negative = box(-5, -1, 3)
  let crossing = box(-1, 5, 3)
  let d = box(3, 7, 4)
  let nd = box(-7, -3, 4)
  let low = @binary.Binary::make(@binary.BinCoeff::from_uint64(9UL), -6, 4)
  let high = @binary.Binary::make(@binary.BinCoeff::from_uint64(7UL), -2, 4)
  let third = @binary.Binary::make(@binary.BinCoeff::from_uint64(11UL), -5, 4)
  assert_quotient_bounds(positive.div(d), low, high)
  assert_quotient_bounds(positive.div(nd), high.neg(), low.neg())
  assert_quotient_bounds(negative.div(d), high.neg(), low.neg())
  assert_quotient_bounds(negative.div(nd), low, high)
  assert_quotient_bounds(crossing.div(d), third.neg(), high)
  assert_quotient_bounds(crossing.div(nd), high.neg(), third)
  assert_quotient_bounds(box(1, 5, 4).div(box(3, 7, 3)), low, high)
  let inf = @binary.Binary::inf(precision=4)
  let left = Interval::from_bounds(inf.neg(), @binary.Binary::one(precision=4))
  assert_quotient_bounds(left.div(nd), third.neg(), inf)
  assert_quotient_bounds(positive.div(box(0, 7, 4)), low, inf)
  assert_quotient_bounds(positive.div(box(-7, 0, 4)), inf.neg(), low.neg())
}

///|
// oracle: A
// source: Both signs of zero are real zero. A unit divided by [2,+inf]
// has the same hull [0,1/2] as [0,1] divided by [2,4]. Reflecting either
// interval gives [-1/2,0]. Exact zero bounds are stored as +0. IEEE
// 1788-2015 12.12.8 specifies -0 for inf and +0 for sup.
// shares: Exact Binary and Interval constructors, negation and public
// bound accessors. Binary::identical also checks the signs of stored zeros.
test "div distinguishes zero limits from public signed zeros" {
  let p = 129
  let one = @binary.Binary::one(precision=1)
  let two = @binary.Binary::from_int(2, precision=p)
  let four = @binary.Binary::from_int(4, precision=p)
  let inf = @binary.Binary::inf(precision=p)
  let d = Interval::from_bounds(two, four)
  let nd = Interval::from_bounds(four.neg(), two.neg())
  let tail = Interval::from_bounds(two, inf)
  let ntail = Interval::from_bounds(inf.neg(), two.neg())
  let half = @binary.Binary::make(@binary.BinCoeff::one(), -1, p)
  let zero = @binary.Binary::zero(precision=p)
  let minus = @binary.Binary::negative_zero(precision=p)
  let z = @binary.Binary::zero(precision=1)
  for
    (x, same, opposite) in [
      (Interval::from_bounds(z, one), d, nd),
      (Interval::from_bounds(z.neg(), one), d, nd),
      (Interval::from_bounds(one.neg(), z), nd, d),
      (Interval::from_bounds(one.neg(), z.neg()), nd, d),
      (Interval::exact(one), tail, ntail),
      (Interval::exact(one.neg()), ntail, tail),
    ] {
    let pos = x.div(same)
    let neg = x.div(opposite)
    assert_quotient_bounds(pos, minus, half)
    assert_quotient_bounds(neg, half.neg(), zero)
    assert_identical(pos.lo_, zero)
    assert_identical(neg.hi_, zero)
  }
  assert_quotient_bounds(tail.div(nd), inf.neg(), half.neg())
  assert_quotient_bounds(ntail.div(nd), half, inf)
}

///|
// oracle: A
// source: With h = 2^p, the reciprocal of 1+2/h lies strictly between
// 1-2/h and 1-1/h. The reciprocal of 1-1/h lies between 1 and 1+2/h.
// These are adjacent p-bit numbers on each side of the power of two.
// shares: Core BigInt shifts and BinCoeff::parse give exact coefficients.
// Binary::make and Interval::from_bounds build exact endpoints.
test "div takes adjacent bounds on both sides of one across word widths" {
  let one = Interval::from_int(1, precision=1)
  for p in [2, 53, 63, 64, 65, 128, 129] {
    let h = 1N << p
    let scaled = fn(n : @def.BigInt) {
      @binary.Binary::make(
        @binary.BinCoeff::parse(n.to_string()).unwrap(),
        -p,
        p,
      )
    }
    let below = scaled(h - 1N)
    let above = scaled(h + 2N)
    let low = scaled(h - 2N)
    let d = Interval::from_bounds(below, above)
    let nd = Interval::from_bounds(above.neg(), below.neg())
    assert_quotient_bounds(one.div(d), low, above)
    assert_quotient_bounds(one.div(nd), above.neg(), low.neg())
  }
}

///|
// oracle: A
// source: For t the least subnormal and x = 2^e_max, 0 < t/x < t
// and x/t overflows. The largest finite endpoint is (2^p-1)*2^(e_max+1-p).
// The exact exponent gap is 2147483644+p, crossing both Int32 limits.
// A negative quotient just below zero rounds upward to stored -0.
// shares: Format limits, exact constructors, negation and Binary::identical.
test "div preserves directed range endpoints across signed exponent gaps" {
  let top = @binary.binary_value_e_max
  for p in [2, 3, 4, 5, 53, 129] {
    let tiny = @binary.Binary::make(
      @binary.BinCoeff::one(),
      @binary.binary_value_e_min + 1 - p,
      p,
    )
    let large = @binary.Binary::make(@binary.BinCoeff::one(), top, p)
    let largest = @binary.Binary::make(
      @binary.BinCoeff::parse(((1N << p) - 1N).to_string()).unwrap(),
      top + 1 - p,
      p,
    )
    let inf = @binary.Binary::inf(precision=p)
    let zero = @binary.Binary::zero(precision=p)
    let minus = @binary.Binary::negative_zero(precision=p)
    let t = Interval::exact(tiny)
    let x = Interval::exact(large)
    let positive = t.div(x)
    assert_quotient_bounds(positive, minus, tiny)
    assert_identical(positive.lo_, zero)
    let negative = t.div(Interval::exact(large.neg()))
    assert_quotient_bounds(negative, tiny.neg(), zero)
    assert_identical(negative.hi_, minus)
    assert_quotient_bounds(x.div(t), largest, inf)
    assert_quotient_bounds(
      x.div(Interval::exact(tiny.neg())),
      inf.neg(),
      largest.neg(),
    )
  }
}

///|
// oracle: A
// source: D+1 is divisible by 2^98. Thus A/D = 1-2^-98-2^-98/D.
// Since D > 2^255, the quotient is less than 2^-353 below 1-2^-98.
// The adjacent 256-bit endpoints in [1/2,1) are spaced by 2^-256.
// shares: Core BigInt shifts and BinCoeff::parse give exact coefficients.
// Binary::make and Interval::exact construct the inputs. The bound checks
// use public accessors and Binary::identical.
test "div encloses a point quotient just below a 256-bit endpoint" {
  let p = 256
  let d = (1N << 255) + (1N << 193) - 1N
  let a = d - ((d + 1N) >> 98)
  let hi = (1N << p) - (1N << (p - 98))
  let dyadic = fn(n : @def.BigInt, e : Int32) {
    @binary.Binary::make(@binary.BinCoeff::parse(n.to_string()).unwrap(), e, p)
  }
  let x = Interval::exact(dyadic(a, 0))
  let y = Interval::exact(dyadic(d, 0))
  assert_quotient_bounds(x.div(y), dyadic(hi - 1N, -p), dyadic(hi, -p))
}

///|
// oracle: B
// source: For 1/2 <= x/y <= 2 the grid has spacing 2^-p when
// x < y and 2^(1-p) otherwise. Exact integer division of the
// scaled numerator, adding y-1 for the ceiling, gives both bounds.
// shares: BinCoeff::parse and Binary::make convert exact dyadic
// numbers. Interval::from_bounds, negation and Binary::identical.
// primitives: independent core BigInt division, addition and shifts.
test "narrow quotient bounds agree with exact fractions across signs and binades" {
  for p in [129, 191, 192, 255, 256, 257, 511, 512, 513, 576, 1024, 2048] {
    let h = 1N << p
    let m = h >> 1
    let d = m + (h >> 3) + 9N
    let make = fn(n : @def.BigInt, e : Int32) {
      @binary.Binary::make(
        @binary.BinCoeff::parse(n.to_string()).unwrap(),
        e,
        p,
      )
    }
    let directed = fn(x : @def.BigInt, y : @def.BigInt, up : Bool) {
      let s = if x < y { p } else { p - 1 }
      let add = if up { y - 1N } else { 0N }
      make(((x << s) + add) / y, 27 - s)
    }
    for
      (a, b, alpha, beta) in [
        (m, d, 1N, 1N),
        (d, d, 0N, 0N),
        (d, d, 1N, 1N),
        (m + (h >> 2) + 13N, d - 1N, 1N, 1N),
        (m + (h >> 4) + 13N, d - 1N, 1N, 1N),
        (d - 1N, d, 1N, 1N),
        (d + 1N, d, 1N, 1N),
        (d, h - 1N, 1N, 1N),
        (h - 1N, d, 1N, 1N),
        (h - 1N, m, 1N, 0N),
        (h - 9N, d, 0N, 1N),
        (h - 9N, d, 1N, 0N),
        (m + (h >> 4) + 1N, d, 0N, 0N),
        (m, d, (h >> 4) + 1N, 1N),
        (m, d, 1N, 3N),
      ] {
      let x = make(a, 17)
      let xx = make(a + alpha, 17)
      let y = make(b, -10)
      let yy = make(b + beta, -10)
      let pos = Interval::from_bounds(x, xx)
      let neg = Interval::from_bounds(xx.neg(), x.neg())
      let div = Interval::from_bounds(y, yy)
      let opposite = Interval::from_bounds(yy.neg(), y.neg())
      let lo = directed(a, b + beta, false)
      let hi = directed(a + alpha, b, true)
      assert_quotient_bounds(pos.div(div), lo, hi)
      assert_quotient_bounds(neg.div(opposite), lo, hi)
      assert_quotient_bounds(neg.div(div), hi.neg(), lo.neg())
      assert_quotient_bounds(pos.div(opposite), hi.neg(), lo.neg())
    }
  }
}
