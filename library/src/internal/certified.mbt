///|
pub struct CertifiedRefinementBudget {
  work_precision : Int32
  refinements_ : Int32
  limit_ : Int32?
  cap_ : Int32
  bound_ : Int32
}

///|
pub struct CertifiedInterval[T] {
  lower_ : T
  upper_ : T
}

///|
pub fn[T] CertifiedInterval::new(
  lower : T,
  upper : T,
  compare : (T, T) -> Int32,
) -> Result[CertifiedInterval[T], @def.ArithmeticError] {
  guard compare(lower, upper) <= 0 else {
    return Err(
      @def.ArithmeticError::certification_failure(
        @def.CertificationFailureDetail::new(
          "interval",
          @def.CertificationStage::EnclosurePropagation,
          @def.CertificationFailureReason::InvalidEnclosure,
          1,
          1,
          0,
        ),
      ),
    )
  }
  Ok({ lower_: lower, upper_: upper, })
}

///|
pub fn[T] CertifiedInterval::lower(self : CertifiedInterval[T]) -> T {
  self.lower_
}

///|
pub fn[T] CertifiedInterval::upper(self : CertifiedInterval[T]) -> T {
  self.upper_
}

///|
/// The work precision (bits) that stops a certified refinement loop whose count
/// limit is `None`: at least 8,000,000 bits, and 256 times the initial work
/// precision for a larger precision (twelve refinement steps grow the work by
/// about 130 times, so the unbounded mode always reaches past the default).
/// The cap stays below 1,000,000,000 so the next work precision fits `Int32`.
pub fn certified_unbounded_work_cap(initial_precision : Int32) -> Int32 {
  let wide = Int64::max(8000000L, 256L * initial_precision.to_int64())
  Int64::min(wide, 1000000000L).to_int()
}

///|
/// The largest working precision the loops of Int32 working precisions use.
pub const CERTIFIED_WORK_BOUND : Int32 = 2147483647

///|
/// The ONE growth rule of the working precision of a refinement loop: the next
/// working precision is `work + max(32, work / 2)`, computed in Int64, and is
/// `None` when it would pass `bound` (the largest working precision the caller
/// can represent; `CERTIFIED_WORK_BOUND` for an Int32 loop). A loop must stop
/// there: it never wraps and never attempts the same precision twice.
pub fn certified_next_work(
  work : Int32,
  bound~ : Int32 = CERTIFIED_WORK_BOUND,
) -> Int32? {
  let wide = work.to_int64()
  let next = wide + Int64::max(32L, wide / 2L)
  if next > bound.to_int64() {
    None
  } else {
    Some(next.to_int())
  }
}

///|
/// The step of a hand-written loop: `certified_next_work`, and `work` itself
/// when there is no next precision (the loop then stops, because
/// `certified_refinement_continues` tests the same rule).
pub fn certified_step_work(
  work : Int32,
  bound~ : Int32 = CERTIFIED_WORK_BOUND,
) -> Int32 {
  match certified_next_work(work, bound~) {
    Some(next) => next
    None => work
  }
}

///|
/// Whether a hand-written refinement loop may run another step. `limit` is the
/// refinement limit of the context: `Some(n)` allows `n` steps (at least one);
/// `None` has no count limit and stops at `certified_unbounded_work_cap` of the
/// context precision. Both modes also stop when the next working precision
/// (`certified_next_work`) would pass `bound`.
pub fn certified_refinement_continues(
  limit : Int32?,
  attempt : Int32,
  work : Int32,
  precision : Int32,
  bound~ : Int32 = CERTIFIED_WORK_BOUND,
) -> Bool {
  guard certified_next_work(work, bound~) is Some(_) else { return false }
  match limit {
    Some(count) => attempt < Int32::max(1, count)
    None => work <= certified_unbounded_work_cap(precision)
  }
}

///|
pub fn CertifiedRefinementBudget::new(
  initial_precision : Int32,
  limit~ : Int32? = Some(12),
  bound~ : Int32 = CERTIFIED_WORK_BOUND,
) -> CertifiedRefinementBudget {
  let work = Int32::max(1, initial_precision)
  {
    work_precision: work,
    refinements_: 0,
    limit_: match limit {
      Some(count) => Some(Int32::max(1, count))
      None => None
    },
    cap_: certified_unbounded_work_cap(work),
    bound_: bound,
  }
}

///|
pub fn CertifiedRefinementBudget::available(
  self : CertifiedRefinementBudget,
) -> Bool {
  guard certified_next_work(self.work_precision, bound=self.bound_) is Some(_) else {
    return false
  }
  match self.limit_ {
    Some(count) => self.refinements_ < count
    None => self.work_precision <= self.cap_
  }
}

///|
/// Whether the loop stops because of the bound and for no other reason: the
/// next working precision (`certified_next_work`) would pass `bound`, while the
/// count limit (or, for `None`, the unbounded cap) would still allow a step.
/// A budget that is used up by its count or its cap is not stopped by the bound.
pub fn CertifiedRefinementBudget::stopped_by_bound(
  self : CertifiedRefinementBudget,
) -> Bool {
  guard certified_next_work(self.work_precision, bound=self.bound_) is None else {
    return false
  }
  match self.limit_ {
    Some(count) => self.refinements_ < count
    None => self.work_precision <= self.cap_
  }
}

///|
pub fn CertifiedRefinementBudget::precision(
  self : CertifiedRefinementBudget,
) -> Int32 {
  self.work_precision
}

///|
pub fn CertifiedRefinementBudget::refinements(
  self : CertifiedRefinementBudget,
) -> Int32 {
  self.refinements_
}

///|
pub fn CertifiedRefinementBudget::next(
  self : CertifiedRefinementBudget,
) -> CertifiedRefinementBudget {
  // With no next precision under the bound the work stays at its last
  // representable value (`available` is then false); the step is counted.
  {
    work_precision: certified_step_work(self.work_precision, bound=self.bound_),
    refinements_: self.refinements_ + 1,
    limit_: self.limit_,
    cap_: self.cap_,
    bound_: self.bound_,
  }
}

///|
pub fn certified_failure(
  operation : String,
  stage : @def.CertificationStage,
  reason : @def.CertificationFailureReason,
  target_precision : Int32,
  budget : CertifiedRefinementBudget,
) -> @def.ArithmeticError {
  @def.ArithmeticError::certification_failure(
    @def.CertificationFailureDetail::new(
      operation,
      stage,
      reason,
      target_precision,
      budget.precision(),
      budget.refinements(),
    ),
  )
}

///|
/// The failure of a loop that stops because the next working precision would
/// pass the largest precision its enclosures can have (for `decimal` and
/// `decimal_gda`, `binary_precision_max`), and of a request for an enclosure
/// above it. This is the one place that chooses its stage and reason: the
/// reason is that of a used up budget, `RefinementBudgetExhausted`, and the
/// stage `EnclosurePropagation` tells the stop by the bound from a used up
/// count (stage `TargetRounding`).
pub fn certified_bound_failure(
  operation : String,
  target_precision : Int32,
  work_precision : Int32,
  refinements : Int32,
) -> @def.ArithmeticError {
  @def.ArithmeticError::certification_failure(
    @def.CertificationFailureDetail::new(
      operation,
      @def.CertificationStage::EnclosurePropagation,
      @def.CertificationFailureReason::RefinementBudgetExhausted,
      target_precision,
      work_precision,
      refinements,
    ),
  )
}
