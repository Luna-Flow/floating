///|
fn rev_box(lo : Double, hi : Double) -> Interval {
  Interval::from_bounds(
    @binary.Binary::from_double(lo),
    @binary.Binary::from_double(hi),
  )
}

///|
let rev_inf : Double = 1.0 / 0.0

///|
let rev_ninf : Double = -1.0 / 0.0

///|
fn rev_dec(lo : Double, hi : Double, d : Decoration) -> DecoratedInterval {
  DecoratedInterval::new(rev_box(lo, hi), decoration=d)
}

///|
// The six examples of IEEE 1788-2015 10.5.5, with the components closed as
// `mulRevToPair` returns them.
// oracle: A
// source: the six examples of IEEE 1788-2015 10.5.5 written as literals ([1, 2] /set [0, 0] is empty, [0, 2] /set [0, 0] is Entire, [1, 2] /set [1, 1] = [1, 2], [1, 1] /set [1, +inf) = (0, 1] whose closure is [0, 1], [1, 2] /set [-1, 1] = (-inf, -1] U [1, +inf), [1, 1] /set Entire = (-inf, 0) U (0, +inf) whose closures share 0), and the empty operands
// shares: rev_box, rev_dec (Binary::from_double and Interval::from_bounds, DecoratedInterval::new) and Interval::empty and entire build the inputs; the equality of intervals compares; mul_rev and mul_rev_to_pair are the code under test
test "mul_rev_to_pair: the examples of 10.5.5" {
  let empty = Interval::empty()
  // [1, 2] /set [0, 0] = empty
  let (u, v) = rev_box(0.0, 0.0).mul_rev_to_pair(rev_box(1.0, 2.0))
  assert_true(u.is_empty() && v.is_empty())
  // [0, 2] /set [0, 0] = Entire
  let (u, v) = rev_box(0.0, 0.0).mul_rev_to_pair(rev_box(0.0, 2.0))
  assert_true(u.is_entire() && v.is_empty())
  // [1, 2] /set [1, 1] = [1, 2]
  let (u, v) = rev_box(1.0, 1.0).mul_rev_to_pair(rev_box(1.0, 2.0))
  assert_true(u == rev_box(1.0, 2.0) && v == empty)
  // [1, 1] /set [1, +inf) = (0, 1]: the closure [0, 1]
  let (u, v) = rev_box(1.0, rev_inf).mul_rev_to_pair(rev_box(1.0, 1.0))
  assert_true(u == rev_box(0.0, 1.0) && v == empty)
  // [1, 2] /set [-1, 1] = (-inf, -1] U [1, +inf)
  let (u, v) = rev_box(-1.0, 1.0).mul_rev_to_pair(rev_box(1.0, 2.0))
  assert_true(u == rev_box(rev_ninf, -1.0) && v == rev_box(1.0, rev_inf))
  // [1, 1] /set Entire = (-inf, 0) U (0, +inf): the closures share 0
  let (u, v) = Interval::entire().mul_rev_to_pair(rev_box(1.0, 1.0))
  assert_true(u == rev_box(rev_ninf, 0.0) && v == rev_box(0.0, rev_inf))
  // empty operands
  let (u, v) = empty.mul_rev_to_pair(rev_box(1.0, 2.0))
  assert_true(u.is_empty() && v.is_empty())
  let (u, v) = rev_box(1.0, 2.0).mul_rev_to_pair(empty)
  assert_true(u.is_empty() && v.is_empty())
}

///|
// oracle: A
// source: worked out by hand with exact dyadic values from the set c /set b: for b = [-2, 4] and c = [3, 5] the components are x <= 3 / -2 = -1.5 and x >= 3 / 4 = 0.75; for c = [-5, -3] they are x <= -3 / 4 = -0.75 and x >= -3 / -2 = 1.5; when 0 is a bound of b there is one component ([0.75, +inf) for b = [0, 4], (-inf, -1.5] for b = [-2, 0])
// shares: rev_box, rev_dec (Binary::from_double and Interval::from_bounds, DecoratedInterval::new) and Interval::empty and entire build the inputs; the equality of intervals compares; mul_rev and mul_rev_to_pair are the code under test
test "mul_rev_to_pair: the two components are ordered, whichever side of zero c lies" {
  // c > 0, b = [-2, 4]: x <= 3 / -2 = -1.5 or x >= 3 / 4
  let (u, v) = rev_box(-2.0, 4.0).mul_rev_to_pair(rev_box(3.0, 5.0))
  assert_true(u == rev_box(rev_ninf, -1.5))
  assert_true(v == rev_box(0.75, rev_inf))
  // c < 0: x <= -3 / 4 = -0.75 or x >= -3 / -2 = 1.5
  let (u, v) = rev_box(-2.0, 4.0).mul_rev_to_pair(rev_box(-5.0, -3.0))
  assert_true(u == rev_box(rev_ninf, -0.75))
  assert_true(v == rev_box(1.5, rev_inf))
  // 0 is a bound of b: one component
  let (u, v) = rev_box(0.0, 4.0).mul_rev_to_pair(rev_box(3.0, 5.0))
  assert_true(u == rev_box(0.75, rev_inf) && v.is_empty())
  let (u, v) = rev_box(-2.0, 0.0).mul_rev_to_pair(rev_box(3.0, 5.0))
  assert_true(u == rev_box(rev_ninf, -1.5) && v.is_empty())
}

///|
// oracle: A
// source: worked out by hand from the set arithmetic: [-1, 1] /set [1, 1] = (-inf, -1] U [1, +inf), whose hull is Entire; the prior [0, 0.5] meets the set in nothing, the prior [0.5, 3] in [1, 3], the prior [-3, 3] in [-3, -1] U [1, 3] with hull [-3, 3], the prior [-3, -2] in [-3, -2]
// shares: rev_box, rev_dec (Binary::from_double and Interval::from_bounds, DecoratedInterval::new) and Interval::empty and entire build the inputs; the equality of intervals compares; mul_rev and mul_rev_to_pair are the code under test
test "mul_rev: the hull is taken of the set, which is not the intersection of the hull" {
  // [-1, 1] /set [1, 1] = (-inf, -1] U [1, +inf); the prior [0, 0.5] meets it
  // in nothing, although hull(c /set b) = Entire contains the prior
  let b = rev_box(-1.0, 1.0)
  let c = rev_box(1.0, 1.0)
  assert_true(b.mul_rev(c) == Interval::entire())
  assert_true(b.mul_rev(c, x=rev_box(0.0, 0.5)).is_empty())
  // the prior picks one component
  assert_true(b.mul_rev(c, x=rev_box(0.5, 3.0)) == rev_box(1.0, 3.0))
  // both components: the hull of the two intersections
  assert_true(b.mul_rev(c, x=rev_box(-3.0, 3.0)) == rev_box(-3.0, 3.0))
  assert_true(b.mul_rev(c, x=rev_box(-3.0, -2.0)) == rev_box(-3.0, -2.0))
}

///|
// oracle: A
// source: worked out by hand from the open end: [1, 1] /set [1, +inf) = (0, 1] never attains 0, so the priors [-1, 0] and [0, 0] give Empty and [0, 0.5] gives [0, 0.5]; with 0 in c = [0, 1] the point 0 is attained, so [1, +inf) /set c with the prior [-1, 0] is [0, 0]; for b = (-inf, -1]: the set is [-1, 0), the prior [0, 1] gives Empty and the prior [-2, 0] gives [-1, 0]
// shares: rev_box, rev_dec (Binary::from_double and Interval::from_bounds, DecoratedInterval::new) and Interval::empty and entire build the inputs; the equality of intervals compares; mul_rev and mul_rev_to_pair are the code under test
test "mul_rev: a component open at 0 is not met by a prior that only touches 0" {
  // [1, 1] /set [1, +inf) = (0, 1]: 0 is never attained
  let b = rev_box(1.0, rev_inf)
  let c = rev_box(1.0, 1.0)
  assert_true(b.mul_rev(c) == rev_box(0.0, 1.0))
  assert_true(b.mul_rev(c, x=rev_box(-1.0, 0.0)).is_empty())
  assert_true(b.mul_rev(c, x=rev_box(0.0, 0.0)).is_empty())
  assert_true(b.mul_rev(c, x=rev_box(0.0, 0.5)) == rev_box(0.0, 0.5))
  // when 0 is in c, x = 0 is attained and the bound is closed
  let c0 = rev_box(0.0, 1.0)
  assert_true(
    rev_box(1.0, rev_inf).mul_rev(c0, x=rev_box(-1.0, 0.0)) == rev_box(0.0, 0.0),
  )
  // an unbounded divisor on the negative side
  let neg_b = rev_box(rev_ninf, -1.0)
  assert_true(neg_b.mul_rev(rev_box(1.0, 1.0), x=rev_box(0.0, 1.0)).is_empty())
  assert_true(
    neg_b.mul_rev(rev_box(1.0, 1.0), x=rev_box(-2.0, 0.0)) == rev_box(-1.0, 0.0),
  )
}

///|
// oracle: A
// source: written out from IEEE 1788-2015 12.12.3 and 11.7.1: 0 not in b gives the decorated quotient (decoration the min of the inputs: com, def) and an empty second output with trv; 0 in b gives trv outputs; an empty input gives trv outputs, NaI gives NaI; mul_rev is trivially decorated (trv) whatever the inputs, its interval part is the bare result ([1, 4] and [1, 3] here)
// shares: rev_box, rev_dec (Binary::from_double and Interval::from_bounds, DecoratedInterval::new) and Interval::empty and entire build the inputs; the equality of intervals compares; mul_rev and mul_rev_to_pair are the code under test
test "decorated mul_rev_to_pair follows 12.12.3 and mul_rev is trivially decorated (11.7.1)" {
  // 0 not in b: u is the decorated quotient c / b, v is Empty and trv
  let (u, v) = rev_dec(1.0, 2.0, Com).mul_rev_to_pair(rev_dec(2.0, 4.0, Com))
  assert_true(u.interval() == rev_box(1.0, 4.0))
  assert_eq(u.decoration(), Com)
  assert_true(v.is_empty())
  assert_eq(v.decoration(), Trv)
  // the quotient keeps the min-rule with the input decorations
  let (u, _) = rev_dec(1.0, 2.0, Def).mul_rev_to_pair(rev_dec(2.0, 4.0, Com))
  assert_eq(u.decoration(), Def)
  // 0 in b: every output is trv
  let (u, v) = rev_dec(-1.0, 1.0, Com).mul_rev_to_pair(rev_dec(1.0, 2.0, Com))
  assert_eq(u.decoration(), Trv)
  assert_eq(v.decoration(), Trv)
  assert_false(v.is_empty())
  // an empty input: trv outputs
  let (u, v) = DecoratedInterval::new(Interval::empty()).mul_rev_to_pair(
    rev_dec(1.0, 2.0, Com),
  )
  assert_true(u.is_empty() && v.is_empty())
  assert_eq(u.decoration(), Trv)
  // NaI gives NaI twice
  let nai = DecoratedInterval::nai()
  let (u, v) = nai.mul_rev_to_pair(rev_dec(1.0, 2.0, Com))
  assert_true(u.is_nai() && v.is_nai())
  let (u, v) = rev_dec(1.0, 2.0, Com).mul_rev_to_pair(nai)
  assert_true(u.is_nai() && v.is_nai())
  // mul_rev: the interval part is the bare result, decorated trv
  let r = rev_dec(1.0, 2.0, Com).mul_rev(rev_dec(2.0, 4.0, Com))
  assert_true(r.interval() == rev_box(1.0, 4.0))
  assert_eq(r.decoration(), Trv)
  let with_prior = rev_dec(-1.0, 1.0, Com).mul_rev(
    rev_dec(1.0, 1.0, Com),
    x=rev_dec(0.5, 3.0, Com),
  )
  assert_true(with_prior.interval() == rev_box(1.0, 3.0))
  assert_true(nai.mul_rev(rev_dec(1.0, 2.0, Com)).is_nai())
  assert_true(
    rev_dec(1.0, 2.0, Com).mul_rev(rev_dec(1.0, 2.0, Com), x=nai).is_nai(),
  )
}

///|
// oracle: A
// source: worked out by hand at 8 bits: [-3, 3] /set [1, 1] = (-inf, -1/3] U [1/3, +inf), and 1/3 lies between 170 * 2^-9 = 0.33203125 and 171 * 2^-9 (1/3 = 0.0101...b), so the lower end of the positive component is 170 * 2^-9 and the upper end of the negative one its negative; the precision of the result is 8
// shares: Binary::from_int and Interval::from_bounds, from_int build the inputs; Binary::make builds the expected end; mul_rev_to_pair is the code under test
test "mul_rev: results enclose c /set b at a small precision" {
  // 1 / 3 is not representable: the lower bound rounds down
  let b = Interval::from_bounds(
    @binary.Binary::from_int(-3, precision=8),
    @binary.Binary::from_int(3, precision=8),
    precision=8,
  )
  let c = Interval::from_int(1, precision=8)
  let (u, v) = b.mul_rev_to_pair(c)
  // 1/3 = 0.0101..b lies between 170 * 2^-9 = 0.33203125 and 171 * 2^-9 at 8 bits: the lower
  // bound of v is the first, the upper bound of u is its negative
  let third_down = @binary.Binary::make(
    @binary.BinCoeff::from_uint64(170UL),
    -9,
    8,
  )
  assert_eq(v.lower_bound().compare(third_down), 0)
  assert_eq(u.upper_bound().compare(third_down.neg()), 0)
  assert_true(v.lower_bound().compare(@binary.Binary::zero()) > 0)
  assert_eq(v.precision(), 8)
}

///|
// oracle: A
// source: at three bits, 5/16 and 3/8 are the adjacent bounds around 1/3. Neither singleton solves 3x = 1. Both endpoints and the midpoint of [1/4,3/8] solve 4x in [1,3/2].
// shares: from_double and from_bounds build exactly representable intervals. identical observes the value and precision.
test "mul_rev keeps open and closed flags when a singleton ties a piece endpoint" {
  let point = fn(x) { Interval::from_double(x, precision=3) }
  let one = point(1.0)
  let target = Interval::from_bounds(
    one.lower_bound(),
    point(1.5).upper_bound(),
  )
  for x in [point(0.3125), point(0.375)] {
    assert_true(point(3.0).mul_rev(one, x~).is_empty())
  }
  for x in [point(0.25), point(0.3125), point(0.375)] {
    assert_true(point(4.0).mul_rev(target, x~).identical(x))
  }
}

///|
// oracle: A
// source: at p=3 the smallest positive subnormal is d=2^(e_min-2).
//   The solution of 2x=d is d/2, strictly between zero and d. At p=4
//   it is representable. For 2x=2d, d is attained at either precision.
//   Reflection gives the corresponding negative examples.
// shares: Binary::make, Interval::from_int and exact build dyadic fixtures.
//   is_empty and identical check the intersections and precision.
test "mul_rev distinguishes a rounded subnormal boundary from a solution" {
  let two = Interval::from_int(2, precision=3)
  for negative in [false, true] {
    let point = fn(offset, p) {
      Interval::exact(
        @binary.Binary::make(
          @binary.BinCoeff::from_uint64(1UL),
          @binary.binary_value_e_min - offset,
          p,
          negative~,
        ),
      )
    }
    let d = point(2, 3)
    let half = point(3, 4)
    assert_true(two.mul_rev(d, x=d).is_empty())
    assert_true(two.mul_rev(point(1, 3), x=d).identical(d))
    assert_true(two.mul_rev(d, x=half).identical(half))
  }
}
