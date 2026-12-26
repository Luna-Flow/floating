///|
/// Largest `|degree|` that `rootn` (and `rsqrt`, `pow` with a unit-fraction
/// exponent) may round with one integer root.
let binary_rootn_integer_max_degree : Int32 = 32

///|
/// Up to this degree the integer root is used at every precision. Instructions
/// retired, certified loop divided by integer root, measured from 53 to 32768
/// bits: degree 2 about 50 to 300, 3 about 15 to 33, 5 about 7 to 21, 10 about
/// 2.5 to 14, 12 about 2.4 to 49.
let binary_rootn_integer_any_precision_degree : Int32 = 12

///|
/// Above that degree (13 to 32) the integer root is used up to this context
/// precision: its Newton steps raise a number of `n (p + 2)` bits to the power
/// `n - 1`, while the loop gets the fast `exp` and `ln` kernels from about
/// 1500 bits on. Measured ratios (loop / integer): degree 16 is 30 at 512 bits
/// and 20 at 1024 bits, then 1.6 at 2048 and 1.1 at 4096; degree 20 is 12 at
/// 1024 and 1.1 at 2048; degrees 24 and 32 are 9.9 and 6.7 at 1024 bits and
/// 0.8 and 0.45 (slower) at 2048.
let binary_rootn_integer_wide_degree_max_precision : Int32 = 1024

///|
/// Whether `rootn` of degree `magnitude_degree` at `precision` takes the
/// integer root (otherwise the certified loop).
fn binary_rootn_integer_enabled(
  magnitude_degree : Int64,
  precision : Int32,
) -> Bool {
  magnitude_degree <= binary_rootn_integer_any_precision_degree.to_int64() ||
  (
    magnitude_degree <= binary_rootn_integer_max_degree.to_int64() &&
    precision <= binary_rootn_integer_wide_degree_max_precision
  )
}

///|
fn binary_floor_div_int32(value : Int32, divisor : Int32) -> Int32 {
  let quotient = value / divisor
  if value % divisor != 0 && value < 0 {
    quotient - 1
  } else {
    quotient
  }
}

///|
/// Roots of at most this many bits start from a `Double` estimate and are
/// settled by comparing powers; wider ones halve the root first.
let binary_rootn_estimate_bits : Int32 = 40

///|
/// `floor(value^(1 / n))` of a `Coeff` with `bit_length > n` and a root of at most
/// `binary_rootn_estimate_bits` bits, and whether it is exact. The root of the
/// top 53 bits by `exp(ln(m) / n)` is within a relative `2^-45` of the real root,
/// so the integer part is off by at most 1; the two comparisons `r^n <= value` and
/// `(r + 1)^n > value` settle it whatever the estimate (a wrong estimate only
/// costs steps, never the result).
fn binary_rootn_small_root(value : Coeff, n : Int32) -> (Coeff, Bool) {
  let bits = value.bit_length()
  let shift = Int32::max(0, bits - 53)
  let top = match value.shift_right(shift).to_uint64() {
    Some(word) => word.to_double()
    None => 1.0
  }
  let estimate = @math.exp(
    (@math.ln(top) + shift.to_double() * 0.6931471805599453) / n.to_double(),
  )
  let exponent = n.reinterpret_as_uint()
  let mut root = Coeff::from_uint64(estimate.to_uint64())
  let mut power = root.pow_nat(exponent)
  while power.compare(value) > 0 {
    root = root.sub_checked(Coeff::one()).unwrap()
    power = root.pow_nat(exponent)
  }
  let mut next = root.add(Coeff::one())
  let mut next_power = next.pow_nat(exponent)
  while next_power.compare(value) <= 0 {
    root = next
    power = next_power
    next = root.add(Coeff::one())
    next_power = next.pow_nat(exponent)
  }
  (root, power.compare(value) == 0)
}

///|
/// `floor(y^(1/n))` for `y` of more than `n` bits. Roots of up to
/// `binary_rootn_estimate_bits` bits come from the estimate; wider ones halve the
/// root (`high` is the root of the leading bits, so `(high + 1) 2^half` exceeds
/// it) and take integer Newton steps from there, as `binary_floor_nth_root` does.
fn binary_rootn_floor_root(y : Coeff, n : Int32) -> Coeff {
  let bits = y.bit_length()
  let root_bits = (bits + (n - 1)) / n
  if root_bits <= binary_rootn_estimate_bits {
    return binary_rootn_small_root(y, n).0
  }
  let half = root_bits / 2
  let high = binary_rootn_floor_root(y.shift_right(half * n), n)
  let mut root = high.add(Coeff::one()).shift_left(half)
  let previous_degree = Coeff::from_uint64((n - 1).to_uint64())
  let divisor = Coeff::from_uint64(n.to_uint64())
  let exponent = n.reinterpret_as_uint()
  while true {
    let quotient = y.div_rem_checked(root.pow_nat(exponent - 1U)).unwrap().0
    let next = root
      .mul(previous_degree)
      .add(quotient)
      .div_rem_checked(divisor)
      .unwrap().0
    if next.compare(root) >= 0 {
      break
    }
    root = next
  }
  root
}

///|
/// `floor(y^(1/n))` and whether `y` is exactly its `n`-th power.
fn binary_rootn_integer_root(y : Coeff, n : Int32) -> (Coeff, Bool) {
  if n == 2 {
    let (root, remainder) = bin_coeff_sqrt_rem_kernel(y)
    return (root, remainder.is_zero())
  }
  let bits = y.bit_length()
  if bits <= n {
    // y < 2^n: the root is 0 or 1
    return if y.is_zero() {
      (Coeff::zero(), true)
    } else {
      (Coeff::one(), y.compare(Coeff::one()) == 0)
    }
  }
  if (bits + (n - 1)) / n <= binary_rootn_estimate_bits {
    return binary_rootn_small_root(y, n)
  }
  let root = binary_rootn_floor_root(y, n)
  (root, root.pow_nat(n.reinterpret_as_uint()).compare(y) == 0)
}

///|
/// `floor(x^(s / n) / 2^grid)` for `x = coefficient * 2^exponent2` (positive,
/// finite), `s = +1` or, with `reciprocal`, `-1`; and whether the value is
/// exactly that integer. A host that cannot represent the scaled
/// coefficient or numerator gives `None`.
///
/// `floor(v^(1/n)) = floor(floor(v)^(1/n))` for real `v >= 0` (an integer `r`
/// satisfies `r^n <= v` exactly when `r^n <= floor(v)`), so the real value is
/// replaced by the integer `y = floor(x 2^(-n grid))` (positive degree) or
/// `floor(2^(-n grid) / x)` (reciprocal), whose root is the answer; the value is
/// exact only when `y` was exact (no dropped bits, no remainder) and `y` is a
/// perfect `n`-th power.
fn binary_rootn_integer_split(
  coefficient : Coeff,
  exponent2 : Int32,
  n : Int32,
  reciprocal : Bool,
  grid : Int64,
) -> (Coeff, Bool)? {
  let exponent = exponent2.to_int64()
  if !reciprocal {
    let shift = exponent - n.to_int64() * grid
    let (y, y_exact) = if shift >= 0L {
      let scaled = binary_rootn_shift_left(coefficient, shift.to_int())
      guard !scaled.is_zero() else { return None }
      (scaled, true)
    } else if -shift >= coefficient.bit_length().to_int64() {
      (Coeff::zero(), false)
    } else {
      let dropped = (-shift).to_int()
      let y = coefficient.shift_right(dropped)
      (y, y.shift_left(dropped).compare(coefficient) == 0)
    }
    let (root, perfect) = binary_rootn_integer_root(y, n)
    return Some((root, y_exact && perfect))
  }
  let power = -n.to_int64() * grid - exponent
  if power < 0L {
    // 2^power / x < 1: the root is 0, the value is positive.
    return Some((Coeff::zero(), false))
  }
  let numerator = binary_rootn_shift_left(Coeff::one(), power.to_int())
  guard !numerator.is_zero() else { return None }
  let (y, remainder) = numerator.div_rem_checked(coefficient).unwrap()
  let (root, perfect) = binary_rootn_integer_root(y, n)
  Some((root, remainder.is_zero() && perfect))
}

///|
/// Check the selected grid before the split allocates a coefficient.
/// A positive degree scales the operand, a negative one scales the numerator
/// 1 before dividing by the coefficient. Both the bit length and the sum
/// `bits + n - 1` used to size a Newton root must fit in Int32.
fn binary_rootn_grid_fits(
  top : Int32,
  exponent2 : Int32,
  n : Int32,
  reciprocal : Bool,
  grid : Int64,
) -> Bool {
  let scale = -n.to_int64() * grid
  if reciprocal && scale - exponent2.to_int64() + 1L > 2147483647L {
    return false
  }
  // The leading bit of 1/x is at -top for a power of two, -top-1 otherwise.
  let leading = if reciprocal {
    -top.to_int64() - (if top == exponent2 { 0L } else { 1L })
  } else {
    top.to_int64()
  }
  scale + leading + n.to_int64() <= 2147483647L
}

///|
/// The correctly rounded `x^(1/n)` (`n = degree > 0`) or `x^(-1/n)` (`degree < 0`)
/// of a finite nonzero `x` (negative only for an odd degree), `2 <= |degree| <=
/// binary_rootn_integer_max_degree`, in one step. The usual grid has a
/// spacing of half a unit in the last place (`r2 = floor(root /
/// 2^(target - 1))`), `r2 >> 1` is the retained part, the low bit of `r2` the
/// round bit, and the root is above `r2` exactly when it is not exact, so
/// the sticky bit is `not exact`. The nearest-even and directed decisions are
/// then those of `binary_round_pack` on the exact value: a boundary of the
/// rounding is an integer multiple of half an ulp, so a value strictly between
/// `r2` and `r2 + 1` (in half ulps) lies on the same side of every boundary as
/// `r2` with the sticky bit set. At the normal boundary the same split on
/// a quarter-ulp grid supplies one extra bit for after-rounding tininess.
///
/// The top bit of the root is `floor(top(x) / n)` (positive degree: `x` is in
/// `[2^t, 2^(t+1))`, so its root is in `[2^(t/n), 2^((t+1)/n))` and
/// `t + 1 <= n (floor(t/n) + 1)`); for a reciprocal root it is
/// `-floor(t/n) - 1`, or `-ceil(t/n)` when `x` is a power of two (the
/// coefficient is 1), by the same inequality on `1/x`.
fn binary_rootn_integer(
  value : Binary,
  degree : Int32,
  context : BinaryContext,
) -> Result[(Binary, BinaryFlags), @def.ArithmeticError] {
  let negative = value.is_sign_minus()
  let reciprocal = degree < 0
  let n = if reciprocal { -degree } else { degree }
  let coefficient = value.coefficient_()
  let exponent2 = value.exponent2_()
  let top = binary_exact_top(coefficient, exponent2)
  let floor_top = binary_floor_div_int32(top, n)
  let exact_top = if !reciprocal {
    floor_top
  } else if coefficient.compare(Coeff::one()) == 0 {
    binary_floor_div_int32(-top, n)
  } else {
    -floor_top - 1
  }
  if exact_top > context.range_e_max() {
    return Ok(binary_overflow_result(negative, context))
  }
  if exact_top < context.range_e_min() - context.precision {
    return Ok(binary_tiny_nonzero_result(negative, context))
  }
  let target_exponent = binary_target_exponent(exact_top, context)
  // Unbounded rounding can raise the leading bit by at most one. Only the
  // binade just below e_min can change the after-rounding tininess decision.
  // Its unbounded quantum is half of the subnormal quantum.
  let finer = context.tininess == AfterRounding &&
    exact_top == context.range_e_min() - 1
  let grid = target_exponent.to_int64() - (if finer { 2L } else { 1L })
  guard binary_rootn_grid_fits(top, exponent2, n, reciprocal, grid) &&
    binary_rootn_integer_split(coefficient, exponent2, n, reciprocal, grid)
    is Some((r2, exact)) else {
    return Err(
      binary_certification_failure(
        "rootn",
        @def.CertificationStage::RangeReduction,
        @def.CertificationFailureReason::ResourceLimit,
        context.precision,
        context.precision,
        0,
      ),
    )
  }
  let retained = r2.shift_right(1)
  let round_bit = r2.test_bit(0)
  let sticky = !exact
  if !finer {
    return Ok(
      binary_round_pack(
        negative, retained, round_bit, sticky, target_exponent, exact_top, exact_top,
        context,
      ),
    )
  }
  // For the flag only, round on the finer grid. For the value shift the
  // unrounded bits one place further, folding the extra bit into sticky.
  let unbounded_rounded = binary_apply_round_bits(
    retained,
    round_bit,
    sticky,
    negative,
    context.rounding,
  )
  Ok(
    binary_round_pack(
      negative,
      retained.shift_right(1),
      retained.test_bit(0),
      round_bit || sticky,
      target_exponent,
      exact_top,
      binary_exact_top(unbounded_rounded, target_exponent - 1),
      context,
    ),
  )
}
