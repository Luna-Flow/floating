# experimental/rh

Import `Luna-Flow/floating/experimental/rh` explicitly for the experimental
Chebyshev bounds. `chebyshev_theta(n)` encloses the logarithm of the product
of the primes up to `n`. `chebyshev_psi(n)` encloses the logarithm of the
least common multiple of the integers from one to `n`. Both use natural logs
and return `Result[Interval, ArithmeticError]`.

The large-input bounds rely on the Riemann hypothesis and Schoenfeld's
Theorem 10. The first integer inputs for this route are 599 for theta and
74 for psi. Below those cutoffs the package forms the integer product
exactly and encloses its logarithm. Precision controls endpoint rounding.
Increasing it cannot remove uncertainty from the analytic bound.

The stable packages do not import this package. Its API may change.
