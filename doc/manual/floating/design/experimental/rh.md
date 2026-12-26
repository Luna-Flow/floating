# experimental/rh design

## Analytic bound

The experimental package uses [Schoenfeld (1976), Theorem 10, equations (6.2) and (6.3)](https://doi.org/10.2307/2005976).
Under RH, the absolute difference between $x$ and the corresponding Chebyshev
function is strictly below $E(x)=\sqrt{x}\log^2(x)/(8\pi)$ for $\psi$ at
$x\ge 73.2$ and for $\theta$ at $x\ge 599$. Testing the integer argument before
any floating-point conversion gives thresholds of 74 and 599 respectively.
The closed interval $[x-E(x),x+E(x)]$ therefore encloses the value.

## Small integers

Below the cutoff, a sieve of at most 599 entries finds the primes. For $\theta$
each contributes one factor. For $\psi$ the factor is its largest power at most
$n$, so the product is $\operatorname{lcm}(1,\ldots,n)$. Exact coefficient
multiplication avoids overflow. The product is enclosed before applying the
monotone natural logarithm. The empty product is one.

## Directed rounding

The working precision is at least 64 bits and normally includes eight guard
bits above the requested precision, capped at the binary precision limit.
Every `UInt64` center is exact. The interval for $\pi$ comes from the certified
inverse cosine of $-1$. The denominator stays positive, so outward interval
arithmetic provides an upper bound on $E(x)$. Subtracting that upper bound
downward and adding it upward preserves inclusion at the requested precision.
The analytic branch has no loop over integers up to $n$.

## Verification

Independent tests use trial division, integer least common multiples and
high-precision decimal evaluations with Machin's formula for $\pi$. They
exercise both sides of each cutoff, a center above $2^{53}$ and the largest
`UInt64`. Numerical tests check the implementation of the bound. The mathematical
assumption is explicit in the [API](../../api/experimental/rh.md).
