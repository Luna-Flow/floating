// Route guards of the interval operations (loop round 2a): the arms of the quotient, the empty
// operand of the product and the arc direction of the sine hull.
// Every expected interval below is written out by hand from the set definition of the operation
// (IEEE 1788-2015 10.4 for the hull of the defined pairs, 12.10.2 for the tightest result and Empty in, Empty out, 11.6 for the decorations); nothing is computed by the code under test.

///|
fn rg_bound(x : Double) -> @binary.Binary {
  if x >= 1.0e300 {
    @binary.Binary::inf(precision=53)
  } else if x <= -1.0e300 {
    @binary.Binary::inf(negative=true, precision=53)
  } else {
    @binary.Binary::from_double(x)
  }
}

///|
fn rg(lo : Double, hi : Double) -> Interval {
  Interval::from_bounds(rg_bound(lo), rg_bound(hi), precision=53)
}

///|
let rg_inf : Double = 1.0e308 * 10.0

///|
// oracle: A
// source: IEEE 1788-2015 12.10.2: Empty in, Empty out; the product of the empty set with any set is the empty set
// shares: Interval::empty and Interval::from_bounds build the operands; is_empty reads the result
test "mul: an empty operand gives the empty interval, in either position" {
  let e = Interval::empty(precision=53)
  for
    x in [
      rg(1.0, 2.0),
      rg(-rg_inf, -5.0),
      rg(-3.0, rg_inf),
      rg(0.0, 0.0),
      rg(-rg_inf, rg_inf),
    ] {
    assert_true(e.mul(x).is_empty())
    assert_true(x.mul(e).is_empty())
  }
  assert_true(e.mul(e).is_empty())
}

///|
// oracle: A
// source: IEEE 1788-2015 12.10.2: Empty in, Empty out; the quotient of the empty set with any set, and of any set with the empty set, is empty
// shares: Interval::empty and Interval::from_bounds build the operands; is_empty reads the result
test "div: an empty operand gives the empty interval, in either position" {
  let e = Interval::empty(precision=53)
  for
    x in [
      rg(1.0, 2.0),
      rg(-rg_inf, -5.0),
      rg(-3.0, rg_inf),
      rg(-1.0, 1.0),
      rg(-rg_inf, rg_inf),
    ] {
    assert_true(e.div(x).is_empty())
    assert_true(x.div(e).is_empty())
  }
  assert_true(e.div(e).is_empty())
}

///|
// oracle: A
// source: IEEE 1788-2015 10.4 (x / y = hull of the quotients over the pairs for which the quotient is defined) and 12.10.2 (tightest), worked by hand: a numerator [0, d] is not the point 0, so only [0, 0] / b is [0, 0]; the endpoints are exact binary fractions
// shares: Interval::from_bounds builds the operands and the expected values; Interval::identical compares
test "div: a numerator with a zero end is not the point zero" {
  assert_true(rg(0.0, 5.0).div(rg(1.0, 2.0)).identical(rg(0.0, 5.0)))
  assert_true(rg(0.0, 1.0).div(rg(-4.0, -2.0)).identical(rg(-0.5, 0.0)))
  assert_true(rg(0.0, 1.0).div(rg(2.0, 4.0)).identical(rg(0.0, 0.5)))
  assert_true(rg(-1.0, 0.0).div(rg(2.0, 4.0)).identical(rg(-0.5, 0.0)))
  assert_true(rg(0.0, 0.0).div(rg(1.0, 2.0)).identical(rg(0.0, 0.0)))
  assert_true(rg(0.0, 0.0).div(rg(-1.0, 1.0)).identical(rg(0.0, 0.0)))
}

///|
// oracle: A
// source: IEEE 1788-2015 10.4 (hull of the quotients over the pairs where y != 0) and 12.10.2 (tightest), worked by hand for a denominator with one end 0: y in (0, 4] gives x / y in [1/4, inf) for x in [1, 2], y in [-4, 0) gives (-inf, -1/4], and so on by sign; an infinite denominator end gives the end 0 of the finite part; a straddling numerator over a one-sided-zero denominator is Entire
// shares: Interval::from_bounds builds the operands and the expected values; Interval::identical compares
test "div: the denominators [0, d] and [d, 0] and their infinite forms" {
  assert_true(rg(1.0, 2.0).div(rg(0.0, 4.0)).identical(rg(0.25, rg_inf)))
  assert_true(rg(-2.0, -1.0).div(rg(0.0, 4.0)).identical(rg(-rg_inf, -0.25)))
  assert_true(rg(1.0, 2.0).div(rg(-4.0, 0.0)).identical(rg(-rg_inf, -0.25)))
  assert_true(rg(-2.0, -1.0).div(rg(-4.0, 0.0)).identical(rg(0.25, rg_inf)))
  assert_true(rg(1.0, 2.0).div(rg(0.0, rg_inf)).identical(rg(0.0, rg_inf)))
  assert_true(rg(-2.0, -1.0).div(rg(0.0, rg_inf)).identical(rg(-rg_inf, 0.0)))
  assert_true(rg(1.0, 2.0).div(rg(-rg_inf, 0.0)).identical(rg(-rg_inf, 0.0)))
  assert_true(rg(-2.0, -1.0).div(rg(-rg_inf, 0.0)).identical(rg(0.0, rg_inf)))
  assert_true(rg(0.0, 2.0).div(rg(0.0, 4.0)).identical(rg(0.0, rg_inf)))
  assert_true(
    rg(-1.0, 2.0).div(rg(0.0, 4.0)).identical(Interval::entire(precision=53)),
  )
  assert_true(
    rg(-1.0, 2.0).div(rg(-4.0, 0.0)).identical(Interval::entire(precision=53)),
  )
  assert_true(
    rg(1.0, 2.0).div(rg(-1.0, 1.0)).identical(Interval::entire(precision=53)),
  )
}

///|
// oracle: A
// source: IEEE 1788-2015 12.6.2 (a mixed-type operation is computed from the exact inputs and is as tight as 12.10.1 (27) and 12.10.2 require; 12.6.2 leaves the output type open) and the project decision that the result takes the larger precision (doc/manual/floating/api/interval.md, doc/manual/floating/design/interval.md): 1 / 3 at 53 bits lies between 6004799503160661 * 2^-54 and 6004799503160662 * 2^-54 (floor and ceiling of 2^54 / 3, written out)
// shares: Binary::make, BinCoeff::from_uint64 and Interval::from_bounds build the operands and the expected ends; Interval::precision and Binary::identical read the result
test "div of mixed precisions uses the larger precision" {
  let one24 = Interval::from_bounds(
    @binary.Binary::one(precision=24),
    @binary.Binary::one(precision=24),
    precision=24,
  )
  let three = @binary.Binary::from_int(3, precision=53)
  let three53 = Interval::from_bounds(three, three, precision=53)
  let quotient = one24.div(three53)
  assert_eq(quotient.precision(), 53)
  assert_true(
    quotient
    .lower_bound()
    .identical(
      @binary.Binary::make(
        @binary.BinCoeff::from_uint64(6004799503160661UL),
        -54,
        53,
      ),
    ),
  )
  assert_true(
    quotient
    .upper_bound()
    .identical(
      @binary.Binary::make(
        @binary.BinCoeff::from_uint64(6004799503160662UL),
        -54,
        53,
      ),
    ),
  )
  assert_eq(three53.div(one24).precision(), 53)
}

///|
// oracle: A
// source: IEEE 1788-2015 10.4 (the hull of the range, here sin on an interval inside one arc, which is monotone) and calculus; the test checks the enclosure and a tolerance of 2^-45, not tightest ends: rising where cos > 0: the values of sin at 0.5, 1, 1.5, 2, 3 are the doubles 0.479425538604203, 0.8414709848078965, 0.9974949866040544, 0.9092974268256817, 0.1411200080598672 (Python math.sin, the C library, within one ulp), checked as bounds with a tolerance of 2^-45 beside the exact dyadic arguments
// shares: Interval::from_bounds and Binary::from_double build the arguments and the expected values; Binary::compare reads the ends
test "sin: the arc direction chooses the end of each bound" {
  let tol = @binary.Binary::make(@binary.BinCoeff::one(), -45, 53)
  let near = fn(got : @binary.Binary, want : Double) -> Bool {
    let d = got.sub(@binary.Binary::from_double(want))
    d.abs().compare(tol) < 0
  }
  // rising on [0.5, 1], [1, 1.5] and, across the minimum arc, [-1, -0.5]
  let r1 = rg(0.5, 1.0).sin()
  assert_true(near(r1.lower_bound(), 0.479425538604203))
  assert_true(near(r1.upper_bound(), 0.8414709848078965))
  let r2 = rg(1.0, 1.5).sin()
  assert_true(near(r2.lower_bound(), 0.8414709848078965))
  assert_true(near(r2.upper_bound(), 0.9974949866040544))
  let r3 = rg(-1.0, -0.5).sin()
  assert_true(near(r3.lower_bound(), -0.8414709848078965))
  assert_true(near(r3.upper_bound(), -0.479425538604203))
  // falling on [2, 3]
  let r4 = rg(2.0, 3.0).sin()
  assert_true(near(r4.lower_bound(), 0.1411200080598672))
  assert_true(near(r4.upper_bound(), 0.9092974268256817))
  // falling on [-3, -2] (the mirror image)
  let r5 = rg(-3.0, -2.0).sin()
  assert_true(near(r5.lower_bound(), -0.9092974268256817))
  assert_true(near(r5.upper_bound(), -0.1411200080598672))
}

///|
// oracle: A
// source: IEEE 1788-2015 11.2 (10) for the decorations (com: the box is a bounded nonempty subset of the domain, the operation is continuous there and the computed interval is bounded; def: a nonempty subset of the domain; trv: always true) and 11.6 (18), (19) for the min-rule dw = min{dv0, dv1, ...} with com > dac > def > trv > ill: the local decoration dv0 of a quotient is trv when the divisor box contains 0 (the box is not a subset of the domain) and com on bounded boxes inside the domain with a bounded quotient; the empty result of x / [0, 0] (10.4) carries trv
// shares: Interval::from_bounds, DecoratedInterval::new and Decoration build the operands and the expected values; DecoratedInterval::div is the code under test
test "decorated div: a divisor box with 0 gives trv, a divisor without 0 gives com" {
  let dec = fn(lo : Double, hi : Double) {
    DecoratedInterval::new(rg(lo, hi), decoration=Com)
  }
  assert_eq(dec(1.0, 2.0).div(dec(2.0, 4.0)).decoration(), Com)
  assert_eq(dec(0.0, 5.0).div(dec(1.0, 2.0)).decoration(), Com)
  assert_eq(dec(1.0, 2.0).div(dec(0.0, 4.0)).decoration(), Trv)
  assert_eq(dec(1.0, 2.0).div(dec(-4.0, 0.0)).decoration(), Trv)
  assert_eq(dec(1.0, 2.0).div(dec(-1.0, 1.0)).decoration(), Trv)
  assert_eq(dec(1.0, 2.0).div(dec(0.0, 0.0)).decoration(), Trv)
  assert_true(dec(1.0, 2.0).div(dec(0.0, 0.0)).interval().is_empty())
  // the min-rule: an input decorated def or trv lowers the result
  let def_box = DecoratedInterval::new(rg(1.0, 2.0), decoration=Def)
  assert_eq(def_box.div(dec(2.0, 4.0)).decoration(), Def)
  let trv_box = DecoratedInterval::new(rg(1.0, 2.0), decoration=Trv)
  assert_eq(dec(2.0, 4.0).div(trv_box).decoration(), Trv)
}
