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

## Mixed-precision division

`div_ctx` and the wide Chebyshev bounds in `assume_rh` share the 64-bit
window reader in `internal/binary_kernel`. On word-based targets it
reads at most two adjacent words without
allocating a shifted coefficient. Division uses the following integer
argument independently of RH.

Write the positive coefficients as $(a+u)2^{m-64}$ and $(b+v)2^{n-64}$,
where $m,n$ are their bit lengths, $2^{63}\le a,b<2^{64}$ and
$0\le u,v<1$. Set $M=2^{63}$, $X=M(a+u)/(b+v)$, $y=Ma/b$ and
$q=\lfloor y\rfloor$. Since $X-y<M/b\le1$ and $y-X<Ma/b^2<2$,
the exact scaled quotient satisfies $q-2<X<q+2$.

For target precision $p\le53$, set $h=\lfloor\log_2 q\rfloor$,
which is 62 or 63, and $g=2^{h-p}$. Within $[2^h,2^{h+1}]$ the
representable values and midpoints alternate at multiples of $g$,
including both powers of two. If $2\le q\bmod g\le g-2$, then $X$
and $q$ are strictly between the same two multiples. Neither can be
exact or a tie.

For input coefficient exponents $e_L,e_R$, let $E=e_L-e_R+m-n$.
The exact magnitude is $X2^{E-63}$, with leading exponent $E-1$ or $E$.
The kernel requires $e_{\min}<E<e_{\max}$ so both are normal and a
rounding carry fits. Starting from $\lfloor q/(2g)\rfloor$, both
nearest modes increment the magnitude if the bit of weight $g$ is set.
Directed modes increment only when rounding away from zero for the
given sign. The result uses the scale $2g\cdot2^{E-63}$ and only
the inexact flag. If a check fails, ordinary division receives the
original operands.
