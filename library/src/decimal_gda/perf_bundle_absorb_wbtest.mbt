///|
// `GdaOutcome::absorb` returns `self` when `other` completed without raising
// anything. The previous body (always a new context and outcome) is kept here
// as the reference and the two are compared on a grid of outcomes and flag sets.

///|
fn absorb_reference(
  first : GdaOutcome[Decimal],
  other : GdaOutcome[Decimal],
) -> GdaOutcome[Decimal] {
  let extra = other.raised()
  let status_delta = if extra.contains(GdaSignal::InvalidOperation) {
    { ..extra, invalid_operation: true, }
  } else {
    extra
  }
  match first {
    Completed(value, context, raised) => {
      let next = { ..context, flags_: context.flags_.combine(status_delta), }
      let merged = raised.combine(extra)
      match other {
        Trapped(signal, _, _, _) => Trapped(signal, value, next, merged)
        Completed(_, _, _) => Completed(value, next, merged)
      }
    }
    Trapped(signal, value, context, raised) =>
      Trapped(
        signal,
        value,
        { ..context, flags_: context.flags_.combine(status_delta), },
        raised.combine(extra),
      )
  }
}

///|
fn absorb_flag_sets() -> Array[GdaFlags] {
  let none = GdaFlags::new()
  [
    none,
    { ..none, inexact: true, },
    { ..none, rounded: true, inexact: true, },
    { ..none, invalid_operation: true, },
    { ..none, overflow: true, inexact: true, rounded: true, },
    { ..none, lost_digits: true, subnormal: true, },
  ]
}

///|
// oracle: E
// source: the previous body of GdaOutcome::absorb (absorb_reference) copied into this file, compared in full
// shares: GdaFlags::combine, GdaFlags::contains
// underneath: the previous body has the hand-derived rows of perf_bundle_oracle_wbtest.mbt (level A: the merged flags written out) and the decimal_gda_checked tests
test "absorb equals the previous body on completed and trapped outcomes with every flag set" {
  let value = Decimal::from_int_raw(7, precision=9)
  let flags = absorb_flag_sets()
  let base = GdaContext::new(precision=9)
  let mut checked = 0
  for self_context_flags in flags {
    for self_raised in flags {
      for other_raised in flags {
        for other_trapped in [false, true] {
          for self_trapped in [false, true] {
            let context = { ..base, flags_: self_context_flags, }
            let self_outcome : GdaOutcome[Decimal] = if self_trapped {
              Trapped(GdaSignal::Inexact, value, context, self_raised)
            } else {
              Completed(value, context, self_raised)
            }
            let other_outcome : GdaOutcome[Decimal] = if other_trapped {
              Trapped(GdaSignal::Overflow, value, base, other_raised)
            } else {
              Completed(value, base, other_raised)
            }
            if !add_plain_same_outcome(
                self_outcome.absorb(other_outcome),
                absorb_reference(self_outcome, other_outcome),
              ) {
              fail("absorb differs")
            }
            checked += 1
          }
        }
      }
    }
  }
  assert_eq(checked, 6 * 6 * 6 * 4)
}
