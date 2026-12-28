// `exp2m1`, `exp10m1`, `log2p1` and `log10p1` of IEEE 754-2019 9.2 (Table 9.1:
// 2^x - 1, 10^x - 1, log2(1 + x), log10(1 + x)), on the certified enclosures of
// `expm1` and `log1p` and the shared layer of `elementary_range.mbt`.
//
// 9.2.1: "For the operations sin, tan, sinPi, tanPi, asin, atan, asinPi, atanPi,
// sinh, tanh, asinh, atanh, expm1, exp2m1, exp10m1, logp1, log2p1, and log10p1,
// f (+0) is +0 and f (−0) is −0 with no exception." "For the operations expm1,
// exp2m1, and exp10m1, f (+∞) is +∞ and f (−∞) is −1 with no exception." "For
// the operations log, log2, log10, logp1, log2p1, and log10p1, f (+∞) is +∞
// with no exception." "For the operations logp1, log2p1, and log10p1, f (−1) is
// −∞ and signals the divideByZero exception." Table 9.1: log2p1 and log10p1 have
// domain [−1, +∞], "x < −1: invalid operation; underflow".

///|
/// Switch of the reference run of `elementary_pm1_wbtest.mbt`: false takes the
/// floating-point series of `binary_expm1_bounds` for every argument (the route of
/// before the fixed-point and `exp` routes below). True in production; the test is
/// the only writer.
let binary_expm1_fast_enabled : Ref[Bool] = Ref(true)

///|
/// Enclosure of `expm1(value)` for `0 < value < 1/4` that the working precision
/// holds exactly, by the fixed-point series of `exp` without its first term:
/// with `value = N / 2^s`, `N` of `m` bits, the value is above `2^(m - 1 - s)` and
/// the sum `S` of `fixed_exp_series` at `F` fractional bits has
/// `S <= 2^F exp(value) <= S + t_n + 3 n + 4` (the contract of `fixed_exp_series`
/// and the slack of `binary_exp_small_fixed_bounds`, the same series), so
/// `S - 2^F` and `S + t_n + 3 n + 4 - 2^F` bound `2^F expm1(value)`. The leading
/// zeros `k = s - m` of the value would cost `k` bits of relative accuracy in a
/// fixed-point enclosure: `F = work + 16 + k` (for `2 k < work`, else `None`) keeps the relative width at the
/// `2^-(work + 16)` of the series (times `3 n + 4 + t_n`), where the floating-point
/// series gives `2^-work` times a small factor.
fn binary_expm1_small_fixed_bounds(
  value : Binary,
  work_precision : Int32,
) -> (Binary, Binary)? {
  guard binary_expm1_small_fixed_integers(value, work_precision)
    is Some((lower, upper, fractional)) else {
    return None
  }
  Some(
    (
      Binary::make_coeff(
        lower,
        -fractional,
        work_precision,
        mode=BinaryRoundingMode::RoundTowardNegative,
      ),
      Binary::make_coeff(
        upper,
        -fractional,
        work_precision,
        mode=BinaryRoundingMode::RoundTowardPositive,
      ),
    ),
  )
}

///|
/// The integers of the enclosure of `binary_expm1_small_fixed_bounds`, in units of
/// `2^-F`: `(S - 2^F, S + t_n + (3 n + 4) - 2^F, F)` for the sum `S` of the terms
/// up to and including the first one below `2^8` (`fixed_exp_series`, `t_n` that
/// term, `n` its index): the bound `S <= 2^F exp(y) <= S + t_n + 3 n + 3` of its
/// contract with one more unit; `S` already contains `t_n`, so the upper end counts
/// it twice. Taking `t_n` or the 4 units of the slack out still encloses the value for
/// every argument tried (8,100,000 random draws at working precisions 4 to 12: not one
/// with `S + 3 n - 2^F` below `2^F expm1(y)`, so neither is needed in practice, and the
/// proof of the contract is not rewritten here), which is why no containment test can pin them (the
/// outward rounding to `work` bits hides them as well):
/// `expm1_family_rows_check_wbtest.mbt` pins the integers against an independent
/// implementation of the recurrence.
fn binary_expm1_small_fixed_integers(
  value : Binary,
  work_precision : Int32,
) -> (Coeff, Coeff, Int32)? {
  // `value < 1/4` with an odd coefficient `N` of `m` bits and `value = N / 2^shift`:
  // `shift >= 3` and `N < 2^(shift - 2)`, the conditions of `fixed_exp_series`'
  // contract (`y < 1`); the leading zeros are `shift - m`, minus the top bit `top`
  // of the value
  let zeros = -binary_top_bound(value).to_int()
  // below 2^-(work / 2) the series has two terms and the floating-point series is
  // the cheaper (the fixed-point one would carry `zeros` extra bits for them):
  // measured at 2048 and 8192 bits, the class `hard` (zeros about work) is 1.4 times
  // slower than the floating-point series, the class `tiny` (zeros about work / 2)
  // 0.54 of it
  guard 2 * zeros < work_precision else { return None }
  let shift = -value.exponent2()
  let magnitude = value.coefficient_()
  let fractional = work_precision + binary_exp_fixed_guard_bits + zeros
  guard fixed_exp_series(magnitude, shift, fractional, 10000)
    is Some((sum, term, index)) else {
    return None
  }
  let unit = Coeff::one().shift_left(fractional)
  let slack = Coeff::from_uint64((3 * index + 4).to_uint64())
  Some(
    (
      sum.sub_checked(unit).unwrap(),
      sum.add(term).add(slack).sub_checked(unit).unwrap(),
      fractional,
    ),
  )
}

///|
/// `binary_expm1_bounds` of a positive `value` that the working precision holds
/// exactly: below 1/4 the fixed-point series; from 1/4 on `exp(value) - 1` from
/// the enclosure of `exp` at `work + 8` bits (the table, burst and fixed routes of
/// `binary_exp_bounds`), the difference rounded outward at `work` bits: `exp(value)`
/// is at least 1.28 there, so the subtraction loses at most two bits of the `work + 8`.
fn binary_expm1_fast_bounds(
  value : Binary,
  work_precision : Int32,
) -> (Binary, Binary)? {
  if value.is_zero() ||
    value.is_sign_minus() ||
    value.classify() != FpClass::Finite {
    return None
  }
  // the top bit of `value` is below 2^-2: `value < 1/4`
  if binary_top_bound(value) <= -2L {
    return binary_expm1_small_fixed_bounds(value, work_precision)
  }
  guard binary_exp_bounds(value, work_precision + 8)
    is Some((exp_lower, exp_upper)) else {
    return None
  }
  let one = Binary::one_raw(precision=work_precision + 8)
  Some(
    (
      exp_lower.sub_ctx(
        one,
        binary_working_context(
          work_precision,
          rounding=BinaryRoundingMode::RoundTowardNegative,
        ),
      ).0,
      exp_upper.sub_ctx(
        one,
        binary_working_context(
          work_precision,
          rounding=BinaryRoundingMode::RoundTowardPositive,
        ),
      ).0,
    ),
  )
}

///|
fn binary_exp_base_minus_one_bounds(
  value : Binary,
  ln_base_bounds : (Int32) -> (Binary, Binary)?,
  work_precision : Int32,
) -> (Binary, Binary)? {
  let downward = binary_working_context(
    work_precision,
    rounding=RoundTowardNegative,
  )
  let upward = binary_working_context(
    work_precision,
    rounding=RoundTowardPositive,
  )
  guard ln_base_bounds(work_precision) is Some(ln_base) else { return None }
  let value_bounds = (
    value.with_precision_raw(
      work_precision,
      BinaryRoundingMode::RoundTowardNegative,
    ),
    value.with_precision_raw(
      work_precision,
      BinaryRoundingMode::RoundTowardPositive,
    ),
  )
  let scaled = binary_product_bounds(value_bounds, ln_base, downward, upward)
  binary_bounds_at_ends(scaled.0, scaled.1, fn(point) {
    binary_expm1_bounds(point, work_precision)
  })
}

///|
fn binary_log_base_p1_bounds(
  value : Binary,
  ln_base_bounds : (Int32) -> (Binary, Binary)?,
  work_precision : Int32,
) -> (Binary, Binary)? {
  let downward = binary_working_context(
    work_precision,
    rounding=RoundTowardNegative,
  )
  let upward = binary_working_context(
    work_precision,
    rounding=RoundTowardPositive,
  )
  guard ln_base_bounds(work_precision) is Some(ln_base) &&
    binary_log1p_bounds(value, work_precision) is Some(logarithm) else {
    return None
  }
  binary_quotient_bounds(logarithm, ln_base, downward, upward)
}

///|
/// `x = 2^k - 1` (so `1 + x = 2^k`) for a finite nonzero `x > -1`: `k`. For
/// `x > 0` this is an odd integer `c` with `c + 1` a power of two; for
/// `x < 0` it is `-(1 - 2^e)`, `c = 2^|e| - 1`, and then `k = e`.
fn binary_log2p1_exact_exponent(value : Binary) -> Int32? {
  let coefficient = value.coefficient_()
  let next = coefficient.add(Coeff::one())
  let power_of_two = next.shift_right(next.ctz()).compare(Coeff::one()) == 0
  if !value.is_sign_minus() {
    if value.exponent2() == 0 && power_of_two {
      Some(next.bit_length() - 1)
    } else {
      None
    }
  } else if value.exponent2() < 0 &&
    power_of_two &&
    next.bit_length() - 1 == -value.exponent2() {
    Some(value.exponent2())
  } else {
    None
  }
}

///|
/// If c + 1 = 10^k for k > 0, its trailing zeros give the only possible
/// k. The remaining odd part must be exactly 5^k.
fn binary_log10p1_exact_exponent(value : Binary) -> Int32? {
  if value.is_sign_minus() || value.exponent2() != 0 {
    return None
  }
  let next = value.coefficient_().add(Coeff::one())
  let k = next.ctz()
  // 2^(3k) < 10^k < 2^(4k), so 3k <= top < 4k. Reject mismatched
  // sizes before building a power, without multiplying a bit count.
  let top = next.bit_length() - 1
  if k <= top / 4 || k > top / 3 {
    return None
  }
  let odd = Coeff::from_uint64(5UL).pow_nat(k.reinterpret_as_uint())
  if next.shift_right(k).compare(odd) == 0 {
    Some(k)
  } else {
    None
  }
}

///|
/// Shared `try_*` body of `exp2m1` and `exp10m1` for a finite nonzero `x`.
fn binary_try_exp_base_minus_one(
  operation : String,
  value : Binary,
  saturation_limit : Int32,
  saturation_is_third : Bool,
  base_is_two : Bool,
  scale_bounds : () -> (Binary, Binary)?,
  ln_base_bounds : (Int32) -> (Binary, Binary)?,
  context : BinaryContext,
) -> Result[(Binary, BinaryFlags), @def.ArithmeticError] {
  // 2^x - 1 = -1 + d with d <= 2^-(p + 3) once x <= -(p + 3); for 10^x it is
  // enough that x <= -ceil((p + 3) / 3), as 10^(-1/3) < 1/2.
  if value.is_sign_minus() {
    let limit = if saturation_is_third {
      -((saturation_limit + 2) / 3)
    } else {
      -saturation_limit
    }
    if value.compare(Binary::from_int_raw(limit, precision=53)) <= 0 {
      return Ok(binary_saturated_unit(true, context))
    }
  }
  match
    binary_positive_exp_minus_one_overflow(
      value, scale_bounds, 2, base_is_two, context,
    ) {
    Some(result) => return Ok(result)
    None => ()
  }
  binary_ziv_round(
    operation,
    context,
    fn(work) { binary_exp_base_minus_one_bounds(value, ln_base_bounds, work) },
    edge_side=fn(work) {
      if base_is_two {
        // 2^x - 1 >= 2^(e_max + 1) once x exceeds e_max + 1 (an integer x was
        // decided above); compared exactly: a float above e_max + 1 = 2^30 is at
        // least one unit in the last place of the argument above it, at least
        // 2^-(precision of x) beyond `T' = log2(2^(e_max + 1) + 1)`, which lies
        // above 2^30 by less than 2^-(2^30).
        Some(
          value.compare(
            Binary::from_int_raw(binary_value_e_max + 1, precision=32),
          ) >
          0,
        )
      } else {
        // 10^x - 1 < 10^x: "at or above" carries the margin of the side function.
        binary_exp_overflow_side(value, work, decimal=true, inexact_above=true)
      }
    },
  )
}

///|
pub fn Binary::try_exp2m1_ctx(
  self : Binary,
  context : BinaryContext,
) -> Result[(Binary, BinaryFlags), @def.ArithmeticError] {
  match binary_nan_unary(self, context) {
    Some(result) => return Ok(result)
    None => ()
  }
  match self.class() {
    FpClass::NaN => abort("unreachable exp2m1 NaN")
    FpClass::Infinity =>
      Ok(
        (
          if self.is_sign_minus() {
            Binary::one_raw(precision=context.precision).neg()
          } else {
            Binary::inf_raw(Sign::Positive, precision=context.precision)
          },
          BinaryFlags::new(),
        ),
      )
    FpClass::Finite if self.is_zero() => Ok(self.apply_ctx(context))
    FpClass::Finite => {
      match binary_exact_bounded_int(self) {
        Some(n) => return Ok(binary_pow2_minus_one_integer(n, context))
        None => ()
      }
      binary_try_exp_base_minus_one(
        "exp2m1",
        self,
        context.precision + 3,
        false,
        true,
        fn() {
          let unit = Binary::one_raw(precision=binary_range_check_precision)
          Some((unit, unit))
        },
        fn(work) { binary_ln2_bounds(work) },
        context,
      )
    }
  }
}

///|
pub fn Binary::exp2m1_ctx(
  self : Binary,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  binary_defined_or_nan(self.try_exp2m1_ctx(context), context)
}

///|
pub fn Binary::exp2m1(self : Binary) -> Binary {
  self.exp2m1_ctx(binary_working_context(self.precision())).0
}

///|
pub fn Binary::try_exp10m1_ctx(
  self : Binary,
  context : BinaryContext,
) -> Result[(Binary, BinaryFlags), @def.ArithmeticError] {
  match binary_nan_unary(self, context) {
    Some(result) => return Ok(result)
    None => ()
  }
  match self.class() {
    FpClass::NaN => abort("unreachable exp10m1 NaN")
    FpClass::Infinity =>
      Ok(
        (
          if self.is_sign_minus() {
            Binary::one_raw(precision=context.precision).neg()
          } else {
            Binary::inf_raw(Sign::Positive, precision=context.precision)
          },
          BinaryFlags::new(),
        ),
      )
    FpClass::Finite if self.is_zero() => Ok(self.apply_ctx(context))
    FpClass::Finite => {
      // 10^n - 1 for a small integer n >= 1 is an exact integer, whose
      // rounding is exact or a tie; a larger power is left to the loop, as for
      // exp10.
      match binary_exact_bounded_int(self) {
        Some(n) if n >= 1 && n <= Int32::max(4096, context.precision) =>
          return Ok(
            binary_round_dyadic(
              false,
              Coeff::from_uint64(10UL)
              .pow_nat(n.reinterpret_as_uint())
              .sub_checked(Coeff::one())
              .unwrap(),
              0,
              context,
            ),
          )
        _ => ()
      }
      binary_try_exp_base_minus_one(
        "exp10m1",
        self,
        context.precision + 3,
        true,
        false,
        binary_log2_10_bounds,
        fn(work) { binary_ln10_bounds(work) },
        context,
      )
    }
  }
}

///|
pub fn Binary::exp10m1_ctx(
  self : Binary,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  binary_defined_or_nan(self.try_exp10m1_ctx(context), context)
}

///|
pub fn Binary::exp10m1(self : Binary) -> Binary {
  self.exp10m1_ctx(binary_working_context(self.precision())).0
}

///|
/// Shared `try_*` body of `log2p1` and `log10p1`.
fn binary_try_log_base_p1(
  operation : String,
  value : Binary,
  exact_exponent : (Binary) -> Int32?,
  ln_base_bounds : (Int32) -> (Binary, Binary)?,
  context : BinaryContext,
) -> Result[(Binary, BinaryFlags), @def.ArithmeticError] {
  match binary_nan_unary(value, context) {
    Some(result) => return Ok(result)
    None => ()
  }
  match value.class() {
    FpClass::NaN => abort("unreachable " + operation + " NaN")
    FpClass::Infinity =>
      if value.is_sign_minus() {
        Ok(
          (Binary::nan_raw(precision=context.precision), binary_invalid_flags()),
        )
      } else {
        Ok(
          (
            Binary::inf_raw(Sign::Positive, precision=context.precision),
            BinaryFlags::new(),
          ),
        )
      }
    FpClass::Finite => {
      let minus_one = Binary::one_raw(precision=value.precision()).neg()
      let comparison = value.compare(minus_one)
      if comparison < 0 {
        return Ok(binary_invalid_value(context))
      }
      if comparison == 0 {
        return Ok(binary_pole_result(true, context))
      }
      if value.is_zero() {
        return Ok(value.apply_ctx(context))
      }
      match exact_exponent(value) {
        Some(k) => return Ok(binary_integer_result(k, context))
        None => ()
      }
      binary_ziv_round(operation, context, fn(work) {
        binary_log_base_p1_bounds(value, ln_base_bounds, work)
      })
    }
  }
}

///|
pub fn Binary::try_log2p1_ctx(
  self : Binary,
  context : BinaryContext,
) -> Result[(Binary, BinaryFlags), @def.ArithmeticError] {
  binary_try_log_base_p1(
    "log2p1",
    self,
    binary_log2p1_exact_exponent,
    fn(work) { binary_ln2_bounds(work) },
    context,
  )
}

///|
pub fn Binary::log2p1_ctx(
  self : Binary,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  binary_defined_or_nan(self.try_log2p1_ctx(context), context)
}

///|
pub fn Binary::log2p1(self : Binary) -> Binary {
  self.log2p1_ctx(binary_working_context(self.precision())).0
}

///|
pub fn Binary::try_log10p1_ctx(
  self : Binary,
  context : BinaryContext,
) -> Result[(Binary, BinaryFlags), @def.ArithmeticError] {
  binary_try_log_base_p1(
    "log10p1",
    self,
    binary_log10p1_exact_exponent,
    fn(work) { binary_ln10_bounds(work) },
    context,
  )
}

///|
pub fn Binary::log10p1_ctx(
  self : Binary,
  context : BinaryContext,
) -> (Binary, BinaryFlags) {
  binary_defined_or_nan(self.try_log10p1_ctx(context), context)
}

///|
pub fn Binary::log10p1(self : Binary) -> Binary {
  self.log10p1_ctx(binary_working_context(self.precision())).0
}
