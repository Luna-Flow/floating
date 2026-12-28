# experimental/assume_rh

Import `Luna-Flow/floating/experimental/assume_rh` for Chebyshev enclosures
using the Riemann hypothesis or an experimental binary division kernel.
The stable packages do not import this package.

## Mixed-precision division

`div_ctx(x, y, context)` returns the same value and flags as
`x.div_ctx(y, context)`. On word-based targets it can use the leading
64 bits of two coefficients wider than 128 bits to round the quotient
to 1–53 bits. It falls back to ordinary division near rounding
boundaries and for other inputs. The proof uses integer inequalities
and is independent of RH.

## Chebyshev enclosures

- `chebyshev_theta(n)` encloses the natural logarithm of the product of
  primes at most `n`.
- `chebyshev_psi(n)` encloses the natural logarithm of lcm(1, ..., `n`).

The two functions accept a `UInt64`. Use `chebyshev_theta_coeff` and
`chebyshev_psi_coeff` for a nonnegative integer stored as a `binary.BinCoeff`.
The four functions return `Result[Interval, ArithmeticError]`. Their optional
`precision` sets the endpoint precision in bits and defaults to 53. The
analytic uncertainty remains even at high precision. Invalid precisions,
inputs wider than `binary_value_e_max + 1` bits and failures to certify a
small logarithm return `Err`. At the exponent limit the upper bound can
round to positive infinity.

Through `10^19` these functions use the finite bounds from
`Luna-Flow/floating/experimental/non_rh`. Above that point they enclose
both sums with the same bound from
[Lee and Nosal, Theorem 1.2](https://arxiv.org/pdf/2312.05628#page=2).
For inputs wider than 64 bits the radius uses only the bit length and
at most 62 leading bits. The center retains up to `precision + 64` bits,
with outward rounding to account for discarded bits.

This API is experimental. Endpoints may tighten between releases.
