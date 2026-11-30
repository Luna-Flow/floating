///|
fn Interval::try_certified_monotone(
  self : Interval,
  increasing : Bool,
  evaluate : (@binary.Binary, @binary.BinaryContext) -> Result[
    (@binary.Binary, @binary.BinaryFlags),
    @def.ArithmeticError,
  ],
) -> Result[Interval, @def.ArithmeticError] {
  if self.is_empty() {
    return Ok(self)
  }
  let downward = @binary.BinaryContext::new(
    precision=self.precision_,
    rounding=@binary.BinaryRoundingMode::RoundTowardNegative,
  )
  let upward = @binary.BinaryContext::new(
    precision=self.precision_,
    rounding=@binary.BinaryRoundingMode::RoundTowardPositive,
  )
  let lower_source = if increasing { self.lo_ } else { self.hi_ }
  let upper_source = if increasing { self.hi_ } else { self.lo_ }
  evaluate(lower_source, downward).bind(fn(lower) {
    evaluate(upper_source, upward).map(fn(upper) {
      store_interval(lower.0, upper.0, self.precision_)
    })
  })
}

///|
fn Interval::unit_domain(self : Interval) -> Interval {
  let one = @binary.Binary::one(precision=self.precision_)
  self.intersection(store_interval(one.neg(), one, self.precision_))
}

///|
pub fn Interval::try_asin(
  self : Interval,
) -> Result[Interval, @def.ArithmeticError] {
  self
  .unit_domain()
  .try_certified_monotone(true, fn(value, context) {
    value.try_asin_ctx(context)
  })
}

///|
pub fn Interval::try_acos(
  self : Interval,
) -> Result[Interval, @def.ArithmeticError] {
  self
  .unit_domain()
  .try_certified_monotone(false, fn(value, context) {
    value.try_acos_ctx(context)
  })
}

///|
pub fn Interval::try_atan(
  self : Interval,
) -> Result[Interval, @def.ArithmeticError] {
  self.try_certified_monotone(true, fn(value, context) {
    value.try_atan_ctx(context)
  })
}

///|
fn try_certified_atan2_point(
  ordinate : @binary.Binary,
  abscissa : @binary.Binary,
  precision : Int32,
) -> Result[Interval, @def.ArithmeticError] {
  let ordinate = canonical_interval_endpoint(ordinate, precision)
  let abscissa = canonical_interval_endpoint(abscissa, precision)
  if ordinate.is_zero() && abscissa.is_zero() {
    return Ok(empty_interval(precision))
  }
  let downward = @binary.BinaryContext::new(
    precision~,
    rounding=@binary.BinaryRoundingMode::RoundTowardNegative,
  )
  let upward = @binary.BinaryContext::new(
    precision~,
    rounding=@binary.BinaryRoundingMode::RoundTowardPositive,
  )
  ordinate
  .try_atan2_ctx(abscissa, downward)
  .bind(fn(lower) {
    ordinate
    .try_atan2_ctx(abscissa, upward)
    .map(fn(upper) { store_interval(lower.0, upper.0, precision) })
  })
}

///|
/// Corner of the box `[ordinate] x [abscissa]` at which `atan2(y, x)` attains
/// its minimum (`upper = false`) or maximum (`upper = true`), as `(y, x)`.
/// The caller has excluded the cut crossing and the point ordinate `[0, 0]`, so the
/// corner is never the origin: the corner `(0, 0)` is picked only when `y.lo >= 0`,
/// the picked `x` is `0` and the picked `y` is `y.hi = 0`, which is `y = [0, 0]`.
///
/// Monotonicity argument. Away from the origin and the branch cut,
/// `d atan2 / dy = x / r^2` and `d atan2 / dx = -y / r^2`, so for fixed `x`
/// the angle is nondecreasing in `y` iff `x >= 0` (constant when `x = 0`), and
/// for fixed `y` it is nonincreasing in `x` iff `y >= 0`. The caller has
/// excluded the cut crossing (`x.lo < 0` with `y.lo < 0 <= y.hi`), so a `y`
/// endpoint equal to zero belongs to the side of the other endpoint: the value
/// `atan2(+0, x < 0) = pi` is the limit from `y > 0`, and `atan2(0, x > 0) = 0`
/// is the limit from `y < 0`. Hence every edge of the box is monotone and the
/// extrema over the whole box are attained at corners, one per bound:
/// - `y >= 0` (Pos): the angle is nonincreasing in `x`, so the minimum has
///   `x = x.hi` and the maximum `x = x.lo`; at that `x` the `y` direction is
///   fixed by its sign (`x = 0`: constant, take the nonzero `y.hi`).
/// - `y <= 0`, `y.lo < 0` (Neg): the angle is nondecreasing in `x`, minimum at
///   `x.lo`, maximum at `x.hi`; the `y` direction is as above (`x = 0`: take
///   `y.lo`).
/// - `y.lo < 0 < y.hi` (Mixed): the early return leaves `x.lo >= 0`, so the
///   angle is nondecreasing in `y` (minimum `y.lo`, maximum `y.hi`) and, at
///   `y.lo < 0` nondecreasing in `x`, at `y.hi > 0` nonincreasing: both bounds
///   sit at `x.lo`.
/// Axis points of the general algorithm lie between these extremes.
fn atan2_extreme_corner(
  ordinate : Interval,
  abscissa : Interval,
  upper : Bool,
) -> (@binary.Binary, @binary.Binary) {
  let zero = @binary.Binary::zero(precision=ordinate.precision_)
  let yl = ordinate.lo_
  let yh = ordinate.hi_
  let xl = abscissa.lo_
  let xh = abscissa.hi_
  let (y, x) = if yl.compare(zero) >= 0 {
    let x = if upper { xl } else { xh }
    let c = x.compare(zero)
    let y = if c == 0 { yh } else if (c > 0) == upper { yh } else { yl }
    (y, x)
  } else if yh.compare(zero) <= 0 {
    let x = if upper { xh } else { xl }
    let c = x.compare(zero)
    let y = if c == 0 { yl } else if (c > 0) == upper { yh } else { yl }
    (y, x)
  } else if upper {
    (yh, xl)
  } else {
    (yl, xl)
  }
  (y, x)
}

///|
/// `atan2` of two intervals, by the class of the box (after one canonicalisation of the
/// zero ends): empty operand, empty result; the box crosses the cut (`x.lo < 0`,
/// `y.lo < 0 <= y.hi`), the stand-in `[-RU(pi), RU(pi)]`, which is the hull of the range;
/// the point ordinate `[0, 0]`, the hull of the values at the two ends of `x` (`0` at an
/// end with `x > 0`, `pi` at an end with `x < 0`, nothing at `x = 0`); every other box,
/// two directed evaluations at the extremal corners.
pub fn Interval::try_atan2(
  self : Interval,
  abscissa : Interval,
) -> Result[Interval, @def.ArithmeticError] {
  let precision = Int32::max(self.precision_, abscissa.precision_)
  if self.is_empty() || abscissa.is_empty() {
    return Ok(empty_interval(precision))
  }
  let ordinate = store_interval(
    canonical_interval_endpoint(self.lo_, precision),
    canonical_interval_endpoint(self.hi_, precision),
    precision,
  )
  let abscissa = store_interval(
    canonical_interval_endpoint(abscissa.lo_, precision),
    canonical_interval_endpoint(abscissa.hi_, precision),
    precision,
  )
  let zero = @binary.Binary::zero(precision~)
  if abscissa.lo_.compare(zero) < 0 &&
    ordinate.lo_.compare(zero) < 0 &&
    ordinate.hi_.compare(zero) >= 0 {
    let pi = certified_pi_interval(precision)
    return Ok(store_interval(pi.hi_.neg(), pi.hi_, precision))
  }
  if ordinate.lo_.is_zero() && ordinate.hi_.is_zero() {
    return try_certified_atan2_point(ordinate.lo_, abscissa.lo_, precision).bind(fn(
        at_lower,
      ) {
        try_certified_atan2_point(ordinate.lo_, abscissa.hi_, precision).map(fn(
          at_upper,
        ) {
          include_angle_hull(at_lower, at_upper)
        })
      },
    )
  }
  let (ly, lx) = atan2_extreme_corner(ordinate, abscissa, false)
  let (uy, ux) = atan2_extreme_corner(ordinate, abscissa, true)
  let downward = @binary.BinaryContext::new(
    precision~,
    rounding=@binary.BinaryRoundingMode::RoundTowardNegative,
  )
  let upward = @binary.BinaryContext::new(
    precision~,
    rounding=@binary.BinaryRoundingMode::RoundTowardPositive,
  )
  ly
  .try_atan2_ctx(lx, downward)
  .bind(fn(lower) {
    uy
    .try_atan2_ctx(ux, upward)
    .map(fn(upper) { store_interval(lower.0, upper.0, precision) })
  })
}

///|
pub fn Interval::try_sinh(
  self : Interval,
) -> Result[Interval, @def.ArithmeticError] {
  self.try_certified_monotone(true, fn(value, context) {
    value.try_sinh_ctx(context)
  })
}

///|
pub fn Interval::try_cosh(
  self : Interval,
) -> Result[Interval, @def.ArithmeticError] {
  self
  .abs()
  .try_certified_monotone(true, fn(value, context) {
    value.try_cosh_ctx(context)
  })
}

///|
pub fn Interval::try_tanh(
  self : Interval,
) -> Result[Interval, @def.ArithmeticError] {
  self.try_certified_monotone(true, fn(value, context) {
    value.try_tanh_ctx(context)
  })
}

///|
pub fn Interval::try_asinh(
  self : Interval,
) -> Result[Interval, @def.ArithmeticError] {
  self.try_certified_monotone(true, fn(value, context) {
    value.try_asinh_ctx(context)
  })
}

///|
pub fn Interval::try_acosh(
  self : Interval,
) -> Result[Interval, @def.ArithmeticError] {
  if self.is_empty() {
    return Ok(self)
  }
  let one = @binary.Binary::one(precision=self.precision_)
  if self.hi_.compare(one) < 0 {
    return Ok(empty_interval(self.precision_))
  }
  let restricted = self.intersection(
    store_interval(one, pos_inf(self.precision_), self.precision_),
  )
  restricted.try_certified_monotone(true, fn(value, context) {
    value.try_acosh_ctx(context)
  })
}

///|
pub fn Interval::try_atanh(
  self : Interval,
) -> Result[Interval, @def.ArithmeticError] {
  if self.is_empty() {
    return Ok(self)
  }
  let one = @binary.Binary::one(precision=self.precision_)
  let minus_one = one.neg()
  if self.hi_.compare(minus_one) < 0 || self.lo_.compare(one) > 0 {
    return Ok(empty_interval(self.precision_))
  }
  let restricted = self.intersection(
    store_interval(minus_one, one, self.precision_),
  )
  // The domain is the open interval (-1, 1): the single point 1 or -1 (what is
  // left of [1, +inf) or (-inf, -1]) has no image.
  if restricted.is_singleton() &&
    (restricted.lo_.compare(one) == 0 || restricted.lo_.compare(minus_one) == 0) {
    return Ok(empty_interval(self.precision_))
  }
  restricted.try_certified_monotone(true, fn(value, context) {
    value.try_atanh_ctx(context)
  })
}

///|
/// Direction of a sine-like function on an interval that contains no extremum.
/// `lo_index` and `hi_index` are `ceil(q(lo))` and `floor(q(hi))` for the
/// quotient `q` in quarter turns; `shift` is 0 for sine and 1 for cosine
/// (`cos x = sin(x + pi/2)` moves every index by one). The caller guarantees
/// that no index with sine residue 1 or 3 lies in the range, so the interval
/// stays inside one arc between two consecutive extrema. If an integer index
/// is in the range it is a zero crossing: sine increases through residue 0 and
/// decreases through residue 2. Otherwise the interval lies strictly inside
/// the arc `[k, k + 1)` with `k = lo_index - 1`, and sine increases on arcs of
/// residue 0 and 3, decreases on 1 and 2.
fn trig_arc_increasing(
  lo_index : SignedBinCoeff,
  hi_index : SignedBinCoeff,
  shift : Int32,
) -> Bool {
  if signed_coeff_compare(lo_index, hi_index) <= 0 {
    (signed_coeff_mod4(lo_index) + shift) % 4 == 0
  } else {
    let arc = (
        signed_coeff_mod4(signed_coeff_sub(lo_index, signed_coeff_from_int(1))) +
        shift
      ) %
      4
    arc == 0 || arc == 3
  }
}

///|
/// Hull of a sine-like function over `self` from correctly rounded endpoint
/// values, given the critical index range `indices` (see
/// `trig_arc_increasing`). A bound is `-1` / `1` when an extremum lies inside;
/// otherwise it is a directed endpoint value. With no extremum inside the
/// function is monotone, so each bound needs one evaluation (lower from the
/// lower end of the arc direction, upper from the other). With one extremum of
/// the opposite kind inside, the other bound is the best of both endpoints.
/// Directed rounding is monotone, so these equal the min/max over all four
/// directed endpoint values that the previous code evaluated.
fn Interval::try_sine_like_hull(
  self : Interval,
  indices : (SignedBinCoeff, SignedBinCoeff),
  shift : Int32,
  evaluate : (@binary.Binary, @binary.BinaryContext) -> Result[
    (@binary.Binary, @binary.BinaryFlags),
    @def.ArithmeticError,
  ],
) -> Result[Interval, @def.ArithmeticError] {
  let precision = self.precision_
  let has_min = index_range_contains_residue(indices.0, indices.1, 3 - shift)
  let has_max = index_range_contains_residue(indices.0, indices.1, 1 - shift)
  let downward = @binary.BinaryContext::new(
    precision~,
    rounding=@binary.BinaryRoundingMode::RoundTowardNegative,
  )
  let upward = @binary.BinaryContext::new(
    precision~,
    rounding=@binary.BinaryRoundingMode::RoundTowardPositive,
  )
  let increasing = has_min ||
    has_max ||
    trig_arc_increasing(indices.0, indices.1, shift)
  // For [+-0, +-0] the previous code took the value of the lower endpoint for
  // both bounds (ties of min and max keep the first argument); keep the sign
  // of that zero.
  let both_zero = self.lo_.is_zero() && self.hi_.is_zero()
  let lower_source = if both_zero || increasing { self.lo_ } else { self.hi_ }
  let upper_source = if both_zero || !increasing { self.lo_ } else { self.hi_ }
  let lower = if has_min {
    @binary.Binary::from_int(-1, precision~)
  } else if has_max {
    match evaluate(self.lo_, downward) {
      Ok(a) =>
        match evaluate(self.hi_, downward) {
          Ok(b) => bin_min(a.0, b.0)
          Err(e) => return Err(e)
        }
      Err(e) => return Err(e)
    }
  } else {
    match evaluate(lower_source, downward) {
      Ok(a) => a.0
      Err(e) => return Err(e)
    }
  }
  let upper = if has_max {
    @binary.Binary::one(precision~)
  } else if has_min {
    match evaluate(self.lo_, upward) {
      Ok(a) =>
        match evaluate(self.hi_, upward) {
          Ok(b) => bin_max(a.0, b.0)
          Err(e) => return Err(e)
        }
      Err(e) => return Err(e)
    }
  } else {
    match evaluate(upper_source, upward) {
      Ok(a) => a.0
      Err(e) => return Err(e)
    }
  }
  Ok(store_interval(lower, upper, precision))
}

///|
/// The rational-series path produced `+0` for every zero endpoint (the dyadic
/// conversion of the rational 0); the binary kernels keep the sign of a zero
/// argument. Interval endpoints identify both zeros, and this keeps the stored
/// endpoint identical to the previous result.
fn Interval::with_canonical_zero_endpoints(self : Interval) -> Interval {
  store_interval(
    canonical_interval_endpoint(self.lo_, self.precision_),
    canonical_interval_endpoint(self.hi_, self.precision_),
    self.precision_,
  )
}
