# internal/binary_kernel API

## Purpose

`internal/binary_kernel` holds the integer arithmetic on the coefficients of
`Binary`: a non-negative arbitrary-precision integer `Coeff`, its comparison,
addition, subtraction, shifts and bit operations, the multiplication
algorithms (schoolbook, Karatsuba, Toom-3 and the two-prime NTT), division
(Knuth's algorithm D and Burnikel-Ziegler), the integer square root, the GCD,
and the conversions to and from bytes and text in any radix, with the per-target
thresholds that choose between the algorithms. The exact integer operations also serve as fallbacks for short products,
quotients and root estimates. The compact native kernels accept a direction
for rounding a magnitude. They return a certified shift or decline the
operation. The caller in `binary` handles signs, contexts and flags.
`internal/binary_kernel` also declares the internal enum `BinRepr`, the representation of `Binary` (one file per target: `repr_nonjs.mbt` and `repr_js.mbt`); see the design page of `binary`, section "Representation of a value".
It is an internal package: code outside `Luna-Flow/floating` cannot import it.
The public coefficient type `BinCoeff` of `binary` is a newtype over `Coeff`
whose methods (construction, conversion, comparison and queries) forward to
this package; the arithmetic exists only here. The name `Coeff` appears in the
interface of `BinCoeff`, but a user outside the module cannot import this
package and so cannot call or compare anything on it. See the [tutorial](../../tutorial/internal/binary_kernel.md) and the
[design page](../../design/internal/binary_kernel.md).

## Importing

Inside the module, add the package to `moon.pkg`:

```moonbit nocheck
import {
  "Luna-Flow/floating/internal/binary_kernel" @binary_kernel,
}
```

and bring the names a package uses into scope once, for example in a file of
its own:

```moonbit nocheck
///|
using @binary_kernel { type Coeff, bin_coeff_word }
```

The manual's example checker has no alias for internal subpackages, so the
examples are marked `nocheck`.

## The coefficient type

### `Coeff`

A nonnegative integer. Native, LLVM, Wasm and Wasm-GC store little-endian
64-bit words and a count `used`. Only the first `used` words contribute to
the value. JavaScript uses a host `bigint`. Operations preserve their inputs.

`Coeff::bit_length_within(limit)` returns the bit count when it is at most `limit`, including zero for the zero coefficient. Wider inputs return `None`. The limb implementation computes the count in 64 bits before narrowing it. JavaScript checks the shifted integer before counting hexadecimal digits.

`bin_coeff_window(value, shift)` reads 64 bits starting at a nonnegative
bit offset from the low end. It fills bits above the coefficient with
zeros. The offset need not be a multiple of 64.

### `bin_coeff_from_words`

On non-JS targets, `bin_coeff_from_words(words, maximum_len)` trims high
zeros from the first `maximum_len` words, with `0 <= maximum_len <= words.length()`.
An empty prefix gives zero. Only results wider than two words retain the array.
`bin_coeff_view(words, used)` shares the array without trimming. It requires
`1 <= used <= words.length()` and a nonzero top word except for zero stored in
one word. Keep the array unchanged while either result refers to it.

## Function families

| Family | Functions |
| --- | --- |
| build and convert | `Coeff::zero`, `Coeff::one`, `Coeff::from_uint64`, `Coeff::from_bytes_be`, `Coeff::parse`, `bin_coeff_from_words`, `bin_coeff_view`, `bin_coeff_inline`, `Coeff::to_uint64`, `Coeff::to_bytes_be`, `Coeff::to_radix_string`, `Coeff::to_string` |
| shape | `Coeff::is_zero`, `Coeff::is_odd`, `Coeff::bit_length`, `Coeff::bit_length_within`, `Coeff::ctz`, `Coeff::test_bit`, `bin_coeff_word`, `bin_coeff_window` |
| compare | `Coeff::compare`, `Coeff::equal`, `Coeff::not_equal`, `Coeff::op_lt`, `Coeff::op_le`, `Coeff::op_gt`, `Coeff::op_ge` |
| add, subtract, shift | `Coeff::add`, `Coeff::sub_checked`, `Coeff::shift_left`, `Coeff::shift_right`, `Coeff::shl`, `Coeff::shr`, `bin_coeff_add_normalized_odd`, `bin_coeff_sub_normalized_odd` |
| bit operations | `Coeff::bit_and`, `Coeff::bit_or`, `Coeff::bit_xor` |
| multiply and divide | `bin_compact_product`, `bin_compact_product_max`, `bin_compact_quotient`, `bin_compact_quotient_bounds`, `bin_compact_quotient_max`, `Coeff::mul`, `bin_coeff_mul_short_ok`, `bin_coeff_mul_short`, `bin_words_mul`, `bin_words_mul_short`, `bin_coeff_short_product_limbs`, `Coeff::square`, `Coeff::div_rem_checked`, `bin_coeff_short_div_rem`, `bin_coeff_div_scaled_ok`, `bin_coeff_div_scaled_quotient`, `bin_coeff_div_short_ok`, `bin_coeff_div_short_quotient`, `bin_words_div_scaled_quotient`, `bin_words_div_short_quotient`, `bin_decline_words`, `bin_coeff_short_division_guard_bits` |
| number theory and roots | `Coeff::gcd`, `Coeff::pow_nat`, `bin_coeff_sqrt_rem_kernel`, `bin_coeff_sqrt_rem_scaled`, `bin_coeff_sqrt_adjacent`, `bin_coeff_sqrt_scaled_rounded`, `bin_words_sqrt_scaled_rounded` |
| limb rows (C on native, portable elsewhere) | `bin_limbs_mul_1`, `bin_limbs_addmul_1`, `bin_limbs_submul_1`, `bin_limbs_product`, `bin_limbs_window_combine`, `bin_limbs_window_sum` |
| machine words | `binary_fast_bits`, `binary_fast_mul_high`, `binary_fast_div_wide`, `binary_fast_shl_high`, `binary_fast_shl_low` |

The per-target thresholds (`bin_coeff_*_min_words`, `*_words`, `*_cutoff`) are
private: they live in `coeff_thresholds_<target>.mbt` and are selected by
`moon.pkg`. Preconditions are checked with `abort` (a negative shift count, a
radix of `to_radix_string` outside `2..=36`): they are programmer errors of the
caller, never conditions of an operation. `Coeff::div_rem_checked` returns an
`Err` for a zero divisor, and `Coeff::parse` for a radix outside `2..=36`.

## Complete public interface

This snapshot is the generated `pkg.generated.mbti` of the package. It is the authority when prose and interface disagree.

<!-- generated-api-start -->
```mbti
// Generated file, DON'T EDIT IT
package "Luna-Flow/floating/internal/binary_kernel"

import {
  "moonbitlang/core/debug",
}

// Values
pub fn bin_coeff_add_normalized_odd(Coeff, Coeff) -> (Coeff, Int32)

pub fn bin_coeff_div_scaled_ok(Coeff, Int32, Coeff) -> Bool

pub fn bin_coeff_div_scaled_quotient(Coeff, Int32, Coeff) -> Coeff

pub fn bin_coeff_div_short_ok(Coeff, Int32, Coeff) -> Bool

pub fn bin_coeff_div_short_quotient(Coeff, Int32, Coeff, Int32) -> Coeff

pub fn bin_coeff_from_words(FixedArray[UInt64], Int32) -> Coeff

pub fn bin_coeff_inline(UInt64, UInt64) -> Coeff

pub fn bin_coeff_mul_short(Coeff, Coeff, Int32) -> Coeff

pub fn bin_coeff_mul_short_ok(Coeff, Coeff, Int32) -> Bool

pub fn bin_coeff_short_div_rem(Coeff, Coeff) -> (Coeff, Coeff)

pub let bin_coeff_short_division_guard_bits : Int32

pub fn bin_coeff_short_product_limbs(Int32) -> Int32

pub fn bin_coeff_sqrt_adjacent(Coeff, Int32) -> (Coeff, Coeff)?

pub fn bin_coeff_sqrt_rem_kernel(Coeff) -> (Coeff, Coeff)

pub fn bin_coeff_sqrt_rem_scaled(Coeff, Int32) -> (Coeff, Coeff)

pub fn bin_coeff_sqrt_scaled_rounded(Coeff, Int32, Int32) -> Coeff

pub fn bin_coeff_sub_normalized_odd(Coeff, Coeff) -> (Coeff, Int32)

pub fn bin_coeff_view(FixedArray[UInt64], Int32) -> Coeff

pub fn bin_coeff_window(Coeff, Int32) -> UInt64

pub fn bin_coeff_word(Coeff, Int32) -> UInt64

pub fn bin_coeff_words_div_small(FixedArray[UInt64], FixedArray[UInt64], Int32, UInt64) -> UInt64

pub fn bin_compact_product(FixedArray[UInt64], FixedArray[UInt64], FixedArray[UInt64], Int32, Int32) -> Int32

pub let bin_compact_product_max : Int32

pub fn bin_compact_quotient(FixedArray[UInt64], FixedArray[UInt64], FixedArray[UInt64], Int32, Int32) -> Int32

pub fn bin_compact_quotient_bounds(FixedArray[UInt64], FixedArray[UInt64], Coeff, Coeff, Int32, Int32, Int32) -> Int32

pub let bin_compact_quotient_max : Int32

pub let bin_decline_words : FixedArray[UInt64]

pub fn bin_limbs_addmul_1(FixedArray[UInt64], Int32, FixedArray[UInt64], Int32, Int32, UInt64) -> UInt64

pub fn bin_limbs_mul_1(FixedArray[UInt64], Int32, FixedArray[UInt64], Int32, Int32, UInt64) -> UInt64

pub fn bin_limbs_product(FixedArray[UInt64], Int32, FixedArray[UInt64], Int32, Int32, FixedArray[UInt64], Int32, Int32) -> Unit

pub fn bin_limbs_submul_1(FixedArray[UInt64], Int32, FixedArray[UInt64], Int32, Int32, UInt64) -> UInt64

pub fn bin_limbs_window_combine(FixedArray[UInt64], Int32, FixedArray[UInt64], Int32, Int32, Int32, FixedArray[UInt64], Int32, Int32, Int32, Bool, UInt64) -> UInt64

pub fn bin_limbs_window_sum(FixedArray[UInt64], FixedArray[UInt64], Int32, Int32, Int32, Bool) -> FixedArray[UInt64]

pub fn bin_words_div_scaled_quotient(Coeff, Int32, Coeff, deferred? : Int32) -> FixedArray[UInt64]

pub fn bin_words_div_short_quotient(Coeff, Int32, Coeff, Int32) -> FixedArray[UInt64]

pub fn bin_words_mul(Coeff, Coeff) -> FixedArray[UInt64]

pub fn bin_words_mul_short(Coeff, Coeff, Int32) -> FixedArray[UInt64]

pub fn bin_words_sqrt_scaled_rounded(Coeff, Int32, Int32) -> FixedArray[UInt64]

pub fn binary_fast_bits(UInt64) -> Int32

pub fn binary_fast_div_wide(UInt64, UInt64, UInt64) -> UInt64

pub fn binary_fast_mul_high(UInt64, UInt64) -> UInt64

pub fn binary_fast_shl_high(UInt64, Int32) -> UInt64

pub fn binary_fast_shl_low(UInt64, Int32) -> UInt64

// Errors

// Types and methods
#derive(Eq)
pub(all) enum BinRepr {
  Fin64(negative~ : Bool, precision~ : Int32, exponent2~ : Int32, word~ : UInt64)
  Fin128(negative~ : Bool, precision~ : Int32, exponent2~ : Int32, high~ : UInt64, low~ : UInt64)
  FinBig(negative~ : Bool, precision~ : Int32, exponent2~ : Int32, coefficient~ : Coeff)
  Inf(negative~ : Bool, precision~ : Int32)
  NaN(negative~ : Bool, precision~ : Int32, signaling~ : Bool, payload~ : Coeff)
}
pub impl @debug.Debug for BinRepr

#derive(@debug.Debug)
pub struct Coeff {
  words : FixedArray[UInt64]
  used : Int32
}
pub fn Coeff::add(Self, Self) -> Self
pub fn Coeff::add_shifted_left(Self, Int32, Self) -> Self
pub fn Coeff::bit_and(Self, Self) -> Self
pub fn Coeff::bit_length(Self) -> Int32
pub fn Coeff::bit_length_within(Self, Int32) -> Int32?
pub fn Coeff::bit_or(Self, Self) -> Self
pub fn Coeff::bit_xor(Self, Self) -> Self
pub fn Coeff::compare(Self, Self) -> Int32
pub fn Coeff::ctz(Self) -> Int32
pub fn Coeff::div_rem_checked(Self, Self) -> Result[(Self, Self), String]
pub fn Coeff::equal(Self, Self) -> Bool
pub fn Coeff::from_bytes_be(BytesView) -> Self
pub fn Coeff::from_uint64(UInt64) -> Self
pub fn Coeff::gcd(Self, Self) -> Self
pub fn Coeff::is_odd(Self) -> Bool
pub fn Coeff::is_zero(Self) -> Bool
pub fn Coeff::mul(Self, Self) -> Self
pub fn Coeff::not_equal(Self, Self) -> Bool
pub fn Coeff::one() -> Self
pub fn Coeff::op_ge(Self, Self) -> Bool
pub fn Coeff::op_gt(Self, Self) -> Bool
pub fn Coeff::op_le(Self, Self) -> Bool
pub fn Coeff::op_lt(Self, Self) -> Bool
pub fn Coeff::output(Self, &Logger) -> Unit
pub fn Coeff::parse(String, radix? : Int32) -> Result[Self, String]
pub fn Coeff::pow_nat(Self, UInt32) -> Self
pub fn Coeff::shift_left(Self, Int32) -> Self
pub fn Coeff::shift_right(Self, Int32) -> Self
pub fn Coeff::shl(Self, Int32) -> Self
pub fn Coeff::shr(Self, Int32) -> Self
pub fn Coeff::square(Self) -> Self
pub fn Coeff::sub_checked(Self, Self) -> Result[Self, String]
pub fn Coeff::test_bit(Self, Int32) -> Bool
pub fn Coeff::to_bytes_be(Self) -> Bytes
pub fn Coeff::to_radix_string(Self, Int32) -> String
pub fn Coeff::to_repr(Self) -> @debug.Repr
pub fn Coeff::to_string(Self) -> String
pub fn Coeff::to_uint64(Self) -> UInt64?
pub fn Coeff::zero() -> Self
pub impl Add for Coeff
pub impl Compare for Coeff
pub impl Eq for Coeff
pub impl Mul for Coeff
pub impl Shl for Coeff
pub impl Show for Coeff
pub impl Shr for Coeff

// Type aliases

// Traits
```
<!-- generated-api-end -->
