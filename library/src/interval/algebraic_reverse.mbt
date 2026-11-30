///|
/// The reverse-mode functions of IEEE 1788-2015 Table 10.1 that invert an even
/// or monotone algebraic function: `sqr_rev`, `abs_rev`, `pown_rev` and
/// `cosh_rev`. Each is the hull of `{ x in x | f(x) in c }` (10.5.4, equation 5),
/// the natural reverse extension, where `x` is an optional prior interval
/// (default Entire). The preimage of `c` is one or two intervals, found from
/// the inverse function at the ends of `c`; the pieces are then met with `x`.

///|
fn rev_neg_bound(x : @binary.Binary) -> @binary.Binary {
  if x.is_zero() {
    x.abs()
  } else {
    x.neg()
  }
}

///|
/// The bound of `value^(1/degree)` for a possibly infinite or zero `value` and
/// a nonzero `degree` (negative for a negative power): the limit at an infinite
/// `value`, the pole at zero for a negative degree, otherwise the directed
/// `rootn` of the exact point.
fn rev_root_bound(
  value : @binary.Binary,
  degree : Int32,
  precision : Int32,
  upper~ : Bool,
) -> @binary.Binary {
  if degree == 1 {
    return value
  }
  if value.classify() == FpClass::Infinity {
    return if degree < 0 { @binary.Binary::zero(precision~) } else { value }
  }
  if value.is_zero() {
    return if degree < 0 {
      pos_inf(precision)
    } else {
      @binary.Binary::zero(precision~)
    }
  }
  let bound = if degree == 2 {
    let point = Interval::exact(value, precision=value.precision())
    let root = point.sqrt()
    if upper {
      root.hi_
    } else {
      root.lo_
    }
  } else if degree % 2 == 0 && value.signum() == Sign::Negative {
    // an even root of a negative value is empty: its upper end is -inf, its lower end +inf
    if upper {
      neg_inf(value.precision())
    } else {
      pos_inf(value.precision())
    }
  } else {
    directed_rootn_bound(value, degree, upper)
  }
  if bound.is_zero() {
    @binary.Binary::zero(precision~)
  } else {
    bound
  }
}

///|
/// The directed `rootn` of the finite nonzero `value` (not an even root of a negative value): the
/// one bound that `Interval::exact(value).rootn(degree)` would keep, from one kernel evaluation
/// instead of two. The enclosure of a point is `[RD(f), RU(f)]` for `f` monotone, so the bound
/// is the directed result at the point. A kernel error gives the bound of the range of the
/// function, as `Interval::rootn` does (`[0, +inf]` for an even degree, the whole line for an
/// odd one).
fn directed_rootn_bound(
  value : @binary.Binary,
  degree : Int32,
  upper : Bool,
) -> @binary.Binary {
  let precision = value.precision()
  let rounding = if upper {
    @binary.BinaryRoundingMode::RoundTowardPositive
  } else {
    @binary.BinaryRoundingMode::RoundTowardNegative
  }
  match
    value.try_rootn_ctx(
      degree,
      @binary.BinaryContext::new(precision~, rounding~),
    ) {
    Ok(result) => result.0
    Err(_) =>
      if upper {
        pos_inf(precision)
      } else if degree % 2 == 0 {
        @binary.Binary::zero(precision~)
      } else {
        neg_inf(precision)
      }
  }
}

///|
/// The directed `acosh` of `value >= 1` (one kernel evaluation; a kernel error gives the bound of
/// the range `[0, +inf]`, as `Interval::acosh` does).
fn directed_acosh_bound(value : @binary.Binary, upper : Bool) -> @binary.Binary {
  let precision = value.precision()
  let rounding = if upper {
    @binary.BinaryRoundingMode::RoundTowardPositive
  } else {
    @binary.BinaryRoundingMode::RoundTowardNegative
  }
  match value.try_acosh_ctx(@binary.BinaryContext::new(precision~, rounding~)) {
    Ok(result) => result.0
    Err(_) =>
      if upper {
        pos_inf(precision)
      } else {
        @binary.Binary::zero(precision~)
      }
  }
}

///|
/// The two symmetric pieces `[-r_hi, -r_lo]` and `[r_lo, r_hi]` of the preimage
/// of `c` cut at `floor` under an even function whose inverse on the positive
/// side is `root`; none when `c` lies below `floor`.
fn rev_symmetric_pieces(
  c : Interval,
  floor : @binary.Binary,
  root : (@binary.Binary, Bool) -> @binary.Binary,
) -> Array[RevPiece] {
  let pieces : Array[RevPiece] = []
  if c.is_empty() || c.hi_.compare(floor) < 0 {
    return pieces
  }
  let lo = if c.lo_.compare(floor) < 0 { floor } else { c.lo_ }
  let r_lo = root(lo, false)
  let r_hi = root(c.hi_, true)
  pieces.push(rev_piece(rev_neg_bound(r_hi), false, rev_neg_bound(r_lo), false))
  pieces.push(rev_piece(r_lo, false, r_hi, false))
  pieces
}

///|
fn rev_prior_precision(c : Interval, x : Interval?) -> (Int32, Interval) {
  match x {
    Some(prior) => (Int32::max(c.precision_, prior.precision_), prior)
    None => (c.precision_, Interval::entire(precision=c.precision_))
  }
}

///|
/// `sqrRev(c, x)`: the hull of `{ x in x | x^2 in c }`. For `c = [1, 4]` and
/// the default prior it is `[-2, 2]`; with the prior `[0, 1.2]` it is `[1, 1.2]`.
pub fn Interval::sqr_rev(self : Interval, x? : Interval) -> Interval {
  let (precision, prior) = rev_prior_precision(self, x)
  let pieces = rev_symmetric_pieces(self, @binary.Binary::zero(precision~), fn(
    value,
    upper,
  ) {
    rev_root_bound(value, 2, precision, upper~)
  })
  rev_hull_in_prior(pieces, prior, precision)
}

///|
/// `absRev(c, x)`: the hull of `{ x in x | |x| in c }`.
pub fn Interval::abs_rev(self : Interval, x? : Interval) -> Interval {
  let (precision, prior) = rev_prior_precision(self, x)
  let pieces = rev_symmetric_pieces(self, @binary.Binary::zero(precision~), fn(
    value,
    _upper,
  ) {
    value
  })
  rev_hull_in_prior(pieces, prior, precision)
}

///|
/// `coshRev(c, x)`: the hull of `{ x in x | cosh(x) in c }`; `cosh` is at least
/// 1, so the part of `c` below 1 contributes nothing.
pub fn Interval::cosh_rev(self : Interval, x? : Interval) -> Interval {
  let (precision, prior) = rev_prior_precision(self, x)
  let one = @binary.Binary::from_int(1, precision~)
  let pieces = rev_symmetric_pieces(self, one, fn(value, upper) {
    if value.classify() == FpClass::Infinity {
      return value
    }
    let bound = directed_acosh_bound(value, upper)
    if bound.is_zero() {
      @binary.Binary::zero(precision~)
    } else {
      bound
    }
  })
  rev_hull_in_prior(pieces, prior, precision)
}

///|
/// `pownRev(c, x, p)`: the hull of `{ x in x | x^p in c }`, with `x^p` the
/// integer power of `pown`: `x^0 = 1` for every `x`, and for `p < 0` only
/// `x != 0` is in the domain. The prior `x` is the optional last argument here.
pub fn Interval::pown_rev(
  self : Interval,
  p : Int32,
  x? : Interval,
) -> Interval {
  let (precision, prior) = rev_prior_precision(self, x)
  let zero = @binary.Binary::zero(precision~)
  let neg_inf_bound = neg_inf(precision)
  let pos_inf_bound = pos_inf(precision)
  let pieces : Array[RevPiece] = []
  if self.is_empty() {
    return empty_interval(precision)
  }
  let even = p % 2 == 0
  if p == 0 {
    // x^0 = 1 for every real x
    let one = @binary.Binary::from_int(1, precision~)
    if self.lo_.compare(one) <= 0 && self.hi_.compare(one) >= 0 {
      pieces.push(rev_piece(neg_inf_bound, false, pos_inf_bound, false))
    }
  } else if p > 0 && even {
    for
      piece in rev_symmetric_pieces(self, zero, fn(value, upper) {
        rev_root_bound(value, p, precision, upper~)
      }) {
      pieces.push(piece)
    }
  } else if p > 0 {
    // odd positive power: increasing, one piece
    pieces.push(
      rev_piece(
        rev_root_bound(self.lo_, p, precision, upper=false),
        false,
        rev_root_bound(self.hi_, p, precision, upper=true),
        false,
      ),
    )
  } else if even {
    // negative even power: x^p > 0, decreasing in |x|, x != 0
    if self.hi_.signum() == Sign::Positive {
      let lo = if self.lo_.signum() == Sign::Negative || self.lo_.is_zero() {
        zero
      } else {
        self.lo_
      }
      let r_hi = rev_root_bound(lo, p, precision, upper=true)
      let r_lo = rev_root_bound(self.hi_, p, precision, upper=false)
      let open_zero = r_lo.is_zero()
      pieces.push(
        rev_piece(rev_neg_bound(r_hi), false, rev_neg_bound(r_lo), open_zero),
      )
      pieces.push(rev_piece(r_lo, open_zero, r_hi, false))
    }
  } else {
    // negative odd power: x^p has the sign of x and is decreasing on each side
    if self.lo_.signum() == Sign::Negative {
      let upper_c = if self.hi_.signum() == Sign::Positive {
        zero
      } else {
        self.hi_
      }
      let x_lo = rev_root_bound(upper_c, p, precision, upper=false)
      let x_lo = if upper_c.is_zero() { neg_inf_bound } else { x_lo }
      let x_hi = rev_root_bound(self.lo_, p, precision, upper=true)
      let x_hi = rev_neg_bound_if_zero(x_hi)
      pieces.push(rev_piece(x_lo, false, x_hi, x_hi.is_zero()))
    }
    if self.hi_.signum() == Sign::Positive {
      let lower_c = if self.lo_.signum() == Sign::Negative || self.lo_.is_zero() {
        zero
      } else {
        self.lo_
      }
      let x_hi = rev_root_bound(lower_c, p, precision, upper=true)
      let x_lo = rev_root_bound(self.hi_, p, precision, upper=false)
      pieces.push(rev_piece(x_lo, x_lo.is_zero(), x_hi, false))
    }
  }
  rev_hull_in_prior(pieces, prior, precision)
}

///|
fn rev_neg_bound_if_zero(x : @binary.Binary) -> @binary.Binary {
  if x.is_zero() {
    x.abs()
  } else {
    x
  }
}

///|
/// The reverse-mode functions on decorated intervals have the trivial
/// decorated version of IEEE 1788-2015 11.7.1: NaI if any input is NaI, else
/// the bare result decorated `Trv`.
fn DecoratedInterval::rev_decorated_unary(
  self : DecoratedInterval,
  x : DecoratedInterval?,
  bare : (Interval, Interval?) -> Interval,
) -> DecoratedInterval {
  let precision = self.interval_.precision_
  if self.is_nai() || (x is Some(prior) && prior.is_nai()) {
    return DecoratedInterval::nai(precision~)
  }
  let prior = match x {
    Some(p) => Some(p.interval_)
    None => None
  }
  DecoratedInterval::new(bare(self.interval_, prior), decoration=Trv)
}

///|
pub fn DecoratedInterval::sqr_rev(
  self : DecoratedInterval,
  x? : DecoratedInterval,
) -> DecoratedInterval {
  self.rev_decorated_unary(x, fn(c, prior) { c.sqr_rev(x?=prior) })
}

///|
pub fn DecoratedInterval::abs_rev(
  self : DecoratedInterval,
  x? : DecoratedInterval,
) -> DecoratedInterval {
  self.rev_decorated_unary(x, fn(c, prior) { c.abs_rev(x?=prior) })
}

///|
pub fn DecoratedInterval::cosh_rev(
  self : DecoratedInterval,
  x? : DecoratedInterval,
) -> DecoratedInterval {
  self.rev_decorated_unary(x, fn(c, prior) { c.cosh_rev(x?=prior) })
}

///|
pub fn DecoratedInterval::pown_rev(
  self : DecoratedInterval,
  p : Int32,
  x? : DecoratedInterval,
) -> DecoratedInterval {
  self.rev_decorated_unary(x, fn(c, prior) { c.pown_rev(p, x?=prior) })
}
