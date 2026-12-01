// Stored zero ends reached through the public text form, the documented work limit of the sine
// reduction, and the validation of `store_interval` (loop round 2a, PR 980).
//
// Values: IEEE 1788-2015 10.4 (the hull over the defined pairs) and 12.10.2 (tightest for the basic
// operations) fix that a bound that is the real 0 is the number 0. The standard does not fix the sign
// of a zero that is stored: 12.12.8 fixes only what the numeric functions `inf` and `sup` return
// (-0 and +0). That `to_midpoint_radius_string` (doc/manual/floating/api/interval.md) prints a zero
// bound as `0` whatever sign is stored is a project contract of the text form, and these tests pin
// it: a stored -0 that reaches the printer is a departure from that contract, not from 1788. The
// expected strings are written out by hand.

///|
fn sz_nz() -> @binary.Binary {
  @binary.Binary::negative_zero(precision=53)
}

///|
fn sz_inf() -> @binary.Binary {
  @binary.Binary::inf(precision=53)
}

///|
fn sz_ninf() -> @binary.Binary {
  @binary.Binary::inf(negative=true, precision=53)
}

///|
fn sz_d(x : Double) -> @binary.Binary {
  @binary.Binary::from_double(x)
}

///|
// oracle: A
// source: sqrt of [-0, +inf]: the part below zero is clipped and the lower bound is the real 0 (IEEE 1788-2015 10.4, 12.10.2); the project text form prints it as `0`
// shares: Interval::from_bounds, Binary::negative_zero and Binary::inf build the operand; Interval::sqrt is the code under test; to_midpoint_radius_string reads the result
test "sqrt of [-0, inf] prints its zero end as 0" {
  let x = Interval::from_bounds(sz_nz(), sz_inf(), precision=53)
  assert_eq(x.sqrt().to_midpoint_radius_string(), "[0, inf]")
}

///|
// oracle: A
// source: IEEE 1788-2015 10.4: the quotient of a numerator over a divisor with an infinite end is the hull of the quotients x/y, which tend to 0 as y grows; the infimum or supremum is the real 0, printed as `0`; the signs of the four classes (numerator and divisor, each negative or positive) are written out
// shares: Interval::from_bounds builds the operands; Interval::div is the code under test; to_midpoint_radius_string reads the result
test "a quotient over a divisor with an infinite end prints its zero end as 0" {
  let a = Interval::from_bounds(sz_ninf(), sz_d(-1.0), precision=53)
  let d = Interval::from_bounds(sz_d(3.0), sz_inf(), precision=53)
  assert_eq(a.div(d).to_midpoint_radius_string(), "[-inf, 0]")
  let b = Interval::from_bounds(sz_d(1.0), sz_inf(), precision=53)
  assert_eq(b.div(d).to_midpoint_radius_string(), "[0, inf]")
  let nd = Interval::from_bounds(sz_ninf(), sz_d(-3.0), precision=53)
  assert_eq(b.div(nd).to_midpoint_radius_string(), "[-inf, 0]")
  assert_eq(a.div(nd).to_midpoint_radius_string(), "[0, inf]")
}

///|
// oracle: A
// source: IEEE 1788-2015 10.4: the range of sin over [0, 1] has the infimum 0; the convex hull with [5, +inf] keeps it and the project text form prints the unbounded result as `[0, inf]`
// shares: Interval::from_bounds builds the operands; Interval::sin and convex_hull are the code under test; to_midpoint_radius_string reads the result
test "the lower zero end of sin prints as 0 through a hull with [5, inf]" {
  let x = Interval::from_bounds(sz_nz(), sz_d(1.0), precision=53)
  let far = Interval::from_bounds(sz_d(5.0), sz_inf(), precision=53)
  assert_eq(x.sin().convex_hull(far).to_midpoint_radius_string(), "[0, inf]")
}

///|
// oracle: A
// source: IEEE 1788-2015 10.4: the range of sin over [-1, 0] has the supremum 0; the convex hull with [-inf, -5] prints `[-inf, 0]`
// shares: Interval::from_bounds builds the operands; Interval::sin and convex_hull are the code under test; to_midpoint_radius_string reads the result
test "the upper zero end of sin prints as 0 through a hull with [-inf, -5]" {
  let x = Interval::from_bounds(sz_d(-1.0), sz_nz(), precision=53)
  let far = Interval::from_bounds(sz_ninf(), sz_d(-5.0), precision=53)
  assert_eq(x.sin().convex_hull(far).to_midpoint_radius_string(), "[-inf, 0]")
}

///|
// oracle: A
// source: project contract, doc/manual/floating/api/interval.md (sin, cos and tan): when max(0, k) + p + 96 exceeds 8,000,000, with k the adjusted exponent of the larger bound magnitude, the try_ forms return a resource-limit error without evaluating; 7,999,851 + 53 + 96 = 8,000,000 is not above the limit and 7,999,852 is (the numbers are written out)
// shares: Binary::make and Interval::from_bounds build the operands; trig_work_limit_exceeded and try_sin are the code under test
test "the work limit of the sine reduction is 8,000,000 at max(0, k) + p + 96" {
  let at = fn(k : Int32) {
    let x = @binary.Binary::make(@binary.BinCoeff::one(), k, 53)
    Interval::from_bounds(x, x, precision=53)
  }
  assert_false(trig_work_limit_exceeded(at(7_999_851)))
  assert_true(trig_work_limit_exceeded(at(7_999_852)))
  assert_false(trig_work_limit_exceeded(at(5_000_000)))
  assert_false(trig_work_limit_exceeded(at(0)))
  assert_true(at(7_999_852).try_sin() is Err(_))
}

///|
// oracle: A
// source: IEEE 1788-2015 10.2 equation (4) (a nonempty interval has its lower bound not above its upper bound): the pair [2, 1] is inverted and the validation of store_interval aborts; a panic test is checked on wasm-gc by the panic stage (PR 979) and passes without a panic on native
// shares: Binary::from_int builds the bounds; store_interval is the code under test
test "panic store_interval rejects inverted bounds" {
  ignore(
    store_interval(
      @binary.Binary::from_int(2, precision=53),
      @binary.Binary::from_int(1, precision=53),
      53,
    ),
  )
}
