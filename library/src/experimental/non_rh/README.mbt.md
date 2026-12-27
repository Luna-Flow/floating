# experimental/non_rh

Import `Luna-Flow/floating/experimental/non_rh` explicitly for the experimental
Chebyshev bounds. `chebyshev_theta(n)` encloses the logarithm of the product
of the primes up to `n`. `chebyshev_psi(n)` encloses the logarithm of the
least common multiple of the integers from one to `n`. Both use natural logs
and return `Result[Interval, ArithmeticError]`.

Below 599 for theta and 74 for psi the package forms the integer product
exactly and encloses its logarithm. It then uses certified dyadic bounds
through 1422 and 129 respectively, square root bounds through `10^19` and
integer bounds above that. All apply without assuming RH. Precision controls
endpoint rounding. Increasing it cannot remove uncertainty from an estimate.
The experiment may tighten the endpoints between versions.

The stable packages do not import this package. Its API may change.
