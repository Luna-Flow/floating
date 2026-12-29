# experimental/assume_rh API

## Purpose

Enclose Chebyshev sums for `UInt64` and `BinCoeff` inputs.
The Chebyshev functions use the Riemann hypothesis (RH) above $10^{19}$
and the [`non_rh` bounds](non_rh.md) through $10^{19}$ inclusive.

## Importing

To migrate from `Luna-Flow/floating/experimental/rh`, choose this import
for the RH estimate and replace `@rh` with `@assume_rh`. Use `binary` to
construct a `BinCoeff`. The stable arithmetic packages do not import either
experimental package.

```moonbit nocheck
import {
  "Luna-Flow/floating/binary",
  "Luna-Flow/floating/experimental/assume_rh",
}
```

## `chebyshev_theta` and `chebyshev_psi`

Both accept any `UInt64`. The first encloses the natural logarithm of the
product of primes up to $n$. The second encloses the natural logarithm of
$\operatorname{lcm}(1,\ldots,n)$. Both include $n$ and give the singleton
zero for $n<2$. Above $10^{19}$ the two sums share one error bound around
$n$. The exact sums can differ even when the intervals agree.

## `chebyshev_theta_coeff` and `chebyshev_psi_coeff`

These functions accept an exact `@binary.BinCoeff` of at most
`@binary.binary_value_e_max + 1` bits ($2^{30}$). Inputs that fit in
`UInt64` give the same result as the corresponding function above.

```moonbit
///|
test "one bit beyond UInt64" {
  let n = @binary.BinCoeff::parse("18446744073709551616").unwrap()
  let bounds = @assume_rh.chebyshev_psi_coeff(n, precision=80).unwrap()
  assert_eq(bounds.precision(), 80)
  assert_true(@assume_rh.chebyshev_theta_coeff(n, precision=0) is Err(_))
}
```

## Precision and errors

All four Chebyshev functions accept `precision` from 1 to
`@binary.binary_precision_max` ($2^{28}$), defaulting to 53 bits. The lower
endpoint rounds down and the upper endpoint rounds up. At the exponent
limit the upper endpoint can round to positive infinity. Excess input
width, invalid precision or failure to certify a small logarithm returns
`Err`.

Increasing precision can reduce rounding error. The analytic estimate
still contributes to the width. Endpoint values may change as the
experiment evolves. See the [tutorial](../../tutorial/experimental/assume_rh.md)
and the [error analysis](../../design/experimental/assume_rh.md).

## Complete public interface

<!-- generated-api-start -->
```mbti
// Generated file, DON'T EDIT IT
package "Luna-Flow/floating/experimental/assume_rh"

import {
  "Luna-Flow/arithmetic",
  "Luna-Flow/floating/binary",
  "Luna-Flow/floating/interval",
}

// Values
pub fn chebyshev_psi(UInt64, precision? : Int32) -> Result[@interval.Interval, @arithmetic.ArithmeticError]

pub fn chebyshev_psi_coeff(@binary.BinCoeff, precision? : Int32) -> Result[@interval.Interval, @arithmetic.ArithmeticError]

pub fn chebyshev_theta(UInt64, precision? : Int32) -> Result[@interval.Interval, @arithmetic.ArithmeticError]

pub fn chebyshev_theta_coeff(@binary.BinCoeff, precision? : Int32) -> Result[@interval.Interval, @arithmetic.ArithmeticError]

// Errors

// Types and methods

// Type aliases

// Traits
```
<!-- generated-api-end -->
