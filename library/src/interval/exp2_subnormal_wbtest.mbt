// Interval enclosure of exp2 at the smallest representable powers of two (#271).
// `try_exp2` rounds both endpoints through `Binary::exp2_ctx`; when
// that returned +0 for the exact subnormal 2^-2^30 the enclosure was {0}, which
// does not contain the true value.
//
// IEEE 1788-2015 requires the result of an interval operation to contain the
// image of every point of the operand, and IEEE 754-2019 §9.2 ("A conforming
// operation shall return results correctly rounded for the applicable rounding
// direction for all operands in its domain.") fixes the endpoint values.

///|
// oracle: A, S
// source: written out from the definition of the format: the smallest nonzero value of precision 53 is
//   2^(e_min - 52) = 2^-1073741874 (e_min = -1073741822); 2^n is exactly representable for n >= that, so
//   the correctly rounded enclosure is the point [2^n, 2^n] (IEEE 754-2019 9.2); for n = -1073741900 it is
//   [0, 2^-1073741874]; the numbers -1073741822 and 52 are written here, not read from the library; S: the smallest nonzero value 2^-1073741874 is that of the library's own range limit e_min = -1073741822
// shares: @binary.Binary::make with BinCoeff::one builds the expected powers and Interval::from_int the points; exp2 and try_exp2 are the code under test; lo_, hi_, is_member, compare and is_zero read the result
test "exp2 enclosures contain the exact subnormal powers of two" {
  for n in [-1073741823, -1073741824, -1073741825] {
    let exact = @binary.Binary::make(@binary.BinCoeff::one(), n, 53)
    let point = Interval::from_int(n, precision=53)
    for enclosure in [point.exp2(), point.try_exp2().unwrap()] {
      assert_true(enclosure.is_member(exact))
      assert_eq(enclosure.lo_.compare(exact), 0)
      assert_eq(enclosure.hi_.compare(exact), 0)
    }
  }
  let n = -1073741900
  let smallest = @binary.Binary::make(@binary.BinCoeff::one(), -1073741874, 53)
  let point = Interval::from_int(n, precision=53)
  for enclosure in [point.exp2(), point.try_exp2().unwrap()] {
    assert_true(enclosure.lo_.is_zero())
    assert_eq(enclosure.hi_.compare(smallest), 0)
  }
}
