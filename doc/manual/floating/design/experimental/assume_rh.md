# experimental/assume_rh design

## Mathematical basis

This package takes the Riemann hypothesis (RH) as established. The
[Lean FRO and Mathlib Initiative statement](https://leanprover-community.github.io/blog/posts/riemann-hypothesis/)
reports verification of Levent Alpöge's Lean proof of Mathlib's
`RiemannHypothesis`. The [independent checks](https://math.mit.edu/~drew/grh/)
include the theorem statement, axioms and proof term. The explicit
estimates below come from a separate paper. The MoonBit implementation
and its rounding steps have their own tests.

By [Lee and Nosal, Theorem 1.2](https://arxiv.org/pdf/2312.05628#page=2),
RH bounds the distance from $n$ by
$R(n)=\sqrt n\log n(\log n-\log\log n)/(8\pi)$
for $\psi(n)$ from 101 and $\theta(n)$ from 2657. The logarithms are
natural. Through $10^{19}$ the package uses the same
[finite bounds](non_rh.md) as `non_rh`. Above that threshold a common
radius about $n$ encloses either sum.

## The upper part of the word range

For $10^{19}<n<2^{64}$, $\log n>43.7$ gives $\log\log n>3.77$.
Thus $R(n)\le F_{3.77}(n)$ for the concave function
$F_c(x)=\sqrt x\log x(\log x-c)/(8\pi)$ in the
[finite-range derivation](non_rh.md#larger-integers).
Apply that tangent formula with $t=(3.85\times10^9)^2$,
$\log t<44.143$ and $\pi>3.141$. At $10^{19}$ and $2^{64}$ the
resulting line lies below $87x/2^{33}+123200000000-1$.
The comparison of affine functions extends between those points, so
$r=\lfloor87n/2^{33}\rfloor+123200000000$ is an upper bound on $R(n)$.

Use the high word of $n(87\times2^{31})$ for the quotient. Compared
with `non_rh`, the radius before endpoint rounding decreases by
6800000000 for $\psi$ and 12000000000 for $\theta$. At low precision
both estimates can round to the same endpoints.

## A radius from the leading bits

For a wider integer let $t$ be its bit length, $65\le t\le2^{30}$.
The following bounds avoid full-width square roots and logarithms.

1. Put $s=\lfloor(t-61)/2\rfloor$ and $P=\lfloor n/2^{2s}\rfloor$.
   The prefix $P$ has 61 or 62 bits. With $a=1+\lfloor\sqrt P\rfloor$,
   $n/2^{2s}<P+1\le a^2$, so $\sqrt n<a2^s$.
2. Write $n=u2^{t-1}$ with $1\le u<2$ and take $m=\lfloor16u\rfloor$
   from the first five bits. The tangent at $3/2$ gives
   $\log u\le\log(3/2)+(2/3)(u-3/2)\le(2/3)(u-7/8)$,
   since $\log(3/2)<5/12$. As $\log 2>2/3$, we have
   $\log_2 n\le B/16$ for $B=16t+m-29$.
3. Put $j=\lfloor\log_2(t-1)\rfloor$. Since
   $\log n\ge2^j\log 2$ and $\log 2>2/3>2^{-5/8}$,
   $\log_2(\log n)\ge j-10/16$. Thus
   $\log_2 n-\log_2(\log n)\le D/16$ for $D=B-16j+10$.

Set $K=82105250$. To certify $(\log 2)^2/(8\pi)<K/2^{32}$, bound
$\log 2=2\operatorname{atanh}(1/3)$ from above with twelve terms and
a geometric bound on the tail. Machin's identity with alternating sums
gives a lower bound for $\pi$. Combining the three inequalities gives
$R(n)\le H=aKBD\,2^{s-40}$. The two factors of $1/16$ account for
eight bits of the exponent. The product $aK$ fits in 64 bits and
$aKBD$ fits in 128 bits.

## Directed rounding

For endpoint precision $p$, choose $e=\max(0,t-p-64)$ and
$C=\lfloor n/2^e\rfloor$. If $s-40\ge e$, take the exact integer
$Q=H/2^e$. Otherwise take $Q=1+\lfloor H/2^e\rfloor$.
The lower endpoint before rounding is $(C-Q)2^e$. The upper endpoint
is $(C+Q)2^e$ when $e=0$ and $(C+Q+1)2^e$ otherwise. The extra unit
covers the discarded part of $n$. Round the lower endpoint down and
the upper endpoint up to $p$ bits.

`python3 tools/chebyshev_bounds_test.py` checks the tangent, constants
and product sizes with rational arithmetic. To show $C>Q$, bound
$H/2^{t-1}$ using $a\le2^{31}$ and $B,D\le16t+2$. The resulting
bound is below $2^{-24}$ at $t=65,66$ and decreases every two bits
because $(16t+34)^2<2(16t+2)^2$. The center retains at least 65 bits,
so the two integer roundings cannot close this gap.

## Skipping the radius calculation

The RH bound can certify both rounded endpoints before taking a square
root. Put $w=s+28+2j$. Since $j\ge6$, the positive factors satisfy
$B\le16t+2$ and $D\le16t-84$. Hence $BD<(16t)^2\le2^{10+2j}$.
Together with $aK<5\times2^{55}$ this gives $H<(5/8)2^w$.
For $t\le2^{28}$, $BD<(16t)^2\le2^{64}$, so the product fits in
one word. Larger inputs use coefficient multiplication.

Write $g=t-p$. When $g\ge w+2$ and $p\le62$, take the leading word
$A=\lfloor n/U\rfloor$ in units of $U=2^{t-64}$. Set
$d=\max(0,w-t+64)$ and $M=\lceil5\cdot2^d/8\rceil$.
Since $d\le62-p\le61$, the numerator plus seven fits in 64 bits.
We have $H<MU$ and $2^e$ divides $U$, so even the extra unit in
$1+\lfloor H/2^e\rfloor$ leaves $Q2^e\le MU$.

Let $L=2^{64-p}$ and $r=A\bmod L$. The truncated center is at least
$AU$, and the center with any upper correction is at most $(A+1)U$.
If $M\le r\le L-1-M$, both unrounded endpoints stay in the closed
interval between $\lfloor A/L\rfloor 2^g$ and the next multiple of
$2^g$. They straddle the center strictly, so directed rounding returns
exactly those two multiples. Equality on either margin is safe.

If $e\ge w$, then $H<2^e$ gives $Q=1$. For $p\le62$, a second word
resolves any uncertainty left by the first. Write $C=F2^{64}+v$, with
$0\le v<2^{64}$. The lower value $C-1$ crosses the left boundary only
at $v=0$. The upper value $C+2$ crosses the right boundary only at
$v=2^{64}-1$.

In units of $2^{g-1}$, start at $2F$ and $2F+2$. Subtract one at
the left crossing and add one at the right crossing. Moving half a
spacing outwards gives the same directed neighbor as the actual tiny
crossing, even where the spacing halves below a power of two or
doubles above it. The larger coefficient is at most $2^{63}+1$.

For $p>62$, a unit radius needs no leading word. A full radius
calculation reuses the word if available. The shortcuts preserve the
directed endpoints, including overflow at the exponent limit.

## Boundaries

A `BinCoeff` fitting in `UInt64` uses the word algorithm. A coefficient
wider than `@binary.binary_value_e_max + 1` bits returns `Err`. At the
largest supported exponent, upward rounding can give positive infinity.
The [API](../../api/experimental/assume_rh.md) guarantees enclosure. The
analytic radius and the leading-bit estimates both contribute to the width.

The width check uses `Coeff::bit_length_within` before extracting the prefix. A coefficient whose bit count would wrap a 32-bit integer must still return `Err`. On JavaScript, counting the digits of a valid input reads the whole integer even though the radius uses only a prefix.

## Mixed-precision division

The Chebyshev bound and `div_ctx` share a reader for the leading 64
bits. On word-based targets it reads at most two adjacent words without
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
