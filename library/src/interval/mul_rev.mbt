///|
/// Reverse multiplication and two-output division of IEEE 1788-2015 10.5.4 and
/// 10.5.5. For intervals `b` and `c` the set
/// `c /set b = { x in R | exists y in b with x * y in c }` has zero, one or two
/// connected components. `mul_rev_to_pair` returns their closures, ordered;
/// `mul_rev` is the hull of the part of that set that lies in the prior `x`.

///|
/// An outward-rounded connected component of a preimage. An open flag
/// excludes an unattained limit or a bound strictly outside the exact piece
/// due to directed rounding. This matters when the prior only touches it.
priv struct RevPiece {
  lo : @binary.Binary
  lo_open : Bool
  hi : @binary.Binary
  hi_open : Bool
}

///|
fn rev_piece(
  lo : @binary.Binary,
  lo_open : Bool,
  hi : @binary.Binary,
  hi_open : Bool,
) -> RevPiece {
  { lo, lo_open, hi, hi_open, }
}

///|
fn rev_bound_context(precision : Int32, upper : Bool) -> @binary.BinaryContext {
  @binary.BinaryContext::new(
    precision~,
    rounding=if upper {
      BinaryRoundingMode::RoundTowardPositive
    } else {
      BinaryRoundingMode::RoundTowardNegative
    },
  )
}

///|
/// A zero numerator attains zero even for an unbounded divisor interval.
/// For a nonzero numerator both a limit at infinity and a strictly rounded
/// quotient are unattained.
fn rev_quotient_bound(
  num : @binary.Binary,
  den : @binary.Binary,
  precision : Int32,
  upper~ : Bool,
) -> (@binary.Binary, Bool) {
  if num.is_zero() || den.classify() == FpClass::Infinity {
    return (@binary.Binary::zero(precision~), !num.is_zero())
  }
  let (q, flags) = num.div_ctx(den, rev_bound_context(precision, upper))
  (canonical_interval_endpoint(q, precision), flags.inexact())
}

///|
/// The components of `c /set b` in increasing order (none when empty).
fn mul_rev_pieces(
  b : Interval,
  c : Interval,
  precision : Int32,
) -> Array[RevPiece] {
  let pieces : Array[RevPiece] = []
  if b.is_empty() || c.is_empty() {
    return pieces
  }
  let neg_inf_bound = neg_inf(precision)
  let pos_inf_bound = pos_inf(precision)
  let zero_in_c = c.contains_zero()
  let zero_in_b = b.contains_zero()
  if zero_in_c && zero_in_b {
    pieces.push(rev_piece(neg_inf_bound, false, pos_inf_bound, false))
    return pieces
  }
  if !zero_in_b {
    // For fixed y, the sign of y chooses the numerator. For a fixed
    // numerator n, n/y decreases with y for n > 0 and increases for n < 0.
    let (a, d) = if b.lo_.signum() == Sign::Positive {
      (c.lo_, c.hi_)
    } else {
      (c.hi_, c.lo_)
    }
    let (lo, lo_open) = rev_quotient_bound(
      a,
      if a.signum() == Sign::Negative {
        b.lo_
      } else {
        b.hi_
      },
      precision,
      upper=false,
    )
    let (hi, hi_open) = rev_quotient_bound(
      d,
      if d.signum() == Sign::Negative {
        b.hi_
      } else {
        b.lo_
      },
      precision,
      upper=true,
    )
    pieces.push(rev_piece(lo, lo_open, hi, hi_open))
    return pieces
  }
  // 0 in b, 0 not in c: only the values y != 0 of b contribute
  if b.lo_.is_zero() && b.hi_.is_zero() {
    return pieces
  }
  let c_positive = c.lo_.signum() == Sign::Positive
  // the end of c nearest to zero
  let near = if c_positive { c.lo_ } else { c.hi_ }
  let has_negative_y = b.lo_.signum() == Sign::Negative
  let has_positive_y = b.hi_.signum() == Sign::Positive
  // Each side is a ray, so only the finite end needs a quotient.
  let ray = fn(y : @binary.Binary, upper : Bool) {
    let (q, open) = rev_quotient_bound(near, y, precision, upper~)
    if upper {
      rev_piece(neg_inf_bound, false, q, open)
    } else {
      rev_piece(q, open, pos_inf_bound, false)
    }
  }
  if c_positive {
    if has_negative_y {
      pieces.push(ray(b.lo_, true))
    }
    if has_positive_y {
      pieces.push(ray(b.hi_, false))
    }
  } else {
    if has_positive_y {
      pieces.push(ray(b.hi_, true))
    }
    if has_negative_y {
      pieces.push(ray(b.lo_, false))
    }
  }
  pieces
}

///|
fn rev_piece_interval(piece : RevPiece, precision : Int32) -> Interval {
  Interval::from_bounds(piece.lo, piece.hi, precision~)
}

///|
/// `mulRevToPair(b, c)` of IEEE 1788-2015 10.5.5: the closures of the
/// connected components of `c /set b`, in increasing order, as the pair
/// `(u, v)`: `(Empty, Empty)` for no component, `(u, Empty)` for one. When
/// there are two, they can share an endpoint (`[1, 1] /set Entire` gives
/// `([-inf, 0], [0, +inf])`).
pub fn Interval::mul_rev_to_pair(
  self : Interval,
  c : Interval,
) -> (Interval, Interval) {
  let precision = Int32::max(self.precision(), c.precision())
  let pieces = mul_rev_pieces(self, c, precision)
  match pieces.length() {
    0 => (empty_interval(precision), empty_interval(precision))
    1 => (rev_piece_interval(pieces[0], precision), empty_interval(precision))
    _ =>
      (
        rev_piece_interval(pieces[0], precision),
        rev_piece_interval(pieces[1], precision),
      )
  }
}

///|
/// `mulRev(b, c, x)` of IEEE 1788-2015 Table 10.1: the hull of
/// `{ x in x | exists y in b with x * y in c }`, the natural reverse
/// extension. The prior `x` defaults to Entire. The hull is taken of the set
/// itself and not of its closure: `[-1, 0]` meets the unattained component
/// `(0, 1]` in nothing, so the result is Empty.
pub fn Interval::mul_rev(
  self : Interval,
  c : Interval,
  x? : Interval,
) -> Interval {
  let precision = match x {
    Some(prior) =>
      Int32::max(Int32::max(self.precision(), c.precision()), prior.precision())
    None => Int32::max(self.precision(), c.precision())
  }
  let prior = match x {
    Some(prior) => prior
    None => Interval::entire(precision~)
  }
  if prior.is_empty() {
    return if prior.precision() == precision {
      prior
    } else {
      empty_interval(precision)
    }
  }
  if prior.lo_.is_zero() && prior.hi_.is_zero() {
    return if !self.is_empty() && c.contains_zero() {
      Interval::from_int(0, precision~)
    } else {
      empty_interval(precision)
    }
  }
  rev_hull_in_prior(mul_rev_pieces(self, c, precision), prior, precision)
}

///|
/// `mulRevToPair` on decorated intervals (IEEE 1788-2015 12.12.3): NaI in
/// gives NaI twice; when `b` and `c` are nonempty and `0` is not in `b`, `u` is
/// the decorated quotient `c / b` and `v` is Empty (`Trv`); every other output
/// is decorated `Trv`.
pub fn DecoratedInterval::mul_rev_to_pair(
  self : DecoratedInterval,
  c : DecoratedInterval,
) -> (DecoratedInterval, DecoratedInterval) {
  let precision = Int32::max(
    self.interval_.precision(),
    c.interval_.precision(),
  )
  if self.is_nai() || c.is_nai() {
    return (
      DecoratedInterval::nai(precision~),
      DecoratedInterval::nai(precision~),
    )
  }
  if !self.interval_.is_empty() &&
    !c.interval_.is_empty() &&
    !self.interval_.contains_zero() {
    return (
      c / self,
      DecoratedInterval::new(empty_interval(precision), decoration=Trv),
    )
  }
  let (u, v) = self.interval_.mul_rev_to_pair(c.interval_)
  (
    DecoratedInterval::new(u, decoration=Trv),
    DecoratedInterval::new(v, decoration=Trv),
  )
}

///|
/// `mulRev` on decorated intervals: the trivial decorated version of
/// IEEE 1788-2015 11.7.1 (NaI if any input is NaI, else the bare result
/// decorated `Trv`).
pub fn DecoratedInterval::mul_rev(
  self : DecoratedInterval,
  c : DecoratedInterval,
  x? : DecoratedInterval,
) -> DecoratedInterval {
  self.rev_decorated_binary(c, x, fn(a, target, prior) {
    a.mul_rev(target, x?=prior)
  })
}

///|
/// The hull of the part of the union of `pieces` that lies in the closed
/// interval `prior`. A piece is met only if the two ends, with their open
/// flags, leave a nonempty set; Empty when no piece is met.
fn rev_hull_in_prior(
  pieces : Array[RevPiece],
  prior : Interval,
  precision : Int32,
) -> Interval {
  if prior.is_empty() {
    return empty_interval(precision)
  }
  let mut lo : @binary.Binary? = None
  let mut hi : @binary.Binary? = None
  for piece in pieces {
    // The prior is closed, so on a tie the piece decides membership.
    let (low, low_open) = if piece.lo.compare(prior.lo_) >= 0 {
      (piece.lo, piece.lo_open)
    } else {
      (prior.lo_, false)
    }
    let (high, high_open) = if piece.hi.compare(prior.hi_) <= 0 {
      (piece.hi, piece.hi_open)
    } else {
      (prior.hi_, false)
    }
    let order = low.compare(high)
    let nonempty = order < 0 || (order == 0 && !low_open && !high_open)
    if !nonempty {
      continue
    }
    match lo {
      Some(current) if current.compare(low) <= 0 => ()
      _ => lo = Some(low)
    }
    match hi {
      Some(current) if current.compare(high) >= 0 => ()
      _ => hi = Some(high)
    }
  }
  match (lo, hi) {
    (Some(l), Some(h)) => Interval::from_bounds(l, h, precision~)
    _ => empty_interval(precision)
  }
}
