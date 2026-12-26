# experimental/rh

Import `Luna-Flow/floating/experimental/rh` explicitly for the experimental
Chebyshev bounds. `chebyshev_theta(n)` encloses the logarithm of the product
of the primes up to `n`. `chebyshev_psi(n)` encloses the logarithm of the
least common multiple of the integers from one to `n`. Both use natural logs
and return `Result[Interval, ArithmeticError]`.

The analytic bounds start at 599 for theta and 74 for psi. Below those
cutoffs the package forms the integer product exactly and encloses its
logarithm. At 1423 for theta and 130 for psi the implementation switches to
square root bounds with rational coefficients. All bounds apply on the
stated finite ranges without assuming RH. Precision controls endpoint
rounding. Increasing it cannot remove the analytic uncertainty.

The stable packages do not import this package. Its API may change.
