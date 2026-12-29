///|
/// `[RD(pi), RU(pi)]` at `precision` bits from the cached binary-splitting
/// constant of `binary`: `atan(+inf)` is `pi/2` served from that cache, and
/// scaling by 2 is exact (unbounded exponent range).
fn certified_pi_interval(precision : Int32) -> Interval {
  let infinity = @binary.Binary::inf(precision~)
  let exact = @binary.BinaryContext::new(precision~)
  let two = @binary.Binary::from_int(2, precision=2)
  let bound = fn(rounding) {
    let context = @binary.BinaryContext::new(precision~, rounding~)
    match infinity.try_atan_ctx(context) {
      Ok(result) => result.0.mul_ctx(two, exact).0
      Err(error) => abort(error.message)
    }
  }
  store_interval(
    bound(@binary.BinaryRoundingMode::RoundTowardNegative),
    bound(@binary.BinaryRoundingMode::RoundTowardPositive),
    precision,
  )
}

///|
fn pi_scaled_index_range(value : Interval) -> (SignedBinCoeff, SignedBinCoeff) {
  let lower = rat_mul_int(rat_from_finite_bin(value.lo_), 2)
  let upper = rat_mul_int(rat_from_finite_bin(value.hi_), 2)
  (rat_ceil(lower), rat_floor(upper))
}

///|
fn pi_scaled_endpoint_index(value : @binary.Binary) -> SignedBinCoeff? {
  let scaled = rat_mul_int(rat_from_finite_bin(value), 2)
  if coeff_compare(scaled.den, coeff_one()) == 0 {
    Some(scaled.num)
  } else {
    None
  }
}

///|
fn signed_index_is_odd(index : SignedBinCoeff) -> Bool {
  let residue = signed_coeff_mod4(index)
  residue == 1 || residue == 3
}

///|
fn first_odd_index_at_or_above(index : SignedBinCoeff) -> SignedBinCoeff {
  if signed_index_is_odd(index) {
    index
  } else {
    signed_coeff_add(index, signed_coeff_from_int(1))
  }
}

///|
/// Enclose the real roots of degree `degree` over their domain. A negative
/// degree excludes zero. If zero is an endpoint, only the side with defined
/// points contributes. Degree zero gives the empty interval.
pub fn Interval::rootn(self : Interval, degree : Int32) -> Interval {
  match self.try_rootn(degree) {
    Ok(result) => result
    Err(_) =>
      if degree == 0 {
        // degree 0 is outside the domain of Table 10.5 (q is a nonzero integer): no point, so the empty set
        Interval::empty(precision=self.precision())
      } else if degree % 2 == 0 {
        store_interval(
          @binary.Binary::zero(precision=self.precision()),
          pos_inf(self.precision()),
          self.precision(),
        )
      } else {
        whole_real(self.precision())
      }
  }
}

///|
pub fn Interval::hypot(self : Interval, other : Interval) -> Interval {
  match self.try_hypot(other) {
    Ok(result) => result
    Err(_) => self.sqr().add(other.sqr()).sqrt()
  }
}

///|
pub fn Interval::sinpi(self : Interval) -> Interval {
  match self.try_sinpi() {
    Ok(result) => result
    Err(_) => unit_interval(self.precision())
  }
}

///|
pub fn Interval::cospi(self : Interval) -> Interval {
  match self.try_cospi() {
    Ok(result) => result
    Err(_) => unit_interval(self.precision())
  }
}

///|
pub fn Interval::tanpi(self : Interval) -> Interval {
  match self.try_tanpi() {
    Ok(result) => result
    Err(_) => whole_real(self.precision())
  }
}

///|
pub fn Interval::try_exp2(
  self : Interval,
) -> Result[Interval, @def.ArithmeticError] {
  self.try_certified_monotone(true, fn(value, context) {
    value.try_exp2_ctx(context)
  })
}

///|
pub fn Interval::try_exp10(
  self : Interval,
) -> Result[Interval, @def.ArithmeticError] {
  self.try_certified_monotone(true, fn(value, context) {
    value.try_exp10_ctx(context)
  })
}

///|
pub fn Interval::try_log2(
  self : Interval,
) -> Result[Interval, @def.ArithmeticError] {
  if self.is_empty() {
    return Ok(self)
  }
  let zero = @binary.Binary::zero(precision=self.precision())
  if self.hi_.compare(zero) <= 0 {
    return Ok(empty_interval(self.precision()))
  }
  let restricted = self.intersection(
    store_interval(zero, pos_inf(self.precision()), self.precision()),
  )
  restricted.try_certified_monotone(true, fn(value, context) {
    value.try_log2_ctx(context)
  })
}

///|
pub fn Interval::try_log10(
  self : Interval,
) -> Result[Interval, @def.ArithmeticError] {
  if self.is_empty() {
    return Ok(self)
  }
  let zero = @binary.Binary::zero(precision=self.precision())
  if self.hi_.compare(zero) <= 0 {
    return Ok(empty_interval(self.precision()))
  }
  let restricted = self.intersection(
    store_interval(zero, pos_inf(self.precision()), self.precision()),
  )
  restricted.try_certified_monotone(true, fn(value, context) {
    value.try_log10_ctx(context)
  })
}

///|
pub fn Interval::try_rootn(
  self : Interval,
  degree : Int32,
) -> Result[Interval, @def.ArithmeticError] {
  guard degree != 0 else {
    return Err(
      @def.ArithmeticError::domain_error("rootn degree must not be zero"),
    )
  }
  if self.is_empty() {
    return Ok(self)
  }
  if degree == 1 {
    return if self.lo_.is_negative_zero() || self.hi_.is_negative_zero() {
      Ok(self.with_canonical_zero_endpoints())
    } else {
      Ok(self)
    }
  }
  let evaluate = fn(value : @binary.Binary, context : @binary.BinaryContext) {
    canonical_interval_endpoint(value, self.precision()).try_rootn_ctx(
      degree, context,
    )
  }
  if degree > 0 {
    if degree % 2 == 0 && self.lo_.signum() == Sign::Negative {
      if self.hi_.signum() == Sign::Negative {
        return Ok(empty_interval(self.precision()))
      }
      // The clipped lower end is exactly zero.
      let precision = self.precision()
      let up = @binary.BinaryContext::new(
        precision~,
        rounding=BinaryRoundingMode::RoundTowardPositive,
      )
      return evaluate(self.hi_, up).map(fn(result) {
        store_interval(@binary.Binary::zero(precision~), result.0, precision)
      })
    }
    return self.try_certified_monotone(true, evaluate)
  }
  // A negative root decreases on each component of its domain. At zero
  // the sign of the limit comes from the side, never the stored zero.
  let lo = self.lo_.signum()
  let hi = self.hi_.signum()
  let negative = lo == Sign::Negative && degree % 2 != 0
  let positive = hi == Sign::Positive
  if negative && positive {
    return Ok(whole_real(self.precision()))
  }
  if !negative && !positive {
    return Ok(empty_interval(self.precision()))
  }
  if lo == Sign::Positive || hi == Sign::Negative {
    return self.try_certified_monotone(false, evaluate)
  }
  // Exactly one side reaches the pole. Only the opposite end needs a
  // directed evaluation, including when an even root discards x < 0.
  let precision = self.precision()
  let end = if negative { self.lo_ } else { self.hi_ }
  let rounding = if negative {
    BinaryRoundingMode::RoundTowardPositive
  } else {
    BinaryRoundingMode::RoundTowardNegative
  }
  end
  .try_rootn_ctx(degree, @binary.BinaryContext::new(precision~, rounding~))
  .map(fn(result) {
    let bound = canonical_interval_endpoint(result.0, precision)
    if negative {
      store_interval(neg_inf(precision), bound, precision)
    } else {
      store_interval(bound, pos_inf(precision), precision)
    }
  })
}

///|
pub fn Interval::try_hypot(
  self : Interval,
  other : Interval,
) -> Result[Interval, @def.ArithmeticError] {
  let precision = Int32::max(self.precision(), other.precision())
  if self.is_empty() || other.is_empty() {
    return Ok(empty_interval(precision))
  }
  let left = self.abs()
  let right = other.abs()
  let downward = @binary.BinaryContext::new(
    precision~,
    rounding=@binary.BinaryRoundingMode::RoundTowardNegative,
  )
  let upward = @binary.BinaryContext::new(
    precision~,
    rounding=@binary.BinaryRoundingMode::RoundTowardPositive,
  )
  left.lo_
  .try_hypot_ctx(right.lo_, downward)
  .bind(fn(lower) {
    left.hi_
    .try_hypot_ctx(right.hi_, upward)
    .map(fn(upper) { store_interval(lower.0, upper.0, precision) })
  })
}

///|
/// One directed `base^exponent` of the kernel (`downward` or `upward` rounding at `precision`).
fn try_pow_directed(
  base : @binary.Binary,
  exponent : @binary.Binary,
  precision : Int32,
  upper : Bool,
) -> Result[@binary.Binary, @def.ArithmeticError] {
  let rounding = if upper {
    @binary.BinaryRoundingMode::RoundTowardPositive
  } else {
    @binary.BinaryRoundingMode::RoundTowardNegative
  }
  canonical_interval_endpoint(base, precision)
  .try_pow_ctx(exponent, @binary.BinaryContext::new(precision~, rounding~))
  .map(fn(result) { result.0 })
}

///|
/// The hull of `x^y` over the corners of the box `[xl, xh] x [yl, yh]` (`0 <= xl`), the lower end
/// rounded down and the upper end up, from the corners that can hold the extremes. `x^y` is
/// nondecreasing in `x` where `y >= 0` and nonincreasing where `y <= 0`; for a fixed `x` it is
/// nondecreasing in `y` where `x >= 1` and nonincreasing where `x <= 1`. So where the exponent
/// box does not straddle 0 one corner holds the minimum and one the maximum (two evaluations);
/// where it straddles 0 the minimum is at `(xl, yh)` or `(xh, yl)` and the maximum at `(xl, yl)`
/// or `(xh, yh)` (four evaluations, each in the one direction that is used). The directed
/// rounding is monotone, so the minimum of the four rounded corners is the rounded minimum corner.
fn try_pow_corner_bounds(
  xl : @binary.Binary,
  xh : @binary.Binary,
  yl : @binary.Binary,
  yh : @binary.Binary,
  precision : Int32,
) -> Result[(@binary.Binary, @binary.Binary), @def.ArithmeticError] {
  let one = @binary.Binary::one(precision~)
  let at = fn(x : @binary.Binary, y : @binary.Binary, upper : Bool) {
    try_pow_directed(x, y, precision, upper)
  }
  if yl.signum() != Sign::Negative {
    // y >= 0: nondecreasing in x, so the minimum is at xl and the maximum at xh
    let y_low = if xl.compare(one) >= 0 { yl } else { yh }
    let y_high = if xh.compare(one) >= 0 { yh } else { yl }
    at(xl, y_low, false).bind(fn(lower) {
      at(xh, y_high, true).map(fn(upper) { (lower, upper) })
    })
  } else if yh.signum() != Sign::Positive {
    // y <= 0: nonincreasing in x, so the minimum is at xh and the maximum at xl
    let y_low = if xh.compare(one) >= 0 { yl } else { yh }
    let y_high = if xl.compare(one) >= 0 { yh } else { yl }
    at(xh, y_low, false).bind(fn(lower) {
      at(xl, y_high, true).map(fn(upper) { (lower, upper) })
    })
  } else {
    at(xl, yh, false).bind(fn(a) {
      at(xh, yl, false).bind(fn(b) {
        at(xl, yl, true).bind(fn(c) {
          at(xh, yh, true).map(fn(d) { (bin_min(a, b), bin_max(c, d)) })
        })
      })
    })
  }
}

///|
pub fn Interval::try_pow(
  self : Interval,
  exponent : Interval,
) -> Result[Interval, @def.ArithmeticError] {
  let precision = Int32::max(self.precision(), exponent.precision())
  if self.is_empty() || exponent.is_empty() {
    return Ok(empty_interval(precision))
  }
  let zero = @binary.Binary::zero(precision~)
  let one = @binary.Binary::one(precision~)
  let nonnegative = self.intersection(
    store_interval(zero, pos_inf(precision), precision),
  )
  if nonnegative.is_empty() {
    return Ok(empty_interval(precision))
  }
  if nonnegative.hi_.is_zero() {
    if exponent.hi_.signum() != Sign::Positive {
      return Ok(empty_interval(precision))
    }
    return Ok(zero_radius_interval(zero, precision))
  }
  try_pow_corner_bounds(
    nonnegative.lo_,
    nonnegative.hi_,
    exponent.lo_,
    exponent.hi_,
    precision,
  ).map(fn(bounds) {
    let mut lower = bounds.0
    let mut upper = bounds.1
    if nonnegative.contains_zero() {
      if exponent.hi_.signum() == Sign::Positive {
        lower = bin_min(lower, zero)
      }
      if exponent.lo_.signum() == Sign::Negative {
        upper = pos_inf(precision)
      }
    }
    if nonnegative.lo_.compare(one) <= 0 && nonnegative.hi_.compare(one) >= 0 {
      lower = bin_min(lower, one)
      upper = bin_max(upper, one)
    }
    if exponent.lo_.signum() != Sign::Positive &&
      exponent.hi_.signum() != Sign::Negative {
      lower = bin_min(lower, one)
      upper = bin_max(upper, one)
    }
    store_interval(lower, upper, precision)
  })
}

///|
pub fn Interval::try_sinpi(
  self : Interval,
) -> Result[Interval, @def.ArithmeticError] {
  if self.is_empty() {
    return Ok(self)
  }
  if !self.is_common_interval() {
    return Ok(unit_interval(self.precision()))
  }
  self.try_sine_like_hull(pi_scaled_index_range(self), 0, fn(value, context) {
    value.try_sinpi_ctx(context)
  })
}

///|
pub fn Interval::try_cospi(
  self : Interval,
) -> Result[Interval, @def.ArithmeticError] {
  if self.is_empty() {
    return Ok(self)
  }
  if !self.is_common_interval() {
    return Ok(unit_interval(self.precision()))
  }
  self.try_sine_like_hull(pi_scaled_index_range(self), 1, fn(value, context) {
    value.try_cospi_ctx(context)
  })
}

///|
pub fn Interval::try_tanpi(
  self : Interval,
) -> Result[Interval, @def.ArithmeticError] {
  if self.is_empty() {
    return Ok(self)
  }
  if !self.is_common_interval() {
    return Ok(whole_real(self.precision()))
  }
  let indices = pi_scaled_index_range(self)
  let first_pole = first_odd_index_at_or_above(indices.0)
  let has_pole = signed_coeff_compare(first_pole, indices.1) <= 0
  let downward = @binary.BinaryContext::new(
    precision=self.precision(),
    rounding=@binary.BinaryRoundingMode::RoundTowardNegative,
  )
  let upward = @binary.BinaryContext::new(
    precision=self.precision(),
    rounding=@binary.BinaryRoundingMode::RoundTowardPositive,
  )
  if !has_pole {
    return self.lo_
      .try_tanpi_ctx(downward)
      .bind(fn(lower) {
        self.hi_
        .try_tanpi_ctx(upward)
        .map(fn(upper) { store_interval(lower.0, upper.0, self.precision()) })
      })
  }
  let lower_index = pi_scaled_endpoint_index(self.lo_)
  let upper_index = pi_scaled_endpoint_index(self.hi_)
  let pole_at_lower = match lower_index {
    Some(index) => signed_coeff_compare(index, first_pole) == 0
    None => false
  }
  let pole_at_upper = match upper_index {
    Some(index) => signed_coeff_compare(index, first_pole) == 0
    None => false
  }
  if pole_at_lower && pole_at_upper {
    return Ok(empty_interval(self.precision()))
  }
  let next_pole = signed_coeff_add(first_pole, signed_coeff_from_int(2))
  if pole_at_lower && signed_coeff_compare(next_pole, indices.1) > 0 {
    return self.hi_
      .try_tanpi_ctx(upward)
      .map(fn(upper) {
        store_interval(neg_inf(self.precision()), upper.0, self.precision())
      })
  }
  if pole_at_upper {
    return self.lo_
      .try_tanpi_ctx(downward)
      .map(fn(lower) {
        store_interval(lower.0, pos_inf(self.precision()), self.precision())
      })
  }
  Ok(whole_real(self.precision()))
}

///|
/// Total: the `try_sinh` form, or the range of the function when the kernel cannot
/// certify a bound (issue 449).
pub fn Interval::sinh(self : Interval) -> Interval {
  match self.try_sinh() {
    Ok(result) => result
    Err(_) => whole_real(self.precision())
  }
}

///|
/// Total: the `try_cosh` form, or the range of the function when the kernel cannot
/// certify a bound (issue 449).
pub fn Interval::cosh(self : Interval) -> Interval {
  match self.try_cosh() {
    Ok(result) => result
    Err(_) =>
      store_interval(
        @binary.Binary::one(precision=self.precision()),
        pos_inf(self.precision()),
        self.precision(),
      )
  }
}

///|
/// Total: the `try_tanh` form, or the range of the function when the kernel cannot
/// certify a bound (issue 449).
pub fn Interval::tanh(self : Interval) -> Interval {
  match self.try_tanh() {
    Ok(result) => result
    Err(_) => unit_interval(self.precision())
  }
}

///|
/// Total: the `try_asinh` form, or the range of the function when the kernel cannot
/// certify a bound (issue 449).
pub fn Interval::asinh(self : Interval) -> Interval {
  match self.try_asinh() {
    Ok(result) => result
    Err(_) => whole_real(self.precision())
  }
}

///|
/// Total: the `try_acosh` form, or the range of the function when the kernel cannot
/// certify a bound (issue 449).
pub fn Interval::acosh(self : Interval) -> Interval {
  match self.try_acosh() {
    Ok(result) => result
    Err(_) =>
      store_interval(
        @binary.Binary::zero(precision=self.precision()),
        pos_inf(self.precision()),
        self.precision(),
      )
  }
}

///|
/// Total: the `try_atanh` form, or the range of the function when the kernel cannot
/// certify a bound (issue 449).
pub fn Interval::atanh(self : Interval) -> Interval {
  match self.try_atanh() {
    Ok(result) => result
    Err(_) => whole_real(self.precision())
  }
}

///|
/// `[-pi/2, pi/2]` as an enclosure that needs no kernel at the target precision:
/// pi is evaluated at no more than 64 bits and rounded outward.
fn half_pi_range(precision : Int32) -> Interval {
  let pi = pi_range(precision)
  let bound = pi.hi_.with_precision(
    precision,
    @binary.BinaryRoundingMode::RoundTowardPositive,
  )
  let half = Interval::exact(bound, precision~).div(
    Interval::from_int(2, precision~),
  )
  store_interval(half.hi_.neg(), half.hi_, precision)
}

///|
/// `[0, pi]` at `precision` bits, from a constant of at most 64 bits.
fn pi_range(precision : Int32) -> Interval {
  let pi = certified_pi_interval(Int32::min(precision, 64))
  store_interval(
    @binary.Binary::zero(precision~),
    pi.hi_.with_precision(
      precision,
      @binary.BinaryRoundingMode::RoundTowardPositive,
    ),
    precision,
  )
}
