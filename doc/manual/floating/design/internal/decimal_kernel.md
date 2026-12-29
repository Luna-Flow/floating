# internal/decimal_kernel design

## Design goal

`decimal` and `decimal_gda` implement two different standards on top of the
same arithmetic: nonnegative integers in decimal digits. The integer part
should exist once, so that a fix or a measurement helps both, while nothing of
either standard leaks into it. The package therefore contains only functions
from integers to integers.

## Mathematical background

A coefficient $c \ge 0$ is stored in base $B = 10^{9}$, the largest power of
ten below $2^{30}$, so a limb product is below $B^{2} = 10^{18} < 2^{60}$ and
fits a `UInt64` together with carries. Values below $10^{18}$ (two limbs) are
kept as one `UInt64`. A value of 19 to 36 digits stores two such words
in base $10^{18}$. Larger coefficients use a `FixedArray[UInt32]` of significant limbs.
A full, normalized result can keep its buffer. A shorter result with more
than four limbs copies only the significant prefix. This keeps scratch
space out of the stored coefficient. Counting digits and trailing zeros,
comparing with half a unit and testing the last digit for `ZeroFiveUp`
operate directly on the limbs.

Every operation computes an exact result:

- $\operatorname{add}(a,b) = a + b$, $\operatorname{sub}(a,b) = a - b$ for
  $a \ge b$, $\operatorname{mul}(a,b) = ab$;
- $\operatorname{divrem}(a,b) = (q,r)$ with $a = qb + r$ and $0 \le r < b$;
- $\operatorname{shift}(a,k) = a\cdot 10^{k}$ and
  $\operatorname{divpow10}(a,k) = (\lfloor a/10^{k}\rfloor,\; a \bmod 10^{k} \ne 0,\; \operatorname{sign}(2(a \bmod 10^{k}) - 10^{k}))$,
  which is everything a rounding decision needs;
- $\operatorname{gcd}$, the multiplicity of a unit factor and exact division by
  a unit.

Because each result is determined by the mathematical definition, the algorithm
chosen by the dispatcher (schoolbook, Karatsuba, Toom-3, a two-prime NTT,
Knuth's Algorithm D, Burnikel–Ziegler, Newton reciprocal division) cannot
change a value. The dispatch is performance policy.

### The NTT bound

The NTT uses base-$10^5$ digits and the primes $p_1 = 998\,244\,353$ and
$p_2 = 754\,974\,721$, so $p_1 p_2 = 753\,649\,251\,896\,000\,513$. A
convolution coefficient is a sum of at most $m = \min(n_a, n_b)$ products of
digits at most $99\,999$, hence at most $m\cdot 99\,999^{2}$, and the Chinese
remainder theorem recovers it exactly when that is below $p_1p_2$, that is for
$m < 75\,366\,432$. Both primes have $2^{23}$-th roots of unity, so the
transform length is at most $2^{23}$ and $m \le 2^{22}$:
$2^{22}\cdot 99\,999^{2} = 41\,942\,201\,143\,394\,304 < p_1 p_2$. The bound
holds for every length the transform accepts, and `dec_coeff_ntt_limits_fit`
checks it before each use. (`decimal` used base-$10^4$ digits before the
kernels were shared; the bound $2^{22}\cdot 9\,999^{2}$ was also satisfied, and
the product is the same integer either way.)

## Design decisions

### One kernel, two representations merged

The two packages had diverged. `decimal_gda` stored `Small(UInt64)` and had
small-value fast paths, a numerator-aware division dispatch and an
allocation-free scaled comparison; `decimal` stored an inline `UInt32`, had
`gcd`, `mod`, `shift_power10_mod` and a whole-limb mode in `trim`. The shared
kernel is the union, built on the `Small(UInt64)` representation, because the
fast paths are pure integer facts. The functions that only one side had are
kept (they are exact integer functions too). The `trim` whole-limb mode counts
trailing zeros per limb instead of per digit and returns the same count as the
digit loop; `dec_coeff_count_factor_unit_repr` returns early when the lowest
limb is not divisible by 2 or 5 (the base is divisible by both, so the lowest
limb decides), which is cheaper than the batched attempt for the common case.

### Rounding decisions as pure functions

A rounding decision is a function of a coefficient and the digits that were
discarded: given $q$, the remainder $r$ with $0 \le r < d$, the sign and the
direction, the kept magnitude is incremented when

$$
\begin{cases}
\text{never} & \text{Down},\\
\text{always (if } r > 0) & \text{Up},\\
\operatorname{sign} = + & \text{Ceiling},\\
\operatorname{sign} = - & \text{Floor},\\
2r > d \lor (2r = d \land q \text{ odd}) & \text{HalfEven},\\
2r \ge d & \text{HalfUp},\\
2r > d & \text{HalfDown},\\
q \bmod 10 \in \{0, 5\} & \text{ZeroFiveUp}.
\end{cases}
$$

The kernel computes this from `dec_coeff_div_pow10_round_info_repr` or a
division, in a `DecCoeffRounding` enum that carries the direction only. What the
direction is applied to (the precision, the exponent range, the tininess rule,
the flags raised by the discarded digits) is decided by the finalizer of each
package, which converts its own rounding direction with one total match. The kernel
therefore needs neither package's mode, context nor flags type.

### What stays out

Nothing that depends on a standard moves here: rounding directions, precision,
exponent range, the finalizer, flags, traps, the `Decimal` type, the DPD and
BID codecs. The design page of `decimal_gda` explains why those must not be
shared. A function belongs in the kernel only if it would be correct, with the
same meaning, in either standard.

### Public types, internal package

`DecCoeff` and `DecCoeffRounding` are `pub(all)` so that the two packages can
pattern-match the `Small` case in their own fast paths without a call per
access; `SignedDecCoeff` is `pub`, so its fields can be read but only this
package builds one. The algorithm enums, the scratch types and the helpers
that no other package uses are private: the package keeps public only what
`decimal`, `decimal_gda` or their tests name. Visibility is also bounded by the
package itself: `internal/` makes it unimportable outside `Luna-Flow/floating`,
and no public signature of `decimal` or `decimal_gda` mentions the types.

### Option-free hot paths

`dec_coeff_small_value` returns an `Option`, which allocates for a small
value. Functions on the hot path of the `decimal` greatest-common-divisor loop
(`dec_coeff_mod_repr`) match the constructors directly instead. A paired A/B of
`decimal` division at 34 and 100 digits showed the allocation; matching
removed it.

### Digit counts, accumulators and exact quotients

`dec_coeff_small_digits` counts the digits of a one-word value with the
leading-zero count (`floor(bits * 1233 / 4096)` is the digit count or one
less) and one comparison with a power of ten; `value | 1` maps zero to one
digit and never changes the count of another value. Both packages use it, as
`digits10` of every `Small` coefficient. `dec_coeff_from_unit_accumulator`
trims leading zero limbs and truncates the buffer in one step and does not scan
the limbs for values at or above the base: every producer writes limbs below
the base, which the white-box test "unit accumulator producers write limbs
below the base" checks over shifts, sums, products and quotients. A division
that must also say whether the exact quotient has a finite decimal expansion
uses `dec_coeff_round_div_expansion`: with $d = 2^a 5^b u$, $u$ prime to 10,
the expansion of $n/d$ is finite exactly when $u \mid n$, and as 10 is
invertible modulo $u$ that is equivalent to $u$ dividing the remainder of
$n\,10^k$ by $d$, so the one division that produces the quotient also decides
it.

### Nearest-even rounding of a compact product

For a positive product $X$ of two coefficients below $W=10^{18}$, a
cut of $k$ digits leaves $X/d<W$ with $d=10^k$. For $1\le k\le19$ set
$B=2^{64}$, $h=\lfloor\log_2 d\rfloor$, $P=2^{h-2}$ and $a=P/d$.
Then $1/8<a\le1/4$. The existing reciprocal table holds
$M=\lceil4Ba\rceil$, so $m=\lfloor M/4\rfloor$ satisfies
$-1/4<Ba-m\le3/4$.

The word $t=\lfloor X/P\rfloor$ is less than $W/a<B/(16a)$. Therefore

$$
-\frac18 < \frac{X}{d}-\frac{tm}{B}
= \frac{X-tP}{d}+\frac{t(Ba-m)}{B}
< a+\frac{3}{64a}\le\frac12.
$$

The final inequality follows from $(a-1/8)(a-3/8)\le0$.
For $q=\lfloor tm/B\rfloor$, the trial remainder $r=X-qd$ lies in
$(-d/8,3d/2)$. The nearest even quotient is $q+1$ exactly when
$r+(q\bmod 2)>d/2$. Subtracting $d/2+1$ from the left side gives
an integer in $(-3d/4,d)$. Its low word is below $d$ exactly when the
integer is nonnegative because $7d/4<B$. This comparison also handles
negative trial remainders. Exactness means $r=0$ or $r=d$. The caller
handles zero, an unsupported cut and a carry to $10^p$ through the
general product path.

### Integer square root

`dec_coeff_integer_sqrt_rem_repr` returns the floor root $s$ of $n$ and the
remainder $n - s^2$. A value below $10^{18}$ takes the hardware root of the
nearest double, which is within one of the answer, and two comparisons with
exact word products settle it. A longer value of $D$ digits is split as
$n = h\,10^{2t} + l$ with $t \approx D/4$ and $0 \le l < 10^{2t}$. The root
$s_h$ of $h$ comes from the same function one level down, and
$x_0 = (s_h + 1)\,10^{t}$ never lies below $s$: $n < (h+1)\,10^{2t}$ and
$h + 1 \le (s_h+1)^2$. Newton's step
$x \mapsto \lfloor (x + \lfloor n/x \rfloor)/2 \rfloor$ started at or above $s$
decreases to $s$ and never falls below it, so the start needs no estimate and
the working size doubles from the bottom of the recursion. The earlier version
began at a power of ten and ran every step at full size, about $\log_2 D + 2$
divisions of a $D$-digit number. The division of each step also ends the loop:
for $x \ge s$ the quotient $q = \lfloor n/x \rfloor$ reaches $x$ exactly when
$x = s$, and then $n = xq + r$ gives the remainder $r + x(q - x)$ with
$q - x \in \{0, 1, 2\}$ (because $n < (x+1)^2$), so the squaring that the
earlier version needed for the remainder is gone. The pair $(s, n - s^2)$ is
unique, so no caller can observe the change; the white-box test compares it bit
for bit with the previous implementation, kept in the test file, on random
operands of 1 to 112 limbs, perfect squares and their neighbours, and powers of
ten.

### Rounding a limb coefficient in one pass

`dec_coeff_round_div_pow10` shifts a coefficient of $D$ digits right by $k$
digits and rounds. Write $k=9u+c$ with $0\le c<9$. If $c>0$, the remainder
of the first division by $10^c$ gives the leading discarded block. If $c=0$,
that block is limb $u-1$. Only a zero block or an exact half needs a scan
of the lower limbs. The scan stops at the first nonzero limb, before any
write. Each pair of adjacent limbs supplies a quotient limb
$\lfloor a_{u+j}/10^c\rfloor+(a_{u+j+1}\bmod 10^c)10^{9-c}$
when $c>0$. The highest quotient word remains only if it is nonzero.
For $c=0$, the remaining limbs are copied directly. The result uses
$\lceil(D-k)/9\rceil$ limbs before rounding. The increment propagates in
place and appends a limb only if every limb carries.

`dec_coeff_round_div_pow10_owned` rounds the caller's scratch array in
place. The shift loads the next source limb before storing result limb $j$,
and $j \le u + j$. The normalized prefix becomes a `Small` for one or two
limbs, a `Pair` for three or four, or a fixed buffer for larger results.
The white-box test compares both entry points with the previous
implementation bit for bit.

On the native backend, a cut of $1\le c\le 8$ places uses the high
word of a product. For $d=10^c$ and $M=\lceil 2^{64}/d\rceil$, write
$Md=2^{64}+e$ with $0\le e<d$. Each limb $x$ satisfies
$xe<10^9\cdot10^8<2^{64}$. The excess of $xM/2^{64}$ over $x/d$ is
therefore less than $1/d$, the smallest distance to the next integer.
When aligning two adjacent limbs, the low word of $xM$ supplies the
spill into the preceding limb. Indeed, for $B=10^9$, multiplying the
fractional part by $B$ gives $(x\bmod d)(B/d)$ plus an error in
$[0,B^2/2^{64})$. Its floor is exact because $d$ divides $B$.
The other backends divide the limb directly.

`dec_coeff_sum_rounded` returns the sign, rounded magnitude, exact digit
count and inexact bit together. A sum in a fresh limb array reads the
discarded digits once and writes the rounded result into that array.
With precision and exponent gap at most 18 and both coefficients below
$W=10^{18}$, the aligned magnitude is at most $(W-1)(W+1)=W^2-1$.
Two base-$W$ words therefore suffice for the sum or difference.
On native targets the aligned product, carry or borrow and rounding
use two binary words as in the compact product below. Other backends
apply `dec_coeff_round_words` to the two base-$W$ words.

For two `Pair` operands of at most $p$ digits, $19\le p\le36$, and
exponent gap $0\le d<18$, the kernel computes $|YW\pm X10^{18-d}|$.
At the higher exponent the low word is an exact fraction in units
of $1/W$. If the integer part has $p$ digits, this word decides rounding
directly. An extra digit needs one right shift. After cancellation the
kernel restores up to $d$ places from the fractional word before rounding.
Since that word is divisible by $10^{18-d}$, restoring all $d$ places
is exact.

For a coefficient that the caller does not own (a product or a quotient that
may be shared), `dec_coeff_round_pow10_coeff` is the same one-pass rounding into
a new array and `dec_coeff_discards_nonzero` reads the discarded digits only;
both return one scalar or coefficient and allocate no tuple.

### Division and the product without scratch objects

For a one-limb divisor or two coefficients below $10^{18}$, the kernel
tests for termination before scaling. Write $d=2^a5^b u$ with $u$ prime
to 10. A right shift removes all factors of 2, then word divisions remove
the factors of 5. The quotient terminates exactly when $u\mid n$.
If $u=1$ this is immediate. For a long numerator and a one-limb divisor,
a scan computes $n\bmod u$ without allocating a quotient.

`dec_coeff_quotient_rounded` can omit two guard places for coefficients
$n,d<10^{18}$ when the precision $p\le18$ and the scale includes both
places. The integer quotient then has $p$ or $p+1$ digits, so it is below
$10^{19}$. A terminating quotient returns to the general route. For a
nonterminating quotient the remainder is nonzero and a midpoint is
impossible. If an extra digit is dropped, a final 5 is strictly above
half. Otherwise the comparison is between twice the remainder and $d$.

To append at most 9 digits, choose a scale $S\le10^9$ and shift the
remainder $r$ and divisor $d$ right equally until the divisor fits in
32 bits. Call the truncated values $a,b$. If any bits were removed then
$b\ge2^{31}>S$ and $|a/b-r/d|<1/b$. Thus $t=\lfloor aS/b\rfloor$
differs from the true quotient digit by at most one. Since
$-d<rS-td<2d<2^{61}$, the signed low word of the difference is exact
even when both products wrap. One correction restores $0\le r<d$.

For a native decimal word $0\le x<10^{18}$, division by $d=10^k$,
$1\le k\le18$, uses $s=\lfloor\log_2 d\rfloor$ and the precomputed
$M=\lceil2^{64+s}/d\rceil$. The upward error in $xM/2^{64+s}$
is below $2^{-s-1}<1/d$, the smallest possible distance to the next
integer. Its floor therefore gives the quotient without correction.

An unrounded product $X$ of two native words can stay in binary
until rounding when at most 19 digits are discarded. For $d=10^k$,
$1\le k\le19$, suppose that $X/d<W=10^{18}$. With
$s=\lfloor\log_2 d\rfloor-1$ the same table supplies
$M=\lceil2^{65+s}/d\rceil$ and $I=\lfloor(M-1)/2\rfloor
=\lfloor2^{64+s}/d\rfloor$. Put $t=\lfloor X/2^s\rfloor$.
Then $t<4W$ and $0\le X/d-tI/2^{64}<1/2+4W/2^{64}<3/4$.
The trial remainder fits one word because $7d/4<2^{64}$.
One comparison corrects the trial before rounding. Longer cuts
use the two base-$10^{18}$ words.

Knuth's algorithm D normalizes both operands into `FixedArray[UInt64]`
buffers and updates the numerator in place. The quotient limbs go straight
into the result array. `dec_coeff_div_scaled_inexact` skips the known zero
limbs at the bottom of the scaled numerator $N=c\cdot10^s$ during normalization.
Let $D=2^a5^b u$, with $u$ coprime to 10. A nonzero remainder $r$ gives
a terminating quotient exactly when $u\mid r$. If the low limb shows
$a,b<9$ and $s\ge 8$, then $2^a5^b$ divides both $N$ and $r$. Divisibility
by $u$ would imply $D\mid r$, contradicting $0<r<D$. This case needs no
additional division. If either valuation is unknown, the full test still runs.

Normalization multiplies the operands by $\lfloor B/(v_{n-1}+1)\rfloor$.
The top two numerator limbs and the leading divisor limb give the trial
digit, which the next divisor limb can reduce. After subtracting the
product and applying any add-back, the final remainder is still scaled
by the normalization factor. Removing it is exact. A check for zero can
read the buffer directly without constructing a remainder.

For longer divisions the native kernel pairs consecutive limbs in the
two scratch buffers. If the divisor has odd length, multiplying both
operands by $B$ preserves the quotient and makes the leading divisor
word $d$ at least $W/2$ for $W=B^2$. The square-root kernel borrows
its divisor from a partial root and therefore keeps the single-limb
loop. The paired loop computes $M=\lfloor 2^{122}/d\rfloor$ once
by appending two groups of 30 bits to $\lfloor2^{62}/d\rfloor$.
The 32-bit truncation argument above applies to both groups.

For the two leading numerator words $X<W^2$, put $t=\lfloor X/2^{58}\rfloor$.
Then $0\le X/d-tM/2^{64}<2^{58}/(W/2)+W^2/2^{122}<1$.
A single remainder check gives the exact leading quotient before the
usual cap at $W-1$ and the second divisor word correction. The product,
subtraction and add-back follow the same algorithm in radix $W$.
Unpacking the remainder from high to low removes the optional zero
limb without overwriting a word that is still needed.

For two coefficients and a precision $p$ each in the range 19 to 36 digits,
the native kernel can use two radix-$W$ steps without scratch arrays.
Pad each operand to 36 digits, obtaining $A$ and $D$. The integer part of
$A\cdot10^{p-[A\ge D]}/D$ has exactly $p$ digits. The exponent here is at
least 18, so the last word of the scaled numerator is zero. The divisor has
only two words, so the second-word correction already gives the exact
quotient digit. The final scaled remainder decides rounding. This route
requires $a,b<9$ and a shift of at least 11 in the original guarded
quotient. Even after dropping three guard places the original numerator
then gains at least eight decimal places. A zero remainder requests the
exact route, while a nonzero remainder proves nontermination as above.

Burnikel–Ziegler division pads the divisor to $w$ limbs. Write $D$ for
the padded divisor and $R=B^w$ for the block radix. If the remainder is
$0\le r<D$ and the next block is $0\le x<R$, then $rR+x<DR$.
Each quotient digit fits in $w$ limbs. The first nonzero digit determines
the size of the output array, and a single digit needs no separate array.
This makes quotient assembly linear in the output length. The kernel
still removes the padding exactly and checks $n=qd+r$ with $0\le r<d$
on the original operands. If a bound or check fails, it retries with
Knuth's algorithm.

### A fixed-point enclosure for the exponential

On the native backend `dec_coeff_exp_compact` accepts a nonzero coefficient
below $10^{18}$, a decimal exponent of at least $-28$, $|x|<10^4$ and a
target of 1 to 18 digits. Use units $u=10^{-28}$ and two base-$B$ words
with $B=10^{14}$. The input is exact in these units. The test bounds
$\ln 10=6\operatorname{atanh}(1/3)+2\operatorname{atanh}(1/9)$ by integer
series to verify $L=u\lfloor(\ln 10)/u\rfloor$.

For $x>0$, divide by $L$ to get $x=kL+r$ with $0\le r<L$. For $x<0$
use the division of the magnitude and reflect its remainder about $L$,
so $0<r\le L$. Dropping the low word of both operands to estimate the
integer quotient can overshoot by at most one, since the quotient is
below 5000 and the divisor's high word exceeds $10^{14}$. Subtracting the
full product checks the estimate. Since $|k|\le5001$, replacing $L$ by
$\ln10$ moves the residual by less than $5001u$. The exponential has
derivative below 11 on this enlarged range.

Multiplying two values $aB+b$ and $cB+d$ in fixed-point units keeps
$ac+\lfloor(ad+bc)/B\rfloor$. Both the omitted $bd/B^2$ and the loss
from flooring are below one unit. For $t=r/16<3/20$, Horner's rule
applies $P\gets1+Pt/j$ from $j=16$ down to 1. All exact partial values
are below $6/5$. Each factor $t/j$ rounds down by less than $u$, so an
error of $E$ units grows to less than $E/6+6/5+2$, remaining below 4.
The Taylor tail is at most $(6/5)(3/20)^{17}/17!<u$. Four squarings
restore $e^r$. Before each square the true magnitude is below 4, so
$E\gets 8E+2$ gives a final error below $21651u$.

The radius $10^5u$ covers both errors because $21651+11\cdot5001<10^5$.
The entire interval must stay within one decade, between successive
representable values and on one side of their midpoint. Only then does
the kernel round in the requested direction. A range edge, a wider input
or an undecided cell returns control to the original refinement loop.

### The schoolbook product and square in column order

The native rounded product can pair adjacent limbs into words with
radix $W=10^{18}$. For a word product, or the sum $X$ of two cross
products and a carry, $0\le X<2W^2$. Let $t=\lfloor X/2^{58}\rfloor$
and $M=\lfloor2^{122}/W\rfloor$. Since $t<2^{63}$,
$0\le X/W - tM/2^{64}<2^{58}/W+1/2<1$. The high word of $tM$ is
therefore the carry or one less. The trial remainder is below $2W$,
so its low word suffices for the correction.

For two operands of 19 to 36 digits, the kernel uses the paired product
when $19\le p\le36$ and the operand digit counts sum to a value in
$[p+19,p+36]$. The product then discards 18 to 36 places. The low
word gives the whole rounding remainder at a drop of 18 places. For
longer drops it distinguishes an exact zero or tie in the next word
from a nonzero tail. The retained words form a `Pair` unless rounding
carries to $10^{36}$, which needs a fifth limb.

Column $c$ sums $a_i b_{c-i}$ in base $B=10^9$. If the shorter operand
has at most 18 limbs, each sum fits with the incoming carry in one
`UInt64`. For longer operands, reserve
the last 1 to 16 terms and split each preceding group of 16 independently
as $qB+r$. The quotients go to the outgoing carry. The final reduction
combines the remainders, incoming carry and reserved terms. A column has
$n<2^{30}$ terms because the result array has fewer than $2^{31}$ limbs.
The outgoing carry is below $\mathrm{carry}/B+nB$, hence below
$1.08\cdot10^{18}$ by induction. Even with $2^{26}$ remainders, the final
sum stays below $1.08\cdot10^{18}+2^{26}B+16B^2<2^{64}$.

For up to 18 limbs in the shorter operand, `dec_coeff_mul_columns_short`
uses a scalar counting loop. In earlier measurements on 4, 12, 16, 17 and
18 limbs, setting up a vectorized loop added 4 to 11 percent on columns
of 16 to 18 terms. Both loops read the operands in place. Copying them to
`FixedArray` gave no speedup in those measurements.

Both schoolbook loops can skip low columns in a rounded product.
Folding a column preserves its exact sum. Write $a,b$ for the input
digit counts and $p$ for the requested precision. If
$k=\lfloor(a+b-1-p-4)/9\rfloor\ge 2$, start at column $k-1$ with zero
carry. The full buffer keeps the original scale. Write $W$ for the
integer above this guard column and $r$ for the smaller of $k-1$ and
the shorter length. In each of at most $r$ rows the omitted terms sum
to less than $B^k$. Discarding the guard column costs less than one
more unit, so $W\le XY/B^k<W+r+1$ for coefficients $X,Y$.

At least four more decimal places will be discarded. Every possible
rounding boundary, including a midpoint or a change of digit count,
is a multiple of $5000$ on this scale. Since $5000$ divides $B$, the
lowest limb of $W$ suffices to test $0<W\bmod 5000\le4999-r$. On
success the two products have the same leading digits, a nonzero
tail and the same relation to the midpoint. Otherwise the kernel
computes the omitted columns and adds their carry to the stored
suffix. Each limb product is formed at most once.

The square sums the cross terms $a_i a_{c-i}$, $i < c - i$, once, in the same
groups (starting at 0, so sixteen of them are below $1.6\cdot 10^{19}$), folds,
and doubles the two parts afterwards: the column value is
$\text{carry} + a_{c/2}^2 + 2s$ (below $\text{carry} + 10^{18} + 2\cdot 10^{9}$) and the
carry out is $\lfloor \text{value}/B \rfloor + 2q_{\text{total}}$. A doubled term would be
below $2\cdot 10^{18}$ and only 9 of them would fit a word; doubling after the
sum keeps 16 per fold. With at most $\ell/2 < 2^{29}$ cross terms per column
$2q_{\text{total}} < 2^{30} B$ and the carry stays below $1.08\cdot 10^{18}$ as for the product.

The following native instruction counts predate independent reduction of
product groups. They explain the existing Karatsuba thresholds. This change
does not retune them.

With the faster loops the Karatsuba thresholds of the native build were
measured again (instructions per call, one level against the schoolbook
product at the same size, repetition counts large enough that two runs agree to
0.2 percent): the product costs 232,302 (schoolbook) against 241,489 at 160
limbs, 332,354 against 326,978 at 192 and 450,385 against 425,681 at 224, so it
crosses near 180 limbs; the square costs 458,323 against 470,582 at 320 limbs,
552,045 against 551,981 at 352 and 654,450 against 639,024 at 384, so it
crosses at 352. The thresholds are now 192 and
352 (they were 96 and 48). The other targets keep theirs, which were measured
against the former loops and are stale; each of their threshold files says so
and they are not measured again here. The repetition counts matter: an
instruction count per call is the difference of two counts divided by the
difference, and a difference of only 15 million instructions (about 100 calls of
a 128-limb product) varied by 18 percent between two runs from the one-time
costs of the allocator (page faults counted as instructions); with a difference
of at least 800 million two runs agree to 0.2 percent.

`has_finite_decimal_expansion_repr(numerator, denominator)` answers whether
$N/D$ has a finite decimal expansion without a gcd. Let $D = 2^{a}5^{b}u$ with
$u$ prime to 10. In lowest terms the quotient has the denominator
$D/\gcd(N, D)$, and that has no prime other than 2 and 5 exactly when the gcd
takes every prime of $u$ out, i.e. when $u \mid N$ ($u$ is coprime to the
factors 2 and 5 of $D$). So the quotient is finite iff $u \mid N$. The
valuations of 2 and 5 are those of the lowest limb when both are below 9
($10^{9}$ is divisible by $2^{9}$ and $5^{9}$); then $u = D/2^{a}5^{b}$ is one
division by a unit, and for $D$ prime to 10 the test is $D \mid N$. Otherwise
the factors are removed by division. `dec_coeff_div_scaled_inexact` uses the
same unit for the remainder of its division. The white-box test compares the
decision with the previous implementation and with the decision of the gcd
route on divisors with factors 2 and 5 of valuation up to 37 and 25 (the lowest
limb zero), multiples and non-multiples of $u$, and 1 to 120 limbs.

### Conversion between `BigInt` and units

`dec_coeff_from_bigint_repr` and `dec_coeff_to_bigint_repr` run on a quotient
tree over the powers $P_k = 10^{9\cdot 2^k}$ (formed by squaring, only as far
as the operand needs). A value $x < P_{k+1}$ is split as $x = q\,P_k + r$ with
$q, r < P_k$, and the two halves recurse on blocks of $2^k$ units; the
opposite direction joins two blocks of $2^k$ units as $\mathrm{high}\,P_k +
\mathrm{low}$. The cost is $O(M(n)\log n)$ in the cost $M$ of the core
`BigInt` product and division; dividing by $10^9$ once per unit (and multiplying
by $10^9$ once per unit in the other direction) would be $O(n^2)$. A block of
64 units or fewer is converted by the `BigInt` decimal text; the leaf size is
within 0.3 % of the cheapest of 16, 32, 64 and 128 units on 100 to $10^5$
digits (table in the pull request that introduced the tree). The white-box test
keeps the quadratic version as the reference and compares both directions on
every digit count up to 400, at the block boundaries and at 20,000 digits.

## Correctness and invariants

- **Canonical form.** A `Limbs` value has no leading zero limb and is at least
  $10^{36}$. A `Pair` has two base-$10^{18}$ words and a nonzero high word.
  A smaller value is `Small`. Equal integers therefore have equal
  representations, and `DecCoeff::to_string` is the plain decimal string.
- **Persistence.** No operation mutates the limbs of an operand.
- **Totality inside the contract.** A violated precondition aborts; it is never
  mapped to a value.
- **Exactness.** All results equal the `BigInt` result. The white-box tests
  compare with `BigInt` at limb boundaries, at the threshold of every target and
  for forced algorithms on nines, powers of ten and sparse operands.

## Trade-offs and limitations

Sharing means a performance change hits both standards; every change is
measured on both. The kernel is not a general bignum: it has no negative
numbers except `SignedDecCoeff` for intermediate values, and no radix other
than $10^{9}$.

## References

D. E. Knuth, *The Art of Computer Programming*, vol. 2, 3rd ed., §4.3.1;
C. Burnikel and J. Ziegler, "Fast recursive division", MPI-I-98-1-022, 1998;
R. Brent and P. Zimmermann, *Modern Computer Arithmetic*, Cambridge 2010,
§1.3–1.4 and §2.4.
