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
/// A true second result marks an unattained bound. A prior ending at the
/// downward rounding strictly below a root does not meet that root. Use
/// the precision of the result, including the prior, so no prior endpoint
/// can lie strictly between a root and its directed rounding.
fn rev_root_bound(
  value : @binary.Binary,
  degree : Int32,
  precision : Int32,
  upper~ : Bool,
) -> (@binary.Binary, Bool) {
  if degree == 1 {
    return (canonical_interval_endpoint(value, precision), false)
  }
  if value.classify() == FpClass::Infinity {
    return if degree < 0 {
      (@binary.Binary::zero(precision~), true)
    } else {
      (value, false)
    }
  }
  if value.is_zero() {
    return if degree < 0 {
      (pos_inf(precision), false)
    } else {
      (@binary.Binary::zero(precision~), false)
    }
  }
  let context = rev_bound_context(precision, upper)
  match value.try_rootn_ctx(degree, context) {
    Ok((bound, flags)) =>
      (canonical_interval_endpoint(bound, precision), flags.inexact())
    // Keep an enclosing range on a certification failure. For a negative
    // degree only the open half-line on the same side of zero contributes.
    Err(_) =>
      if degree < 0 && value.signum() == Sign::Negative {
        if upper {
          (@binary.Binary::zero(precision~), true)
        } else {
          (neg_inf(precision), false)
        }
      } else if upper {
        (pos_inf(precision), false)
      } else if degree < 0 || degree % 2 == 0 {
        (@binary.Binary::zero(precision~), degree < 0)
      } else {
        (neg_inf(precision), false)
      }
  }
}

///|
/// A pair of reflected pieces with the same endpoint membership on both sides.
fn rev_reflect(
  pieces : Array[RevPiece],
  lo : (@binary.Binary, Bool),
  hi : (@binary.Binary, Bool),
) -> Unit {
  pieces.push(rev_piece(rev_neg_bound(hi.0), hi.1, rev_neg_bound(lo.0), lo.1))
  pieces.push(rev_piece(lo.0, lo.1, hi.0, hi.1))
}

///|
/// The two symmetric pieces `[-r_hi, -r_lo]` and `[r_lo, r_hi]` of the preimage
/// of `c` cut at `floor` under an even function whose inverse on the positive
/// side is `root`; none when `c` lies below `floor`.
fn rev_symmetric_pieces(
  c : Interval,
  floor : @binary.Binary,
  root : (@binary.Binary, Bool) -> (@binary.Binary, Bool),
) -> Array[RevPiece] {
  let pieces : Array[RevPiece] = []
  if c.is_empty() || c.hi_.compare(floor) < 0 {
    return pieces
  }
  let lo = if c.lo_.compare(floor) < 0 { floor } else { c.lo_ }
  rev_reflect(pieces, root(lo, false), root(c.hi_, true))
  pieces
}

///|
fn rev_prior_precision(c : Interval, x : Interval?) -> (Int32, Interval) {
  match x {
    Some(prior) => (Int32::max(c.precision(), prior.precision()), prior)
    None => (c.precision(), Interval::entire(precision=c.precision()))
  }
}

///|
/// `sqrRev(c, x)`: the hull of `{ x in x | x^2 in c }`. For `c = [1, 4]` and
/// the default prior it is `[-2, 2]`; with the prior `[0, 1.2]` it is `[1, 1.2]`.
pub fn Interval::sqr_rev(self : Interval, x? : Interval) -> Interval {
  self.pown_rev(2, x?)
}

///|
/// `absRev(c, x)`: the hull of `{ x in x | |x| in c }`.
pub fn Interval::abs_rev(self : Interval, x? : Interval) -> Interval {
  let (precision, prior) = rev_prior_precision(self, x)
  if prior.is_empty() {
    return empty_interval(precision)
  }
  let pieces = rev_symmetric_pieces(self, @binary.Binary::zero(precision~), fn(
    value,
    _upper,
  ) {
    (value, false)
  })
  rev_hull_in_prior(pieces, prior, precision)
}

///|
/// `coshRev(c, x)`: the hull of `{ x in x | cosh(x) in c }`; `cosh` is at least
/// 1, so the part of `c` below 1 contributes nothing.
pub fn Interval::cosh_rev(self : Interval, x? : Interval) -> Interval {
  let (precision, prior) = rev_prior_precision(self, x)
  if prior.is_empty() {
    return empty_interval(precision)
  }
  let one = @binary.Binary::from_int(1, precision~)
  if prior.lo_.is_zero() && prior.hi_.is_zero() {
    return if self.is_member(one) {
      Interval::from_int(0, precision~)
    } else {
      empty_interval(precision)
    }
  }
  let pieces = rev_symmetric_pieces(self, one, fn(value, upper) {
    if value.classify() == FpClass::Infinity {
      return (value, false)
    }
    match value.try_acosh_ctx(rev_bound_context(precision, upper)) {
      Ok((bound, flags)) =>
        (canonical_interval_endpoint(bound, precision), flags.inexact())
      Err(_) =>
        if upper {
          (pos_inf(precision), false)
        } else {
          (@binary.Binary::zero(precision~), false)
        }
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
  if self.is_empty() || prior.is_empty() {
    return empty_interval(precision)
  }
  if p == 0 {
    return if self.is_member(@binary.Binary::one(precision~)) {
      prior.with_precision(precision)
    } else {
      empty_interval(precision)
    }
  }
  if prior.lo_.is_zero() && prior.hi_.is_zero() {
    return if p > 0 && self.contains_zero() {
      Interval::from_int(0, precision~)
    } else {
      empty_interval(precision)
    }
  }
  let zero = @binary.Binary::zero(precision~)
  let even = p % 2 == 0
  if p > 0 && even {
    let symmetric = rev_symmetric_pieces(self, zero, fn(value, upper) {
      rev_root_bound(value, p, precision, upper~)
    })
    return rev_hull_in_prior(symmetric, prior, precision)
  }
  let pieces : Array[RevPiece] = []
  if p > 0 {
    // Odd positive power: increasing, one piece.
    let (lo, lo_open) = rev_root_bound(self.lo_, p, precision, upper=false)
    let (hi, hi_open) = rev_root_bound(self.hi_, p, precision, upper=true)
    pieces.push(rev_piece(lo, lo_open, hi, hi_open))
  } else if even {
    // Negative even power: x^p > 0, decreasing in |x|, x != 0.
    if self.hi_.signum() == Sign::Positive {
      let lo = if self.lo_.signum() == Sign::Positive { self.lo_ } else { zero }
      rev_reflect(
        pieces,
        rev_root_bound(self.hi_, p, precision, upper=false),
        rev_root_bound(lo, p, precision, upper=true),
      )
    }
  } else {
    // Negative odd power: decreasing on each open half-line.
    if self.lo_.signum() == Sign::Negative {
      let (lo, lo_open) = if self.hi_.signum() == Sign::Negative {
        rev_root_bound(self.hi_, p, precision, upper=false)
      } else {
        (neg_inf(precision), false)
      }
      let (hi, hi_open) = rev_root_bound(self.lo_, p, precision, upper=true)
      pieces.push(rev_piece(lo, lo_open, hi, hi_open))
    }
    if self.hi_.signum() == Sign::Positive {
      let (lo, lo_open) = rev_root_bound(self.hi_, p, precision, upper=false)
      let (hi, hi_open) = if self.lo_.signum() == Sign::Positive {
        rev_root_bound(self.lo_, p, precision, upper=true)
      } else {
        (pos_inf(precision), false)
      }
      pieces.push(rev_piece(lo, lo_open, hi, hi_open))
    }
  }
  rev_hull_in_prior(pieces, prior, precision)
}

///|
/// The library records the same precision for the empty interval inside
/// NaI as for an ordinary reverse result, including an optional prior.
fn rev_nai(precision : Int32, x : DecoratedInterval?) -> DecoratedInterval {
  let precision = match x {
    Some(prior) => Int32::max(precision, prior.interval_.precision())
    None => precision
  }
  DecoratedInterval::nai(precision~)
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
  if self.is_nai() || (x is Some(prior) && prior.is_nai()) {
    return rev_nai(self.interval_.precision(), x)
  }
  let prior = match x {
    Some(p) => Some(p.interval_)
    None => None
  }
  DecoratedInterval::new(bare(self.interval_, prior), decoration=Trv)
}

///|
/// Binary reverse operations with an optional prior share the trivial
/// decoration rule. Two-output division has its own rule and no prior.
fn DecoratedInterval::rev_decorated_binary(
  self : DecoratedInterval,
  c : DecoratedInterval,
  x : DecoratedInterval?,
  bare : (Interval, Interval, Interval?) -> Interval,
) -> DecoratedInterval {
  if self.is_nai() || c.is_nai() || (x is Some(prior) && prior.is_nai()) {
    return rev_nai(
      Int32::max(self.interval_.precision(), c.interval_.precision()),
      x,
    )
  }
  let prior = match x {
    Some(p) => Some(p.interval_)
    None => None
  }
  DecoratedInterval::new(
    bare(self.interval_, c.interval_, prior),
    decoration=Trv,
  )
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
