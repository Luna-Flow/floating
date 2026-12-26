# experimental/rh design

## Analytic bound

For $74\le n<130$ (psi) and $599\le n<1423$ (theta), use
[Schoenfeld's bound](https://doi.org/10.2307/2005976) with radius
$\sqrt n\log^2 n/(8\pi)$. [Johnston, Proposition 3.1](https://arxiv.org/pdf/2109.02249#page=3)
establishes it on these finite ranges. Above $10^{19}$ the same proposition gives
multipliers $\log n(\log n-c)/(8\pi)$ of $\sqrt n$ with $c=3,2$ respectively.
Since $\log n<44.37$ and $\pi>3.14$, use 74 for psi and 75 for theta.

## Small integers

Below the cutoff, a sieve of at most 599 entries finds the primes. For $\theta$
each contributes one factor. For $\psi$ the factor is its largest power at most
$n$, so the product is $\operatorname{lcm}(1,\ldots,n)$. Exact coefficient
multiplication avoids overflow. The product is enclosed before applying the
monotone natural logarithm. The empty product is one.

## Directed rounding

In the remaining ranges through $10^{19}$, [Büthe, Theorem 2](https://arxiv.org/pdf/1511.02032#page=2)
gives $n\pm0.94\sqrt n$ for psi and $[n-1.95\sqrt n,n-0.05\sqrt n]$ for theta.
The psi estimate improves on Schoenfeld's radius from 130. Scale by $2^s$,
where $s=\max(8,p+16-\operatorname{bitlength}(n))$. Take the integer square
root of $n\,2^{2s}$. Round the root and rational product up for a radius,
down for the amount subtracted at the upper theta endpoint. Rescale the exact
integer endpoints and round outward. The logarithmic formula uses interval arithmetic.

## Verification

Independent tests use trial division, integer least common multiples,
decimal evaluation with Machin's formula for $\pi$ and integer square roots.
They cover adjacent inputs at each switch, a center above $2^{53}$ and
the largest `UInt64`. They check the implementation of the bounds.
The [API](../../api/experimental/rh.md) explains the scope of the guarantee.
