///|
/// Changes of increasing functions or monotone arcs of a circular function.
priv enum NarrowMap {
  Exponential
  Logarithmic
  Circular
}

///|
/// Enclose the increase of the function over an exact positive width d.
/// All these operations are on short directed bounds. A coarser slope
/// can cause a retry but cannot change the result accepted by the caller.
fn Interval::narrow_increase(
  self : Interval,
  kind : NarrowMap,
  d : @binary.Binary,
  low : @binary.Binary,
  high : @binary.Binary,
  down : @binary.BinaryContext,
  up : @binary.BinaryContext,
) -> (@binary.Binary, @binary.Binary)? {
  let r = down.precision()
  let one = @binary.Binary::one(precision=r)
  match kind {
    Exponential => {
      // d <= exp(d)-1 <= d/(1-d), from the series for 0 < d < 1.
      let a = lower_round_bound(low, r)
      let b = upper_round_bound(high, r)
      let denominator = one.sub_ctx(d, down).0
      Some(
        (a.mul_ctx(d, down).0, b.mul_ctx(d, up).0.div_ctx(denominator, up).0),
      )
    }
    Logarithmic => {
      // Integrate 1/t between the positive endpoints.
      let a = lower_round_bound(self.lo_, r)
      let b = upper_round_bound(self.hi_, r)
      guard !a.is_zero() && b.is_finite() else { return None }
      Some((d.div_ctx(b, down).0, d.div_ctx(a, up).0))
    }
    Circular => {
      // The derivative magnitude at the anchor is sqrt(1-f^2).
      // Its change is bounded by d because |f''| <= 1. The two
      // neighbouring function values cannot straddle zero strictly.
      let a = lower_round_bound(bin_min(low.abs(), high.abs()), r)
      let b = upper_round_bound(bin_max(low.abs(), high.abs()), r)
      guard b.compare(one) <= 0 else { return None }
      let lo2 = one.sub_ctx(b.mul_ctx(b, up).0, down).0
      let hi2 = one.sub_ctx(a.mul_ctx(a, down).0, up).0
      let lo = lo2.sqrt_ctx(down).0.sub_ctx(d, down).0
      let hi = hi2.sqrt_ctx(up).0.add_ctx(d, up).0
      Some((lo.mul_ctx(d, down).0, hi.mul_ctx(d, up).0))
    }
  }
}

///|
/// A failed test for the upper endpoint does not discard a certified lower one.
priv struct NarrowImage {
  lower : @binary.Binary
  upper : @binary.Binary?
}

///|
/// The two dyadics 1 - 2^-16 and 1 + 2^-16, used only for dispatch.
let narrow_unit_below : @binary.Binary = @binary.Binary::make(
  @binary.BinCoeff::from_uint64(65535UL),
  -16,
  17,
)

///|
let narrow_unit_above : @binary.Binary = @binary.Binary::make(
  @binary.BinCoeff::from_uint64(65537UL),
  -16,
  17,
)

///|
/// The caller supplies the argument of the smaller image on a monotone
/// interval. The p-bit grid is contained in the (p+16)-bit grid, so two
/// successive roundings down give exactly the required lower endpoint.
fn Interval::try_narrow_image(
  self : Interval,
  kind : NarrowMap,
  anchor : @binary.Binary,
  evaluate : (@binary.Binary, @binary.BinaryContext) -> Result[
    (@binary.Binary, @binary.BinaryFlags),
    @def.ArithmeticError,
  ],
) -> NarrowImage? {
  let p = self.precision()
  guard p >= 32 &&
    p <= @binary.binary_precision_max - 80 &&
    self.is_common_interval() else {
    return None
  }
  let scale = match kind {
    Logarithmic => {
      guard !self.lo_.is_sign_minus() && !self.lo_.is_zero() else {
        return None
      }
      // A logarithm close to zero loses the short slope's useful bits.
      // Screen |x - 1| < 2^-16 before forming either difference.
      let top = self.lo_.ilogb().unwrap()
      if (top == -1 && self.lo_.compare(narrow_unit_below) > 0) ||
        (top == 0 && self.lo_.compare(narrow_unit_above) < 0) {
        return None
      }
      top
    }
    Circular => {
      // At tiny angles the directed scalar kernels already use short bounds.
      guard anchor.ilogb() is Some(top) && top > -(p / 2) else { return None }
      0
    }
    Exponential => 0
  }
  let down = @binary.BinaryContext::new(
    precision=32,
    rounding=BinaryRoundingMode::RoundTowardNegative,
  )
  // Keep both first-order rounding noise (width times 2^-32) and
  // curvature (width squared) small relative to 2^-p. In particular
  // p >= 32 implies d < 2^-23 for the exponential, hence 1-d > 0.
  let limit = Int32::min(20 - p, -(p / 2) - 8)
  let (d, flags) = self.hi_.sub_ctx(self.lo_, down)
  guard !flags.inexact() &&
    d.ilogb() is Some(e) &&
    e.to_int64() - scale.to_int64() <= limit.to_int64() else {
    return None
  }
  let trial = down.with_precision(p + 16).with_refinement_limit(Some(1))
  guard evaluate(anchor, trial) is Ok((low, status)) else { return None }
  guard low.is_finite() &&
    !low.is_zero() &&
    !status.underflow() &&
    !status.overflow() else {
    return None
  }
  let high = low.next_up_ctx(trial).0
  guard high.is_finite() else { return None }
  Some({
    lower: lower_round_bound(low, p),
    upper: self.narrow_upper(kind, d, low, high, down),
  })
}

///|
/// The smaller image lies in [low, high]. Adding an outward enclosure
/// of the increase gives two bounds for the larger image. Only their
/// common upward rounding may replace evaluation at the other endpoint.
fn Interval::narrow_upper(
  self : Interval,
  kind : NarrowMap,
  d : @binary.Binary,
  low : @binary.Binary,
  high : @binary.Binary,
  down : @binary.BinaryContext,
) -> @binary.Binary? {
  let up = down.with_rounding(BinaryRoundingMode::RoundTowardPositive)
  guard self.narrow_increase(kind, d, low, high, down, up) is Some((a, b)) else {
    return None
  }
  let ceiling = up.with_precision(self.precision())
  let lower = low.add_ctx(a, ceiling).0
  let upper = high.add_ctx(b, ceiling).0
  guard lower.is_finite() && !lower.is_zero() && lower.identical(upper) else {
    return None
  }
  Some(upper)
}
