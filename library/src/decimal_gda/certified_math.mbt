///|
fn decimal_certified_work_precision(
  value : Decimal,
  ctx : DecimalContext,
) -> Int32 {
  let digits = if value.is_finite() {
    value.coefficient_repr().digits10()
  } else {
    1
  }
  let target = decimal_math_target_precision(ctx)
  let decimal_digits = Int32::max(digits, target)
  if value.is_finite() &&
    !value.is_signed() &&
    adjusted_exponent(value) == 0 &&
    ctx.extended &&
    !ctx.clamp &&
    ctx.precision <= 64 &&
    ctx.e_min <= -999_999 &&
    ctx.e_max >= 999_999 {
    Int32::max(80, (decimal_digits * 10 + 2) / 3 + 12)
  } else {
    Int32::max(128, decimal_digits * 4 + 64)
  }
}

///|
/// The first work precision, in bits, of the certified exponential. For an
/// argument below 1000 in magnitude, in a context whose exponent range holds
/// every result (e^1000 is about 10^434), the binary enclosure alone chooses
/// the rounding cell (its midpoint, converted to decimal) and certifies it:
/// `precision * log2(10)` bits for the digits of the result and of the
/// argument, 12 guard bits, and 4 bits per decade of the argument, which the
/// conversion of the argument to binary scales into the relative error of the
/// result. A hard case falls back to the conservative precision and the
/// decimal series candidate, as before.
fn decimal_certified_exp_work_precision(
  value : Decimal,
  ctx : DecimalContext,
) -> Int32 {
  if value.is_finite() &&
    !value.coefficient_repr().is_zero() &&
    ctx.extended &&
    !ctx.clamp &&
    ctx.e_min <= -999_999 &&
    ctx.e_max >= 999_999 &&
    adjusted_exponent(value) <= 2 {
    let decimal_digits = Int32::max(
      value.coefficient_repr().digits10(),
      decimal_math_target_precision(ctx),
    )
    Int32::max(
      80,
      (decimal_digits * 10 + 2) / 3 +
      12 +
      4 * Int32::max(0, adjusted_exponent(value) + 1),
    )
  } else {
    decimal_certified_work_precision(value, ctx)
  }
}

///|
fn decimal_certified_conservative_work_precision(
  value : Decimal,
  ctx : DecimalContext,
) -> Int32 {
  let digits = if value.is_finite() {
    value.coefficient_repr().digits10()
  } else {
    1
  }
  // In 64 bits and saturated: `digits * 4 + 64` wrapped in `Int32` for more
  // than about 536 million digits and gave 128. A value above
  // `binary_precision_max` is then refused by the budget of the loop.
  let need = Int32::max(digits, decimal_math_target_precision(ctx))
  Int64::min(Int64::max(128L, need.to_int64() * 4L + 64L), 2_147_483_647L).to_int()
}

///|
fn decimal_candidate_work_precision(
  value : Decimal,
  ctx : DecimalContext,
  refinements : Int32,
) -> Int32 {
  let digits = if value.is_finite() {
    value.coefficient_repr().digits10()
  } else {
    1
  }
  Int32::max(digits, decimal_math_target_precision(ctx)) + 16 + refinements * 8
}

///|
/// The refinement budget of a decimal_gda certified loop: the working precision
/// is a binary precision, so the loop stops before it would pass
/// `binary_precision_max`, the largest precision of an `Interval`.
fn decimal_certified_budget(
  initial : Int32,
  ctx : DecimalContext,
) -> CertifiedRefinementBudget {
  CertifiedRefinementBudget::new(
    initial,
    limit=ctx.refinement_limit,
    bound=@binary.binary_precision_max,
  )
}

///|
/// The enclosure of `value` at `precision` bits, or the certification failure of `certified_bound_failure` when `precision` is outside `1..=binary_precision_max`
/// (the loops stop before that, so this is the second layer).
fn decimal_try_certified_ball(
  value : Decimal,
  precision : Int32,
) -> Result[@interval.Interval, @def.ArithmeticError] {
  if precision < 1 || precision > @binary.binary_precision_max {
    return Err(
      @internal.certified_bound_failure(
        "decimal_to_certified_ball", precision, precision, 0,
      ),
    )
  }
  let down = @binary.BinaryRoundingMode::RoundTowardNegative
  let up = @binary.BinaryRoundingMode::RoundTowardPositive
  let (lower, upper) = if value.is_finite() &&
    !value.coefficient_repr().is_zero() &&
    value.exponent10() > -decimal_parser_conversion_exponent &&
    value.exponent10() < decimal_parser_conversion_exponent &&
    decimal_to_binary_out_of_range(value, precision, down) is None {
    // Range classification is independent of the rounding direction.
    let (coefficient, exponent) = decimal_binary_parts(value, precision)
    (
      @binary.Binary::make(
        coefficient,
        exponent,
        precision,
        negative=value.is_signed(),
        mode=down,
      ),
      @binary.Binary::make(
        coefficient,
        exponent,
        precision,
        negative=value.is_signed(),
        mode=up,
      ),
    )
  } else {
    (
      value.to_binary_raw(precision~, mode=down),
      value.to_binary_raw(precision~, mode=up),
    )
  }
  @interval.Interval::try_from_bounds(lower, upper, precision~)
}

///|
fn decimal_certified_failure(
  operation : String,
  ctx : DecimalContext,
  budget : CertifiedRefinementBudget,
) -> @def.ArithmeticError {
  if budget.stopped_by_bound() {
    // The next working precision would pass `binary_precision_max`.
    return @internal.certified_bound_failure(
      operation,
      decimal_math_target_precision(ctx),
      budget.precision(),
      budget.refinements(),
    )
  }
  @internal.certified_failure(
    operation,
    @def.CertificationStage::TargetRounding,
    @def.CertificationFailureReason::RefinementBudgetExhausted,
    decimal_math_target_precision(ctx),
    budget,
  )
}

///|
/// 3.3220 > log2(10): bounds a binary exponent against a decimal one.
let decimal_log2_10_upper_ppm : Int64 = 3322000L

///|
/// A binary endpoint far outside the decimal range would expand to an exact
/// decimal with up to hundreds of millions of digits. Every value beyond
/// `10^(e_max + 2)` overflows, and every nonzero value below `10^(etiny - 2)`
/// is under half the smallest subnormal, so such endpoints are replaced by a
/// representative of the same sign that rounds to the same result and flags.
fn decimal_out_of_range_endpoint(
  value : @binary.Binary,
  ctx : DecimalContext,
) -> Decimal? {
  if value.is_zero() {
    return None
  }
  // |value| lies in [2^top, 2^(top + 1)).
  let top = value.exponent2().to_int64() +
    (value.coefficient().bit_length() - 1).to_int64()
  let huge = ctx.e_max.to_int64() + 2L
  if top * 1000000L >= huge * decimal_log2_10_upper_ppm {
    return Some(
      finite_with_exponent(
        value.is_sign_minus(),
        BigInt::from_int(1),
        huge.to_int(),
        1,
      ),
    )
  }
  let tiny = etiny(ctx).to_int64() - 2L
  if (top + 1L) * 1000000L <= tiny * decimal_log2_10_upper_ppm {
    return Some(
      finite_with_exponent(
        value.is_sign_minus(),
        BigInt::from_int(1),
        tiny.to_int(),
        1,
      ),
    )
  }
  None
}

///|
fn decimal_exact_dyadic_endpoint(
  value : @binary.Binary,
  ctx : DecimalContext,
) -> Decimal? {
  // Rounding is monotone, so an infinite endpoint can stand for any value
  // beyond the range: the enclosure certifies only if the finite endpoint
  // overflows in the same direction.
  if value.is_infinite() {
    return Some(
      finite_with_exponent(
        value.is_sign_minus(),
        BigInt::from_int(1),
        ctx.e_max + 2,
        1,
      ),
    )
  }
  guard value.is_finite() else { return None }
  match decimal_out_of_range_endpoint(value, ctx) {
    Some(representative) => return Some(representative)
    None => ()
  }
  if value.is_zero() {
    return Some(
      if value.is_negative_zero() {
        Decimal::negative_zero_raw(precision=1)
      } else {
        Decimal::zero_raw(precision=1)
      },
    )
  }
  // the binary coefficient is read into decimal limbs, and the power of two or
  // five is applied there: no host big integer, and no conversion of the
  // product from binary to decimal
  let coefficient = decimal_coeff_from_be_bytes(
    value.coefficient().to_bytes_be(),
  )
  let (magnitude, exponent10) = if value.exponent2() >= 0 {
    (
      dec_coeff_multiply_repr(
        coefficient,
        dec_coeff_pow_unit_repr(2, value.exponent2()),
      ),
      0,
    )
  } else {
    let shift = -value.exponent2()
    (
      dec_coeff_multiply_repr(coefficient, dec_coeff_pow_unit_repr(5, shift)),
      -shift,
    )
  }
  Some(
    finite_with_exponent_repr(
      value.is_sign_minus(),
      magnitude,
      exponent10,
      magnitude.digits10(),
    ),
  )
}

///|
/// The decimal limbs of the unsigned big-endian integer `bytes`: Horner by
/// words of 32 bits, `limbs = limbs * 2^32 + word`, in base 10^9 (a limb times
/// 2^32 is below 10^9 * 2^32 < 2^62, plus a carry below 2^32 and a word below
/// 2^32). `O(words * limbs)`, with one limb array of the final size.
fn decimal_coeff_from_be_bytes(bytes : Bytes) -> DecCoeff {
  let length = bytes.length()
  if length == 0 {
    return dec_coeff_zero()
  }
  // at most `8 * length` bits: 0.30103 * bits / 9 limbs, one more for the carry
  // The limb count is at most `floor(u / 9) + 1` for `u = 0.30103 * bits`
  // digits, one more for the carry out of the top limb. In 64 bits: `length *
  // 8 * 30103` wraps in 32 bits above 8,917 bytes.
  let capacity = (length.to_int64() * 8L * 30103L / 100000L / 9L + 2L).to_int()
  let limbs : Array[UInt32] = Array::make(capacity, 0U)
  let mut used = 1
  // words of 32 bits from the top: the first one holds `length mod 4` bytes
  // when that is not 0
  let head = length % 4
  let words = (length + 3) / 4
  let mut position = 0
  for index in 0..<words {
    let count = if index == 0 && head > 0 { head } else { 4 }
    let mut word = 0UL
    for _ in 0..<count {
      word = (word << 8) | bytes[position].to_uint64()
      position += 1
    }
    // limbs = limbs * 2^32 + word
    let mut carry = word
    for limb in 0..<used {
      let current = limbs[limb].to_uint64() * 4294967296UL + carry
      carry = current / 1000000000UL
      limbs[limb] = (current - carry * 1000000000UL).to_uint()
    }
    while carry > 0UL {
      limbs[used] = (carry % 1000000000UL).to_uint()
      carry = carry / 1000000000UL
      used += 1
    }
  }
  dec_coeff_from_unit_accumulator(limbs, used)
}

///|
/// A bound of an interval without the sign of a zero. `Interval::lower_bound` returns -0 for
/// a zero lower bound (IEEE 1788-2015 12.12.8), while a decimal endpoint that is certified
/// against another is compared in the total order, which tells -0 from +0: a zero bound is the
/// zero of the result, whatever the sign the accessor gives it.
fn certified_bound(value : @binary.Binary) -> @binary.Binary {
  if value.is_zero() {
    @binary.Binary::zero(precision=value.precision())
  } else {
    value
  }
}

///|
fn decimal_certified_target(
  interval : @interval.Interval,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags)? {
  guard !interval.is_empty() else { return None }
  let target_ctx = ctx
  let lower = decimal_exact_dyadic_endpoint(
    certified_bound(interval.lower_bound()),
    target_ctx,
  )
  let upper = decimal_exact_dyadic_endpoint(
    certified_bound(interval.upper_bound()),
    target_ctx,
  )
  guard lower is Some(lower) && upper is Some(upper) else { return None }
  let lower_result = decimal_apply_finite_ctx(lower, target_ctx)
  let upper_result = decimal_apply_finite_ctx(upper, target_ctx)
  if lower_result.0.compare_total(upper_result.0) == 0 &&
    lower_result.1 == upper_result.1 {
    Some(lower_result)
  } else {
    None
  }
}

///|
priv struct DecimalPower10Entry {
  precision : Int32
  exponent10 : Int32
  lower : @binary.Binary
  upper : @binary.Binary
}

///|
/// The last few `(precision, exponent)` pairs of `decimal_power10_bounds`:
/// the two boundaries of a rounding cell, and the cells of successive calls
/// at one precision, share their power of ten.
let decimal_power10_cache : @ref.Ref[Array[DecimalPower10Entry]] = @ref.Ref([])

///|
/// `10^exponent10` rounded down and up to `precision` bits.
fn decimal_power10_bounds(
  precision : Int32,
  exponent10 : Int32,
) -> (@binary.Binary, @binary.Binary) {
  let entries = decimal_power10_cache.val
  for entry in entries {
    if entry.precision == precision && entry.exponent10 == exponent10 {
      return (entry.lower, entry.upper)
    }
  }
  let ten = @binary.Binary::from_int(10, precision~)
  let down = @binary.BinaryContext::new(
    precision~,
    rounding=@binary.BinaryRoundingMode::RoundTowardNegative,
  )
  let (lower, flags) = ten.pown_ctx(exponent10, down)
  // Both directions use the same grid. For a positive, inexact power
  // the upward result is the successor of the downward result, including
  // nextUp(+0) and nextUp(maxFinite). Only the values are cached.
  let upper = if flags.inexact() { lower.next_up_ctx(down).0 } else { lower }
  if entries.length() >= 4 {
    entries.remove(0) |> ignore
  }
  entries.push({ precision, exponent10, lower, upper, })
  (lower, upper)
}

///|
/// The binary coefficient of a non-zero decimal coefficient, without a host
/// big integer: a coefficient in a machine word converts directly, a longer
/// one by repeated division of its limbs by 2^32, which yields the 32-bit words
/// from the least significant one (the quadratic mirror of
/// `decimal_coeff_from_be_bytes`).
fn decimal_coeff_to_bin_coeff(coeff : DecCoeff) -> @binary.BinCoeff {
  match coeff {
    Small(value) => @binary.BinCoeff::from_uint64(value)
    Pair(_, _) | Limbs(_, _) =>
      @binary.BinCoeff::from_bytes_be(decimal_coeff_to_be_bytes(coeff))
  }
}

///|
/// The minimal big-endian bytes of a non-zero decimal coefficient.
fn decimal_coeff_to_be_bytes(coeff : DecCoeff) -> Bytes {
  let length = dec_coeff_unit_len(coeff)
  // a limb is below 10^9 < 2^30, so `length` limbs fit in `30 * length` bits
  let word_capacity = (length * 30 + 31) / 32 + 1
  let limbs = FixedArray::make(length, 0UL)
  for index in 0..<length {
    limbs[index] = dec_coeff_limb_at(coeff, index).to_uint64()
  }
  let words = FixedArray::make(word_capacity, 0UL)
  let mut live = length
  let mut count = 0
  while live > 0 {
    // limbs = limbs / 2^32, with the remainder as the next word: the
    // remainder is below 2^32, so `remainder * 10^9 + limb` is below 2^62
    let mut remainder = 0UL
    let mut index = live - 1
    while index >= 0 {
      let current = remainder * 1000000000UL + limbs[index]
      limbs[index] = current >> 32
      remainder = current & 0xFFFFFFFFUL
      index -= 1
    }
    words[count] = remainder
    count += 1
    while live > 0 && limbs[live - 1] == 0UL {
      live -= 1
    }
  }
  let top = words[count - 1]
  let top_bytes = if top >= 0x1000000UL {
    4
  } else if top >= 0x10000UL {
    3
  } else if top >= 0x100UL {
    2
  } else {
    1
  }
  let bytes = FixedArray::make(top_bytes + (count - 1) * 4, b'\x00')
  let mut position = 0
  for word_index = count - 1; word_index >= 0; word_index = word_index - 1 {
    let word = words[word_index]
    let width = if word_index == count - 1 { top_bytes } else { 4 }
    for shift in 0..<width {
      bytes[position] = ((word >> ((width - 1 - shift) * 8)) & 0xFFUL)
        .to_int()
        .to_byte()
      position += 1
    }
  }
  Bytes::from_array(bytes)
}

///|
fn decimal_bounded_binary_interval(
  value : Decimal,
  precision : Int32,
) -> (@binary.Binary, @binary.Binary)? {
  guard value.is_finite() else { return None }
  if value.coefficient_repr().is_zero() {
    let zero = @binary.Binary::zero(precision~)
    return Some((zero, zero))
  }
  let coefficient = decimal_coeff_to_bin_coeff(value.coefficient_repr())
  let binary_precision = Int32::max(precision, coefficient.bit_length() + 8)
  let downward = @binary.BinaryContext::new(
    precision=binary_precision,
    rounding=@binary.BinaryRoundingMode::RoundTowardNegative,
  )
  let upward = @binary.BinaryContext::new(
    precision=binary_precision,
    rounding=@binary.BinaryRoundingMode::RoundTowardPositive,
  )
  let coefficient_value = @binary.Binary::make(coefficient, 0, binary_precision)
  let (power_lower, power_upper) = decimal_power10_bounds(
    binary_precision,
    value.exponent10(),
  )
  let positive_lower = coefficient_value.mul_ctx(power_lower, downward).0
  let positive_upper = coefficient_value.mul_ctx(power_upper, upward).0
  if value.is_signed() {
    Some((positive_upper.neg(), positive_lower.neg()))
  } else {
    Some((positive_lower, positive_upper))
  }
}

///|
fn decimal_exact_midpoint(left : Decimal, right : Decimal) -> Decimal? {
  guard left.is_finite() && right.is_finite() else { return None }
  let exact_ctx = decimal_exact_work_context()
  let (sum, sum_flags) = left.add_ctx(right, exact_ctx)
  guard !sum_flags.has_error() && sum.is_finite() else { return None }
  let half = finite_with_exponent_repr(false, dec_coeff_from_int(5), -1, 1)
  let (midpoint, midpoint_flags) = sum.mul_ctx(half, exact_ctx)
  guard !midpoint_flags.has_error() && midpoint.is_finite() else { return None }
  Some(midpoint)
}

///|
fn decimal_certified_half_even_candidate(
  interval : @interval.Interval,
  candidate : Decimal,
  source : Decimal,
  ctx : DecimalContext,
  work_precision : Int32,
) -> (Decimal, DecimalFlags)? {
  let target_ctx = ctx
  let boundary_precision = Int32::max(work_precision + 24, 104)
  if candidate.is_infinite() {
    let overflow_boundary = decimal_bounded_binary_interval(
      decimal_power_overflow_boundary(target_ctx),
      boundary_precision,
    )
    guard overflow_boundary is Some(overflow_boundary) &&
      interval.lower_bound().compare(overflow_boundary.1) > 0 else {
      return None
    }
    return Some(decimal_overflow_result(false, target_ctx))
  }
  guard candidate.is_finite() else { return None }
  let (rounded, rounded_flags0) = decimal_apply_finite_ctx(
    candidate, target_ctx,
  )
  if rounded.is_infinite() || rounded_flags0.overflow {
    let overflow_boundary = decimal_bounded_binary_interval(
      decimal_power_overflow_boundary(target_ctx),
      boundary_precision,
    )
    guard overflow_boundary is Some(overflow_boundary) &&
      interval.lower_bound().compare(overflow_boundary.1) > 0 else {
      return None
    }
    return Some(decimal_overflow_result(false, target_ctx))
  }
  guard rounded.is_finite() else { return None }
  if rounded.coefficient_repr().is_zero() {
    let zero_boundary_value = decimal_power_zero_boundary(target_ctx)
    guard zero_boundary_value is Some(zero_boundary_value) else { return None }
    let zero_boundary = decimal_bounded_binary_interval(
      zero_boundary_value, boundary_precision,
    )
    guard zero_boundary is Some(zero_boundary) &&
      interval.upper_bound().compare(zero_boundary.0) < 0 else {
      return None
    }
    let clamped = match decimal_power_gda_integer_count(source) {
      Some(count) => count <= -1000
      None => false
    }
    return Some(decimal_exp_underflow_zero_result(target_ctx, clamped))
  }
  let rounding_cell = decimal_power_rounding_cell(
    candidate, rounded, target_ctx,
  )
  guard rounding_cell is Some((lower_boundary_value, upper_boundary_value)) else {
    return None
  }
  let lower_boundary = decimal_bounded_binary_interval(
    lower_boundary_value, boundary_precision,
  )
  let upper_boundary = decimal_bounded_binary_interval(
    upper_boundary_value, boundary_precision,
  )
  guard lower_boundary is Some(lower_boundary) &&
    upper_boundary is Some(upper_boundary) else {
    return None
  }
  guard interval.lower_bound().compare(lower_boundary.1) > 0 &&
    interval.upper_bound().compare(upper_boundary.0) < 0 else {
    return None
  }
  Some((rounded, { ..rounded_flags0, rounded: true, inexact: true, }))
}

///|
fn decimal_ball_candidate(
  interval : @interval.Interval,
  ctx : DecimalContext,
) -> Decimal {
  Decimal::from_binary_raw(
    interval.midpoint(),
    precision=decimal_math_target_precision(ctx) + 8,
  )
}

///|
/// The candidate of the certified exponential: the midpoint of the enclosure
/// converted to decimal, padded to at least `precision + 8` digits, as the
/// decimal series candidate always was (a midpoint with a short expansion, the
/// exponential of a tiny argument being within the enclosure of 1, would
/// otherwise round to a coefficient shorter than the precision, a different
/// cohort of the same value).
///
/// The candidate is only a guess that `decimal_certified_half_even_candidate`
/// then certifies: the result is the rounding of the candidate, returned only
/// when the whole enclosure lies strictly inside the rounding cell of that
/// rounding. An enclosure inside one cell contains its midpoint, so the
/// midpoint rounds into that cell and the result is the same as for any other
/// point of the enclosure. The conversion keeps `work_precision * 0.31 + 4`
/// digits (10^-digits is below 2^-(work_precision + 3), under the radius of the
/// enclosure) so that the conversion error cannot carry the candidate across a
/// boundary of the cell, or onto it, when the enclosure itself does not.
fn decimal_exp_ball_candidate(
  value : Decimal,
  interval : @interval.Interval,
  ctx : DecimalContext,
  work_precision : Int32,
) -> Decimal {
  let wanted = Int32::max(
    decimal_math_target_precision(ctx) + 8,
    work_precision * 31 / 100 + 4,
  )
  // The midpoint of the enclosure of exp(x) for a large |x| is a binary float
  // of exponent about 1.44 * x: converting it exactly costs a division by a
  // power of two of that size (exp(-3E+6) in a context of 10^6 exponents
  // never finishes). The decimal series costs the same for every argument.
  // Measured (instructions retired, precision 16): the midpoint is 20% faster
  // than the series up to |x| = 500 and still faster at 1000 (-7% for
  // negative x), but slower at -2000 (+10%), 7000 (+4%) and 10^4 (+24%),
  // and 5 times slower at -10^4, so the series takes |x| >= 10^3.
  if value.coefficient_repr().digits10() + value.exponent10() > 3 {
    return decimal_exp_series_candidate(value, wanted)
  }
  let candidate = Decimal::from_binary_raw(
    interval.midpoint(),
    precision=wanted,
  )
  guard candidate.is_finite() && !candidate.coefficient_repr().is_zero() else {
    return candidate
  }
  let shift = wanted - candidate.coefficient_repr().digits10()
  if shift <= 0 {
    candidate
  } else {
    finite_with_exponent_repr(
      candidate.is_signed(),
      dec_coeff_shift_power10_repr(candidate.coefficient_repr(), shift),
      candidate.exponent10() - shift,
      candidate.precision(),
    )
  }
}

///|
/// The decimal series candidate of `exp(value)` with `digits` digits.
fn decimal_exp_series_candidate(value : Decimal, digits : Int32) -> Decimal {
  let work_ctx = decimal_math_work_ctx(Int32::max(digits + 24, 96))
  let constant_scale = work_ctx.precision + 12
  let (_, _, ln10_scaled) = decimal_transcendental_ln_constants(constant_scale)
  _decimal_exp_finite_work_result_with_ln10(value, work_ctx, ln10_scaled).0
}

///|
priv struct DecimalCertifiedLn10Cache {
  precision : Int32
  interval : @interval.Interval?
}

///|
let decimal_certified_ln10_cache : @ref.Ref[DecimalCertifiedLn10Cache] = @ref.Ref({
    precision: 0,
    interval: None,
  },
)

///|
fn decimal_certified_ln10_interval(
  precision : Int32,
) -> Result[@interval.Interval, @def.ArithmeticError] {
  let cached = decimal_certified_ln10_cache.val
  if cached.precision == precision && cached.interval is Some(interval) {
    return Ok(interval)
  }
  let input = @interval.Interval::from_int(10, precision~)
  input
  .try_ln()
  .map(fn(interval) {
    decimal_certified_ln10_cache.val = { precision, interval: Some(interval), }
    interval
  })
}

///|
fn decimal_certified_finite_candidate(
  interval : @interval.Interval,
  candidate : Decimal,
  ctx : DecimalContext,
  work_precision : Int32,
) -> (Decimal, DecimalFlags)? {
  guard candidate.is_finite() else { return None }
  let (rounded, rounded_flags) = decimal_apply_finite_ctx(candidate, ctx)
  guard rounded.is_finite() && !rounded_flags.overflow else { return None }
  let rounding_cell = decimal_power_rounding_cell(candidate, rounded, ctx)
  guard rounding_cell is Some((lower_value, upper_value)) else { return None }
  let boundary_precision = Int32::max(work_precision + 24, 104)
  let lower = decimal_bounded_binary_interval(lower_value, boundary_precision)
  let upper = decimal_bounded_binary_interval(upper_value, boundary_precision)
  guard lower is Some(lower) && upper is Some(upper) else { return None }
  guard interval.lower_bound().compare(lower.1) > 0 &&
    interval.upper_bound().compare(upper.0) < 0 else {
    return None
  }
  Some(
    (
      rounded,
      {
        ..rounded_flags,
        rounded: true,
        inexact: true,
        underflow: rounded_flags.underflow || rounded_flags.subnormal,
      },
    ),
  )
}

///|
fn decimal_power_candidate(
  base : Decimal,
  exponent : Decimal,
  work_precision : Int32,
) -> Decimal {
  let work_ctx = decimal_math_work_ctx(Int32::max(work_precision + 24, 96))
  let constant_scale = work_ctx.precision + 12
  let (_, _, ln10_scaled) = decimal_transcendental_ln_constants(constant_scale)
  let (log_base, _) = _decimal_ln_positive_finite_work_result_with_ln10(
    base, work_ctx, ln10_scaled,
  )
  guard log_base.is_finite() else { return log_base }
  let (scaled, _) = decimal_mul_finite_work(log_base, exponent, work_ctx)
  guard scaled.is_finite() else { return scaled }
  _decimal_exp_finite_work_result_with_ln10(scaled, work_ctx, ln10_scaled).0
}

///|
fn decimal_bounded_ball(
  value : Decimal,
  precision : Int32,
) -> @interval.Interval? {
  match decimal_bounded_binary_interval(value, precision) {
    Some((lower, upper)) =>
      Some(@interval.Interval::from_bounds(lower, upper, precision~))
    None => None
  }
}

///|
fn decimal_power_overflow_midpoint(ctx : DecimalContext) -> Decimal {
  let precision = decimal_math_target_precision(ctx)
  let twice_power = dec_coeff_multiply_by_unit_repr(
    dec_coeff_power10_repr(precision),
    2,
  )
  let midpoint_coefficient = dec_coeff_multiply_by_unit_repr(
    dec_coeff_magnitude_sub_unit(twice_power, 1),
    5,
  )
  finite_with_exponent_repr(
    false,
    midpoint_coefficient,
    ctx.e_max - precision,
    midpoint_coefficient.digits10(),
  )
}

///|
fn decimal_power_zero_midpoint(ctx : DecimalContext) -> Decimal {
  finite_with_exponent_repr(false, dec_coeff_from_int(5), etiny(ctx) - 1, 1)
}

///|
fn decimal_power_overflow_boundary(ctx : DecimalContext) -> Decimal {
  match ctx.decimal_rounding {
    HalfEven | HalfUp | HalfDown => decimal_power_overflow_midpoint(ctx)
    Down | Ceiling | Floor | Up | ZeroFiveUp => max_finite_for(ctx, false)
  }
}

///|
fn decimal_power_zero_boundary(ctx : DecimalContext) -> Decimal? {
  match ctx.decimal_rounding {
    HalfEven | HalfUp | HalfDown => Some(decimal_power_zero_midpoint(ctx))
    Down | Floor =>
      Some(
        decimal_next(
          finite_with_exponent_repr(
            false,
            dec_coeff_zero(),
            etiny(ctx),
            decimal_math_target_precision(ctx),
          ),
          ctx,
          true,
        ).0,
      )
    Ceiling | Up | ZeroFiveUp => None
  }
}

///|
fn decimal_power_rounding_cell(
  candidate : Decimal,
  rounded : Decimal,
  ctx : DecimalContext,
) -> (Decimal, Decimal)? {
  // All nearest modes use the same open cell. A full-precision
  // normal c * 10^q strictly below the top decade has finite
  // neighbors spaced 10^q apart, except at a power of ten where
  // the spacing toward zero may be finer. In this uniform case
  // the midpoints are exactly (10c +/- 5) * 10^(q - 1), even if
  // the upper neighbor in magnitude carries into the next decade.
  // Both magnitudes have p+1 digits. Negation reverses their order.
  let nearest = match ctx.decimal_rounding {
    HalfEven | HalfUp | HalfDown => true
    _ => false
  }
  let p = ctx.precision
  if nearest &&
    ctx.extended &&
    p > 0 &&
    rounded.is_finite() &&
    rounded.payload is Some(c) &&
    !c.is_zero() &&
    c.digits10() == p &&
    !(c is DecCoeff::Small(1UL)) &&
    !is_power_of_ten_coeff(c) {
    let q = rounded.exponent10()
    let adjusted = q.to_int64() + p.to_int64() - 1L
    if adjusted >= ctx.e_min.to_int64() && adjusted < ctx.e_max.to_int64() {
      let ten_c = dec_coeff_multiply_by_unit_repr(c, 10)
      let negative = rounded.is_signed()
      let inner = finite_with_exponent_repr(
        negative,
        dec_coeff_magnitude_sub_unit(ten_c, 5),
        q - 1,
        p + 1,
      )
      let outer = finite_with_exponent_repr(
        negative,
        dec_coeff_magnitude_add_unit(ten_c, 5),
        q - 1,
        p + 1,
      )
      return if negative { Some((outer, inner)) } else { Some((inner, outer)) }
    }
  }
  let previous = decimal_next(rounded, ctx, false).0
  let following = decimal_next(rounded, ctx, true).0
  match ctx.decimal_rounding {
    HalfEven | HalfUp | HalfDown => {
      let lower = decimal_exact_midpoint(previous, rounded)
      let upper = decimal_exact_midpoint(rounded, following)
      guard lower is Some(lower) && upper is Some(upper) else { return None }
      Some((lower, upper))
    }
    Floor => Some((rounded, following))
    Ceiling => Some((previous, rounded))
    Down =>
      if rounded.is_signed() {
        Some((previous, rounded))
      } else {
        Some((rounded, following))
      }
    Up =>
      if rounded.is_signed() {
        Some((rounded, following))
      } else {
        Some((previous, rounded))
      }
    ZeroFiveUp =>
      if candidate.compare(rounded) >= 0 {
        Some((rounded, following))
      } else {
        Some((previous, rounded))
      }
  }
}

///|
/// Both endpoints of a logarithmic cell must be positive. At the
/// smallest subnormal, Up and Ceiling can give a lower bound of zero.
/// Defer this cell before evaluating either endpoint logarithm.
#inline
fn decimal_power_log_cell(
  candidate : Decimal,
  rounded : Decimal,
  target_ctx : DecimalContext,
) -> (Decimal, Decimal)? {
  let rounding_cell = decimal_power_rounding_cell(
    candidate, rounded, target_ctx,
  )
  guard rounding_cell is Some((lower_boundary, _)) &&
    !lower_boundary.is_signed() &&
    !lower_boundary.coefficient_repr().is_zero() else {
    return None
  }
  rounding_cell
}

///|
fn decimal_certified_power_log_candidate(
  base : Decimal,
  exponent : Decimal,
  candidate : Decimal,
  ctx : DecimalContext,
  work_precision : Int32,
) -> Result[(Decimal, DecimalFlags)?, @def.ArithmeticError] {
  let target_ctx = ctx
  let boundary_precision = Int32::max(work_precision + 24, 104)
  let base_ball = decimal_bounded_ball(base, boundary_precision)
  let exponent_ball = decimal_bounded_ball(exponent, boundary_precision)
  guard base_ball is Some(base_ball) && exponent_ball is Some(exponent_ball) else {
    return Ok(None)
  }
  let log_base = match base_ball.try_ln() {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let log_power = log_base.mul(exponent_ball)
  guard !log_power.is_empty() else { return Ok(None) }
  if candidate.is_infinite() {
    let boundary = decimal_bounded_ball(
      decimal_power_overflow_boundary(target_ctx),
      boundary_precision,
    )
    guard boundary is Some(boundary) else { return Ok(None) }
    let log_boundary = match boundary.try_ln() {
      Ok(value) => value
      Err(error) => return Err(error)
    }
    if log_power.lower_bound().compare(log_boundary.upper_bound()) > 0 {
      return Ok(Some(decimal_overflow_result(false, target_ctx)))
    }
    return Ok(None)
  }
  guard candidate.is_finite() else { return Ok(None) }
  let (rounded, rounded_flags0) = decimal_apply_finite_ctx(
    candidate, target_ctx,
  )
  if rounded.is_infinite() {
    let boundary = decimal_bounded_ball(
      decimal_power_overflow_boundary(target_ctx),
      boundary_precision,
    )
    guard boundary is Some(boundary) else { return Ok(None) }
    let log_boundary = match boundary.try_ln() {
      Ok(value) => value
      Err(error) => return Err(error)
    }
    if log_power.lower_bound().compare(log_boundary.upper_bound()) > 0 {
      return Ok(Some(decimal_overflow_result(false, target_ctx)))
    }
    return Ok(None)
  }
  guard rounded.is_finite() else { return Ok(None) }
  if rounded_flags0.overflow {
    let boundary = decimal_bounded_ball(
      decimal_power_overflow_boundary(target_ctx),
      boundary_precision,
    )
    guard boundary is Some(boundary) else { return Ok(None) }
    let log_boundary = match boundary.try_ln() {
      Ok(value) => value
      Err(error) => return Err(error)
    }
    if log_power.lower_bound().compare(log_boundary.upper_bound()) > 0 {
      return Ok(Some(decimal_overflow_result(false, target_ctx)))
    }
    return Ok(None)
  }
  if rounded.coefficient_repr().is_zero() {
    let zero_boundary = decimal_power_zero_boundary(target_ctx)
    guard zero_boundary is Some(zero_boundary) else { return Ok(None) }
    let boundary = decimal_bounded_ball(zero_boundary, boundary_precision)
    guard boundary is Some(boundary) else { return Ok(None) }
    let log_boundary = match boundary.try_ln() {
      Ok(value) => value
      Err(error) => return Err(error)
    }
    if log_power.upper_bound().compare(log_boundary.lower_bound()) < 0 {
      return Ok(Some(decimal_power_underflow_zero_result(false, target_ctx)))
    }
    return Ok(None)
  }
  guard decimal_power_log_cell(candidate, rounded, target_ctx)
    is Some((lower_boundary, upper_boundary)) else {
    return Ok(None)
  }
  let lower_ball = decimal_bounded_ball(lower_boundary, boundary_precision)
  let upper_ball = decimal_bounded_ball(upper_boundary, boundary_precision)
  guard lower_ball is Some(lower_ball) && upper_ball is Some(upper_ball) else {
    return Ok(None)
  }
  let log_lower = match lower_ball.try_ln() {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  let log_upper = match upper_ball.try_ln() {
    Ok(value) => value
    Err(error) => return Err(error)
  }
  guard !log_lower.is_empty() && !log_upper.is_empty() else { return Ok(None) }
  guard log_power.lower_bound().compare(log_lower.upper_bound()) > 0 &&
    log_power.upper_bound().compare(log_upper.lower_bound()) < 0 else {
    return Ok(None)
  }
  Ok(Some((rounded, { ..rounded_flags0, rounded: true, inexact: true, })))
}

///|
fn decimal_certified_unary_candidate_result(
  value : Decimal,
  ctx : DecimalContext,
  operation : String,
  evaluate : (@interval.Interval) -> Result[
    @interval.Interval,
    @def.ArithmeticError,
  ],
) -> Result[(Decimal, DecimalFlags), @def.ArithmeticError] {
  let initial_precision = decimal_certified_work_precision(value, ctx)
  let conservative_precision = decimal_certified_conservative_work_precision(
    value, ctx,
  )
  let mut budget = decimal_certified_budget(initial_precision, ctx)
  let mut fast_attempt = initial_precision < conservative_precision
  while budget.available() {
    match decimal_try_certified_ball(value, budget.precision()).bind(evaluate) {
      Ok(interval) =>
        if fast_attempt {
          let approximation = decimal_ball_candidate(interval, ctx)
          match
            decimal_certified_finite_candidate(
              interval,
              approximation,
              ctx,
              budget.precision(),
            ) {
            Some(result) => return Ok(result)
            None => {
              budget = decimal_certified_budget(conservative_precision, ctx)
              fast_attempt = false
            }
          }
        } else {
          match decimal_certified_target(interval, ctx) {
            Some(result) => return Ok(result)
            None => budget = budget.next()
          }
        }
      Err(error) =>
        if error.certification_failure_detail() is Some(_) {
          if fast_attempt {
            budget = decimal_certified_budget(conservative_precision, ctx)
            fast_attempt = false
          } else {
            budget = budget.next()
          }
        } else {
          return Err(error)
        }
    }
  }
  Err(decimal_certified_failure(operation, ctx, budget))
}

///|
fn decimal_certified_exp_coarse_extreme_result(
  value : Decimal,
  ctx : DecimalContext,
) -> (Decimal, DecimalFlags)? {
  guard value.is_finite() && !value.coefficient_repr().is_zero() else {
    return None
  }
  if value.is_signed() && etiny(ctx) <= 0 {
    let guard_coefficient = dec_coeff_multiply_repr(
      dec_coeff_from_nonnegative_int(abs_int(etiny(ctx) - 1)),
      dec_coeff_from_int(3),
    )
    let guard_value = finite_with_exponent_repr(
      true,
      guard_coefficient,
      0,
      guard_coefficient.digits10(),
    )
    if value.compare(guard_value) <= 0 {
      let clamped = match decimal_power_gda_integer_count(value) {
        Some(count) => count <= -1000
        None => false
      }
      return Some(decimal_exp_underflow_zero_result(ctx, clamped))
    }
  }
  if !value.is_signed() && ctx.e_max >= 0 {
    let guard_coefficient = dec_coeff_multiply_repr(
      dec_coeff_from_nonnegative_int(ctx.e_max + 1),
      dec_coeff_from_int(3),
    )
    let guard_value = finite_with_exponent_repr(
      false,
      guard_coefficient,
      0,
      guard_coefficient.digits10(),
    )
    if value.compare(guard_value) >= 0 {
      return Some(decimal_overflow_result(false, ctx))
    }
  }
  None
}

///|
fn decimal_certified_exp_result(
  value : Decimal,
  ctx : DecimalContext,
  evaluate~ : (@interval.Interval) -> Result[
    @interval.Interval,
    @def.ArithmeticError,
  ] = fn(input) { input.try_exp() },
) -> Result[(Decimal, DecimalFlags), @def.ArithmeticError] {
  match decimal_certified_exp_coarse_extreme_result(value, ctx) {
    Some(result) => return Ok(result)
    None => ()
  }
  let initial_precision = decimal_certified_exp_work_precision(value, ctx)
  let conservative_precision = decimal_certified_conservative_work_precision(
    value, ctx,
  )
  let mut budget = decimal_certified_budget(initial_precision, ctx)
  let mut fast_attempt = initial_precision < conservative_precision
  while budget.available() {
    match decimal_try_certified_ball(value, budget.precision()).bind(evaluate) {
      Ok(interval) => {
        let candidate = decimal_exp_ball_candidate(
          value,
          interval,
          ctx,
          budget.precision(),
        )
        match
          decimal_certified_half_even_candidate(
            interval,
            candidate,
            value,
            ctx,
            budget.precision(),
          ) {
          Some(result) => return Ok(result)
          None =>
            if fast_attempt {
              budget = decimal_certified_budget(conservative_precision, ctx)
              fast_attempt = false
            } else {
              match decimal_certified_target(interval, ctx) {
                Some(result) => return Ok(result)
                None => budget = budget.next()
              }
            }
        }
      }
      Err(error) =>
        if error.certification_failure_detail() is Some(_) {
          if fast_attempt {
            budget = decimal_certified_budget(conservative_precision, ctx)
            fast_attempt = false
          } else {
            budget = budget.next()
          }
        } else {
          return Err(error)
        }
    }
  }
  Err(decimal_certified_failure("exp", ctx, budget))
}

///|
fn decimal_certified_ln_result(
  value : Decimal,
  ctx : DecimalContext,
) -> Result[(Decimal, DecimalFlags), @def.ArithmeticError] {
  decimal_certified_unary_candidate_result(value, ctx, "ln", fn(input) {
    input.try_ln()
  })
}

///|
fn decimal_certified_log10_result(
  value : Decimal,
  ctx : DecimalContext,
) -> Result[(Decimal, DecimalFlags), @def.ArithmeticError] {
  decimal_certified_unary_candidate_result(value, ctx, "log10", fn(input) {
    input
    .try_ln()
    .bind(fn(natural_log) {
      decimal_certified_ln10_interval(input.lower_bound().precision()).map(fn(
        ln10,
      ) {
        natural_log.div(ln10)
      })
    })
  })
}

///|
fn decimal_certified_power_result(
  base : Decimal,
  exponent : Decimal,
  ctx : DecimalContext,
  candidate_of~ : (Decimal, Decimal, Int32) -> Decimal = decimal_power_candidate,
) -> Result[(Decimal, DecimalFlags), @def.ArithmeticError] {
  let mut budget = decimal_certified_budget(
    Int32::max(
      decimal_certified_conservative_work_precision(base, ctx),
      decimal_certified_conservative_work_precision(exponent, ctx),
    ),
    ctx,
  )
  while budget.available() {
    let candidate = candidate_of(
      base,
      exponent,
      Int32::max(
        decimal_candidate_work_precision(base, ctx, budget.refinements()),
        decimal_candidate_work_precision(exponent, ctx, budget.refinements()),
      ),
    )
    match
      decimal_certified_power_log_candidate(
        base,
        exponent,
        candidate,
        ctx,
        budget.precision(),
      ) {
      Ok(Some(result)) => return Ok(result)
      Ok(None) =>
        if budget.refinements() < 3 {
          budget = budget.next()
          continue
        }
      Err(error) =>
        if error.certification_failure_detail() is Some(_) &&
          budget.refinements() < 3 {
          budget = budget.next()
          continue
        } else if error.certification_failure_detail() is None {
          return Err(error)
        }
    }
    let powered = decimal_try_certified_ball(base, budget.precision()).bind(fn(
      left,
    ) {
      decimal_try_certified_ball(exponent, budget.precision()).bind(fn(right) {
        left.try_pow(right)
      })
    })
    match powered {
      Ok(interval) =>
        match decimal_certified_target(interval, ctx) {
          Some(result) => return Ok(result)
          None => budget = budget.next()
        }
      Err(error) =>
        if error.certification_failure_detail() is Some(_) {
          budget = budget.next()
        } else {
          return Err(error)
        }
    }
  }
  Err(decimal_certified_failure("power", ctx, budget))
}
