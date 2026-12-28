# experimental/non_rh API

## Purpose

Divide wide binary values at lower precision or enclose Chebyshev sums
for any `UInt64`. Both operations work independently of the Riemann
hypothesis (RH). The stable arithmetic packages do not import this package.

## Importing

Replace `Luna-Flow/floating/experimental/rh` in `moon.pkg` with the import
below and change `@rh` to `@non_rh` at call sites. The two Chebyshev
signatures are unchanged. For wider Chebyshev inputs see [`assume_rh`](assume_rh.md).
Import `binary` to construct the operands and context for division.

```moonbit nocheck
import {
  "Luna-Flow/floating/binary",
  "Luna-Flow/floating/experimental/non_rh",
}
```

## `div_ctx`

`@non_rh.div_ctx(left, right, context)` takes two `@binary.Binary`
operands and a `@binary.BinaryContext`. It returns the same
`(@binary.Binary, @binary.BinaryFlags)` as `left.div_ctx(right, context)`
in all five rounding modes. The division result is independent of RH.

On Native, LLVM, Wasm and Wasm-GC, the kernel can certify a result from
two leading words when both coefficients exceed 128 bits and the target
precision is at most 53 bits. Near a rounding boundary or an exponent
limit, for unsupported inputs and on JavaScript it uses ordinary
division. The stable division API never selects this kernel.

## `chebyshev_theta` and `chebyshev_psi`

Both functions enclose natural logarithms and include the upper limit
$n$. For $n=0$ or $n=1$ each sum is empty and returns the singleton zero.

| Function | Quantity enclosed | First input using an estimate |
| --- | --- | ---: |
| `chebyshev_theta(n)` | $\theta(n)=\sum_{q\le n}\log q$ over primes $q$ | 599 |
| `chebyshev_psi(n)` | $\psi(n)=\sum_{q^k\le n,\,k\ge1}\log q$ over prime powers | 74 |

Below each cutoff the function forms an exact integer product and encloses
its logarithm. The [design](../../design/experimental/non_rh.md) gives
the estimates from the cutoff onward.

```moonbit
///|
test "empty sums and precision errors" {
  assert_true(@non_rh.chebyshev_theta(0UL).unwrap().is_singleton())
  assert_true(@non_rh.chebyshev_psi(1UL).unwrap().is_singleton())
  assert_true(@non_rh.chebyshev_psi(74UL, precision=0) is Err(_))
}
```

## Precision and errors

`precision` sets the binary precision of both endpoints. It defaults to 53
and ranges from 1 through `@binary.binary_precision_max` ($2^{28}$).
Invalid precision or failure to certify a logarithm returns `Err`. On
success the closed interval rounds its lower endpoint down and its upper
endpoint up.

The dyadic bounds at 74 through 129 for $\psi$ and 599 through 1422 for
$\theta$ need at most 17 bits. Above $10^{19}$ the integer bounds need at
most 65 bits. Extra precision cannot remove the uncertainty of the bound.
Callers can rely on containment even if later versions refine the endpoints.
See the [tutorial](../../tutorial/experimental/non_rh.md) for a threshold test.

## Complete public interface

<!-- generated-api-start -->
```mbti
// Generated file, DON'T EDIT IT
package "Luna-Flow/floating/experimental/non_rh"

import {
  "Luna-Flow/arithmetic",
  "Luna-Flow/floating/binary",
  "Luna-Flow/floating/interval",
}

// Values
pub fn chebyshev_psi(UInt64, precision? : Int32) -> Result[@interval.Interval, @arithmetic.ArithmeticError]

pub fn chebyshev_theta(UInt64, precision? : Int32) -> Result[@interval.Interval, @arithmetic.ArithmeticError]

pub fn div_ctx(@binary.Binary, @binary.Binary, @binary.BinaryContext) -> (@binary.Binary, @binary.BinaryFlags)

// Errors

// Types and methods

// Type aliases

// Traits
```
<!-- generated-api-end -->
