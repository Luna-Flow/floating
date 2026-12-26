///|
fn reverse_audit_box(a : Double, b : Double, p : Int32) -> @interval.Interval {
  @interval.Interval::from_bounds(
    @binary.Binary::from_double(a, precision=p),
    @binary.Binary::from_double(b, precision=p),
  )
}

///|
// oracle: A
// source: at three bits both sqrt(2) and cbrt(2) are strictly between 5/4 and 3/2 by raising the endpoints to the powers 2 and 3. acosh(2) = ln(2+sqrt(3)) = 1.3169578969... (Python decimal at precision 50). Neither adjacent float belongs to any of the three preimages.
// shares: reverse_audit_box uses Binary::from_double and Interval::from_bounds for inputs and expected results. Interval::identical, is_empty and the decoration and checked accessors observe them.
test "algebraic reverse: only touching a rounded endpoint leaves no solution" {
  let c = reverse_audit_box(2.0, 2.0, 3)
  for sign in [1.0, -1.0] {
    for end in [1.25, 1.5] {
      let point = reverse_audit_box(sign * end, sign * end, 3)
      assert_true(c.sqr_rev(x=point).is_empty())
      assert_true(c.pown_rev(2, x=point).is_empty())
      assert_true(c.cosh_rev(x=point).is_empty())
      let cube = reverse_audit_box(sign * 2.0, sign * 2.0, 3)
      assert_true(cube.pown_rev(3, x=point).is_empty())
      let dec = @interval.DecoratedInterval::new(c).sqr_rev(
        x=@interval.DecoratedInterval::new(point),
      )
      assert_true(dec.interval().is_empty())
      assert_eq(dec.decoration(), @interval.Decoration::Trv)
      let checked = @interval_checked.IntervalChecked::ok(c).cosh_rev(
        x=@interval_checked.IntervalChecked::ok(point),
      )
      assert_true(checked.result().unwrap().is_empty())
    }
  }
  let both = reverse_audit_box(-1.25, 1.25, 3)
  assert_true(c.sqr_rev(x=both).is_empty())
  let one = reverse_audit_box(-1.25, 1.5, 3)
  assert_true(c.sqr_rev(x=one).identical(reverse_audit_box(1.25, 1.5, 3)))
  assert_true(c.cosh_rev(x=one).identical(reverse_audit_box(1.25, 1.5, 3)))
}

///|
// oracle: A
// source: 5/8 < sqrt(1/2) < 3/4 and 3/4 < cbrt(1/2) < 7/8 by exact powers. The negative cubic solutions are their reflections. 1/2 is the exact solution for c=8 with degree -3 and for c=4 with degree -2 on the positive side.
// shares: reverse_audit_box constructs all boxes. Interval::identical and is_empty compare.
test "pown_rev: distinguish rounded and attained negative-power bounds" {
  let c = reverse_audit_box(2.0, 2.0, 3)
  for sign in [1.0, -1.0] {
    let odd = reverse_audit_box(sign * 2.0, sign * 2.0, 3)
    for end in [0.625, 0.75] {
      let point = reverse_audit_box(sign * end, sign * end, 3)
      assert_true(c.pown_rev(-2, x=point).is_empty())
    }
    for end in [0.75, 0.875] {
      let point = reverse_audit_box(sign * end, sign * end, 3)
      assert_true(odd.pown_rev(-3, x=point).is_empty())
    }
    let half = reverse_audit_box(sign * 0.5, sign * 0.5, 3)
    let four = reverse_audit_box(4.0, 4.0, 3)
    let eight = reverse_audit_box(sign * 8.0, sign * 8.0, 3)
    assert_true(four.pown_rev(-2, x=half).identical(half))
    assert_true(eight.pown_rev(-3, x=half).identical(half))
  }
}

///|
// oracle: A
// source: at eight bits 181^2 < 2*128^2 < 182^2 and 161^3 < 2*128^3 < 162^3. acosh(2) = ln(2+sqrt(3)) = 1.3169578969... (Python decimal at precision 50) lies between 168/128 and 169/128. Also 170*3 < 512 < 171*3.
// shares: reverse_audit_box constructs operands and expected intervals. Interval::identical compares them.
test "reverse: round at the largest precision including the prior" {
  let c = reverse_audit_box(2.0, 2.0, 3)
  let prior = reverse_audit_box(0.0, 2.0, 8)
  let square = reverse_audit_box(181.0 / 128.0, 182.0 / 128.0, 8)
  let cube = reverse_audit_box(161.0 / 128.0, 162.0 / 128.0, 8)
  let hyperbolic = reverse_audit_box(168.0 / 128.0, 169.0 / 128.0, 8)
  assert_true(c.sqr_rev(x=prior).identical(square))
  assert_true(c.pown_rev(2, x=prior).identical(square))
  assert_true(c.pown_rev(3, x=prior).identical(cube))
  assert_true(c.cosh_rev(x=prior).identical(hyperbolic))
  let three = reverse_audit_box(3.0, 3.0, 3)
  let one = reverse_audit_box(1.0, 1.0, 3)
  let quotient = reverse_audit_box(170.0 / 512.0, 171.0 / 512.0, 8)
  assert_true(three.mul_rev(one, x=prior).identical(quotient))
}

///|
// oracle: A
// source: 3*(5/16) < 1 < 3*(6/16), so neither adjacent three-bit number gives 1 upon multiplication by 3. On [-3,3] the maximum absolute product for |x| <= 5/16 is 15/16. With 2 in place of 3 the endpoint 1/2 is attained.
// shares: reverse_audit_box constructs all intervals. Interval::identical and is_empty and the checked and decoration accessors observe the results.
test "mul_rev: check both sides of zero and both rounded quotient ends" {
  let sign_change = reverse_audit_box(-3.0, 3.0, 3)
  for sign in [1.0, -1.0] {
    let target = reverse_audit_box(sign, sign, 3)
    assert_true(
      sign_change
      .mul_rev(target, x=reverse_audit_box(-0.3125, 0.3125, 3))
      .is_empty(),
    )
    for factor in [1.0, -1.0] {
      let b = reverse_audit_box(factor * 3.0, factor * 3.0, 3)
      for end in [0.3125, 0.375] {
        let value = factor * sign * end
        let point = reverse_audit_box(value, value, 3)
        assert_true(b.mul_rev(target, x=point).is_empty())
        let checked = @interval_checked.IntervalChecked::ok(b).mul_rev(
          @interval_checked.IntervalChecked::ok(target),
          x=@interval_checked.IntervalChecked::ok(point),
        )
        assert_true(checked.result().unwrap().is_empty())
        let dec = @interval.DecoratedInterval::new(b).mul_rev(
          @interval.DecoratedInterval::new(target),
          x=@interval.DecoratedInterval::new(point),
        )
        assert_true(dec.interval().is_empty())
        assert_eq(dec.decoration(), @interval.Decoration::Trv)
      }
      let two = reverse_audit_box(factor * 2.0, factor * 2.0, 3)
      let half = reverse_audit_box(factor * sign * 0.5, factor * sign * 0.5, 3)
      assert_true(two.mul_rev(target, x=half).identical(half))
    }
  }
}

///|
// oracle: A
// source: a prior consisting only of zero gives x^n = 0 for n > 0, 1 for n = 0, and no value for n < 0. cosh(0) = 1 and 0*y = 0 for any real y. For c=2 the inverse odd power of degree -9 is strictly positive even if a numerical bound cannot be certified.
// shares: reverse_audit_box builds target intervals, Binary::negative_zero and Interval::exact build the prior. Interval::identical, is_empty and the checked wrapper observe the results.
test "reverse: empty and singleton zero priors at maximum precision" {
  let precision = @binary.binary_precision_max
  let empty = @interval.Interval::empty(precision~)
  let x = @interval.Interval::exact(@binary.Binary::negative_zero(precision~))
  let c = reverse_audit_box(2.0, 2.0, 3)
  let range = reverse_audit_box(0.0, 2.0, 3)
  let three = reverse_audit_box(3.0, 3.0, 3)
  for prior in [empty, x] {
    assert_true(c.sqr_rev(x=prior).identical(empty))
    assert_true(c.cosh_rev(x=prior).identical(empty))
    assert_true(c.pown_rev(-3, x=prior).identical(empty))
    assert_true(three.mul_rev(c, x=prior).identical(empty))
    assert_true(range.sqr_rev(x=prior).identical(prior))
    assert_true(range.cosh_rev(x=prior).identical(prior))
    assert_true(range.pown_rev(0, x=prior).identical(prior))
    assert_true(range.pown_rev(-3, x=prior).identical(empty))
    assert_true(three.mul_rev(range, x=prior).identical(prior))
    assert_true(empty.mul_rev(range, x=prior).identical(empty))
  }
  let negative = @interval.Interval::from_bounds(
    @binary.Binary::from_int(-1, precision~),
    @binary.Binary::zero(precision~),
  )
  assert_true(c.pown_rev(-9, x=negative).identical(empty))
  assert_true(c.neg().pown_rev(-9, x=negative.neg()).identical(empty))
  let ok = @interval_checked.IntervalChecked::ok(c)
  let prior = @interval_checked.IntervalChecked::ok(negative)
  assert_true(ok.pown_rev(-9, x=prior).result().unwrap().identical(empty))
}

///|
// oracle: A
// source: 3*(5/16) < 1 < 3*(6/16). For b = [-3,3] and c = [1,1] the outward closures at three bits are (-infinity,-5/16] and [5/16,infinity). Both checked outputs preserve the first input error from left to right.
// shares: reverse_audit_box builds the intervals, IntervalChecked::ok and err create wrappers, Interval::identical and the result and error accessors observe the results.
test "checked mul_rev_to_pair: both closures and the first error" {
  let inf = 1.0 / 0.0
  let three = @interval_checked.IntervalChecked::ok(
    reverse_audit_box(-3.0, 3.0, 3),
  )
  let one = @interval_checked.IntervalChecked::ok(
    reverse_audit_box(1.0, 1.0, 3),
  )
  let (u, v) = three.mul_rev_to_pair(one)
  assert_true(
    u.result().unwrap().identical(reverse_audit_box(-inf, -0.3125, 3)),
  )
  assert_true(v.result().unwrap().identical(reverse_audit_box(0.3125, inf, 3)))
  let left = @interval_checked.IntervalChecked::err(
    @def.ArithmeticError::domain_error("left"),
  )
  let right = @interval_checked.IntervalChecked::err(
    @def.ArithmeticError::domain_error("right"),
  )
  for
    row in [(left, right, "left"), (three, right, "right"), (left, one, "left")] {
    let (b, c, message) = row
    let (u, v) = b.mul_rev_to_pair(c)
    assert_eq(u.error().unwrap().message, message)
    assert_eq(v.error().unwrap().message, message)
  }
}
