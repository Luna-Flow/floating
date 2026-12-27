///|
/// A fixed-point series run: the partial sums by class of the term index, the
/// last term computed and its index.
priv struct FixedSeries {
  sums : Array[Coeff]
  term : Coeff
  index : Int32
}

///|
/// The recurrence of `elementary_fixed_series_nonjs.mbt` (see there for the
/// statement) on `Coeff` values, the form of the JS target, which has no limb
/// rows; the other targets run the limb-array form, which computes the same
/// integers.
fn fixed_series_run(
  term0 : Coeff,
  multiplier : Coeff,
  shift : Int32,
  classes : Int32,
  stop_bits : Int32,
  add_last : Bool,
  max_index : Int32,
  divisor : (Int32) -> UInt64,
) -> FixedSeries? {
  // A tiny argument can have shift >= 2^30. Compare to 2^shift without
  // building it: if the top bit is at shift it must be the only set bit.
  let bits = multiplier.bit_length()
  guard bits <= shift || (bits - 1 == shift && multiplier.ctz() == shift) else {
    return None
  }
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
    let d = divisor(index)
    guard d > 0UL && d < 4294967296UL else { return None }
    term = term.mul(multiplier).shift_right(shift)
    term = term.div_rem_checked(Coeff::from_uint64(d)).unwrap().0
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
/// On JavaScript keep the direct BigInt products for cross terms.
fn burst_short_cross(
  _a : Coeff,
  _b : Coeff,
  _r : Coeff,
  _s : Coeff,
  _f : Int32,
  _product : Coeff?,
) -> UInt64? {
  None
}
