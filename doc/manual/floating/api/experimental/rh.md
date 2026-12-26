# experimental/rh API

## Scope and assumption

Import `Luna-Flow/floating/experimental/rh` as `@rh` to opt in. The API is experimental.
Finite-range theorems cover every supported argument without assuming the Riemann hypothesis.
The stable arithmetic packages have no dependency on this package.

| Function | Quantity enclosed | First integer using analytic bounds |
| --- | --- | ---: |
| `chebyshev_theta(n)` | $\theta(n)=\sum_{p\le n}\log p$ over primes $p$ | 599 |
| `chebyshev_psi(n)` | $\psi(n)=\sum_{p^k\le n,\ k\ge 1}\log p$ over prime powers | 74 |

Both accept the full `UInt64` range. The logarithm is natural. For zero and one the
empty sum gives the singleton zero. Below each cutoff the implementation constructs
the exact integer product before enclosing its logarithm.

## Precision and errors

The optional `precision` is the binary precision of both endpoints, 53 by default.
Valid values run from 1 through `@binary.binary_precision_max`. Invalid precision or
failure to certify an elementary operation returns `Err`. A successful call returns
a closed `@interval.Interval` with outward-rounded endpoints. Increasing precision
can reduce rounding error. The width still includes any analytic uncertainty.

See the [example](../../tutorial/experimental/rh.md) and the
[bound and its derivation](../../design/experimental/rh.md).

## Complete public interface

This snapshot is the generated `pkg.generated.mbti` of the package. It is the authority when prose and interface disagree.

<!-- generated-api-start -->
```mbti
// Generated file, DON'T EDIT IT
package "Luna-Flow/floating/experimental/rh"

import {
  "Luna-Flow/arithmetic",
  "Luna-Flow/floating/interval",
}

// Values
pub fn chebyshev_psi(UInt64, precision? : Int32) -> Result[@interval.Interval, @arithmetic.ArithmeticError]

pub fn chebyshev_theta(UInt64, precision? : Int32) -> Result[@interval.Interval, @arithmetic.ArithmeticError]

// Errors

// Types and methods

// Type aliases

// Traits
```
<!-- generated-api-end -->
