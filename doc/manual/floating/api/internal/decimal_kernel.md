# internal/decimal_kernel API

## Purpose

`internal/decimal_kernel` implements integer arithmetic on decimal coefficients
for `decimal` (IEEE 754) and `decimal_gda` (General Decimal Arithmetic).
It provides a persistent coefficient type, addition, subtraction, comparison,
shifts by powers of ten, digit counts, trailing-zero trimming and division by
a limb. Multiplication and division choose algorithms according to the target.
Rounding helpers accept an explicit direction. The two decimal packages apply
their context rules and raise flags. Only code inside `Luna-Flow/floating` can
import this package. Neither decimal package exposes its types. See the
[tutorial](../../tutorial/internal/decimal_kernel.md) and the
[design page](../../design/internal/decimal_kernel.md).

## Importing

Inside the module, add the package to `moon.pkg`:

```moonbit nocheck
import {
  "Luna-Flow/floating/internal/decimal_kernel" @decimal_kernel,
}
```

and bring the names a package uses into scope once, for example in a file of
its own:

```moonbit nocheck
///|
using @decimal_kernel {
  type DecCoeff,
  dec_coeff_from_int,
  dec_coeff_magnitude_add_repr,
}
```

The manual's example checker has no alias for internal subpackages, so the
examples are marked `nocheck`.

## The coefficient type

### `DecCoeff`

A non-negative integer below $10^{18}$ uses `Small(UInt64)`. A coefficient
of 19 to 36 digits uses `Pair(high, low)` in radix $10^{18}$. Larger values
use `Limbs(units, digits)` with little-endian base-$10^9$ limbs, a nonzero
top limb and a cached digit count. The fixed buffer holds exactly the
significant limbs. Operations leave their inputs unchanged. To work on a
mutable copy, call `dec_coeff_copy_limbs`. The two decimal packages also
match on the constructors in fast paths.

### `DecCoeffRounding`

Each decimal package maps its rounding modes to this enum with eight directions
(`HalfEven`, `HalfUp`, `HalfDown`, `Down`, `Ceiling`, `Floor`, `Up`, `ZeroFiveUp`).

For positive precision, `dec_coeff_product_rounded` returns a `DecCoeffRounded`
with the rounded magnitude, the digit count before rounding and a bit that
records whether any discarded digit was nonzero. A carry can leave one extra
digit for the caller to shift into the result exponent.

### `SignedDecCoeff`

A sign and a `DecCoeff` magnitude, for algorithms whose intermediate values can
be negative (Toom-3, the Newton reciprocal). Zero is never negative. The type is
`pub`: its fields can be read, but a value is built only by this package.

## Function families

Most functions are named `dec_coeff_*`; the table gives the others by their
full names.

| Family | Functions |
| --- | --- |
| build and convert | `dec_coeff_zero`, `dec_coeff_from_int`, `dec_coeff_from_nonnegative_int`, `dec_coeff_from_int_magnitude`, `dec_coeff_from_decimal_digits_repr`, `dec_coeff_from_bigint_repr`, `dec_coeff_to_bigint_repr`, `DecCoeff::to_string`, `dec_coeff_from_unit_accumulator`, `DecCoeff::to_bigint` |
| shape | `DecCoeff::digits10`, `DecCoeff::exceeds_width`, `DecCoeff::is_zero`, `dec_coeff_unit_len`, `dec_coeff_limb_at`, `dec_coeff_is_odd`, `dec_coeff_copy_limbs`, `dec_coeff_small_value`, `dec_coeff_matches_unit_repr`, `dec_coeff_slice`, `dec_coeff_small_digits` |
| add, subtract, compare | `dec_coeff_magnitude_add_repr`, `dec_coeff_magnitude_sub_repr`, `dec_coeff_magnitude_add_unit`, `dec_coeff_magnitude_sub_unit`, `dec_coeff_signed_add_repr`, `dec_coeff_compare_repr`, `dec_coeff_compare_scaled_repr`, `dec_coeff_compare_half_power10`, `dec_coeff_unit_add_sub` |
| powers of ten and trimming | `dec_coeff_shift_power10_repr`, `dec_coeff_power10_repr`, `remove_factor10_repr`, `exact_divide_by_power_of_ten_repr`, `trim_trailing_decimal_zeros_repr` |
| multiply | `DecCoeffNearestProduct`, `dec_coeff_product_nearest`, `dec_coeff_multiply_repr`, `dec_coeff_square_repr`, `dec_coeff_multiply_by_unit_repr` |
| divide | `dec_coeff_binary_quotient`, `dec_coeff_div_rem_repr`, `dec_coeff_mod_repr`, `dec_coeff_div_rem_by_unit_repr`, `dec_coeff_div_rem_knuth_repr`, `dec_coeff_div_rem_burnikel_ziegler`, `dec_coeff_div_rem_newton_try` |
| number theory | `dec_coeff_gcd_repr`, `dec_coeff_count_factor_unit_repr`, `dec_coeff_pow_unit_repr`, `dec_coeff_exact_power_repr`, `dec_coeff_exact_power_if_fits_repr` |
| rounding decisions | `DecCoeffRounding`, `DecCoeffRounded`, `dec_coeff_product_rounded`, `dec_coeff_should_increment`, `dec_coeff_round_div`, `dec_coeff_round_div_bigint`, `dec_coeff_round_div_pow10`, `dec_coeff_round_div_pow10_owned`, `dec_coeff_round_accumulator`, `dec_coeff_round_pow10_coeff`, `dec_coeff_discards_nonzero`, `dec_coeff_accumulator_digits`, `dec_coeff_accumulator_discards_nonzero`, `dec_coeff_round_to_digits`, `dec_coeff_huge_shift_rounded_unit`, `dec_coeff_sqrt_should_increment`, `dec_coeff_addend_rounding_step`, `dec_coeff_round_div_expansion`, `dec_coeff_div_scaled_inexact` |
| certified exponential | `dec_coeff_exp_compact` |
| exact helpers | `compare_finite_magnitude_repr`, `dec_coeff_integer_sqrt_rem_repr`, `dec_coeff_may_be_square`, `dec_coeff_floor_nth_root_repr`, `dec_coeff_exact_nth_root_repr`, `has_finite_decimal_expansion_repr`, `decimal_ln_atanh_scaled_coeff`, `decimal_round_scaled_coeff`, `decimal_floor_div_scaled_repr`, `dec_coeff_shift_power10_mod_wide_repr`, `dec_coeff_to_bounded_int`, `is_power_of_ten_coeff`, `decimal_small_pow10`, `dec_coeff_shift_power10_mod_repr` |
| digit-wise logic | `logical_binary_digits_repr`, `coefficient_shift_digits_repr`, `coefficient_rotate_digits_repr`, `logical_coeff_digits_lsd`, `logical_coeff_from_digits_lsd` |
| signed values | `SignedDecCoeff`, `SignedDecCoeff::add`, `SignedDecCoeff::neg`, `SignedDecCoeff::sub`, `dec_coeff_signed_compare_int_repr`, `dec_coeff_signed_step_unit_repr`, `signed_dec_coeff`, `signed_dec_coeff_from_int_product` |
| thresholds and constants | `dec_coeff_base`, `dec_coeff_burnikel_ziegler_threshold`, `dec_coeff_burnikel_ziegler_threshold_16k`, `dec_coeff_burnikel_ziegler_threshold_8k`, `dec_coeff_burnikel_ziegler_threshold_large`, `dec_coeff_dpun`, `dec_coeff_karatsuba_square_threshold`, `dec_coeff_karatsuba_threshold`, `dec_coeff_newton_enabled`, `dec_coeff_newton_threshold`, `dec_coeff_ntt_mul_threshold`, `dec_coeff_ntt_mul_threshold_16k`, `dec_coeff_ntt_mul_threshold_32k`, `dec_coeff_ntt_mul_threshold_64k`, `dec_coeff_ntt_mul_threshold_large`, `dec_coeff_ntt_square_threshold`, `dec_coeff_ntt_square_threshold_16k`, `dec_coeff_ntt_square_threshold_32k`, `dec_coeff_ntt_square_threshold_64k`, `dec_coeff_ntt_square_threshold_8k`, `dec_coeff_ntt_square_threshold_large`, `dec_coeff_ntt_square_toom3_threshold`, `dec_coeff_ntt_square_toom3_threshold_16k`, `dec_coeff_ntt_square_toom3_threshold_32k`, `dec_coeff_ntt_square_toom3_threshold_64k`, `dec_coeff_ntt_square_toom3_threshold_8k`, `dec_coeff_ntt_square_toom3_threshold_large`, `dec_coeff_small_limit`, `dec_coeff_small_powers10`, `dec_coeff_toom3_threshold`, chosen per target in `coeff_thresholds_<target>.mbt` where they differ |

Preconditions are checked with `abort` (a negative shift, a zero divisor, a
subtraction that would go below zero, a unit divisor outside $[1, 10^9)$): they
are programmer errors of the caller, never conditions of an operation.

## Complete public interface

This snapshot is the generated `pkg.generated.mbti` of the package. It is the authority when prose and interface disagree.

<!-- generated-api-start -->
```mbti
// Generated file, DON'T EDIT IT
package "Luna-Flow/floating/internal/decimal_kernel"

import {
  "moonbitlang/core/bigint",
  "moonbitlang/core/debug",
}

// Values
pub fn coefficient_rotate_digits_repr(DecCoeff, Int32, Int32) -> DecCoeff

pub fn coefficient_shift_digits_repr(DecCoeff, Int32, Int32) -> DecCoeff

pub fn compare_finite_magnitude_repr(DecCoeff, Int32, DecCoeff, Int32) -> Int32

pub fn dec_coeff_addend_rounding_step(Bool, Bool, Bool, Bool, Int32, DecCoeffRounding) -> Int32

pub let dec_coeff_base : Int32

pub fn dec_coeff_binary_quotient(UInt64, UInt64, Int32) -> UInt64

pub let dec_coeff_burnikel_ziegler_threshold : Int32

pub let dec_coeff_burnikel_ziegler_threshold_16k : Int32

pub let dec_coeff_burnikel_ziegler_threshold_8k : Int32

pub let dec_coeff_burnikel_ziegler_threshold_large : Int32

pub fn dec_coeff_compare_half_power10(DecCoeff) -> Int32

pub fn dec_coeff_compare_repr(DecCoeff, DecCoeff) -> Int32

pub fn dec_coeff_compare_scaled_repr(DecCoeff, DecCoeff, Int32) -> Int32

pub fn dec_coeff_copy_limbs(DecCoeff) -> Array[UInt32]

pub fn dec_coeff_count_factor_unit_repr(DecCoeff, Int32) -> (DecCoeff, Int32)

pub fn dec_coeff_discards_nonzero(DecCoeff, Int32) -> Bool

pub fn dec_coeff_div_rem_burnikel_ziegler(DecCoeff, DecCoeff) -> (DecCoeff, DecCoeff)

pub fn dec_coeff_div_rem_by_unit_repr(DecCoeff, Int32) -> (DecCoeff, Int32)

pub fn dec_coeff_div_rem_knuth_repr(DecCoeff, DecCoeff) -> (DecCoeff, DecCoeff)

pub fn dec_coeff_div_rem_newton_try(DecCoeff, DecCoeff) -> (DecCoeff, DecCoeff)?

pub fn dec_coeff_div_rem_repr(DecCoeff, DecCoeff) -> (DecCoeff, DecCoeff)

pub fn dec_coeff_div_scaled_inexact(DecCoeff, Int32, DecCoeff) -> DecCoeff

pub let dec_coeff_dpun : Int32

pub fn dec_coeff_exact_nth_root_repr(DecCoeff, Int32) -> DecCoeff?

pub fn dec_coeff_exact_power_if_fits_repr(DecCoeff, Int32, Int32) -> DecCoeff?

pub fn dec_coeff_exact_power_repr(DecCoeff, Int32) -> DecCoeff

pub fn dec_coeff_exp_compact(DecCoeff, Int32, Bool, Int32, DecCoeffRounding, Int32, Int32) -> (DecCoeff, Int32)?

pub fn dec_coeff_floor_nth_root_repr(DecCoeff, Int32) -> DecCoeff

pub fn dec_coeff_from_bigint_repr(@bigint.BigInt) -> DecCoeff

pub fn dec_coeff_from_decimal_digits_repr(String) -> DecCoeff?

pub fn dec_coeff_from_int(Int32) -> DecCoeff

pub fn dec_coeff_from_int_magnitude(Int32) -> DecCoeff

pub fn dec_coeff_from_nonnegative_int(Int32) -> DecCoeff

pub fn dec_coeff_from_unit_accumulator(Array[UInt32], Int32) -> DecCoeff

pub fn dec_coeff_gcd_repr(DecCoeff, DecCoeff) -> DecCoeff

pub fn dec_coeff_huge_shift_rounded_unit(DecCoeff, Bool, DecCoeffRounding) -> DecCoeff

pub fn dec_coeff_integer_sqrt_rem_repr(DecCoeff) -> (DecCoeff, DecCoeff)

pub fn dec_coeff_is_odd(DecCoeff) -> Bool

pub let dec_coeff_karatsuba_square_threshold : Int32

pub let dec_coeff_karatsuba_threshold : Int32

pub fn dec_coeff_limb_at(DecCoeff, Int32) -> UInt32

pub fn dec_coeff_magnitude_add_repr(DecCoeff, DecCoeff) -> DecCoeff

pub fn dec_coeff_magnitude_add_unit(DecCoeff, Int32) -> DecCoeff

pub fn dec_coeff_magnitude_sub_repr(DecCoeff, DecCoeff) -> DecCoeff

pub fn dec_coeff_magnitude_sub_unit(DecCoeff, Int32) -> DecCoeff

pub fn dec_coeff_matches_unit_repr(DecCoeff, Int32) -> Bool

pub fn dec_coeff_may_be_square(DecCoeff) -> Bool

pub fn dec_coeff_mod_repr(DecCoeff, DecCoeff) -> DecCoeff

pub fn dec_coeff_mod_unit(DecCoeff, Int32) -> Int32

pub fn dec_coeff_multiply_by_unit_repr(DecCoeff, Int32) -> DecCoeff

pub fn dec_coeff_multiply_repr(DecCoeff, DecCoeff) -> DecCoeff

pub let dec_coeff_newton_enabled : Bool

pub let dec_coeff_newton_threshold : Int32

pub let dec_coeff_ntt_mul_threshold : Int32

pub let dec_coeff_ntt_mul_threshold_16k : Int32

pub let dec_coeff_ntt_mul_threshold_32k : Int32

pub let dec_coeff_ntt_mul_threshold_64k : Int32

pub let dec_coeff_ntt_mul_threshold_large : Int32

pub let dec_coeff_ntt_square_threshold : Int32

pub let dec_coeff_ntt_square_threshold_16k : Int32

pub let dec_coeff_ntt_square_threshold_32k : Int32

pub let dec_coeff_ntt_square_threshold_64k : Int32

pub let dec_coeff_ntt_square_threshold_8k : Int32

pub let dec_coeff_ntt_square_threshold_large : Int32

pub let dec_coeff_ntt_square_toom3_threshold : Int32

pub let dec_coeff_ntt_square_toom3_threshold_16k : Int32

pub let dec_coeff_ntt_square_toom3_threshold_32k : Int32

pub let dec_coeff_ntt_square_toom3_threshold_64k : Int32

pub let dec_coeff_ntt_square_toom3_threshold_8k : Int32

pub let dec_coeff_ntt_square_toom3_threshold_large : Int32

pub fn dec_coeff_pow_unit_repr(Int32, Int32) -> DecCoeff

pub fn dec_coeff_power10_repr(Int32) -> DecCoeff

pub fn dec_coeff_product_nearest(UInt64, UInt64, Int32) -> DecCoeffNearestProduct

pub fn dec_coeff_product_rounded(DecCoeff, DecCoeff, Int32, Bool, DecCoeffRounding) -> DecCoeffRounded

pub fn dec_coeff_quotient_rounded(DecCoeff, Int32, DecCoeff, Int32, Bool, DecCoeffRounding) -> DecCoeffRounded

pub fn dec_coeff_round_div(DecCoeff, DecCoeff, Bool, DecCoeffRounding) -> DecCoeff

pub fn dec_coeff_round_div_bigint(@bigint.BigInt, @bigint.BigInt, Bool, DecCoeffRounding) -> @bigint.BigInt

pub fn dec_coeff_round_div_expansion(DecCoeff, DecCoeff, Bool, DecCoeffRounding) -> (DecCoeff, Bool)

pub fn dec_coeff_round_div_pow10(DecCoeff, Int32, Bool, DecCoeffRounding) -> (DecCoeff, Bool)

pub fn dec_coeff_round_div_pow10_owned(Array[UInt32], Int32, Int32, Bool, DecCoeffRounding) -> (DecCoeff, Bool)

pub fn dec_coeff_round_pow10_coeff(DecCoeff, Int32, Bool, DecCoeffRounding) -> DecCoeff

pub fn dec_coeff_round_to_digits(DecCoeff, Int32, Int32, Bool, DecCoeffRounding) -> (DecCoeff, Int32, Bool, Bool)

pub fn dec_coeff_shift_power10_mod_repr(DecCoeff, Int32, DecCoeff) -> DecCoeff

pub fn dec_coeff_shift_power10_mod_wide_repr(DecCoeff, Int64, DecCoeff) -> DecCoeff

pub fn dec_coeff_shift_power10_repr(DecCoeff, Int32) -> DecCoeff

pub fn dec_coeff_should_increment(DecCoeff, DecCoeff, DecCoeff, Bool, DecCoeffRounding) -> Bool

pub fn dec_coeff_signed_add_repr(Bool, DecCoeff, Bool, DecCoeff) -> (Bool, DecCoeff)

pub fn dec_coeff_signed_compare_int_repr(Bool, DecCoeff, Int32) -> Int32

pub fn dec_coeff_signed_step_unit_repr(Bool, DecCoeff, Bool) -> (Bool, DecCoeff)

pub fn dec_coeff_slice(DecCoeff, Int32, Int32) -> DecCoeff

pub fn dec_coeff_small_digits(UInt64) -> Int32

pub let dec_coeff_small_limit : UInt64

pub let dec_coeff_small_powers10 : Array[UInt64]

pub fn dec_coeff_small_value(DecCoeff) -> UInt64?

pub fn dec_coeff_sqrt_rounding(DecCoeff) -> (DecCoeff, DecSqrtRemainder)

pub fn dec_coeff_sqrt_should_increment(DecCoeff, Int32, Bool, DecCoeffRounding) -> Bool

pub fn dec_coeff_square_repr(DecCoeff) -> DecCoeff

pub fn dec_coeff_sum_rounded(DecCoeff, Bool, DecCoeff, Bool, Int32, Int32, DecCoeffRounding) -> DecCoeffSum

pub fn dec_coeff_to_bigint_repr(DecCoeff) -> @bigint.BigInt

pub fn dec_coeff_to_bounded_int(DecCoeff, Int32) -> Int32?

pub let dec_coeff_toom3_threshold : Int32

pub fn dec_coeff_unit_add_sub(ArrayView[UInt32], Int32, ArrayView[UInt32], Int32, Int32, Array[UInt32], Int32) -> Int32

pub fn dec_coeff_unit_len(DecCoeff) -> Int32

pub fn dec_coeff_zero() -> DecCoeff

pub fn decimal_floor_div_scaled_repr(Bool, DecCoeff, DecCoeff) -> Int32

pub fn decimal_ln_atanh_scaled_coeff(DecCoeff, DecCoeff, Int32) -> SignedDecCoeff

pub fn decimal_round_scaled_coeff(SignedDecCoeff, Int32) -> SignedDecCoeff

pub fn decimal_small_pow10(Int32) -> Int32

pub fn exact_divide_by_power_of_ten_repr(DecCoeff, Int32) -> DecCoeff?

pub fn has_finite_decimal_expansion_repr(DecCoeff, DecCoeff) -> Bool

pub fn is_power_of_ten_coeff(DecCoeff) -> Bool

pub fn logical_binary_digits_repr(DecCoeff, DecCoeff, Int32, (Bool, Bool) -> Bool) -> DecCoeff

pub fn logical_coeff_digits_lsd(DecCoeff, Int32) -> Array[Int32]

pub fn logical_coeff_from_digits_lsd(Array[Int32]) -> DecCoeff

pub fn remove_factor10_repr(DecCoeff, Int32) -> (DecCoeff, Int32)

pub fn signed_dec_coeff(Bool, DecCoeff) -> SignedDecCoeff

pub fn signed_dec_coeff_from_int_product(Int32, DecCoeff) -> SignedDecCoeff

pub fn trim_trailing_decimal_zeros_repr(DecCoeff, Int32, max_drop? : Int32) -> (DecCoeff, Int32, Int32)

// Errors

// Types and methods
pub(all) enum DecCoeff {
  Small(UInt64)
  Pair(UInt64, UInt64)
  Limbs(FixedArray[UInt32], Int32)
}
pub fn DecCoeff::digits10(Self) -> Int32
pub fn DecCoeff::exceeds_width(Self, Int32) -> Bool
pub fn DecCoeff::is_zero(Self) -> Bool
pub fn DecCoeff::to_bigint(Self) -> @bigint.BigInt
pub fn DecCoeff::to_string(Self) -> String
pub impl @debug.Debug for DecCoeff

pub struct DecCoeffNearestProduct {
  coefficient : UInt64
  digits : Int32
  inexact : Bool
}

pub struct DecCoeffRounded {
  magnitude : DecCoeff
  digits : Int32
  inexact : Bool
}

#derive(Eq)
pub(all) enum DecCoeffRounding {
  HalfEven
  HalfUp
  HalfDown
  Down
  Ceiling
  Floor
  Up
  ZeroFiveUp
}

pub struct DecCoeffSum {
  magnitude : DecCoeff
  negative : Bool
  digits : Int32
  inexact : Bool
}

#derive(Eq, @debug.Debug)
pub(all) enum DecSqrtRemainder {
  Zero
  UpToRoot
  AboveRoot
}

pub struct SignedDecCoeff {
  negative : Bool
  magnitude : DecCoeff
}
pub fn SignedDecCoeff::add(Self, Self) -> Self
pub fn SignedDecCoeff::neg(Self) -> Self
pub fn SignedDecCoeff::sub(Self, Self) -> Self

// Type aliases

// Traits
```
<!-- generated-api-end -->
