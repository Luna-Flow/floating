# experimental/non_rh design

Enclose the inclusive Chebyshev sums for exact `UInt64` arguments. The
range determines the estimate independently of the requested precision
$p$. Every estimate here holds without invoking the Riemann hypothesis.
All logarithms are natural unless a base is shown.

## Small integers

Below 74 for $\psi$ or 599 for $\theta$, a sieve with at most 599 entries
finds the primes. Each prime contributes one factor for $\theta$ and its
largest power at most $n$ for $\psi$. The latter product equals
$\operatorname{lcm}(1,\ldots,n)$. The empty product is one.

Enclose the exact integer product at
$\max(64,\min(2^{28},p+8))$ bits. Enclose its monotone logarithm at that
precision and round outward to $p$ bits.

## Two short ranges

For the next 880 arguments, fixed dyadic bounds avoid evaluating
logarithms at run time.

| Function | Inclusive range | Lower endpoint | Upper endpoint |
| --- | --- | --- | --- |
| $\psi$ | 74 to 129 | $(15n-16)/16$ | $n+9/2$ |
| $\theta$ | 599 to 1422 | $(61n-736)/64$ | $n-20$ |

`python3 tools/chebyshev_bounds_test.py` checks every argument by enclosing
the logarithm of the least common multiple. It recovers $\theta(n)$ from
$\psi(n)$ by subtracting $\theta(\lfloor n^{1/k}\rfloor)$ for each
$2\le k\le\lfloor\log_2 n\rfloor$. These terms account for every higher
prime power once. Subtraction uses the opposite endpoint of each
previously computed interval.

For an integer $2^b m$ with $1\le m<2$, the test integrates $1/x$ on
128 equal panels for $\log 2$ and eight for $\log m$. Convexity gives
midpoint lower sums and trapezoidal upper sums. Each term rounds outward
in units of $10^{-8}$. The resulting intervals lie strictly inside the
tabulated bounds.

## Square roots through $10^{19}$

From 130 for $\psi$ and 1423 for $\theta$ through $10^{19}$ inclusive,
[Büthe, Theorem 2](https://arxiv.org/pdf/1511.02032#page=2) gives
$n\pm0.94\sqrt n$ for $\psi$ and $[n-1.95\sqrt n,n-0.05\sqrt n]$ for
$\theta$. Set $s=\max(8,p+16-\operatorname{bitlength}(n))$.
The integer square root and remainder of $n\,2^{2s}$ give both directed
roundings of $2^s\sqrt n$. Use ceilings for the root and rational product
when computing the $\psi$ radius or the lower $\theta$ correction. At the
upper $\theta$ endpoint, subtracting a smaller correction gives a larger
upper bound. Use floors for both operations there.

## Larger integers

[Johnston, Proposition 3.1](https://arxiv.org/pdf/2109.02249#page=3)
bounds the absolute error about $x$ by
$F_c(x)=\sqrt x\log x(\log x-c)/(8\pi)$ from 5000 to
$2.169\times10^{25}$. Use $c=3$ for $\psi$ and $c=2$ for $\theta$.
The paper gives half weight to jumps at integers. Letting nonintegral
$x$ decrease to $n$ gives the full sum at $n$ with a non-strict bound.
Every `UInt64` lies below the upper limit.

For $10^{19}<n<2^{64}$ use $n\pm r$ with
$r=\lfloor87n/2^{33}\rfloor+B$. The offset $B$ is 130000000000 for
$\psi$ and 135200000000 for $\theta$. Compute the quotient as the upper
64 bits of $n(87\times2^{31})$. Only $n+r$ may need 65 bits.

The second derivative satisfies
$8\pi x^{3/2}F_c''(x)=2-\log x(\log x-c)/4<0$ on this interval.
The tangent at $t=(4\times10^9)^2$ therefore dominates $F_c$.
For $L=\log t$, $a=L(L-c)$ and $d=4L-2c$, the tangent is
$((a+d)x+(a-d)t)/(16\pi\sqrt t)$. Both coefficients are positive
and increase with $L$ here. The rational test uses $L<44.22$ and
$\pi>3.141$, verified by the exponential series and Machin's identity.
At both $10^{19}$ and $2^{64}$ the resulting line lies below
$87x/2^{33}+B-1$. Both lines are affine, so the comparison holds
throughout, including the unit allowed for flooring.

## Boundaries

Round the exact dyadic endpoints down on the left and up on the right.
At fixed precision both maps preserve containment. Computing a full prime
product for large inputs would require a sieve growing with $n$. The
finite estimates avoid that cost but retain analytic uncertainty at every
precision. For wider inputs use [`assume_rh`](assume_rh.md).
