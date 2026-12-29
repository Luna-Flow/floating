<!-- historical-performance-baseline: 0.11.0 -->
# binary design

`binary` implements IEEE 754 binary floating-point arithmetic at any
precision. This page explains the mathematics behind it: the value set, the
rounding functions and the error model they satisfy, how each operation
decides the correctly rounded result from exact integer data, how the
exponent range, tininess and the status flags are handled, why the IEEE
remainder is exact, how decimal conversion and the elementary functions are
certified, and why the fast integer kernels cannot change a result. The
[API reference](../api/binary.md) lists the callable surface and the
[tutorial](../tutorial/binary.md) shows it in use.

## Design goal

Every operation of `binary` returns the value that IEEE 754-2019 requires
of a correctly rounded operation, $\circ(f(x))$ for the exact real
$f(x)$, together with exactly the IEEE status flags, for every precision $p$
from 1 to $2^{28}$ bits and every exponent range with $e_{\max}$ up to $2^{30}-1$ and $e_{\min} = 1 - e_{\max}$. The
same code serves two audiences: arbitrary-precision numerics that need
dyadic values far beyond `Double`, and bit-exact emulation of binary16,
binary32, binary64 and binary128 including subnormals, the five rounding
directions and both tininess rules. There is no hidden state: precision,
rounding and range travel in an immutable `BinaryContext`, and flags travel
back as a value. The basic operations, conversions and `pown` meet this
goal unconditionally; the certified elementary functions meet it for every
value they return, with the budget failures and the one undetected family of
exact results described under
[Certified elementary functions](#certified-elementary-functions).

## Mathematical background

### Dyadic values and the stored triple

A finite `Binary` denotes the dyadic rational

$$
x = (-1)^s \cdot c \cdot 2^{e}, \qquad s \in \{0, 1\},\ c \in \mathbb{N},\ e \in \mathbb{Z},
$$

where $c$ is a `BinCoeff` and $e$ is `exponent2()`. The representation is
canonical: if $c \ne 0$ then $c$ is odd, and if $c = 0$ then $e = 0$. Every
dyadic rational has exactly one such form (factor out
$2^{\nu_2(c)}$), so two finite values are numerically equal exactly when
their signs (for nonzero values), coefficients and exponents agree. The
exponent of the leading bit is

$$
\operatorname{top}(x) = \lfloor \log_2 |x| \rfloor = e + \operatorname{bits}(c) - 1,
$$

and every comparison, range check and rounding decision below is phrased in
terms of $\operatorname{top}$ and $\operatorname{bits}$ instead of floating
logarithms. Each value also carries a precision $p$ with
$\operatorname{bits}(c) \le p$; it records the format the value belongs to
and is the default precision of plain operations on it.

### Representation of a value

A `Binary` is a newtype over the internal enum `BinRepr`. The newtype adds
no wrapper object. The enum stores scalar fields directly. On Native, LLVM,
Wasm and Wasm-GC, the coefficient width determines which constructor holds a
finite value. Two other constructors cover infinities and NaNs.

| constructor | holds | when |
| --- | --- | --- |
| `Fin64` | sign, one word, $e$, $p$ | $\operatorname{bits}(c) \le 64$; zero is `word = 0`, $e = 0$ |
| `Fin128` | sign, two words, $e$, $p$ | $65 \le \operatorname{bits}(c) \le 128$ |
| `FinBig` | sign, a `Coeff`, $e$, $p$ | $\operatorname{bits}(c) > 128$ |
| `Inf` | sign, $p$ | $\pm\infty$ |
| `NaN` | sign, signaling bit, payload, $p$ | a NaN |

Coefficients of at most 128 bits fit in the scalar fields of `Fin64` or
`Fin128`. For wider coefficients, `FinBig` stores the two fields of `Coeff`
directly. These are a reference to an array of words and its effective
length. Coefficient equality depends only on the significant words. Array
lengths and contents beyond the significant prefix can differ. On the
JavaScript target a coefficient is a host bigint and there is no
word path, so the type has only `FinBig`, `Inf` and `NaN`. Only
`bin_repr_nonjs.mbt` and `bin_repr_js.mbt` (the constructors and the
accessors) and the `_nonjs` fast paths match on it; every other reader uses an
accessor. Accessors that only need a test or a length (`coefficient_is_zero`,
`coefficient_bits`, `is_word`, `word_`, `is_pair`, `pair_high`, `pair_low`)
return scalars: a function on a hot path never returns an option of a scalar or
a tuple, because both are heap objects. The general readers get the
coefficient as a `Coeff`, which a value of at most 128 bits builds on demand.

### The IEEE 754 binary formats

A binary interchange format with $k$ bits has a sign bit, a $w$-bit biased
exponent field $E$ and a $(p-1)$-bit trailing significand field $T$
(IEEE 754-2019 clause 3.4).[^ieee] With $e_{\max} = 2^{w-1} - 1$, the bias
$e_{\max}$ and $e_{\min} = 1 - e_{\max}$, an encoding means

$$
v = \begin{cases}
(-1)^s\, 2^{E - e_{\max}} \bigl(1 + T\, 2^{1-p}\bigr) & 1 \le E \le 2^w - 2 \quad\text{(normal)},\\
(-1)^s\, 2^{e_{\min}} \bigl(0 + T\, 2^{1-p}\bigr) & E = 0 \quad\text{(subnormal or zero)},\\
(-1)^s\, \infty & E = 2^w - 1,\ T = 0,\\
\mathrm{NaN} & E = 2^w - 1,\ T \ne 0.
\end{cases}
$$

[^ieee]: IEEE Std 754-2019, *IEEE Standard for Floating-Point Arithmetic*:
    clause 3 (formats), 4.3 (rounding-direction attributes), 5 (operations),
    6 (infinities, NaNs, signed zero), 7 (default exception handling).

| Format | $k$ | $w$ | $p$ | $e_{\max}$ | $e_{\min}$ | largest $\Omega$ | smallest normal | smallest subnormal |
| --- | ---: | ---: | ---: | ---: | ---: | --- | --- | --- |
| binary16 | 16 | 5 | 11 | 15 | −14 | $65504$ | $2^{-14}$ | $2^{-24}$ |
| binary32 | 32 | 8 | 24 | 127 | −126 | $(2-2^{-23})2^{127}$ | $2^{-126}$ | $2^{-149}$ |
| binary64 | 64 | 11 | 53 | 1023 | −1022 | $(2-2^{-52})2^{1023}$ | $2^{-1022}$ | $2^{-1074}$ |
| binary128 | 128 | 15 | 113 | 16383 | −16382 | $(2-2^{-112})2^{16383}$ | $2^{-16382}$ | $2^{-16494}$ |

Forgetting the encoding, the finite values of the format are

$$
F(p, e_{\min}, e_{\max}) = \{\, M \cdot 2^{q} : M \in \mathbb{Z},\ |M| < 2^{p},\ q \ge e_{\min} - p + 1,\ |M| 2^{q} < 2^{e_{\max}+1} \,\}.
$$

A `BinaryContext` is exactly this triple plus a rounding direction and a
tininess rule. Its $e_{\min}$ and $e_{\max}$ are limits of the exponent $e$ (IEEE 754-2019 2.1), so a
normal number has $e_{\min} \le \operatorname{top}(x) \le e_{\max}$, and the
grid below $2^{e_{\min}}$ has the fixed quantum

$$
\eta = 2^{e_{\min} - p + 1},
$$

the smallest positive subnormal. A context given by its precision alone has $e_{\max}$ `binary_value_e_max`
$= 2^{30}-1$ and $e_{\min} = 1 - e_{\max}$ `binary_value_e_min` $= 2 - 2^{30}$, the implementation range of
stored values, which is large enough that every exponent arithmetic step fits a 64-bit intermediate and
every stored exponent an `Int`; `binary_precision_max` $= 2^{28}$ keeps $e_{\min} - p + 1$ in range too.

The native backend passes the immutable `BinaryContext` by value. A directed interval operation can construct a context for each endpoint without allocating a separate context object. The rounding direction, exponent limits, tininess rule and refinement limit still belong to each call.

### Rounding functions

For $x \in \mathbb{R}$ let $x^- = \max\{y \in F : y \le x\}$ and
$x^+ = \min\{y \in F : y \ge x\}$, extending $F$ by $\pm\infty$ beyond
$\pm\Omega$ for the moment. The five rounding directions of
`BinaryRoundingMode` are the maps $\mathbb{R} \to F \cup \{\pm\infty\}$

$$
\begin{aligned}
\operatorname{RD}(x) &= x^-, \qquad \operatorname{RU}(x) = x^+, \\
\operatorname{RZ}(x) &= \operatorname{sign}(x)\,|x|^-, \\
\operatorname{RNE}(x) &= \text{the nearer of } x^-, x^+, \text{ the one with even } M \text{ on a tie}, \\
\operatorname{RNA}(x) &= \text{the nearer of } x^-, x^+, \text{ the one of larger magnitude on a tie},
\end{aligned}
$$

Two properties of every $\circ$ above carry most of the proofs on this page:

$$
\text{(R1)}\ \ x \in F \implies \circ(x) = x, \qquad\qquad \text{(R2)}\ \ x \le y \implies \circ(x) \le \circ(y).
$$

(R1) holds because $x^- = x^+ = x$ on $F$. (R2) holds because each $\circ(x)$
is one of the two neighbours of $x$ chosen by a rule that only moves from
$x^-$ to $x^+$ as $x$ increases through a cell $[x^-, x^+]$.

### The standard error model

Let $u = 2^{-p}$ be the unit roundoff. Take $x$ with
$2^{t} \le |x| < 2^{t+1}$, $t \ge e_{\min}$ (the normal range) and $|x|$
below the overflow threshold of the rounding direction (otherwise the result
is an infinity and no relative bound holds). The points of $F$ in that binade
are spaced $2^{t-p+1}$ apart, and $2^{t+1}$ belongs to $F$ or is the overflow
point, so

$$
\begin{aligned}
|\operatorname{RN}(x) - x| &\le \tfrac12\, 2^{t-p+1} = 2^{t-p} \le 2^{-p} |x| = u|x|, \\
|\operatorname{RD}(x) - x|,\ |\operatorname{RU}(x) - x| &< 2^{t-p+1} \le 2u|x|,
\end{aligned}
$$

where RN is RNE or RNA. Writing $\circ(x) = x(1 + \delta)$ gives the standard
model

$$
\operatorname{fl}(a \circ b) = (a \circ b)(1 + \delta), \qquad |\delta| \le u \ \text{(nearest)}, \quad |\delta| < 2u \ \text{(directed)}.
$$

The nearest bound sharpens to $|\delta| \le u/(1+u)$ by dividing by
$|\circ(x)|$ instead of $|x|$.[^higham] Below $2^{e_{\min}}$ the spacing is the
constant $\eta$, so the error is absolute: $|\operatorname{RN}(x) - x| \le
\eta/2$ and $|\operatorname{RD}(x) - x| < \eta$. Both regimes together give
the model with an underflow term,

$$
\operatorname{fl}(a \circ b) = (a \circ b)(1 + \delta) + \epsilon, \qquad |\delta| \le u,\quad |\epsilon| \le \tfrac{\eta}{2},\quad \delta\epsilon = 0,
$$

for nearest rounding ($2u$ and $\eta$ for directed rounding). Addition and
subtraction never need $\epsilon$: if $a, b \in F$ then both are integer
multiples of $\eta$, so is $a \pm b$, and a multiple of $\eta$ below
$2^{e_{\min}}$ lies in $F$. Hence a subnormal sum is exact, which is why
gradual underflow keeps $a - b = 0 \iff a = b$.[^kahan]

[^higham]: N. J. Higham, *Accuracy and Stability of Numerical Algorithms*,
    2nd ed., SIAM 2002, §2.2; D. Goldberg, "What every computer scientist
    should know about floating-point arithmetic", *ACM Computing Surveys*
    23(1), 1991.

[^kahan]: J.-M. Muller et al., *Handbook of Floating-Point Arithmetic*, 2nd
    ed., Birkhäuser 2018, §2.1 and §4.3.

Correct rounding is a stronger property than the model: the result is the
one point $\circ(f(x))$, not merely some point within $u$. Every value
`binary` returns is that point, so the model above holds for every
operation, including the elementary functions.

## Design decisions

### Round once from exact data

Finite addition and subtraction share one dispatcher. It tries a word,
two words and the coefficient kernel in order. Subtraction passes a sign
flip to each tier and constructs a negated operand only for the general
fallback. Nonfinite subtraction still uses addition with the negated
second operand, preserving the NaN payload and the signed infinity rules.

**Problem.** A result must equal $\circ(r)$ for the exact real $r$, but $r$
may need far more bits than $p$ (a product of two $p$-bit numbers has $2p$),
or infinitely many (a quotient, a square root, $e^x$).

**Options.** Compute in a wider format and round again, as hardware without
FMA does; or keep a fixed number of guard bits; or decide the rounding from
exact information.

**Choice.** Every operation computes an exact description of $r$ and calls
one finalizer. For dyadic results (sum, difference, product, `fma`,
`scaleb`, `remainder`, conversion) the description is the exact integer
magnitude $m$ and exponent $e$ with $r = \pm m 2^{e}$. The finalizer picks the
shift

$$
\sigma = \max\bigl(\operatorname{bits}(m) - p,\ (e_{\min} - p + 1) - e,\ 0\bigr),
$$

the larger of the precision shift and the shift onto the subnormal grid, and
splits $m 2^{-\sigma} = q + f$ with $q = \lfloor m 2^{-\sigma} \rfloor$ and
$0 \le f < 1$ into three items of data:

$$
q, \qquad g = [\,f \ge \tfrac12\,] = \text{bit } \sigma - 1 \text{ of } m, \qquad t = [\,f \notin \{0, \tfrac12\}\,] = [\,\nu_2(m) < \sigma - 1\,].
$$

These are the classical round and sticky bits, read from the coefficient by
`test_bit` and `ctz` without building any shifted copy. They determine
every rounding direction: with $q_0$ the last bit of $q$,

| Direction | increment $q$ when |
| --- | --- |
| RNE | $g \wedge (t \vee q_0)$ |
| RNA | $g$ |
| RZ | never |
| RU | $(g \vee t) \wedge s = 0$ |
| RD | $(g \vee t) \wedge s = 1$ |

*Derivation.* $f > \frac12 \iff g \wedge t$, $f = \frac12 \iff g \wedge \neg
t$, and $f > 0 \iff g \vee t$. RNE rounds the magnitude up when $f > \frac12$,
or when $f = \frac12$ and $q$ is odd; that is $(g \wedge t) \vee (g \wedge \neg
t \wedge q_0) = g \wedge (t \vee q_0)$. The directed rows round the magnitude up
exactly when $f > 0$ and the direction points away from zero for the sign
$s$. Inexactness is $g \vee t$.

**Why.** Because $\sigma$ already includes the subnormal shift, a tiny result
is rounded once, directly from $m$, to the grid $\eta \mathbb{Z}$. Rounding
first to $p$ bits and then to the subnormal grid would be a double rounding:
a value just above a midpoint of the coarse grid can be pushed onto that
midpoint by the first rounding and then rounded the wrong way by the second.
A carry out of $q$ (when $q + 1 = 2^p$) only raises $\operatorname{top}$ by
one; the result is re-normalized and the overflow test below is applied to
the rounded value.

**The three paths of the finalizer, and why the normalization chain is skipped.** `binary_round_dyadic` takes one of three paths. (1) *Exact exit:* if $\operatorname{bits}(m) \le p$ and $e_{\min} \le \operatorname{top} \le e_{\max}$ (the context range, clamped to the implementation range), then $r = m 2^{e}$ is representable: $e \ge e_{\min} - p + 1$, so the shift $\sigma$ is $0$, nothing is rounded and no flag is raised; this holds for every context alike. (2) *Precision path:* if the shift onto the subnormal grid is not larger than the precision shift, the precision rounding already uses the final $\sigma$, so its result is the final result and the rounding is done once; its top bit is also the "rounded top" that the tininess rule after rounding and the overflow test need. (3) *Range path:* otherwise the value is split again at the range shift, and the precision rounding is kept only to supply the rounded top. In all three paths the stored value is built by `binary_finite_in_range`: the coefficient has at most $p$ bits (a carry out of $q$ gives a power of two, which is even and is stripped to $1$), its top bit is at least $e_{\min} - p + 1$ and at most $e_{\max}$ (overflow is tested first), so the general normalization has nothing left to do except stripping trailing zeros: the implementation-range underflow, the re-rounding of excess bits and the overflow test of `normalize_finite` cannot fire. The tests keep copies of the old core and compare value and flags on random corpora and at the exponent limits.

**Plain products that fit in two words.** On non-JavaScript targets, `mul` takes the larger input precision $p$. For $p\le62$, the nonzero input coefficients are odd integers of at most $p$ bits each. Their exact product $P$ occupies at most $2p$ bits. The two words come from `UInt64::mul_hi` and ordinary unsigned multiplication. The kernel also uses the high word in division and square root estimates.

Let $s=\operatorname{bits}(P)-p$. For a canonical product with
$s\ge2$, the low bit of $P$ lies below the guard bit. Since $P$ is
odd, the discarded part cannot equal half an ulp. Keep
$g=\lfloor P/2^{s-1}\rfloor$, including the guard bit. The rounded
magnitude is $\lfloor(g+1)/2\rfloor$ and $g+1\le2^{p+1}\le2^{63}$.

The kernel checks that the actual product is odd and $2\le s\le64$
before taking this shortcut. The guard then lies in the low word and
bit zero supplies a nonzero sticky bit. Ordinary inputs satisfy $s\le p$.
For an even internal product, a higher guard, or $s\le1$, the full
finisher examines the discarded bits and handles ties. For example,
at three bits $3\cdot6=18$ lies halfway between $16$ and $20$ and
rounds to $16$ under nearest-even. Context multiplication keeps its own
precision and rounding rules.

**Rounding a four-word intermediate.** When shifting right by at least 64 bits, locate the word that contains the rounding bit. That word and the next two cover the rounding bit and up to 128 retained bits. If the rounding bit is at the top of its word, the next two words are already aligned. Otherwise one shift joins each adjacent pair. Lower bits still determine the sticky bit when a rounding decision or the inexact flag needs it.

For a two-word product let $B=2^{64}$. A single word product is at most $(B-1)^2$, so its high word is at most $B-2$. Adding the carry from the low word of each cross product to its own high word cannot overflow. The two adjusted high words are then added with their carry into the highest word.

When the four-word product has a nonzero top word and an odd low
word, rounding to at most 128 bits removes at least 65 bits. The guard
is therefore above the low word and the low bit proves a nonzero tail.
The pair kernel reads the retained window and guard directly. Even
coefficients and shorter products keep the general tie test.

### Finishing a wide result in place

**Problem.** The plain `add`, `mul`, `div` and `sqrt` of operands wider than one word end in a rounding to nearest even. Done on the whole coefficient, it copied the kept bits into a new array, incremented it, and shifted it a second time to strip the trailing zero bits: three passes over the result and an array of the same size each time.

**Choice.** The fast path hands the finisher the magnitude as a limb array $W$ (little-endian, the top limbs may be zero), the exponent of bit 0, the precision, a sticky flag and the rounding direction. With $b = \operatorname{bits}(W)$ and $\sigma = b - p$, the finisher reads the round bit, the last kept bit and (only when the decision needs it, and stopping at the first non-zero limb) the lower bits, decides the increment with the table above, and finds the position $q$ of the lowest set bit of the rounded value without forming it. Let $K = \lfloor W / 2^{\sigma} \rfloor$ be the kept bits.

- No increment: $q$ is the position of the lowest set bit of $W$ at or above $\sigma$, and the coefficient is $W \gg q$.
- Increment: $K + 1$ has as many trailing zeros as $K$ has trailing ones, say $t$, and $(K + 1) \gg t = (K \gg t) \mid 1$ because bit $t$ of $K$ is zero. So $q$ is the position of the lowest zero bit of $W$ at or above $\sigma$ (at most $b$, since bit $b$ is zero) and the coefficient is $(W \gg q) \mid 1$; when every kept bit is set, $q = b$ and the coefficient is $1$, which is $2^p$ stripped. No carry is ever propagated.

The coefficient is then $W \gg q$ written into the same array: the destination index never exceeds the source index, so one forward loop suffices. A result wider than two words keeps the array. The sticky flag stands for "the exact value is $W$ plus an amount in $(0, 1)$ units of bit 0". It is allowed only when $b > p$, and then it changes the decision only through $t$, because the discarded part $d + \varepsilon$ with integer $d < 2^{\sigma}$ and $0 < \varepsilon < 1$ is below, at or above the half $2^{\sigma - 1}$ exactly as $d$ is, except that $d = 2^{\sigma - 1}$ is above it. This is what lets a caller truncate a quotient, a square root or an aligned sum at $p + 2$ bits and pass the rest as one bit.

A certified short product may omit more than one unit of its lowest
word. Its proof places both the approximation and the exact result
strictly between the same consecutive rounding boundaries. The sticky
flag records that open cell. It does not bound the raw error by one bit.

**Why.** Rounding a fresh array in place takes one probe of a few limbs and one shifting loop. The finisher takes the direction as a parameter so that the contextual operations can use it; the plain operators pass round to nearest even. The tests keep the previous finisher and the contextual rounding as references and compare value, sign, exponent and precision bit for bit in every direction, on ties, on all-ones carries and on cancelled leading limbs.

**Who owns the array.** On non-JS targets the kernel passes fresh arrays to the finisher for exact and accepted short products, scaled and accepted short quotients, and packed square roots. The finisher can round those words in place. A general quotient and remainder carry no such guarantee, so rounding a borrowed coefficient first copies its significant words. Tests repeat the operations with shared and distinct operands and check that their words stay unchanged. Only the first `Coeff.used` words are significant. A donated work array can have a longer physical tail, and no later coefficient operation may read that tail as part of the magnitude.

### Division from quotient and remainder

**Problem.** $a/b$ with $a = c_a 2^{e_a}$, $b = c_b 2^{e_b}$ is a rational
$N/D \cdot 2^{e}$ ($N = c_a$, $D = c_b$, $e = e_a - e_b$) whose binary
expansion is usually infinite.

When $D=1$, division changes only the sign and exponent of the
dividend. The general route sends $N$ and $e$ to `binary_round_dyadic`
directly. This also handles the reciprocal of an exact power of two in
`rootn_ctx` without extending a one-bit coefficient to the full precision.
The wide coefficient path can also finish the dividend directly. It
copies the coefficient before any in-place rounding that would shorten it.

**Choice.** First the exact leading exponent: with
$k = \operatorname{bits}(N) - \operatorname{bits}(D)$,
$\lfloor \log_2 (N/D) \rfloor$ is $k$ if $N \ge D 2^{k}$ and $k - 1$
otherwise, one integer comparison. That fixes the target exponent
$\tau = \max(\operatorname{top} - p + 1,\ e_{\min} - p + 1)$, and then one
integer division

$$
N 2^{e - \tau} = q D + r, \qquad 0 \le r < D
$$

gives $q$ directly, and the remainder gives the rounding data:
$f = r/D$, so

$$
g = [\,2r \ge D\,], \qquad t = [\,r \ne 0 \wedge 2r \ne D\,].
$$

In the exact calculation the sign of $2r - D$ determines rounding.
When $e - \tau < 0$, the shift moves to the denominator. For a quotient below one unit, the kernel compares $2N$ with $D 2^{\tau - e}$ without forming the shifted denominator.

**Short division.** On non-JavaScript targets, wide division can use a quotient with guard bits. A trial digit comes from the top three words of the current window divided by the top two words of the normalized divisor. Before using that digit, the kernel checks that the first two words of the window are strictly smaller than the divisor prefix. This keeps the digit in one word and prevents the next step from dropping a nonzero remainder word. If the check fails, or the error bound cannot determine rounding, division falls back to the exact calculation.

The two leading divisor words $d_1,d_0$ stay fixed. With $B=2^{64}$
and $D_2=d_1B+d_0$, the kernel precomputes
$v=\lfloor(B^3-1)/D_2\rfloor-B$. It uses the three-by-two division
algorithm of [Möller and Granlund](https://gmplib.org/~tege/division-paper.pdf)
to obtain a quotient word and a two-word remainder from that reciprocal.
The corrections here concern the leading divisor pair. A separate bound
accounts for the remaining words omitted by short division.

Normalize the scaled numerator $N$ and the $n$-word divisor $D$ by the same shift. To obtain the last digit of the short quotient $Q$, divide the remaining window by $D$ with all but its top two words cleared. The remainder is below $D$. With $B = 2^{64}$, at most $n-1$ rows omit a nonzero part of the product. Each omitted part is less than $B^n$ after shifting. Their sum is less than $(n-1)B^n$, and $D \ge B^n/2$, so $Q-2n < N/D < Q+1$.

For precision $p$, set $m = \operatorname{bitlength}(Q)-p-1$. When $m \ge 32$, the grid of multiples of $2^m$ contains every representable value and midpoint in the binade of $Q$. If $Q \bmod 2^m > 2n$, the exact quotient and $Q$ lie strictly above the same grid point. The next grid point is an integer at least $Q+1$, so neither reaches it. They round alike and both are inexact at precision $p$. This lets the kernel skip the final subtraction and the upper-bound calculation.

For equal lengths of 4 through 16 words, the native x86-64 kernel can
precondition the divisor using the leading reciprocal. It checks the
predicted carry of each digit. On success the interval for the scaled
quotient has width at most $n+2$ units. The [integer kernel
design](internal/binary_kernel.md) derives the bound and its conversion to
the coarser grid used for directed endpoints. A failed trial leaves the
ordinary short and exact division paths available.

**Directed endpoint division.** `Binary::div_endpoint` uses the requested
rounding direction in the default exponent range. When the target precision
equals the larger input precision, non-JavaScript backends try the one-word
kernel through 60 bits, the two-word kernel from 61 through 128 bits and the
coefficient kernel above 128 bits. The method calls `div_ctx` on JavaScript,
when the target precision differs from the larger input precision or when
the kernel declines the operands. This covers signed zeros, infinities,
NaNs and exponents near the range limits.

The one-word kernel `binary_word_div_with` retains at least $p+2$ quotient
bits and appends a sticky bit indicating whether the remainder is nonzero.
`BinaryFinishResult` lets the same rounding decision supply either the
endpoint alone or the value and flags for `div_ctx`.

For eligible 53-bit divisions and endpoints, assume hardware returns $x/y$ or an
adjacent binary64 value $m2^{-s}$. For any power of two $P>x/y$, either $Py\ge x+1$
or $x/P\le y-1$, so $x/y\le P(1-2^{-53})$ and the estimate stays below $P$.
The signed residual $R=x2^s-ym$ satisfies $|R|<y<2^{53}$. Its sign guides directed
rounding. For nearest-even, step toward $x/y$ if $2|R|>y$. A dyadic quotient is
exact here. Hardware division and square root can still set the host inexact flag.

**Testing for an integer quotient.** On non-JavaScript targets, the coefficient path of `div_ctx`
can test divisibility before scaling up $N$. For a bit-length gap $63 \le k < 512$, set $m = \lfloor
(k+8)/64 \rfloor$. The test applies when the packed division at scale zero is available and $D$ has
at least three words and more than $m$ words. For a 512-bit divisor the largest eligible gap is 503.
A gap of 504 would require nine divisor words, so the path uses long division in two stages.

Since $D$ is odd, the low $m+1$ words of $N$ and $D$ determine a unique candidate $Q$ modulo
$2^{64(m+1)}$ with $D Q$ congruent to $N$. An integer quotient has at most $k+1$ bits, so the word
above its low $m$ words must fit in $h = \max(0,k+1-64m)$ bits. The choice of $m$ leaves at least
eight bits to check even near a word boundary. When $h=0$ the whole extra word must vanish. For
$m=1$ two scalar words suffice. Every candidate that passes still needs the full product check $D Q
= N$, since a change to $N$ above the inspected words leaves the candidate unchanged.

Outside that window, first divide with up to 63 shift bits and one extra bit.
Since the divisor is odd, a zero remainder proves exactness at every larger scale.
Otherwise continue from the remainder for the remaining whole words.
The quotient's low bit and the final remainder together record inexactness.

### Square root from an integer root and a midpoint test

**Problem.** $\sqrt{c 2^{e}}$ is irrational unless $c 2^{e}$ is a square.

**Choice.** The leading exponent is $\lfloor \operatorname{top}(x)/2 \rfloor$
(floor division), which fixes $\tau$ as above. Write the radicand as
$X = c\, 2^{e - 2\tau}$, so $\sqrt{x} = \sqrt{X}\, 2^{\tau}$. An exact integer
square root gives $s = \lfloor \sqrt{X} \rfloor$ with remainder $X - s^2$;
the root is exact iff the remainder is zero. Otherwise the rounding data
come from the midpoint $s + \frac12$:

$$
\sqrt{X} \gtrless s + \tfrac12 \iff X \gtrless \bigl(s + \tfrac12\bigr)^2 \iff 4X \gtrless (2s+1)^2,
$$

an exact comparison of integers (with the power of two moved to the other
side when $X$ is fractional). So $g = [4X \ge (2s+1)^2]$ and
$t = \neg\text{exact} \wedge [4X \ne (2s+1)^2]$. When $X$ is an integer the
right side is odd and the left even, so the root is never exactly a midpoint;
this is the classical fact that $\sqrt{x}$ of a $p$-bit number is never a
$(p+1)$-bit midpoint.[^muller-sqrt] The equality branch is still kept,
because an operand with more bits than the context precision can make
$\sqrt{X}$ an exact midpoint (for example $\sqrt{9/4} = 3/2$ rounded to one
bit).

**Compact roots.** For a 53-bit root, set $k=\lfloor(\log_2 a)/2\rfloor$ for the integer radicand $a$.
For a hardware significand $m$, form $R=a2^{104-2k}-m^2$. The nearest test $-m<R\le m$ compares the low word of $R+m-1$ with $2m$.
Only $a=2^{54}-2$ can round into the next binade. There $m=2^{52}$ and the low word of $R$ represents $-2m$, so the test fails.
On failure or for directed rounding, use the candidate's scale, where $|R|\le 2m$. The sign of $R$ guides directed rounding.
For nearest rounding, step up for $R>m$ and down for $R\le -m$. At $m=2^{52}$ the lower spacing halves, so step down for $R\le -m/2$.

For a one- or two-word input, scale to 255 or 256 bits, making the
remaining exponent even. In base $B=2^{64}$, write $N=UB^2+V$ with
$V$ either zero or $B^2/2$. Take the integer root $h$ of $U$ and
write $U=h^2+r$. Divide $(rB+V/B)/2$ by $h$ to get a trial digit $q$
and a remainder $u$. The identity

$$
N-(hB+q)^2=2uB-q^2
$$

decides whether to decrement $hB+q$. For $q<B$ the error lies strictly
between $-(2(hB+q)-1)$ and $2(hB+q)+1$. For the exceptional $q=B$
the floor is $(h+1)B-1$. With floor $t$, the exact root is above
$t+1/2$ precisely when $N-t^2>t$. The implementation compares the
residual with that threshold and passes guard and sticky bits to the
pair finisher. It never forms the full 256-bit square.

**Wide roots rounded to nearest.** On targets other than JavaScript, `Binary::sqrt` can shorten the last division when the scaled radicand $N$ is integral and its floor root has exactly $p$ bits. The guarded short division requires $192\le p\le32768$ and $64\mid p$. Set $B=2^{64}$, $k=\lfloor p/128\rfloor$, $n=p/64-k$, $X=B^k$, $R=B^n$ and $U=RX=2^p$. The exact high root $h$ and remainder $r$ give

$$
N=(h^2+r)X^2+a_1X+a_0,\qquad 0\le a_0,a_1<X,\qquad 0\le r\le 2h.
$$

For high roots of at most 32 words the kernel extends the leading two
root words one digit at a time. To describe one step, write the current
remainder as $r=2F+b$, with $b\in\{0,1\}$, and append words $u,v$ of
the radicand. Define

$$
D=FB+\lfloor(bB+u)/2\rfloor,\qquad
x=\lfloor((u\bmod 2)B+v)/2\rfloor.
$$

The next root digit $q$ satisfies $hq\le D$. Using only the leading two
words of $h$ gives an upper trial. For a trial that fits one word, the
new half remainder is

$$
DB+x-qhB-\lfloor(q^2+1-(v\bmod 2))/2\rfloor.
$$

Set $t=\lfloor q/2\rfloor$. The last term equals $qt+e$, where $e=0$
for even $q$ and $e=t+1-(v\bmod 2)$ otherwise. If $x\ge e$, use $x-e$
as the low word and append $t$ to $h$. Otherwise use $x-e+q$ and
append $t+1$. Both choices fit a word and reduce the calculation to one
multiply-subtract row. A negative residual or a trial wider than one
word sends the caller to the exact path. Otherwise the digit is exact,
and $(v-q)\bmod 2$ retains the missing bit.

For longer prefixes the recursive path shares the private scaled
radicand, root and scratch arrays. The final short division reads only
the upper $k+3$ words of $(rX+a_1)B/2$ and writes each quotient digit
over its last consumed input word. Every exact root starts with the
root of its high block because $h^2X^2\le N<(h+1)^2X^2$. The leading
two words therefore stay fixed once available. Their reciprocal serves
all subsequent divisions.

Short division with one guard word returns $Q=qB+f$, with $0\le q<X$, $0\le f<B$ and $Q-2n<B(rX+a_1)/(2h)<Q+1$. For $S=hX+q$ and $D=N-S^2$ this gives

$$
\frac{D}{U}=2\frac{h}{R}\left(\frac{f}{B}+e\right)+\frac{a_0}{U}-\frac{q^2}{U},
\qquad -2n/B<e<1/B.
$$

Take $T=2^{30}$, $a=\lfloor Th/R\rfloor$, $b=\lfloor Tf/B\rfloor$ and $v=\lfloor Tq/X\rfloor$ if $R=X$, or $v=0$ otherwise. Then $a\le TS/U<a+1$ and

$$
z-8<TD/U<z+8,\qquad z=\left\lfloor(2ab-v^2)/T\right\rfloor.
$$

In these scaled units the product loses less than four units to truncation and the square less than two. When $R>X$, the omitted square is below $T/B$. Together the low block and division error cost less than one unit since $n\le256$. The final floor costs less than one more. The bounds must first establish $S-1<\sqrt N<S+1$. An integer radicand cannot equal a squared half-integer, so comparison with the squared midpoints gives $S-1$ for $D\le -S$, $S+1$ for $D>S$, and $S$ otherwise.

A declined division, an uncertain comparison or an adjustment crossing a word boundary restarts from the original coefficient with exact division. Wider whole-word roots use that route directly. Its uncapped outer quotient can still avoid the full square. With $q=\lfloor(rX+a_1)/(2h)\rfloor<X$ and $S=hX+q$, the partial remainder $P=N-S^2+q^2$ equals $(2\rho+\beta)X+a_0$, where $\rho$ is the remainder after halving the dividend and $\beta$ the discarded bit. Since $0\le P<2hX$ and $q^2<X^2\le2hX$, the estimate $S$ equals $\lfloor\sqrt N\rfloor$ or exceeds it by one.

Since $M=R/T$ is even, $2\rho\bmod M\le M-2$ and $\beta+a_0/X<2$, so $\lfloor TP/U\rfloor=\lfloor2\rho/M\rfloor$. For $R=X$, the scaled square $Tq^2/U$ lies in $[c,c+3)$ with $c=\lfloor v^2/T\rfloor$. For $R>X$ it is below $T/B$. A capped quotient, unresolved comparison or adjustment crossing a word boundary requires the full square and remainder.

**One-word inputs.** On non-JavaScript targets, `sqrt_ctx` can round a positive normal result directly for $p\le60$. Scale the radicand to an integer $N$ of at least $2p-1$ bits, keeping the residual exponent even. For a truncated binary64 estimate $1\le q\le2^{53}$, compute $D=N-(q-1)^2$. If $0\le D<4q$, the integer root is $q-1$ for $D<2q-1$ and $q$ otherwise. Outside this bracket use a Newton step and exact square comparisons, falling back to the general path if necessary.

The certified integer root $r$ has at most 60 bits, so $0\le N-r^2\le2r$ fits in one word. If $r$ has exactly $p$ bits, rounding to nearest increments it precisely when $N-r^2>r$. When $r$ has extra bits, the discarded bits and the remainder distinguish a tie from a value just above it. Directed rounding uses the same exactness test.

[^muller-sqrt]: Muller et al., *Handbook of Floating-Point Arithmetic*,
    §5.3 and §7.6.

### Exponent range, overflow and underflow

**Overflow** is decided on the rounded value: if the rounded result has
$\operatorname{top} > e_{\max}$, the operation overflows, which is the rule of IEEE 754-2019 7.4: overflow is
judged on what the rounded result would be if the exponent range were unbounded. From the rounding table this happens at
the thresholds

$$
\begin{aligned}
\text{RNE, RNA:}\quad & |r| \ge 2^{e_{\max}}\bigl(2 - 2^{-p}\bigr) = \Omega + \tfrac12 \operatorname{ulp}(\Omega), \\
\text{RU for } r>0, \text{ RD for } r<0:\quad & |r| > \Omega, \\
\text{RZ, and RU for } r<0, \text{ RD for } r>0:\quad & \text{never to } \infty,
\end{aligned}
$$

because a value in $(\Omega, \Omega + \frac12\operatorname{ulp})$ rounds to
nearest down to $\Omega$, while the tie $\Omega + \frac12\operatorname{ulp}$
goes to the even neighbour $2^{e_{\max}+1}$, which lies outside $F$. An
overflowing result is $\pm\infty$ for the first two groups and $\pm\Omega$ for
the third, always with `overflow` and `inexact`. In binary16,
$\Omega = 65504$ and $\frac12\operatorname{ulp}(\Omega) = 16$:

```moonbit
///|
test "binary16 overflow threshold under nearest rounding" {
  let ctx = @binary.BinaryContext::binary16()
  let (below, below_flags) = @binary.Binary::from_int(65519).apply_ctx(ctx)
  let (at, at_flags) = @binary.Binary::from_int(65520).apply_ctx(ctx)
  inspect("\{below} \{below_flags.overflow()}", content="2047p5 false")
  inspect("\{at} \{at_flags.overflow()}", content="inf true")
}
```

**Tininess.** A nonzero result is tiny when it lies strictly between
$\pm 2^{e_{\min}}$. IEEE 754-2019 (clause 7.5) allows two readings, and
`TininessDetection` selects one:

$$
\text{before rounding: } |r| < 2^{e_{\min}}; \qquad \text{after rounding: } |\circ_{p,\infty}(r)| < 2^{e_{\min}},
$$

where $\circ_{p,\infty}$ rounds to $p$ bits with an unbounded exponent range.
Rounding to $p$ bits can raise the leading exponent by at most one.
For division and square root the finalizer therefore needs a second split
only for inexact results with $\operatorname{top}(r)=e_{\min}-1$ under the
after-rounding rule. Strictly below $2^{e_{\min}-p}$, half the least positive
value, the sign and rounding direction already determine the result.
Equality still goes through the full rounding step to distinguish ties.
The two readings differ only for $r$ just below $2^{e_{\min}}$
that rounds up to it at $p$ bits: for binary16, $r = 2^{-14} - 2^{-27}$ is
tiny before rounding but rounds at 11 bits to $2^{-14}$, which is not tiny.

**Underflow flag.** Under default exception handling the underflow flag is
raised for a tiny result only when it is also inexact. The finalizer returns
no flags at all for an exact result, so an exact subnormal (for example any
subnormal difference, as shown above) raises nothing. The `binary16` product
$2^{-14} \times (1 - 2^{-11})$ shows the full rule: the exact result
$2^{-14} - 2^{-25}$ is tiny under both readings, lies halfway between two
subnormals of spacing $2^{-24}$, rounds to the even neighbour $2^{-14}$, the
smallest normal, and raises `underflow` and `inexact`, although the encoded
result `0x0400` is normal.

```moonbit
///|
test "underflow is raised for a tiny inexact result that rounds to normal" {
  let format = @binary.BinaryInterchangeFormat::Binary16
  let smallest_normal = @binary.BinaryInterchange::from_hex("0400", format)
    .unwrap()
    .to_binary()
  let below_one = @binary.BinaryInterchange::from_hex("3BFF", format)
    .unwrap()
    .to_binary()
  let (product, flags) = smallest_normal.mul_ctx(below_one, format.context())
  inspect(product.to_interchange(format).0.to_hex(), content="0400")
  inspect("\{flags.underflow()} \{flags.inexact()}", content="true true")
}
```

**Far below the range.** A result certainly smaller than $\eta/2$ in
magnitude (decided from exponent bounds without forming it, for example
$2^{-10^9} \cdot 2^{-10^9}$) rounds to $\pm 0$ or $\pm\eta$ according to the
direction, with `underflow` and `inexact`. A result certainly above the range
goes to the overflow result.

**Exact results in the subnormal range.** An elementary function whose exact
result is the dyadic $m \cdot 2^{n}$ ($2^{n}$ for `exp2` of an integer, the
exact power of `pow` with a dyadic result) passes it to the finalizer as the
pair $(m, n)$. It does not build a `Binary` first: a `Binary` made from
$(1, n)$ at one bit has its smallest value at $2^{e_{\min}}$, so $2^{n}$ with
$n < e_{\min}$ was flushed to zero before any context could round it, although
it is exactly representable at $p \ge 2$. The after-rounding rule uses
$\circ_{p,\infty}$ with no exponent range at all, not a context given by its precision alone,
which still has gradual underflow at the implementation limit
$2^{e_{\min}}$.

**One layer for the new recommended functions.** The defects of the range
audit (an exact power of two flushed by a one-bit `Binary::make`, a shortcut
returning before a signaling NaN is seen, a context given by its precision alone used as a
range-free rounding) were each a pattern that a function could write again.
`exp2m1`, `exp10m1`, `log2p1` and `log10p1`, and the families that follow in
[#235](https://github.com/Luna-Flow/floating/issues/235), therefore take four
decisions from one internal file (`elementary_range.mbt`): the NaN and pole
results (`binary_nan_unary`, `binary_pole_result`, a signaling NaN first); an
exact result rounded as a dyadic by the finalizer, never built as a
`Binary` (`binary_integer_result`, `binary_pow2_minus_one_integer`); the
overflow decision of $b^x - 1$ from certified bounds of $\log_2 b$
(`binary_positive_exp_minus_one_overflow`, including the window
$x \log_2 b \in [e_{\max} + 1, e_{\max} + 2)$ and, for base 2,
$x > e_{\max} + 1$ with $x - (e_{\max} + 1) \ge 2^{-(e_{\max} + 1) + 1}$);
and one Ziv driver (`binary_ziv_round`). For an integer $n$ with $n \ge p + 2$
the value $2^n - 1$ lies in the open interval between the midpoint under $2^n$
and $2^n$, where every value rounds alike in each direction, so a
representative of the same binade stands for it and the huge integer is never
formed; below $p + 2$ bits it is exact or a tie and is rounded as it is.

**Exact `log10p1` results.** For a nonzero dyadic $x$, an integral
$\log_{10}(1+x)$ requires $x=10^k-1$ with $k>0$. This is an odd positive
integer, so the normalized exponent must be zero. Only
$k=\operatorname{ctz}(x+1)$ is possible. If $t=\lfloor\log_2(x+1)\rfloor$, then
$3k\le t<4k$ is necessary. The code checks
$\lfloor t/4\rfloor<k\le\lfloor t/3\rfloor$ before forming $5^k$, avoiding
overflow in the size test. It returns $k$ through `binary_integer_result` only
if $(x+1)/2^k=5^k$.

**Saturation near one.** For `expm1`, `exp2m1`, `exp10m1` and `tanh`, a finite
magnitude $1-d$ with $0<d<2^{-(p+1)}$ exceeds the midpoint between $1$ and its
predecessor. Both nearest modes give magnitude $1$. Rounding inward (toward
smaller magnitude) selects the predecessor of $1$ in the target format, which
is $1-2^{1-p}$ when $e_{\min}=0$ and $1-2^{-p}$ otherwise. At $e_{\min}=0$ the
exact magnitude is tiny. After rounding, tininess uses the unrestricted $p$-bit
result, which lies below $1$ only for inward rounding.

`rsqrt`, `compound` and `powr` (second family of
[#235](https://github.com/Luna-Flow/floating/issues/235)) reuse existing
rounding and range decisions after the special cases of 9.2.1. $1/\sqrt{x}$
uses `rootn(x, -2)` and $x^y$ for $x>0$ uses `pow`. For $(1+x)^n$, `compound`
uses `pown` when it constructs the exact sum within a working width of $2^{26}$
bits.

For $0<|nx|<2^{-(p+9)}$, the exact factor is $1+\delta$ with
$|\delta|<2^{-(p+8)}$ and the sign of $\delta$ equal to that of $nx$. It rounds
like $1\pm2^{-(p+3)}$ on the same side of $1$. The shortcut passes this
surrogate to `binary_round_dyadic`, preserving the target spacing and both
tininess rules even when $e_{\min}=0$.

`asinpi`, `acospi`, `atanpi` and `atan2pi` (third and last family of
[#235](https://github.com/Luna-Flow/floating/issues/235)) are
$\operatorname{asin}(x)/\pi$, $\operatorname{acos}(x)/\pi$,
$\operatorname{atan}(x)/\pi$ and $\operatorname{atan2}(y, x)/\pi$: the existing
certified enclosures of the angle divided by a certified enclosure of $\pi$,
rounded by the Ziv driver. By Niven's theorem the only exact (dyadic) values are
the constants of 9.2.1 and $\operatorname{atanPi}(\pm 1) = \pm 1/4$,
$\operatorname{atan2Pi}(\pm a, \pm a) = \pm 1/4, \pm 3/4$, which are rounded as
dyadics; $1/6$, $1/3$ and $2/3$ are rational but not breakpoints, so the loop
terminates on them. The range hazards are anchors, decided before the loop by
`binary_tiny_argument_result` from a certified distance: $\operatorname{atanPi}(x)
= \pm(1/2 - \delta)$ with $\delta < 2^{-t}$ for $|x| \ge 2^t$, $t \ge p + 8$;
$\operatorname{acosPi}(x) = 1/2 \mp \delta$ with $\delta < |x|/2$ for a tiny
$|x|$; and $\operatorname{atan2Pi}(y, x)$ at $\pm 1/2$ ($D \ge p + 8$) and $\pm 1$
($D \le -(p + 8)$, $x < 0$), where $D$ is the difference of the leading-bit
exponents, so that the ratio $y/x$ (whose exponent can be $\pm 2^{31}$) is never
formed. For $x > 0$ and a ratio so small that $t/\pi$ lies below a quarter of the
smallest subnormal the result is the tiny nonzero result of the direction.
Everything else is the enclosure $\operatorname{atan}(t)/\pi$ (or
$1 - \operatorname{atan}(t)/\pi$) at a working precision above the operands'.

### Handover: the range layer and how to add a function

The recommended functions of 9.2 are three families on one layer
(`library/src/binary/elementary_range.mbt`) and the helpers it builds on
(`binary_round_dyadic` and `binary_round_precision_only` in
`context_arithmetic.mbt`; `binary_certified_inexact_target_rounding`,
`binary_inexact_inner_endpoint` and `binary_tiny_argument_result` in
`elementary_certified.mbt`). Their purpose is to make the defect class of the
range audit ([#271](https://github.com/Luna-Flow/floating/issues/271) to
[#316](https://github.com/Luna-Flow/floating/issues/316)) impossible to write
again: `Binary::make(c, e, w)` at a width $w$ flushes every value below
$2^{e_{\min} - (w - 1)}$, so a result or a helper value must never be built that
way; exact results are rounded as dyadics, and a value that clusters at a
representable anchor is decided by its certified distance to it.

The layer exposes (all internal):

| name | use |
| --- | --- |
| `binary_nan_unary(value, context)` | NaN operand: quiet NaN, `invalid` for a signaling one; call first |
| `binary_pole_result(negative, context)` | $\pm\infty$ with `divideByZero` |
| `binary_integer_result(n, context)` | an integer result rounded as a dyadic |
| `binary_pow2_minus_one_integer(n, context)` | $2^n - 1$ for any integer $n \ne 0$ |
| `binary_saturated_unit(negative, context)` | $\pm(1-d)$ for $0<d<2^{-p-1}$, with the target predecessor and both tininess rules |
| `binary_positive_exp_minus_one_overflow(...)` | certain overflow of $b^x - 1$ from certified $\log_2 b$ |
| `binary_ziv_round(operation, context, bounds_at)` | the Ziv driver: `bounds_at(work)` returns a certified enclosure of an inexact result |
| `binary_round_dyadic(negative, coefficient, exponent, context)` | an exact value, both tininess rules, overflow, subnormals |
| `binary_round_precision_only(...)` | the $p$-bit rounding with no range (for after-rounding tininess) |
| `binary_tiny_argument_result(anchor, above, scale, context)` | a result within $2^{scale}$ of a representable anchor, above or below it, decided by direction |
| `binary_tiny_nonzero_result(negative, context)` | a nonzero result below a quarter of the smallest subnormal |

(1) To add a function, write the special-value table of 9.2.1 and Table 9.1
from the PDF text and quote it in the file header and the tests. (2) Check a
NaN first (`binary_nan_unary`), a signaling NaN before any shortcut. (3) List the
exact results (by Niven-type arguments or direct algebra) and return them
through `binary_round_dyadic`. (4) Find the anchors and the ranges that cluster
(a tiny or huge argument, an extreme ratio) and decide them with
`binary_tiny_argument_result` with a proved bound on the distance. (5) Write
the enclosure for `binary_ziv_round`, using the exact input or directed bounds
on it, with the result known to be inexact. (6) Add the
`try_*_ctx`, `*_ctx` and plain forms, the `BinaryChecked` wrappers and the
`mpfr_expr` operation. (7) Test against a model that does not use the code under
test (an exact rational, an anchor table, the result at precision $p + 150$), at
the subnormal limit of the implementation and of a few bounded formats, in every
rounding direction and both tininess modes. (8) Add the MPFR operation to
`tools/generate_mpfr_random_oracle.c` as a new family appended after the existing
operations (the rows of older families stay byte for byte), generate range
boundary rows in `tools/range_boundary_rows.py`, run 1,000,000 native and 100,000
cases on each other backend and the boundary sweep, and add a few boundary rows
to `testdata/binary/random-regressions.txt`. (9) Document the function, its
evidence and, for a defect of the oracle, the finding.

The oracle is not the specification. Findings about MPFR 4.2.2 (Homebrew bottle,
arm64) made while doing this, each documented in `testdata/binary/README.md`:
`mpfr_sqrt` returns a wrong ternary value or a result on the wrong side for some
odd-exponent operands near the output precision (the generator checks every
`sqrt` row with an exact product and draws again); `mpfr_compound_si` is not
correctly rounded for a negative $n$ in the directed modes nor near the ends of
the exponent range (the generator rounds the exact rational with
`mpfr_set_q`; the library was right in every one of 2,017 rows proved by
independent rational arithmetic); `mpfr_rec_sqrt(-0)` is $+\infty$ by MPFR's own
convention where 9.2.1 says $-\infty$ (the expected value follows the standard);
`mpfr_atan2pi` takes time that grows with the exponent difference of its
operands (not a wrong answer: rows over 100,000 binades apart are not
generated).

### Signed zeros and NaNs

An exact zero sum $a + b = 0$ with $a, b$ of opposite sign is $+0$ in every
direction except RD, where it is $-0$; $(-0) + (-0) = -0$ (clause 6.3).
Products and quotients take the exclusive-or of the signs. A NaN operand
yields the first NaN operand, quieted, with its sign and payload
(clause 6.2.3 allows any input NaN), and `invalid_operation` is raised exactly
when an operand is a signaling NaN or the operation is invalid on its own
($\infty - \infty$, $0 \cdot \infty$, $0/0$, $\infty/\infty$,
$\sqrt{x<0}$, $\operatorname{remainder}(\infty, y)$,
$\operatorname{remainder}(x, 0)$). Flags are values: `combine` is the
bitwise OR, so the flags of a computation form a commutative idempotent
monoid and can be accumulated in any order, which a global sticky register
cannot offer to concurrent code.

The elementary functions take the signs of their special values from
IEEE 754-2019 9.2.1, which reads the sign of a zero operand: for example
$\operatorname{atan2}(\pm 0, -0) = \pm\pi$ but $\operatorname{atan2}(\pm 0, +0) = \pm 0$,
$\operatorname{tanpi}(n)$ has the sign of
$\operatorname{sinpi}(n)/\operatorname{cospi}(n)$, and $(-0)^y$ and
$(-\infty)^y$ are negative exactly for an odd integral $y$.

### Classes of a value

IEEE 754-2019 clause 5.7.2 defines `class(x)` with ten values, which the
`def` package spells as `IeeeClass`. Zeros, infinities and NaNs are read from
the stored class and sign (a signaling NaN is the flag the value keeps). The
normal/subnormal split is the one rule of clause 3.4: a nonzero finite $x$ is
normal when $2^{e_{\min}} \le |x|$, that is when the exponent of its leading
bit is at least $e_{\min}$, and subnormal otherwise. A `Binary` stores no
$e_{\min}$ (it has only a precision), so `class_of`, `is_normal` and
`is_subnormal` take the `BinaryContext`, the same way `Decimal` takes a
`DecimalContext`. The exponent $e$ is computed from the coefficient's
bit length and the exponent, so the test is exact and independent of the
precision; no rounding happens and no flag is raised. `is_finite`,
`is_infinite` and `is_nan` need no context. `class_of` is a total function: the
ten classes partition every `Binary`, and `class_name` of `decimal_gda` is the text of
the same partition for its `Decimal`.

### Format conversion

`convert_format` is `apply_ctx` in the destination format's context, so the
conversion inherits the one rounding step of the dyadic finalizer: a destination
with at least the precision and range of the source is exact (the value
needs at most $p_{\text{source}} \le p_{\text{destination}}$ bits and its exponent
is inside the wider range), and a narrower one rounds once, with the flags of
clause 7. The only extra step is the payload of a NaN: `apply_ctx` keeps the
whole payload of a `Binary` only for a context of at least the same
precision (a NaN of precision $p$ has $p - 2$ payload bits, so every operation
and constructor that delivers a NaN at another precision truncates, 6.2.3), and
a format holds $p - 2$ payload bits below the
quiet bit, so the payload is masked to its low bits, which makes the result the
value that decoding `to_interchange` returns and keeps the clause 6.2.3
round trip (narrower to wider to the same narrower format) exact. The
independent oracle is Berkeley TestFloat: all twelve pairs among binary16, 32,
64 and 128 in the gate, five rounding directions and both tininess rules for
the narrowing pairs; a widening pair does not round, so it is one task.

### Far-apart operands in addition

**Problem.** $2^{10^9} + 2^{-10^9}$ is exact as a dyadic number, but forming
it needs a two-billion-bit coefficient.

**Choice.** When the leading exponents differ by more than $p + 3$, the sum
is formed on the grid with unit $\upsilon = 2^{e(\text{high}) - p - 3}$, where
$e(\text{high})$ is the exponent of the last bit of the larger operand, so
$\upsilon \le 2^{\operatorname{top}(\text{high}) - p - 3}$. The larger operand
$H\upsilon$ is exact on that grid; of the smaller operand only the integer
part $L$ of its value in units $\upsilon$ enters, and if anything below
$\upsilon$ was discarded the magnitude becomes $2(H \pm L) + 1$ (for
subtraction $2(H - L - 1) + 1$) in units of $\upsilon/2$, that is, one sticky
bit at the half unit.

**Why it is exact for rounding.** The result has
$\operatorname{top} \ge \operatorname{top}(\text{high}) - 1$, because the
smaller operand is below $2^{\operatorname{top}(\text{high}) - p - 2}$. The
last retained bit of the rounded result therefore has position at least
$\operatorname{top}(\text{high}) - p$ (more on the subnormal grid), and its
round bit at least $\operatorname{top}(\text{high}) - p - 1$. The true sum
and the substitute both lie strictly inside the same open interval
$\bigl((H \pm L)\upsilon, (H \pm L + 1)\upsilon\bigr)$ (or are equal when
nothing was discarded), and that interval lies between two consecutive
multiples of $\upsilon \le 2^{\operatorname{top}(\text{high}) - p - 3}$, at
least two bit positions below the round bit. So $q$ and $g$ agree, and $t$ is
set in both cases exactly when something nonzero was discarded. The argument
does not need the larger operand to have at most $p$ bits. For subtraction,
$H - (L + \varepsilon) = (H - L - 1) + (1 - \varepsilon)$ with
$0 < 1 - \varepsilon < 1$, so the same substitution applies to the borrowed
form. The complete argument, including the subnormal shift, is in the
attachment below.

### Adding one or two words

Let $d$ be the absolute difference between the two stored exponents.
Factor out the smaller power of two. If both coefficients have at most
$p$ bits, their aligned sum or difference has at most $p+d+1$ bits.
The one-word kernel checks the actual coefficients against $p$, including
when an internal value carries a precision label smaller than its width.

For $p+d\le62$, take the sign relative to the left operand. Negate the
right coefficient for unlike signs, then shift whichever operand has
the larger exponent by $d$. Both aligned magnitudes are below $2^{62}$,
so the exact signed sum fits in a 64-bit integer. Round its magnitude
with the requested policy. The rounded magnitude is at most $2^{63}$,
which fits in the unsigned word used to remove trailing zeros. Exact
cancellation uses the contextual zero-sign rule, including negative
zero under rounding toward negative infinity.

For larger alignments with $d\le62$, factor out the sign of the operand
with the larger exponent. Compute $x2^d \pm y$ in two words. If the
difference is negative, its magnitude is at most $y$ and fits in the
low word. Both paths use integer rounding even at $p=53$. A conversion
to binary64 or a hardware addition can follow a different rounding
direction selected by the calling thread. For example, $2^{53}+3$
rounds to $2^{53}+4$ under nearest-even and to $2^{53}+2$ under
rounding toward zero. Rewriting the sum as $(2^{53}+2)+1$ changes
the gap between the stored exponents from 53 to one. Both alignments
must give the same answer under each rounding direction.

The extended integer path drops at most $d+1\le63$ bits, all in the
low word. For a cut of $s$ bits, put $U=2^s$. The guard mask is
$\lfloor U/2\rfloor$ and the mask below it is $\lfloor(U-1)/2\rfloor$.
Testing the low word against the second mask gives the sticky bit even
for an internal coefficient that still has trailing zeros. Both masks
vanish at $s=0$.

For two-word inputs the integer kernel aligns one coefficient in three
words. The shifted coefficient must fit 191 bits. A shift of at most 63
bits meets this bound automatically. The other operand uses at most 128
bits, so the exact sum is less than $2^{191}+2^{128}$. A negative
difference has magnitude less than $2^{128}$. Its third word is all
ones in two's complement, distinct from every nonnegative sum.
Subtracting a pair adds its complement plus one. If the low word of the
subtrahend is zero, that one carries into the middle word, even when
adding the negated low word produces no wrap. These bounds apply at
every destination precision.

If all discarded bits and the first retained one (or first retained
zero when rounding up) lie in the lowest word, a single right shift and
setting the lowest bit produce the rounded odd coefficient. Other cases
use the full finisher or a wider kernel.

### Comparing shifted coefficients

Before allocating a shift, `binary_compare_shifted` compares the two bit lengths plus their signed shifts in 64-bit arithmetic. Zero is handled separately. If the leading positions agree, the relative shift equals a difference of bit lengths and fits in 32 bits.

On non-JS targets, aligned comparison reads the significant words of both coefficients without a temporary array. For a relative left shift $64q+r$ with $0 \le r < 64$, word $i$ uses word $i-q$ shifted by $r$ and the high $r$ bits of word $i-q-1$. The scan starts at the high end and stops at the first difference. A whole-word shift reads one word at a time. If all shared words agree, the low $q$ words on the unshifted side must be checked against zero. Raw coefficients may be even. JavaScript uses host integer operations.

### One aligned pass for the sum of wide operands

**Problem.** The plain `add` of two coefficients wider than one word aligned each operand with a shift into a new array, added or compared and subtracted into a third, and then rounded: about ten passes over arrays of the size of the sum and six allocations, although the result needs $p$ bits.

**General window.** Let $X$ have the larger leading exponent, $t = \operatorname{top}(X) + 1$, and let $Y$ be the other operand. Write $e_X, e_Y$ for the exponents of their lowest bits. Set $K = p + 3$ and $E = \min(e_X,e_Y)$. Size the window using the lower bound $B$ and reserve one bit for a carry.

$$
B = \max(E,t-K), \qquad n = \lfloor (t - B) / 64 \rfloor + 1.
$$

Bit zero of the window has weight $2^L$. When $t-E < 64n$, choose $L=E$. Both operands then fit exactly, one operand needs no shift, and a bit remains for the carry. Otherwise choose $L=B$ and keep the original rounding window. This choice never allocates another limb.

Thus $n\le\lfloor(p+3)/64\rfloor+1$ for every exponent gap. The
general window checks both coefficient widths against $p$. This keeps
$X$ whole since $e_X\ge t-p>t-K$. A single pass reads the shifted
operands and writes the window of $X\pm Y$.

If $Y$ lies entirely below the window, its nonzero value supplies the
sticky bit without reading any limbs. On a partial cut, inspect the
lowest $L-e_Y$ bits. This count is strictly less than the bit length
of $Y$. An odd coefficient settles the test at the first limb. An
internal coefficient with trailing zeros can lose only zeros, in which
case the tail contributes neither a sticky bit nor a borrow.

In units of $2^L$, write the smaller magnitude as $Y_t+f$ with $Y_t$
integral and $0\le f<1$. For subtraction with $f>0$, the loop borrows
one because $X-(Y_t+f)=(X-Y_t-1)+(1-f)$ in those units. For $f=0$
it subtracts $Y_t$ exactly. The finisher rounds the window in place
using the sticky bit.

**Why the window is enough.** If $Y$ is cut, then $e_Y < t - K$, so its top is below $t - K + p = t - 3$ and the gap between the tops is at least $4$. Then for an addition $W \ge 2^{K-1}$ has at least $p + 3$ bits, and for a subtraction $|X| - |Y| > 2^{t-1} - 2^{t-4} \ge 2^{t-2}$, so $W = X - Y_t - 1$ has at least $K - 1 = p + 2$ bits. By the argument of the finisher (the discarded part is $d + \varepsilon$ with integer $d$ and $0 < \varepsilon < 1$), $p + 1$ bits and the sticky flag decide every rounding direction. If $Y$ is not cut the result is exact. When the tops differ by at most one, the exact difference fits the window ($\min(e_X, e_Y) \ge t - 1 - p$), and any number of leading limbs may cancel: the finisher scans down to the top limb. For equal tops the difference is formed as $\text{left} - \text{right}$ and negated in place when the final borrow is set, so no comparison pass is needed; an all-zero window is the exact zero, which the general path signs.

**Direct normalization.** For two coefficients of at least three words each, let $\delta=e_X-e_Y$. If $0\le\delta<64$ and the leading exponents differ by at least two, the sum or difference can often be written directly as an odd coefficient. First inspect the prefix of the highest word of $X$ above the leading bit of $Y$. For addition a zero in this prefix blocks a carry out. For subtraction a second set bit blocks a borrow from the leading bit. In either case the leading exponent stays fixed.

If this test is inconclusive, truncate both magnitudes on a common grid using at most 63 bits from each highest word. Call the truncated integers $u$ and $v$. Set $h=u+v+1$ for addition and $h=u-v$ for subtraction. The discarded fractions leave either $h-1$ or $h$ on that grid. These have the same bit length unless $h$ is a power of two, in which case the general window handles the pair.

In units of $2^{e_Y}$ let the exact magnitude have $b$ bits. Rounding discards $k=\max(0,b-p)$ bits. For $k<64$ the lowest word determines the rounding direction and the inexact flag. Find the first one at or above bit $k$, or the first zero for an increment. If that bit is at position $q$ in the same word, start the window at $e_Y+q$. Otherwise use the general window.

At position $q$, the exclusive OR of the two aligned input bits and the exact result bit gives the incoming carry or borrow. The window therefore begins with the exact truncated sum or difference. Its lowest bit is already one when rounding leaves the retained part unchanged, and zero when the increment reaches it. Setting that bit gives the rounded odd coefficient in one pass. Both inputs occupy at least three words and their leading exponents differ by at least two, so $b>64$. Even a rounding carry stops at $q<64$, below the leading bit. The result has exactly $b-q$ bits, so `bin_coeff_view` can use the computed word count without scanning the array.

**Equal word counts.** For two $n$-word coefficients with $n\ge3$, order the operands by stored exponent, so $d=e_X-e_Y\ge0$. For $d\le62$, take $u$ and $v$ to be the integer parts of $X 2^d$ and $Y$ in units of $2^{64(n-1)+d+1}$. Each fits 63 bits. The same $h-1,h$ test works for addition and, if $u>v$, for subtraction. It can prove the width even when the leading exponents coincide. A zero or power of two fails the test.

If $q<64$ and the rounded odd coefficient still occupies $n$ words, `bin_limbs_window_sum` writes the low $n$ words of $(X 2^d \pm Y) \mathbin{\mathrm{div}} 2^q$ to a fresh array. Short rows join adjacent words of the sum across the shift by $q$, including the spill from shifting $X$. Long native rows shift both inputs directly to the output grid, using the carry or borrow at $q$ as above. Setting bit zero completes the rounding. When either end of the result is uncertain, the other windows remain available.


**Boundary.** The operands must satisfy the same range test as the other coefficient paths; a far operand costs only the sticky flag. The tests keep the earlier word loops as a test-only copy and compare bit for bit with it and with `add_ctx` and `sub_ctx`, in the sizes, gaps, cancellations and ties of those tests.

### Fused multiply-add

`fma_ctx` forms the product $c_x c_y 2^{e_x + e_y}$ exactly as a value whose
precision equals its own bit length, and passes it to the addition finalizer,
so $x y + z$ is rounded once (clause 5.4.1). The difference from two
roundings is the point of the operation: for $a = \operatorname{RN}(0.1)$ in
binary64, the rounding error $a \cdot a - \operatorname{RN}(a \cdot a)$ is
lost by `mul_ctx` followed by `sub_ctx` (the second operation sees two equal
numbers) but `fma_ctx(a, a, -RN(a*a))` returns it exactly,
$-8.33\ldots \cdot 10^{-19}$. That the result is exact is Dekker's theorem:
the error of a rounded-to-nearest product is itself in $F$ when no underflow
occurs (precisely, when $e_a + e_b \ge e_{\min} - p + 1$ for the exponents of
the last bits of $a$ and $b$, so the exact product lies on the grid of
$F$).[^dekker] If the product exponent leaves the `Int` range, the product
either certainly overflows, or it is so small that it acts as a sticky bit
next to a nonzero addend; the code places a single bit $p + 9$ positions
below the addend's last bit, which by the far-operand argument above rounds
identically. With a zero addend such a product is the tiny result of the
underflow rule.

[^dekker]: T. J. Dekker, "A floating-point technique for extending the
    available precision", *Numerische Mathematik* 18, 1971; Muller et al.,
    §4.4.

### IEEE remainder is exact

**Claim.** If $x, y \in F$ (same precision $p$, same range) and $y \ne 0$,
then $r = x - n y$ with $n = \operatorname{RNE}_{\mathbb{Z}}(x/y)$ lies in
$F$.

**Proof.** Write $x = M_x 2^{q_x}$, $y = M_y 2^{q_y}$ with
$|M_x|, |M_y| < 2^p$ and $q_x, q_y \ge e_{\min} - p + 1$. By the choice of
$n$, $|r| \le |y|/2$. If $n = 0$ then $r = x$. Otherwise $|x/y| \ge \frac12$,
so $|r| \le |y|/2 \le |x|$. Now $r$ is an integer multiple of
$2^{\min(q_x, q_y)}$.

- If $q_x \ge q_y$: $r = k 2^{q_y}$ with $|k| 2^{q_y} \le |M_y| 2^{q_y}/2$,
  so $|k| < 2^{p-1}$.
- If $q_x < q_y$: $r = k 2^{q_x}$ with $|k| 2^{q_x} \le |x| = |M_x| 2^{q_x}$,
  so $|k| < 2^{p}$.

In both cases $|k| < 2^p$, the exponent is at least $e_{\min} - p + 1$, and
$|r| \le \max(|x|, |y|) \le \Omega$, so $r \in F$. $\square$

The implementation never forms $n$, which can have $2^{30}$ bits. With
$X = |x| 2^{-m}$, $Y = |y| 2^{-m}$, $m = \min(q_x, q_y)$ (integers), it
computes $X \bmod 2Y$ by modular exponentiation of $2^{q_x - q_y}$ when
$q_x > q_y$. Writing $X = Q (2Y) + R$, $0 \le R < 2Y$, gives
$\lfloor X/Y \rfloor = 2Q + [R \ge Y]$, so $R$ alone yields both
$X \bmod Y$ and the parity of $\lfloor X/Y \rfloor$, which is all the
ties-to-even choice of $n$ needs. The exact $r$ then goes through the usual
finalizer; by the claim, no rounding happens for operands of the context's
format.

### Neighbours, scaling and integral values

`next_up_ctx` and `next_down_ctx` step directly on the grid of the context.
For $|x|$ in binade $t$, the spacing is
$2^q$ with $q = \max(e_{\min} - p + 1, t - p + 1)$.
When stepping toward zero from an exact power of two, use the spacing of
binade $t-1$ instead. The lower bound on $q$ keeps the spacing constant
through the subnormal range.

Write $u = |x| / 2^q$. The next larger magnitude is
$(\lfloor u \rfloor + 1)2^q$ and the next smaller one is
$(\lceil u \rceil - 1)2^q$. The stored coefficient is odd, so a right
shift always discards a nonzero part. In that case the smaller neighbor
is already the truncated magnitude. This also handles operands wider than
the context without rounding them first.

Either zero steps to the least nonzero magnitude in the requested direction.
Stepping to zero preserves the operand's sign. At the upper boundary a step
outward from the largest finite magnitude gives infinity quietly. An input
beyond that boundary, including infinity, steps inward to the finite endpoint
or outward to infinity. Every result carries the context precision.

`scaleb_ctx(x, n)` (with `n` an integer-valued `Binary`) is the finalizer applied to $(c, e + n)$: exact in the
normal range, correctly rounded with underflow and overflow outside it.
`logb_ctx` returns $\operatorname{top}(x)$, which is exact and correct for
subnormal $x$ because $\operatorname{top}$ is computed on the integer
coefficient. The integral roundings use the same round and sticky bits with
$\sigma = -e$ (the bits below the binary point); `to_int_ctx` and its
siblings round first and then compare the integer with the target range,
reporting `invalid_operation` instead of returning an implementation-defined
sentinel.

### Decimal conversion

**Parsing.** `from_string_ctx` reads $D \cdot 10^{k}$ exactly ($D$ an integer
without trailing zeros). For $|k|$ up to
$\max\bigl(400, \lfloor (3n + p)/2 \rfloor + 64\bigr)$ ($n$ the number of
digits) it is rounded exactly: $D \cdot 5^{k} \cdot 2^{k}$ by the dyadic
finalizer for $k \ge 0$, and $D / 5^{|k|} \cdot 2^{k}$ by the division
finalizer for $k < 0$. Beyond that bound it uses directed enclosures
$[\operatorname{RD}_w(D)\operatorname{RD}_w(10^k), \operatorname{RU}_w(D)\operatorname{RU}_w(10^k)]$
at a working precision $w$, doubled until both ends round to the same value
with the same flags. The bound makes the loop terminate. The rounding
breakpoints of a direction are the points of $F$ (directed modes) or the
midpoints between them (nearest modes); both are dyadic with at most $p + 1$
significant bits. For $k \ge 0$ the odd part of $D 10^{k}$ is a multiple of
$5^{k}$, and $5^{k} > 2^{2.32 k} > 2^{p+2}$ beyond the bound, so the value
is no breakpoint: $k > \lfloor (3n+p)/2 \rfloor + 64 > (p+2)/2.32$. For
$k < 0$, $|k| > 1.5n$ gives $5^{|k|} > 10^{n} > D$, so $5^{|k|} \nmid D$ and
$D/10^{|k|}$ is not even dyadic. The points where a flag changes (the
overflow threshold, $2^{e_{\min}}$ for tininess, the points of $F$ for
inexactness) are dyadic with at most $p + 1$ significant bits as well. A
value that is none of these has a positive distance to all of them, and the
enclosure, whose relative width is $O(2^{-w})$, eventually lies strictly
between two of them, so some $w$ certifies it; with no count limit
(`BinaryContext::with_refinement_limit(None)`) the loop ends by itself once
$w$ passes the work cap below. Values whose
binary logarithm is certainly beyond the range, estimated with
$\log_2 10$ and a safety margin, overflow or underflow without any
arithmetic, so `1e100000000` costs nothing.

**Hexadecimal parsing.** The value of a hexSequence is the integer of its hex
digits times a power of two, so it is exactly a dyadic rational and no
enclosure is needed: `from_hex_ctx` parses once (the grammar function is shared
with `from_hex`) and hands the integer and the binary exponent to the same
dyadic finalizer as the arithmetic operations, which applies the rounding
direction, the exponent range, subnormals and the tininess rule, and returns
the flags. A binary exponent beyond the 32-bit range is saturated: the value is
then above $2^{2^{31}-1}$ or below $2^{-2^{31}+b}$ ($b$ the number of bits of
the integer), outside every exponent range, so it overflows or underflows
exactly as the saturated one does. `from_hex` keeps its own range check (a
parse error beyond the 32-bit range) and its results for every in-range
sequence.

**Fixed digits.** `to_decimal_string_ctx(x, d)` needs
$\operatorname{round}(x / 10^{E - d + 1})$ with $E=\lfloor\log_{10}|x|\rfloor$.
The estimate $\lfloor\operatorname{top}(x)\log_{10}2\rfloor$ is within one of
$E$. To compare $|x|$ with $10^n$, round the power upward to $U$ at $w=64$
bits. Since $\operatorname{prev}(U)<10^n\le U$, only a value strictly between
the two grid points can need more precision. If the power is exact at this
precision the comparison is settled. If undecided, double $w$ up to the input
precision and repeat. At that precision the grid contains $|x|$ even for
subnormals.

For operands of at most $2^{20}$ bits the quotient is computed by exact integer
division, which recognizes ties and exact results. Otherwise refine directed
bounds until both ends round to the same integer. This terminates because such
a quotient is neither an integer nor a half-integer. A carry into a new leading
digit ($9.99 \to 10.0$) increments $E$ and repeats the rounding.

**Shortest output.** Let $I(x)$ be the set of reals that round to $x$ under
RNE in the context; it is an interval containing $x$. For each digit count
$n$, the two $n$-digit decimals next to $x$ (truncated and rounded away from
zero) are candidates, and a candidate is accepted when parsing it returns
$x$, that is when it lies in $I(x)$. Acceptance is monotone in $n$: if the
$n$-digit truncation $d_n$ lies in $I(x)$, the $(n+1)$-digit truncation
satisfies $d_n \le d_{n+1} \le x$ (in magnitude), so it lies in the interval
too, and likewise for the upper neighbour. So the least accepted $n$ is found
by bisection on $[1, \lceil p \log_{10} 2 \rceil + 2]$, an upper bound at
which a candidate is always accepted.[^shortest] If both candidates are
accepted, the nearer one is chosen, then the even one, which is the nearest
decimal of that length. For binary64 this reproduces the host formatter on
every value tested.

[^shortest]: The digit count $\lceil p \log_{10} 2 \rceil + 1$ suffices for
    round trip (Matula 1968; Goldberg 1991, Theorem 15); the extra digit is a
    margin for the bisection's upper bound.

### Certified elementary functions

**Problem.** For $f = \exp, \ln, \sin, \ldots$ the value $f(x)$ is
transcendental and must be rounded correctly without knowing it.

**Options.** Fixed polynomial approximations with a proven error bound (fast,
but tied to one precision); Ziv's strategy of evaluating with an a priori
error bound and retrying at a higher precision when the rounding is
ambiguous;[^ziv] or interval evaluation.

**Choice.** The general path uses a Ziv loop. At working
precision $w$, directed rounding gives an enclosure $[L,U]$ of $f(x)$.
A fixed-point kernel can instead bound the distance from an integer
center, including its reduction, truncation and arithmetic errors. If

$$
\circ(L) = \circ(U) \quad\text{and}\quad \operatorname{flags}(L) = \operatorname{flags}(U),
$$

the common value is returned, otherwise $w$ grows. **The value is sound by
(R2):** $L \le f(x) \le U$ implies $\circ(L) \le \circ(f(x)) \le \circ(U)$,
so equal ends force $\circ(f(x)) = \circ(L)$.

The flags need a separate argument. Overflow and tininess (under either rule)
depend only on $|r|$ through a threshold, so on one side of zero they are
monotone: if $L$ and $U$ (which have the same sign once they round to the
same nonzero value) agree, every $r \in [L, U]$ agrees with them.
Inexactness is not monotone: it is false exactly on $F$. If $L < U$ round to
the same value $v$ with `inexact`, then $f(x)$ is inexact *unless*
$f(x) = v \in F$. The loop cannot tell these apart, so the flags are right
only if every input whose exact result lies in $F$ is caught before the
loop. That is why the exact cases below are filtered, and why an exact case
that is missed shows up as a spurious `inexact` (nearest rounding) or as a
budget failure (directed rounding, where $L$ and $U$ round to different
neighbours of $v$).

The enclosures come from series with rigorous tails and from monotone
reductions. For $\exp$ on $[0, 1/8]$, the terms $t_k = x^k/k!$ satisfy
$t_{k+1}/t_k = x/(k+1) \le 1/8$, so after the last summed term $t_n$

$$
\sum_{j > n} t_j \le t_n \sum_{i \ge 1} 8^{-i} = \frac{t_n}{7} \le 2\, t_n,
$$

and the code stops once $t_n < 2^{-(w+8)}$ and adds $2 t_n$ (rounded upward)
to the upper sum; the lower sum of positive terms is already a lower bound.
Larger arguments are halved $r$ times and the result squared $r$ times,
which is monotone on positive numbers and therefore keeps the enclosure;
$e^{-x} = 1/e^{x}$ handles negative arguments. For $\ln v$ with
$v \in [1, 2]$ the series is

$$
\ln v = 2 \operatorname{artanh} z = 2 \sum_{k \ge 0} \frac{z^{2k+1}}{2k+1}, \qquad z = \frac{v - 1}{v + 1} \in \bigl[0, \tfrac13\bigr],
$$

with tail $\sum_{k \ge m} z^{2k+1}/(2k+1) \le \frac{z^{2m+1}}{2m+1} \cdot
\frac{1}{1 - z^2}$, the bound the code adds. For trigonometric functions
let $k=1+\operatorname{top}(x)$, so $|x|<2^k$. The first working precision
is at least $p+\max(0,k)+96$ bits to allow for cancellation in reduction by
$\pi/2$. Sine and cosine can enclose the reduction error in fixed point.
The directed method used by `tan` and as a fallback checks that the two
endpoints select the same nearest integer quotient. An undecided enclosure
triggers refinement. The work grows with $\log_2|x|$, and a reduction
needing more than 8,000,000 bits fails with `ResourceLimit`.

**Budget.** The loop starts at $w_0 = p + 64$ (for some functions at the
operand precision plus 16 when that is larger) and steps
$w_{i+1} = w_i + \max(32, \lfloor w_i/2 \rfloor)$, at most $L$ attempts, where
$L$ is the refinement limit of the context (`BinaryContext::refinement_limit`,
default $12$; a value below $1$ counts as $1$). For binary64 and $L = 12$ the
sequence is $117, 175, 262, \ldots, 10053$ bits, and a hard-to-round input
that needs more than that fails with a `CertificationFailure` carrying the
refinement count; `Some(n)` with a larger $n$ certifies it.

With $L$ set to `None`, the loop has a working precision cap of
$\min(10^9,\max(8\,000\,000,256w_0))$ bits. It reports `CertificationFailure`
if the next precision exceeds the cap. Trigonometric reduction still reports
`ResourceLimit` above $8\,000\,000$ bits. Each step costs $O(M(w))$ for the
working precision $w$, which grows by about a factor of 1.5 at high precision.
For a result at distance $\delta$ from a rounding boundary, an estimate for the
required precision is $\log_2(1/\delta)$ bits. The default 12 attempts at
binary64 reach about 10,000 bits. Functions without a context argument,
including `Interval` enclosures, retain the 12-attempt limit.

**Termination.** Ziv's argument has two parts. First, $f(x)$ must not be a
breakpoint of $\circ$ (a point of $F$, a midpoint, or a flag threshold), all
of which are dyadic. For a nonzero dyadic $x$, $e^{x}$, $\sin x$, $\cos x$,
$\tan x$, the hyperbolic functions, their inverses and $\ln x$ ($x \ne 1$)
are transcendental by Lindemann–Weierstrass. For $2^x$, $10^x$, $\log_2 x$
and $\log_{10} x$ irrationality is enough and elementary: $2^{a/b}$ with
$b \nmid a$ is irrational, so $2^x$ is dyadic only for integral $x$, and
$\log_2 x = a/b$ forces $x = 2^{a/b}$, a power of two; likewise $10^x$ and
$\log_{10} x$ are dyadic only at integral $x \ge 0$ and at $x = 10^k$. For
the $\pi$-scaled functions Niven's theorem shows that integral, half-integral
and (for `tanpi`) quarter-integral arguments are the only dyadic
exceptions.[^niven] For `pow` and `rootn` the exceptions are characterised
under *Exact powers and roots* below. The exceptions are filtered before the
loop: $e^0 = 1$, $\ln 1 = 0$, $\log_2 2^k = k$, $2^n$ for integral
$|n| < 2^{31}$, $\sin(\pm 0)$, the $\pi$-scaled cases, $10^n$ for
integral $0 \le n \le \max(4096, p)$ (beyond that the odd part $5^n$ has more
than $p + 1$ bits, so $10^n$ is not a breakpoint), $\log_{10} 10^n$ for every
$n \ge 1$, dyadic powers and exact roots, and so on.

Second, the enclosure must shrink onto $f(x)$ fast enough. The series stop
when the next term is below $2^{-(w+8)}$ or $2^{-(w+12)}$ in *absolute*
value, which is fine for arguments of moderate size; the width then is
$O(2^{-w})$ relative to $f(x)$, a non-breakpoint has a positive distance to
every breakpoint, and some $w$ certifies it. Tiny arguments need the two
measures under *Tiny arguments* below. How large $w$ must be is the
table maker's dilemma: no useful a priori bound is known for arbitrary $p$,
so the budget is a resource limit, not a correctness condition. When it runs
out the `try_*` form reports a `CertificationFailure` with the stage, the
reason and the last $w$, and the total forms return a quiet NaN with
`invalid_operation`; neither returns an uncertified value. The pinned MPFR
corpus never exhausts it.

**Overflow thresholds.** Let $n = e_{\max} + 1$. The exact exponential reaches
$2^{n}$ exactly when $x \ge T = n \ln 2$, and the exact $\operatorname{expm1}(x)$
when $x \ge T' = \ln(2^n + 1) = T + d$ with $0 < d = \ln(1 + 2^{-n}) < 2^{-n}$.
IEEE 754-2019 7.4 signals overflow when the result rounded as though the
exponent range were unbounded exceeds the largest finite number, which is a
condition on the rounded result: in every direction once the exact value is at
least $2^{n}$, and for the nearest directions already from the midpoint just
below it. The driver decides the cases below $2^{n}$ by
`binary_certified_edge_rounding`; $T$ and $T'$ are the points where the
enclosure itself leaves the range. *Lemma:* $\ln q$ is irrational for every
rational $q > 0$, $q \ne 1$. If $\ln q = r$ with $r$ rational and nonzero, then
$e^{r} = q$ is algebraic, but $e^{r}$ is transcendental for every nonzero
algebraic $r$ (Hermite–Lindemann, a case of Lindemann–Weierstrass); and
$\ln q = 0$ only for $q = 1$. Hence $T = \ln 2^n$ and $T' = \ln(2^n + 1)$ are
irrational and no float equals either. That excludes the two points and
nothing more: the flag `inexact_above` changes the result for every float in
$[T, T')$, where `false` would decide overflow although $\operatorname{expm1}(x)
< 2^{n}$, and `true` requires $x \ge T_{\text{high}} + \text{margin} > T'$
(for working precisions below $2^{29}$). No float of at most $2^{28}$ bits is
known to lie in $[T, T')$, an interval of width below $2^{-2^{30}}$; the
library neither exhibits nor excludes one. For $T$ the published
irrationality measure of $\ln 2$ (below 3.58, Marcovecchio 2009) would exclude
one if it holds for all denominators $2^k n$ with $k \le 2^{28}$; this is not
checked here and the caller does not rely on it. For `exp10m1` the same lemma
applies to $\log_{10} 2$ ($2^b = 10^a$ contradicts unique factorisation) and to
$\log_{10}(2^n + 1)$ ($(2^n + 1)^b = 10^a$ has an odd side and an even one).

**Exact powers and roots.** An integral exponent with $|y| < 2^{31}$ goes to
`pown`. A larger integral $y$ needs no filter: for $x = c \cdot 2^e$ with
$c > 1$ odd, $c^{|y|}$ has more than $2^{31} > p + 1$ bits, and a power of two
$2^{ey}$ lies outside every exponent range, so neither is a breakpoint. Every
other exponent is $y = m / 2^k$ with $m$ odd and $k \ge 1$. If $x^y$ is
rational, so is $q = x^{|y|}$, and $x^{|m|} = q^{2^k}$; comparing the
exponents of $2$ and of each odd prime gives $q = a \cdot 2^f$ with $a$ odd,
$e|m| = f \cdot 2^k$ and $c^{|m|} = a^{2^k}$. Since $|m|$ is odd,
$2^k \mid e$ and every prime exponent of $c$ is divisible by $2^k$, so
$c = r^{2^k}$ and $q = r^{|m|} \cdot 2^{e|m|/2^k}$. Conversely these values are
exact. So a rational `pow` result exists exactly under these two divisibility
conditions; for $m > 0$ it is the dyadic $q$, and for $m < 0$ it is $1/q$,
which is dyadic only when $r = 1$. Every other `pow` result is irrational.
`binary_pow_exactness` computes the dyadic results and rounds them once,
unless the odd part $r^m$ would need more than $2p + 64$ bits (then it has
more than $p + 1$ significant bits and is not a breakpoint). The same argument
with $1/|n|$ in place of $|y|$ shows that $\operatorname{rootn}(x, n)$ is
rational exactly when $|n| \mid e$ and $c = r^{|n|}$; `rootn` returns
$\pm r \cdot 2^{e/|n|}$ rounded once for $n > 0$, and for $n < 0$ the correctly
rounded quotient $1 / (\pm r \cdot 2^{e/|n|})$, which division decides with
the right `inexact` flag although it need not be dyadic. The perfect-power
test has no size limit. It first takes square roots with remainder for every
factor $2$ of the degree, stopping at the first nonzero remainder, and then
the floor of the remaining odd root: by bisection while the root has at most
64 bits, otherwise by integer Newton steps $r \leftarrow \lfloor ((d-1) r +
\lfloor c / r^{d-1} \rfloor) / d \rfloor$ started just above the root, which
decrease monotonically to $\lfloor c^{1/d} \rfloor$; one power $r^d$ then
decides exactness. A coefficient with at most $d$ bits other than $1$ is
rejected at once, because $r \ge 2$ gives $r^d \ge 2^d$.

A negative base with an integral exponent beyond the `pown` range is
evaluated as $\pm|x|^y$. Negation is an exact symmetry of $\circ$ that swaps
the two directed modes, $\circ_{\mathrm{RD}}(-v) = -\circ_{\mathrm{RU}}(v)$, so
for an odd $y$ the code rounds $|x|^y$ with RD and RU exchanged and negates.

**Tiny arguments.** For small enough $|x|$ (about $2^{-p/2}$ for the odd
functions, $2^{-p}$ for $e^x$) the result lies closer to a representable
number $a$ than the target spacing: $a = x$ for the odd functions, $a = 1$ for
$e^x$, $\cos$, $\cosh$. An enclosure whose series stops after its first term then
has $a$ itself as one end ($U = x$ for $\sin$, $L = 1$ for $e^x$), and that
end rounds without `inexact` while the other end rounds with it, so the
acceptance test alone would only pass once $w$ separates $f(x)$ from $a$, at
$w \approx \log_2(1/|x|)$ or more. Two measures remove the dependence on $|x|$.

*Inner bounds.* Every result that reaches the loop is known not to be a
breakpoint. For every function other than `pow` and `rootn`,
`binary_certified_inexact_target_rounding` replaces an end $E$ that could be a
breakpoint (an odd coefficient of at most $p + 1$ bits) by
$E' = E \pm 2^{e_E - s}$ toward the inside of the enclosure, with
$s = \max(1, p + 3 - \operatorname{bits}(c_E))$. If the leading bit of $E$ is
$2^t$, breakpoints near $E$ are at least $2^{t - p - 1}$ apart and the offset is
at most $2^{t - p - 2}$, so no breakpoint lies in $(E, E']$. Since
$f(x) \ne E$, either $f(x)$ lies beyond $E'$ or between $E$ and $E'$, and in the
second case it shares the open cell between breakpoints with $E'$ and rounds
like it. So $\circ(E') = \circ(U')$ with equal flags still forces
$\circ(f(x))$ and its flags, and the test passes as soon as the enclosure is
narrower than the spacing, independently of $|x|$. `pow` uses inner
bounds whenever its exactness test (above) has shown that the result is
irrational, not dyadic, or wider than $p + 1$ bits, so a tiny exponent with
$x^y$ closer to $1$ than the target spacing is certified too
($2^{2^{-16000}}$ in binary128 is $1$ with `inexact`). The test leaves a few
cases with a power-of-two base undecided (an exponent of magnitude at least
$2^{31}$, or a scale outside the 32-bit range); those keep the plain
acceptance test.

*Tiny-argument bounds.* Some enclosures (for $\sinh$, $\tanh$ via
$e^x - e^{-x}$, and for $\operatorname{asinh}$, $\operatorname{atanh}$,
$\operatorname{asin}$, $\tan$, `expm1`, `log1p`) straddle the neighbour of
$a$ until $w \approx 3\log_2(1/|x|)$. For $|x| \le 1/2$ the series give
one-sided bounds with a known side: $0 < x - \sin x$, $0 < \tan x - x$,
$0 < \operatorname{asin} x - x$, $0 < \sinh x - x$, $0 < x - \tanh x$,
$0 < x - \operatorname{asinh} x$, $0 < \operatorname{atanh} x - x$, each at
most $|x|^3$ (for $x > 0$, mirrored for $x < 0$), and $0 < 1 - \cos x$,
$0 < \cosh x - 1$, $0 < \operatorname{expm1}(x) - x$,
$0 < x - \operatorname{log1p}(x)$, each at most $x^2$. With $|x| < 2^T$,
`binary_tiny_argument_result` uses the enclosure $[a, a + 2^{\sigma}]$ or
$[a - 2^{\sigma}, a]$ with $\sigma = 3T$ (respectively $2T$), raised to at
least $t_a - p - 8$, when $\sigma < t_a - p - 3$ ($2^{t_a}$ the leading bit of
$a$), and rounds it with inner bounds. The condition implies
$|x| < 2^{-(p+3)/2} \le 1/2$, so the bounds apply, and the enclosure is
at most a quarter of the breakpoint spacing at $a$ wide. When $a$ is a
breakpoint, both ends lie in the cell next to $a$ and the result is decided
before the loop; otherwise (an argument wider than $p + 1$ bits) the loop runs
as usual. With both measures `sin` and `atan` of $2^{-6000}$ at 53 bits and
$e^{2^{-20000}}$ are certified in every rounding direction.

`rootn` keeps the plain test, and `pow` uses it only for the few results its
exactness test cannot classify. For `rootn` it suffices: its enclosure
is $e^{\ln(x)/n}$ at a working precision above the operand precision $q$, and
$|\ln x| / |n| > 2^{-(q + 31)}$ for $x \ne 1$ and $|n| \le 10^9$, so an end at
$1$ disappears after an attempt or two. `pow` evaluates $e^{y \ln x}$, where
$y$ can be arbitrarily small: an exponent so small that $x^y$ lies closer to
$1$ than the target spacing gives an enclosure with $L = 1$ at every
affordable $w$. That is why `pow` moves such an end inward once its exactness
test has excluded a breakpoint, as described under inner bounds; for
example $2^{2^{-16000}}$ in binary128 is then $1$ with `inexact`.

[^niven]: I. Niven, *Irrational Numbers*, 1956, Corollary 3.12: if $r$ is
    rational and $\sin(\pi r)$ is rational, then
    $\sin(\pi r) \in \{0, \pm\frac12, \pm 1\}$; similarly for $\cos$, and
    $\tan(\pi r) \in \{0, \pm 1\}$. The value $\pm\frac12$ needs $r$ with
    denominator 6 or 3, which is not dyadic.

[^ziv]: A. Ziv, "Fast evaluation of elementary mathematical functions with
    correctly rounded last bit", *ACM TOMS* 17(3), 1991; for interval
    evaluation see W. Tucker, *Validated Numerics*, Princeton 2011, and
    F. Johansson, "Arb: efficient arbitrary-precision midpoint-radius interval
    arithmetic", *IEEE Trans. Computers* 66(8), 2017.

**Integer powers.** For $N=|n|>0$, `pown_ctx` uses an addition chain with
initial working precision $w=p+\operatorname{bits}(N)+\operatorname{bits}(p)+4$
and round-to-nearest. Each step $a_k=a_i+a_j$ multiplies two approximations.
Counting factors of the form $1+\delta$ with multiplicity gives
$E(a_k)=E(a_i)+E(a_j)+1$ and $E(1)=0$ for an exact input. In the normal range
this gives Higham's relative error bound $\gamma_{N-1}=(N-1)u_w/(1-(N-1)u_w)$.
For $n<0$ rounding the reciprocal adds $N$ factors. The enclosure extends by
$2^{\operatorname{bits}(N)+2}$ units of the stored coefficient in both
directions, twice as many for a negative exponent. Certification checks that
the endpoints agree on the rounded value, overflow, the leading exponent and
the result with unbounded exponents. The power-of-two test below uses
monotonicity even on the implementation's subnormal grid.

Integer `pown` can make 12 attempts before forming the exact power. If the
working result is a power of two $2^E$, the algorithm checks that $E=nk$ for
the signed exponent $n$ and one of the two powers $2^k$ bracketing the base
magnitude. Exact powers of two have already been handled. Let
$D=\max(0,e_{\min}^{\mathrm{impl}}-E)$. When $D\le p$, monotone rounding on the
working grid confines the relative error of the base or reciprocal with respect
to its anchor to less than $2^{1+D-w}$. Bernoulli's inequality bounds the
relative error of the power by $2^{D-p-3}$. For $D\le 1$ this stays inside the
nearer half spacing. For $D\ge 2$ the absolute error is less than one sixteenth
of a target subnormal step and both sides remain tiny even after rounding with
unbounded exponents. Rounding the signed proxy with magnitude $2^E(1\pm
2^{-p-2})$ on the known side therefore gives the result and exception flags,
including at half the smallest step.

For $|x|=c\,2^e$ with odd $c>1$, the loop only sees positive powers when $c^N$
has more than $p$ bits, or reciprocals that are not dyadic. Both give
`inexact`. If $c^N$ has exactly $p+1$ bits, the positive power is a midpoint on
the unrestricted $p$-bit grid. A midpoint of the target grid needs the exact
fallback for nearest rounding. On a coarser subnormal grid the power-of-two
test can still succeed. If neither test succeeds, the loop doubles $w$ between
attempts and finally rounds the exact power or reciprocal.

**hypot.** `hypot` forms $a^2 + b^2$ exactly from the coefficients and takes
one correctly rounded square root, so it needs no loop; the cost is the
alignment shift between the two squares. For $|a| \ge |b| > 0$,
$|a| < \sqrt{a^2 + b^2} \le |a| + b^2 / (2|a|)$. Write $|a| = c \cdot 2^e$ with
leading bit $2^t$ and $g = 2^{\min(e,\, t - p - 1)}$: $|a|$ and every rounding
breakpoint near it are multiples of $g$, so when $b^2 < 2|a|g$ no breakpoint
lies in $(|a|, |a| + b^2/(2|a|)]$ and every such $b$ gives the same rounded
result and flags. $|b| < g/8$ is enough, and `binary_hypot_negligible_operand`
then replaces $b$ by $g/8$, which keeps the shift at about twice the operand
and target precisions however far apart the exponents are
($\operatorname{hypot}(1, 2^{-600000}) = 1$ with `inexact`). A shift above
$10^6$ bits is still refused as a `certification_failure`; after the
replacement it needs a precision near $500\,000$ bits.

For the special angles in `atan`, `asin`, `acos` and `atan2` a shared loop
rounds a signed multiple of $\pi$. The bounds on $\pi$ already have the
working precision. Dividing them by two or four changes only the exponent.
The $3\pi/4$ quadrants still need directed multiplication. Negating the
angle exchanges the endpoints. A missing enclosure reports a range failure
at that attempt with the name of the original operation.

**`atan`, `asin`, `acos` and `atan2`: one evaluation chain for the pair.** The
enclosure of $\operatorname{atan}$ over a pair $[a, b]$ is computed by one
chain, not by one chain per bound. $\operatorname{atan}$ is odd and
increasing, so $L = \operatorname{lower}(\operatorname{atan}\,a)$ and
$U = \operatorname{upper}(\operatorname{atan}\,b)$ enclose $\operatorname{atan}$ on
the whole pair. For $0 \le a \le b$ and $b > 1/2$ the reduction is
$\operatorname{atan}\,x = 2 \operatorname{atan}\, r(x)$ with
$r(x) = x / (1 + \sqrt{1 + x^2}) = \tan(\operatorname{atan}(x)/2)$, which is
increasing on $x \ge 0$ (it is a composition of increasing maps). Hence
$[r^-(a), r^+(b)] \ni r(x)$ for every $x \in [a, b]$, where $r^-(a)$ divides
$a$ rounded down by an upper bound of $1 + \sqrt{1 + a^2}$ and $r^+(b)$ divides
$b$ rounded up by a lower bound of $1 + \sqrt{1 + b^2}$; the bounds of the
denominator are directed squares, sums and square roots, each monotone on
nonnegative numbers. The reduced pair is again nonnegative and ordered, so the
recursion is a chain (two levels at most, because $r(x) < 1$ and
$r(1) < 1/2$), and the Taylor series runs once, with its lower track on the
lower bound and its upper track on the upper bound. A negative pair $[a, b]$ is
$-[-b, -a]$; a pair that contains zero is widened to $[-m, m]$ with
$m = \max(-a, b)$, which contains it.

**Large arguments.** The square $x^2$ of the reduction leaves the exponent range
for $|x| \ge 2^{2^{29}}$, so for a leading bit of $x$ of at least $2w + 2$ the
reduction is formed without it: with $y = 1/x$,
$r(x) = 1 / (y + \sqrt{1 + y^2})$ and
$1 + y \le y + \sqrt{1 + y^2} \le 1 + y + y^2$, hence
$1/(1 + y + y^2) \le r(x) \le 1/(1 + y)$, evaluated with directed reciprocals
of $x$; the relative gap is below $2y \le 2^{-2w-1}$. An infinite end of a pair
(a quotient of `atan2` that overflowed) is bounded by $\pi/2$ rounded in the
matching direction. The test `atan_single_evaluation_wbtest.mbt` covers
$3 \cdot 2^e$ for $e$ on both sides of $2^{29}$ and near $2^{30}$, both signs and
three rounding directions, against $\pi/2$ from the cached constant.

For $\operatorname{asin}$ the pair is the ratio $f(x) = x / \sqrt{1 - x^2}$,
increasing on $(-1, 1)$. With $\sqrt{1 - x^2} \in [\rho^-, \rho^+]$ on the
operand pair (directed roots of directed $1 - x^2$), the lower bound is
$a / \rho^-$ if $a < 0$ and $a / \rho^+$ if $a \ge 0$, the upper bound is
$b / \rho^-$ if $b \ge 0$ and $b / \rho^+$ if $b < 0$. For
$\operatorname{atan2}$ and $\operatorname{atan2Pi}$ the ratio $y / x$ of a
rectangle with $x$ of one strict sign takes its extremes at the corners
selected by the signs of the ends of $y$ (four directed divisions). The
soundness of the evaluation is tested against the earlier evaluation, kept as a
test-only copy, at 128 more bits (`atan_single_evaluation_wbtest.mbt`). A pair that is wide because the operand is (`asin`
close to $1$) can come out wider than the earlier evaluation, because the
alternating-series bracket pairs the lower track with the terms of the other
end: the width stays below twice the old width plus 16 units in the last place
of the upper bound (checked by `atan_check_width`); narrow pairs differ from it
by directed-rounding noise, a few units in the last place.

**The arctangent leaf in fixed point.** On $[0, \tfrac12]$ the series is evaluated as $\arctan x = x - R(x)$ with $R(x) = x^3/3 - x^5/5 + x^7/7 - \cdots$, increasing in $x$, so on a pair $[a, b]$ the enclosure is $[\,a - R^{+},\ b - R^{-}\,]$ with $R^{-} \le R(a)$ and $R(b) \le R^{+}$. $R$ is computed with integers of $F = w + q + 20 + \operatorname{bits}(w)$ fractional bits, where $q = -\operatorname{top}(b)$: a lower chain $P^{-}_k \le a^{2k+1} 2^F$ by floors and an upper chain $P^{+}_k \ge b^{2k+1} 2^F$ by ceilings (each step multiplies by a floor or ceiling of the square and shifts, and a floor of a product of lower bounds, or a ceiling of a product of upper bounds, keeps the bound), then $T^{-}_k = \lfloor P^{-}_k / (2k+1) \rfloor$ and $T^{+}_k = \lceil P^{+}_k / (2k+1) \rceil$ by a division by a single word. For terms decreasing in size the partial sum after an odd number of terms is at least $R$ and after an even number at most $R$; with $A = \sum_{k \text{ odd}} T^{+}_k$, $B = \sum_{k \text{ even}} T^{-}_k$, $C = \sum_{k \text{ odd}} T^{-}_k$ and $D = \sum_{k \text{ even}} T^{+}_k$ this gives $R^{+} = A - B$ (odd partial sum, upper terms added, lower terms subtracted) and $R^{-} = C' - D$ (even partial sum, $C'$ without the last odd term), and the loop stops at an odd $k$ whose $T^{+}_k$ is below two units. Every floor or ceiling loses at most one unit and $x^2 \le \tfrac14$, so the chain errors stay below two units, each term is within three, and the whole enclosure within $1.5 F$ units of $2^{-F}$, which the 20 and $\operatorname{bits}(w)$ guard bits cover relative to $x \ge 2^{-q}$. For $q \ge w/2 + 8$ the series is not run: $0 \le R(x) \le x^3/3$ and $x^3/3 < x\, 2^{-w-14}$, so the enclosure is $[\,a - b^3/3,\ b\,]$. A term is two integer products and two single-word divisions: instructions retired for `atan`, `asin`, `acos` and `atan2` fall by 2.1 to 2.5 times at 53, 128 and 512 bits. The tests keep the floating-point leaf as a copy and check that the new enclosure contains the old one at 128 more bits (points, neighbouring and wide pairs, a pair starting at zero) and at both sides of the threshold $q = w/2 + 8$.

**Where $\pi$ comes from.** The binary-splitting $\pi$ of this package is
cached per working precision. `Binary` $+\infty$ `.try_atan_ctx` returns the
correctly rounded $\pi/2$ from that cache, so `decimal` and `interval` obtain
$[\operatorname{RD}(\pi), \operatorname{RU}(\pi)]$ from two calls (rounding
downward and upward) and a scaling by $2$, which is exact: the same interval,
bit for bit, as $4\,[\operatorname{RD}(\operatorname{atan} 1),
\operatorname{RU}(\operatorname{atan} 1)]$, since scaling by a power of two
commutes with directed rounding.

**`sinh`, `cosh` and `tanh` from one `exp`.** With $[L, U] \ni e^{x}$ from one kernel call and $0 < L$, the enclosure of $e^{-x}$ is $[1/U, 1/L]$ with directed divisions (the reciprocal is decreasing); if $L$ is not positive (an underflowed enclosure) the kernel is called on $-x$. $\sinh$ and $\cosh$ then combine the four ends. For $\tanh = s / c$ with $0 < c_0 \le c \le c_1$ and $s \in [s_0, s_1]$ the quotient is increasing in $s$ and, for $s \ge 0$, decreasing in $c$ (the reverse for $s < 0$), so the extremes are $s_0 / c_1$ if $s_0 \ge 0$ and $s_0 / c_0$ otherwise (lower bound), $s_1 / c_0$ if $s_1 \ge 0$ and $s_1 / c_1$ otherwise (upper bound): two divisions. At arguments where $e^{|x|}$ leaves the exponent range the enclosures are the same as before ($\sinh$, $\cosh$) or $[0, \infty]$ instead of a NaN end ($\tanh$), and the public results did not change in the tests at those arguments.

**Corners by sign.** The product of two intervals $[a_0, a_1] \cdot [b_0, b_1]$ is not the minimum and maximum of four rounded products. With $a$ nonnegative, the smallest $a b$ over the box is $a_0 b_0$ if $b_0 \ge 0$ and $a_1 b_0$ otherwise (take the smallest $b$, then the $a$ that suits its sign), and the largest is $a_1 b_1$ if $b_1 \ge 0$ and $a_0 b_1$ otherwise; a nonpositive $a$ is $-|a|$ and a mixed $a$ with a sign-definite $b$ swaps the roles; two mixed intervals still take the four corners. The quotient by a positive interval $[d_0, d_1]$ has the lower bound $n_0 / d_1$ if $n_0 \ge 0$ and $n_0 / d_0$ otherwise, and the upper bound $n_1 / d_0$ if $n_1 \ge 0$ and $n_1 / d_1$ otherwise. Directed rounding is monotone, so the rounded exact extreme equals the extreme of the rounded corners. One thing is not monotone: the sign of a zero end depends on which of several equal candidates is kept, so when an end is zero the four-candidate form is used and the results stay bit-identical.

**Fixed-point sine and cosine.** Below the target's bit-burst threshold,
`binary_trig_bounds_fixed` evaluates one alternating series. For $0<|x|\le1$
the series accepts the argument directly when it fits the fixed-point scale.
This avoids computing $\pi$, even between $\pi/4$ and $1$. For $|x|>1$,
`fixed_trig_reduce` supplies a dyadic angle and the signed component to use.
The integer reduction below is shared with bit-burst. Here its base scale is
$B=w_s+20$, with $w_s=w$ for $k\le256$ and $w_s=\max(64,w-k)$ otherwise,
where $k=1+\operatorname{top}(x)$.

For an angle $y=X/2^F$ in $(0,1]$, put $Q=\lfloor X^2/2^F\rfloor$.
The first term is $T_0=X$ for sine and $T_0=2^F$ for cosine. Subsequent terms
are $T_i=\lfloor\lfloor T_{i-1}Q/2^F\rfloor/D_i\rfloor$, with
$D_i=2i(2i+1)$ for sine and $D_i=(2i-1)2i$ for cosine. In units of $2^{-F}$
the deficit satisfies $0\le d_i\le(d_{i-1}y^2+2)/D_i+1\le4$ by induction.
At the first $T_j<16$ the alternating tail is below $16+4$ units.
The kernel encloses the sum through $T_{j-1}$ with radius $4j+24$,
adding two units for a reduced angle. It caps the cosine at one, applies
the sign and rounds both endpoints outward once. The usual Ziv loop decides
the result and flags. The directed interval method below handles `tan`
and any declined sine or cosine enclosure.

**Trigonometric functions scaled by $\pi$.** After the exact cases, `sinpi`, `cospi` and `tanpi` choose the nearest integer $n$ to $2x$, with ties toward positive infinity. The low two bits give the quadrant. Keep $r=x-n/2$ at the input precision so the smallest subnormal survives. Each refinement uses its sign to select the two directed products enclosing $\pi r$. When the magnitude of sine or cosine is $\cos(\pi r)$, set $B=\lfloor\log_2|r|\rfloor+1$. If $2B+p\le -4$, then $0<1-\cos(\pi r)<8r^2<2^{-p-1}$. The sign, the rounding direction and the target grid determine the result and flags before any refinement.

**Trigonometric functions: no reduction near zero, one series for a point.** If both ends of the argument enclosure lie strictly inside $(-\pi/4, \pi/4)$ (the lower bound of $\pi/4$ is half the lower bound of $\pi/2$, exact), then $x / (\pi/2) \in (-\tfrac12, \tfrac12)$ at both ends, the nearest integer is $0$ for both, the product $0 \cdot \pi/2$ is $0$ and the reduced argument is the input itself; the division by $\pi/2$ and the multiplication back are skipped, and the result is the one of the general path. When the reduced pair is a point (equal ends) the series is evaluated once and its two ends are used for both bounds, as evaluating twice gives the same value; `tan` takes the quotient corner by the sign of the cosine enclosure (a negative cosine uses $n / d = (-n) / (-d)$). The same point shortcut is used in `exp2`, `exp10`, `pow`, `rootn`, `log1p`, `asinh`, `acosh`, `atanh`, `expm1`-based `exp2m1` and `exp10m1`, and `compound`: `binary_bounds_at_ends` takes the lower bound of the evaluation at the lower argument and the upper bound of the evaluation at the upper argument, and evaluates once when the two arguments are equal.

**Trigonometric functions: one series at the midpoint of a reduced interval.** When the argument needs the reduction, the reduced enclosure $[\ell, u]$ of $x - n \pi/2$ has two distinct ends (it comes from both bounds of $\pi$). Sine and cosine are 1-Lipschitz ($|\sin'| = |\cos| \le 1$, $|\cos'| = |\sin| \le 1$). Take any value $m$ (here the midpoint $(\ell + u)/2$ rounded to nearest at the working precision) and $h = \max(u - m,\ m - \ell)$ with both differences rounded upward; then every $x \in [\ell, u]$ has $|x - m| \le h$, so $|f(x) - f(m)| \le h$ and $f(x) \in [f(m)_{\mathrm{low}} - h,\ f(m)_{\mathrm{high}} + h]$ with the two sums rounded outward, where $[f(m)_{\mathrm{low}}, f(m)_{\mathrm{high}}]$ is the series enclosure at $m$. Soundness does not need $m$ to lie in $[\ell, u]$, since $h$ covers both distances whatever $m$ is. The widened enclosure is then clamped to what is known of the function: the range bounds $-1$ and $1$ for both functions (and the cosine keeps its upper bound $1$ when $0 \in [\ell, u]$), and, for a sine whose reduced interval has ends of one sign, the sign (the lower bound is at least $0$ when $\ell > 0$, the upper bound at most $0$ when $u < 0$). The clamp matters by this rule: a widened end that crosses a bound the true value sits on, or within the directed-rounding unit of at every work precision, never converges, while one that crosses a bound the true value is strictly inside of converges as refinement shrinks $h$. The cosine of a tiny argument is $1 - x^2/2$, closer to $1$ than the work precision resolves, so the unclamped upper bound $1 + h$ lies above the breakpoint $1$ for ever and a directed rounding never reaches one value. No other result is of that kind: the sine of a point interval is not widened (its upper bound is the series' own), and for the distinct ends of `sinpi` and `tanpi` of a tiny argument the widened upper bound exceeds the two-ended one by at most one unit of the work precision, which is the strictly inside kind. The bound $1$ is then decided by `binary_inexact_inner_endpoint`, inside `binary_certified_inexact_target_rounding` (the step of every refinement loop of these functions): the result is known not to be representable, so an enclosure end that is a rounding breakpoint of the target format is moved strictly inside, and $[1 - d, 1]$ certifies a directed rounding. The same holds for $-1$, which only the quadrant maps produce (as the negation of the capped cosine upper bound). Near the bottom of the exponent range the ends and $h$ are rounded to the quantum of the work precision (a value of width $w$ stores nothing below $2^{e_{\min} - (w - 1)}$); while at least 64 bits of the product lie above the quantum, $h$ is a few quanta against a midpoint of many bits and the lower bound of the sine stays positive, and where fewer remain (the smallest subnormal of a wide precision used at a narrow one) the widened lower bound can reach $0$ or below and is clamped at $0$, as the two-ended lower bound was at most the quantum. One series is evaluated instead of two, the half-width enters the radius as an upper bound, and nothing else changes: `tan` takes the quotient of the two enclosures as before, so it needs no derivative bound of its own, and the widened cosine enclosure still excludes $0$ wherever the two-ended one did (the reduced argument is within $\pi/4$, so the cosine is at least $0.7071$ and $h$ is a few units of the working precision). The new enclosure contains the exact result and is at most $u - \ell$ wider on each side than the two-ended one (where the derivative is small the two-ended enclosure was narrower than the interval); $u - \ell$ is a few units of the working precision (for a huge argument the ends are first rounded outward to the series precision, so it is of the order of the series error already in the enclosure), so the uniqueness test of the final rounding and the refinement loop are unchanged and can only retry when the result lies within $u - \ell$ of a rounding boundary. The tests keep the two-ended function and check that the new enclosure lies inside the old one widened by $2 (u - \ell)$ plus a few units, that both contain the enclosure at a working precision 256 bits higher, that `tan` declines exactly where the old one does, and a named test of an argument with an exponent of a few thousand. A sweep of `sin`, `cos`, `tan`, `sinpi`, `cospi` and `tanpi` of $\pm 2^e$ and $\pm 3 \cdot 2^e$ for $e$ from $-60$ down to the bottom of the range, of the smallest subnormals of each tested precision and the quanta above them, and of values just above, at and below multiples of $\pi/2$, in the five rounding directions at precisions $2$, $3$, $24$, $53$ and $113$, pins every value and flag to the two-ended form, requires no NaN, and fails if a case takes more refinement rounds than the two-ended form plus one.

**`rootn` and `rsqrt` by one integer root.** For $2 \le |n| \le 32$ (within the gate described below) the result is rounded in one step, without a Ziv loop. For a positive $x = c 2^{e}$ with $2^t \le x < 2^{t+1}$, the top bit of $x^{1/n}$ is $k = \lfloor t/n \rfloor$ ($t + 1 \le n (k + 1)$ because $t < n (k + 1)$ are integers); the top bit of $x^{-1/n}$ is $-k - 1$, or $-\lceil t/n \rceil$ when $c = 1$ ($x = 2^t$ exactly), by the same inequality on $1/x$. With $T$ the exponent of the last place of the rounded result (the subnormal grid included), take $g = T - 1$ (half a unit) and the integer
$y = \lfloor x 2^{-n g} \rfloor$ (for $x^{1/n}$) or $\lfloor 2^{-n g} / x \rfloor$ (for $x^{-1/n}$);
since $\lfloor v^{1/n} \rfloor = \lfloor \lfloor v \rfloor^{1/n} \rfloor$ for real $v \ge 0$ (an integer $r$ has $r^n \le v$ exactly when $r^n \le \lfloor v \rfloor$), $r_2 = \lfloor y^{1/n} \rfloor$ (the integer square root kernel for $n = 2$, the integer Newton root otherwise) is $\lfloor |x|^{\pm 1/n} / 2^{g} \rfloor$. The retained part is $r_2 \gg 1$, the round bit is the low bit of $r_2$, and the sticky bit is "the root is not exactly $r_2 2^{g}$", which holds unless $y$ was exact (no dropped bits, no remainder) and $y = r_2^n$: a boundary of any rounding direction is a multiple of half a unit, so a root strictly between $r_2$ and $r_2 + 1$ is on the same side of every boundary as $r_2$ with the sticky bit set.

Only a leading bit at $e_{\min}-1$ can cross the normal boundary when
rounded to $p$ bits with unbounded exponents. For after-rounding tininess
in that binade, use $g=T-2$ instead. The unbounded unit is $2^{T-1}$,
so the split above gives the bits for its rounding. For the final value,
shift the *unrounded* retained part right by one. Its low bit becomes
the new round bit, and the old round and sticky bits together form the
new sticky bit. This needs only one integer root and avoids double
rounding. If the exact root is strictly below half the smallest
subnormal or its leading bit exceeds $e_{\max}$, the result and flags
are known without an integer root.

Before constructing $y$, the implementation checks that
$\operatorname{bits}(y) + (n-1)$ fits the signed 32-bit size used to
initialize Newton iteration. For a reciprocal root, it also checks the
width $1-ng-e$ of the numerator before division by $c$. A width that
cannot be represented gives a `ResourceLimit` failure in `try_rootn_ctx`.
On JS, the host can also reject the shift with a `RangeError`. Both
shifted inputs are positive, so the kernel can signal this failure with
zero without losing a valid result. The exact-root check runs first.

The integer has about $n (p + 2)$ bits and the Newton steps of its root raise a number of that size to the power $n - 1$, so the path is used only where it is measurably faster than the certified `exp(ln(x) / n)` loop, which gets the fast `exp` and `ln` kernels from about 1500 bits on. Instructions retired, loop divided by integer root: for $n \le 12$ the integer root wins at every precision measured (53 to 32768 bits) by 2.4 to 300 times; for $13 \le n \le 32$ it wins by 6.7 to 49 times up to 1024 bits, but at 2048 bits $n = 16$ gains only 1.6 times, $n = 20$ 1.1 times, and $n = 24$ and $n = 32$ are 1.3 and 2.2 times slower. The gate is therefore $|n| \le 12$, or $|n| \le 32$ with context precision at most 1024 bits, and the loop elsewhere; the tests compare the public result with the loop on both sides of each bound. The exact roots of perfect powers are still decided before either path. Instructions retired per call (53, 128, 512 bits): `rsqrt` 57, 23 and 35 times fewer, `rootn` with $n = 3$ 2.1, 3.6 and 11 times fewer.

### Trigonometric functions of huge arguments

For $2^{k-1}\le |x|<2^k$ and $k>256$, the initial reduction budget for a
$p$-bit result includes $k$ bits for cancellation. The directed method
rounds the reduced interval outward to $\max(64,w-k)$ bits before running
the series. The fixed-point series uses the same precision for the series
and retains the extra bits in its integer reduction. Bit-burst uses its own
scale as described below. The reduction limit of 8,000,000 bits covers
the decimal exponent range ($10^{999999} < 2^{3321929}$). A larger
working precision fails with `ResourceLimit`. The `decimal` driver passes
a large integer argument to `Binary` exactly since an integer $c \cdot 10^e$
is dyadic. For a point interval, `interval` evaluates both rounding
directions directly and skips the rational index calculation.

The cost grows faster than linearly in $k$ because $\pi$ at $k$ bits is
computed by binary splitting with a quasi-linear product (a call recomputes
$\pi$: the cache keeps no entry above 65,536 bits). Native release build, one
call of `Decimal::sin_ctx` in decimal64 (`cos` and `tan` cost the same), `p = 53`
for the binary rows, on a quiet machine, measured at commit `bdba3fd` (2026-11-20; later
multiplication work may lower the numbers by a few percent):

| operation | seconds | instructions retired | peak memory |
| --- | --- | --- | --- |
| $\pi$ at 1,000,000 bits | 1.5 | 31.1e9 | 14.6 MB |
| $\pi$ at 2,000,000 bits | 4.5 | 119.6e9 | 20.3 MB |
| $\pi$ at 3,400,000 bits | 12.7 | 340.1e9 | 28.4 MB |
| `sin` of `1E+300000` | 3.8 | 88.3e9 | 17.2 MB |
| `sin` of `1E+600000` | 12.8 | 341.5e9 | 22.4 MB |
| `sin` of `1E+999999` | 34.9 | 936.7e9 | 33.5 MB |

The series change alone, `sin(2^k)` with $p = 53$ (origin/main before and after):

| $k$ | before, seconds | before, instructions | after, seconds | after, instructions |
| --- | --- | --- | --- | --- |
| 50,000 | 0.40 | 10.2e9 | 0.01 | 0.19e9 |
| 100,000 | 2.05 | 53.2e9 | 0.02 | 0.62e9 |
| 200,000 | 8.82 | 232.2e9 | 0.08 | 2.19e9 |
| 400,000 | 164 (loaded machine) | not measured | 0.30 | 7.78e9 |

The rows from `1E+300000` upward are in the opt-in table
`testdata/decimal/ieee/rows/huge_trig_extreme.txt`
(`python3 tools/run_huge_trig_extreme.py`); the full gate has the `1E+100000`
class.

### Asymptotically fast elementary kernels (implemented, with open items)

*Status: design and results for [#18](https://github.com/Luna-Flow/floating/issues/18).
The constants (`pi`, `ln 2`, `ln 10` by binary splitting), the `exp`
enclosure (bit-burst, and by tables at medium precision), the `ln` enclosure
(Newton step and arithmetic-geometric mean) and the `sin` and `cos` enclosures
are implemented and merged; `tan` keeps the series. The measured
figures are baselines or results of the implemented part; the figures marked
"projection" come from a cost model fitted to them and are replaced by
measurements as each step lands. The final measurement of the merged kernels is
in "Measured result" below. All arguments in this section are paper arguments;
none is mechanized.*

**Problem.** Every enclosure above is built from a Taylor or artanh series
whose terms are $w$-bit numbers, so one evaluation costs
$O(w / \log w)$ full multiplications, that is $O(w\, M(w) / \log w)$. At
$w \approx 8200$ bits on the native target `exp` takes 17.8 ms, `ln` 164 ms
and `sin` 64 ms (before the fixed-point `ln` and `sin` branches), while the
$8192 \times 8192$-bit product takes 43 µs: `exp` is about 400 products.
The constants are worse when cold: `pi` takes 742 ms, `ln 2` 297 ms and
`ln 10` 146 ms at 8192 bits, which a call without a cached constant pays in
full (MPFR on the same machine: 0.09 ms for `pi`, 0.29 ms for `ln 2`).

**Options.** (1) Binary splitting of the series of a rational argument,
$O(M(w) \log^2 w)$. (2) Bit-burst: split the argument into chunks of
doubling length, evaluate the exponential of each chunk by a series with
few terms (the later the chunk, the smaller it is), multiply the results:
$O(M(w) \log^2 w)$ with binary splitting inside and, with the plain
fixed-point series inside, one cheap unbalanced product per term
(measured: $8192 \times 64$ bits 1.8 µs, $\times 1024$ bits 6.9 µs,
$\times 8192$ bits 43 µs). (3) Newton iteration for `ln` on top of `exp`.
(4) The arithmetic-geometric mean (AGM) for `ln` and `pi`,
$O(M(w) \log w)$ with large constants. (5) More halving and squaring: the
squarings cost one full product each and lose a bit each, so it does not
scale.

**Choice.** Keep the Ziv loop, its working precisions and the exact cases
untouched (see [Certified elementary functions](#certified-elementary-functions)).
Replace only the function that produces the enclosure $[L, U]$ for a given
$w$, and only from a per-target precision threshold upward. Every new
kernel is a pure function $(x, w) \mapsto [L, U]$ of exactly the type the
loop already consumes (`binary_exp_bounds`, `binary_ln_bounds`,
`binary_trigonometric_bounds`, and the constants), so `exp2`, `exp10`,
`sinh`, `cosh`, `pow`, `rootn` and the logarithm family inherit the
speed-up, and the recommended functions of
[#235](https://github.com/Luna-Flow/floating/issues/235) (`compound`, `powr`,
`exp2m1`, `exp10m1`, `log2p1`, `log10p1`, `rSqrt`, the $\pi$-scaled inverses)
are written on the same layer. A kernel returns `None` for any precondition it
cannot verify, and the caller then runs the existing path, so correctness
never depends on the new code covering a case.

*Integer enclosures.* All new kernels work on non-negative integers in
units of $2^{-F}$ with $F = w + g$, using only `Coeff` operations
(`mul`, `add`, `sub_checked`, shifts, `div_rem_checked`, `compare`,
`bit_length`), which exist on every target, so the same source runs on
native, LLVM, Wasm, Wasm-GC and JavaScript. A quantity $E$ is carried as a
pair $(\ell, u)$ of integers with the invariant
$\ell \le E \cdot 2^{F} \le u$. Every step produces a new pair from the old
ones by monotone operations on non-negative numbers, so the invariant is
proved step by step, and the final width $u - \ell$ is a computed integer,
not an estimate. The last step converts to
`Binary::make_coeff(coeff, exp, w, mode=RoundTowardNegative / RoundTowardPositive)`, which is
what the existing fixed-point series already does.

**The fixed-point `ln` series.** For $0<z\le1/3$ the kernel encloses
$2\operatorname{artanh}z$. In units of $2^{-F}$ it forms
$Z=\lfloor 2^Fz\rfloor$, $Q=\lfloor Z^2/2^F\rfloor$, $P_0=Z$ and
$P_k=\lfloor P_{k-1}Q/2^F\rfloor$. At the first $n\ge1$ with $P_n<64$ it
returns bounds from $2[S,S+2n+70]\,2^{-F}$, where
$S=\sum_{k<n}\lfloor P_k/(2k+1)\rfloor$. If no such index occurs by $10000$,
the kernel declines.

All truncations round down. Since $0\le 2^Fz^2-Q<5/3$, the power error
$d_k=2^Fz^{2k+1}-P_k$ satisfies $d_0<1$ and $d_k<d_{k-1}/9+5/9+1<2$ by
induction. Each retained term therefore loses less than two units. The tail
costs at most $(P_n+2)/((2n+1)(1-z^2))<70$ units.

The limb loop reuses five arrays for the power, multiplier, product, quotient
and sum. `fixed_limbs_mul_shift` takes the exact product and shifts it right by
$F$ bits. `bin_coeff_words_div_small` divides by $2k+1\le20001$. JavaScript
uses `Coeff` with host `BigInt`. Tests compare the two integer recurrences
across $60\le F\le700$, including products with a zero top limb.

**Small `log1p` arguments.** For $0<|x|\le1/2$ let
$s=\max(16,-\lfloor\log_2|x|\rfloor)$. When $w\ge192$,
$s\le\max(16,\lfloor w/512\rfloor)$ and $w+s+4$ does not exceed
`binary_precision_max`, form directed bounds on $1+x$ from the original input
at $w+s+4$ bits. The extra places allow for cancellation near one. Monotonicity
gives the logarithm bounds from the endpoints. An exact sum needs one
evaluation.

Otherwise, at each nonzero endpoint of the input enclosure $y=\pm c\,2^e$ the
fixed-point kernel can use $z=|y|/(2+y)=c/(2^{1-e}\pm c)\le1/3$. For $y<0$
negate and exchange the bounds. If the shift or series exceeds its budget, the
scalar enclosure remains available. The final rounding still requires agreement
of the bounds.

**Shared fixed-point toolkit.** The kernels below share one private layer,
`elementary_toolkit.mbt` (issue
[#368](https://github.com/Luna-Flow/floating/issues/368)); each piece states its
error bound once, and the kernel sections add only what is specific to their
series. The extraction is a pure refactor: every kernel returns the same
enclosure $(L, U)$ as before, bit for bit and `None` in the same cases, which
`elementary_toolkit_digest_wbtest.mbt` checks with one digest per kernel and
working precision (a corpus around every per-target threshold, the multiples of
$\ln 2$ and $\pi/2$, tiny and large arguments) against a table generated on
the kernels before the extraction.

1. *Directed conversion* (`fixed_scaled_floor`, `fixed_scaled_exact`,
   `fixed_shift`, `fixed_enclosure`). A fixed-point integer $N$ stands for
   $N / 2^{F}$. `fixed_scaled_floor` rounds toward $-\infty$ and loses less
   than one unit; `fixed_scaled_exact` is `None` unless the scaling is exact;
   `fixed_enclosure` turns an integer pair $(\ell, u)$ into values rounded
   outward (lower bound `RoundTowardNegative`, upper bound `RoundTowardPositive`), swapping
   the ends for a negative result.
2. *Bounded cache* (`BoundedCache[V]`: `find`, `insert`, capacity as a
   parameter, oldest entry dropped first). It replaces the three ad-hoc caches
   (constants, 6 entries per constant; `exp` tables, 24 sets; factorial
   coefficients, 64 entries). A cached value is a pure function of its key, so
   a hit returns the value a recomputation returns.
3. *Term-by-term stage* (`fixed_series_run`, `fixed_exp_series`). With
   $y = N / 2^{s} < 1$, $t_0 = 2^{F}$ and
   $t_i = \lfloor \lfloor t_{i-1} N / 2^{s} \rfloor / i \rfloor$, the exact
   term $\tau_i = 2^{F} y^i / i!$ satisfies $t_i \le \tau_i < t_i + 3$ (the
   deficit $d_i$ obeys $d_i < d_{i-1} y / i + 1/i + 1$). `fixed_exp_series`
   sums until a term is below $2^{8}$ and returns the sum, the last term and
   its index; the exact result is within $t_n + 3n + 3$ above the sum. The
   fixed `exp` stage and the bit-burst `exp` stage use it with their own slack
   constants (4 and 3), and the burst `sin`/`cos` stage uses the step for the
   real and imaginary parts of $e^{iy}$. `binary_sin_cos_fixed_series` runs the
   same loop (`fixed_series_run`: $t_i = \lfloor \lfloor t_{i-1} M / 2^{s}
   \rfloor / d_i \rfloor$ on limb arrays) with $M = x^2$ and its own divisors
   and tail proof (an alternating series); `binary_ln_unit_fixed_bounds` stays
   apart: its recurrence is in $z^2$ with an artanh series of ratio
   $z^2 \le 1/9$.
4. *Binary splitting* (`SplitState`, `split_combine`, `split_combine_t`). A
   state on $[from, to)$ is $(p, q, q\_shift, t)$ with $p = \prod p(k)$,
   $q = \prod q'(k)$, the power of two of $q(k) = q'(k) 2^{e(k)}$ kept apart in
   $q\_shift = \sum e(k)$, and $t = q\, 2^{q\_shift} \cdot$ (partial sum), merged as
   $t = t_{\mathrm{left}}\, q_{\mathrm{right}} 2^{q\_shift_{\mathrm{right}}} +
   p_{\mathrm{left}}\, t_{\mathrm{right}}$. The constants (artanh and
   Chudnovsky series) use $q\_shift = 0$, the series of $e^{N/2^s}$ uses
   $q\_shift = s$ per index from 1 (`split_exp_state`). All of it is exact
   integer arithmetic, so the partial sum is the exact rational
   $t / (q\, 2^{q\_shift})$ and the error bound of a kernel is the bound of its
   omitted tail alone. The complex stage of `sin`/`cos` (`SplitComplexState`)
   keeps its own type because it carries two components and rotates the right
   component by $i^{\mathrm{leaves}_{\mathrm{left}}}$ before the merge; it
   shares `split_combine_t` and the products of $p$, $q$ and $q\_shift$.
   `fixed_split_terms` gives the number of terms for which the omitted tail of
   $\sum N^k / (k!\, 2^{sk})$ is below two units (the proof is in its
   comment).
5. *Rectangular splitting* (`rect_plan`, `rect_powers`, `rect_sum`,
   `rect_inverse_factorials`). For a series $\sum_{i<N} c_i r^i$ with
   nonnegative integer coefficients, $r = a / 2^{F} < 2^{-k}$, $k \ge 4$, and
   $N = b m$ terms, the powers $p_j = \lfloor p_u p_v / 2^{F} \rfloor$
   ($u + v = j$) satisfy $p_j \le 2^{F} r^j < p_j + 2$. With
   $P_\beta = \sum_{j<m} c_{\beta m + j} p_j$, $\mathrm{Acc}_{b-1} = P_{b-1}$ and
   $\mathrm{Acc}_\beta = P_\beta + \lfloor p_m \mathrm{Acc}_{\beta+1} / 2^{F}
   \rfloor$, the sum satisfies $\mathrm{Acc}_0 \le 2^{F} \sum c_i r^i$ and
   its deficit $\varepsilon_\beta$, in the units of the common denominator of
   the $c_i$, obeys
   $\varepsilon_\beta < 2 \sum_j c_{\beta m + j} + 2\,\mathrm{Acc}_{\beta+1} / 2^{F} +
   1 + r^m \varepsilon_{\beta+1}$. On the non-JS targets `rect_sum` computes
   these integers on limb arrays (one product per $c_i p_j$, the Horner step in
   place); the JS target keeps the `Coeff` form. The coefficient sequence is
   the parameter:
   `rect_inverse_factorials` gives $c_i = N!/i!$ for $e^r$ (deficit below 8
   units of $N!$, the constant 10 of `binary_exp_taylor_fixed`); the next
   kernels pass $c_i = D/(2i+1)$ with a common multiple $D$ (the odd
   reciprocals of $\ln$ and $\arctan$) or $N!/(2i)!$ and $N!/(2i+1)!$ (sine
   and cosine, whose alternating signs the caller splits into a positive and a
   negative series in $r^2$ with nonnegative coefficients). The block size
   minimizes a cost estimate (`rect_block_size`) and never changes a result
   bound; `rect_factorial_terms` is the term count for factorial decay.
6. *Reduction by $\ln 2$* (`fixed_exp_reduce`, `fixed_exp_finish`), the
   integer reduction and the closing units of the bit-burst and the table
   `exp`, described in the next two sections, and the chunk schedule of the
   bit-burst (`fixed_burst_chunks`), used by the `exp` and the `sin`/`cos`
   kernels.

The fixed trigonometric series uses 20 guard bits, the fixed and table
exponential kernels reserve at least 16, and bit-burst uses 48. The shared
sine and cosine reduction reserves up to 64 additional bits for cancellation
near multiples of $\pi/2$. The mutation hooks (`BurstMutation`,
`BurstLnMutation`, `BurstTrigMutation`) exercise selected parts of these
bounds.

**`exp`, by ln 2 reduction and bit-burst.** For finite nonzero $x$, let $t$ be
`binary_top_bound(x)`, so $2^{t-1}\le |x|<2^t$. The table and bit-burst
kernels require $-64\le t\le30$, or $2^{-65}\le |x|<2^{30}$. Put
$b=\max(1,t+2)$, $G=F+b+2$ and $P=64\lceil(G+2)/64\rceil$. Let $\ell$ be the
lower endpoint from `binary_ln2_bounds(P)`. The scaled divisor is
$D=\lfloor 2^G\ell\rfloor$ and $L=D/2^G$.

Since $P\ge64$, `binary_ln2_split_bounds` computes
$18\operatorname{artanh}(1/26)-2\operatorname{artanh}(1/4801)+8\operatorname{artanh}(1/8749)$
at $P+16$ bits. Put $v=2^{-(P+16)}$. Each series for
$k\operatorname{artanh}(1/k)$ lies in $[1,676/675]$. Its tail is below $v/256$
and rounding the quotient and then adding the upper tail bound each cost less
than $2v$, so each endpoint errs by less than $5v$. Multiplication by at most
18 rounds by less than $32v$ and division by $k\ge26$ by less than $v$. Each
scaled term thus errs by less than $((18\cdot5+32)/26+1)v<6v$. Both partial
combinations have magnitude below one, so their roundings cost less than $2v$
in total. After rounding down to $P$ bits,
$0\le\ln 2-\ell<20v+2^{-P}<2^{1-P}$. Flooring at $G$ adds less than $2^{-G}$.
Hence $0\le\ln 2-L<2^{1-G}$.

Require $A=2^G|x|$ to be integral. Divide $A=qD+r$ with $0\le r<D$ and require
$q<2^{29}$. For positive $x$ take $n=q$. For negative $x$ take $n=-q$ if
$r=0$, otherwise $n=-q-1$ with scaled remainder $D-r$. Thus
$n=\lfloor x/L\rfloor$ can equal $-2^{29}$ and $R=x-nL$ lies in $[0,L)$. The
final check is $|n|<2^b$.

Put $u=2^{-F}$ and $R_t=u\lfloor R/u\rfloor$. The error
$\delta=x-n\ln 2-R_t=(R-R_t)-n(\ln 2-L)$ has $0\le R-R_t<u$ and
$|n|(\ln 2-L)<u/2$. The errors add for $n<0$, giving $-u/2<\delta<3u/2$ over
both signs. For $F\ge3$, as in both kernels, $e^\delta\ge1+\delta>1-u$ and
$e^\delta\le(1-3u/2)^{-1}\le1+2u$. Thus

$$
e^{x} = 2^{n}\, e^{R_t}\, e^{\delta}, \qquad
1 - 2^{-F} \le e^{\delta} \le 1 + 2 \cdot 2^{-F}.
$$

Since $e^{R_t}<3$, `fixed_exp_finish` subtracts 3 units of $u$ from the lower
endpoint and adds 6 to the upper. It requires the resulting integer width to
be below $2^{F-w-6}$ before scaling by $2^n$ and rounding outward to $w$ bits.

Write $R_t = \sum_j y_j$ with $y_j = N_j / 2^{b_{j+1}}$ the bits of $R_t$ at
positions $(b_j, b_{j+1}]$ after the binary point, $0 = b_0 < b_1 < \dots$,
and $b$ growing geometrically (factor about 4, first chunk about 16 bits; the
constants are tuned per target). Then $y_j < 2^{-b_j}$, $N_j < 2^{b_{j+1} -
b_j}$, and $e^{R_t} = \prod_j e^{y_j}$.

*Stage kernel.* For $y = N / 2^{s} < 1$ let $t_0 = 2^{F}$ and
$t_i = \lfloor \lfloor t_{i-1} N / 2^{s} \rfloor / i \rfloor$ (the second floor
is absent for $i = 1$), and let $\tau_i = 2^{F} y^i / i!$ be the exact terms.
By induction $t_i \le \tau_i$ (both floors round down), and the deficit
$d_i = \tau_i - t_i$ satisfies $d_1 < 1$ and
$d_i < (d_{i-1}\, y + 1)/i + 1$, hence $d_2 < 2$ and
$d_i < 4/3 + 1 < 3$ for $i \ge 3$ (this is the argument of the
fixed-point series already in `elementary_fixed_exp.mbt`, with $y < 1$ in
place of $y \le 1/8$). Stop at the first $n$ with $t_n < 2^{8}$. For
$n \ge 1$ the ratio of consecutive exact terms is at most $y/(n+1) \le 1/2$,
so $\sum_{i > n} \tau_i \le \tau_n \cdot \frac{1/2}{1 - 1/3} < \tau_n <
t_n + 3$. With $S = \sum_{i=0}^{n} t_i$,

$$
S \;\le\; 2^{F} e^{y} \;\le\; S + t_n + 3n + 3 =: S + e_y,
\qquad e_y < 2^{8} + 3n + 3 .
$$

Then $(\ell, u) \mapsto (\lfloor \ell\, S / 2^{F} \rfloor,\; \lceil u\,(S + e_y) /
2^{F} \rceil)$ folds the stage into the running product: $e^{y}$ and the
partial product are in the stated intervals, both are non-negative, and
multiplication is monotone on non-negative numbers, so the new pair satisfies
the invariant. Each stage adds at most $e_y + 2$ units of relative width, so
with at most $J$ stages the final width is below
$J (2^{8} + 3 n_{\max} + 5) + 6$ units, about $2^{15}$ units for
$w = 8192$; $g = 48$ guard bits therefore keep the enclosure within
$2^{-(w+6)}$ relative width, which is the bound the kernel checks (the
current series gives about $2^{-(w+7)}$). The
kernel computes the true width and returns `None` when it exceeds that bound.

*One full product per chunk.* The pair $(\ell, u)$ and the stage $[l, s]$ ($l \le e^{y} \cdot 2^F \le s$, both in units of $2^{-F}$) are folded as $(\lfloor \ell\, l / 2^F \rfloor,\; \lfloor u\, s / 2^F \rfloor + 1)$. Put $w = u - \ell$ and $r = s - l$. Both are short, and the kernel guarantees it: $r$ is below $2^{8} + 3 n + 5$ (the stage bound above), and $w$ never decreases from one fold to the next (each factor $l / 2^F \ge 1$ since $e^{y} \ge 1$), so $w$ is at most the final width, which the final check limits to $2^{g - 6} = 2^{42}$ units, one limb. Observed in 150 folds of the kernel at working precisions 2112 and 8256 bits (36 pseudo-random arguments with magnitudes from $2^{-20}$ to $2^{12}$): $w$ at most 9 bits and $r$ at most 8 bits. Then $u\, s = \ell\, l + \ell\, r + w\, s$ exactly, so the upper bound is formed from the product $\ell\, l$ that the lower bound already needs, plus two products by short numbers: one full product and two unbalanced ones instead of two full products. The integers are the same as before, so no error term arises and the width argument above is unchanged. The first chunk starts from $\ell = u = 2^F$ and is the stage itself, $(l, s + 1)$, without a product.

*Cost.* A stage with $m$-bit numerator at position $b$ needs $n_b \approx F / (b + \log_2 n_b)$ terms, each a product of the shrinking term by an $m$-bit integer, a shift and a division by a one-limb integer. For $w = 8192$ the first chunk (16 bits) needs about 880 terms, the chunk at 65 to 261 bits about 120, the chunk at 261 to 1045 bits about 31, and the last chunks
fewer than 10. The early chunks have too many terms for the fixed-point loop;
they are evaluated by **binary splitting** of $\sum_{i<n} N^i / (i!\, 2^{si})$
with exact integers $(P, Q, T)$, $T = T_L Q_R 2^{s\,|R|} + P_L T_R$, $P = P_L P_R$, $Q = Q_L Q_R$. The enclosure
then has no accumulated rounding: $\ell = \lfloor 2^{F} T / (Q 2^{s(n-1)}) \rfloor$,
$u = \ell + 3$ once $n$ is large enough that $N^n 2^{F} < n!\, 2^{sn}$ (an
integer comparison on bit lengths), because then the tail is at most
$2\, \tau_n < 2$ units. A stage is estimated (not yet measured) at 8 to 14 full
products independent of $N$, a fixed-point stage with $n$ terms costs $n$ unbalanced products, so the crossover per stage is at $n$ of a few tens of terms.

*Term limit.* The exponential and real sine trees require $F + m n \le L(n) + s n$, where $m$ counts the bits of $N$ and $L(n) = \sum_{i=1}^n \lfloor \log_2 i \rfloor$. If the test still fails at $n = 10^6$, the kernel declines before building a tree. A narrow interval alone cannot certify the omitted tail. The caller can try a different enclosure.

*Shared factors.* Set $D_0=1$. For the exponential use $z=N$ and $D_i=i\,2^s$ for $i>0$. For the sine use $z=-N^2$ and $D_i=(2i)(2i+1)\,2^{2s}$. A block $[a,b)$ has denominator $\prod_{j=a}^{b-1}D_j$ and numerator $T=\sum_{i=a}^{b-1} z^{i-a}\prod_{i<j<b}D_j$. Each leaf now has numerator 1. A split at $h$ multiplies the left numerator by the right denominator and adds $z^{h-a}T_R$. The power table supplies the magnitude and the left length determines the sign. Blocks of two or three terms use the same identity directly when the small factors fit in one word. At the root the rational sum is unchanged.

*Term counts by bit length.* For $2^k\le n<2^{k+1}$, summing the complete groups and the last partial group gives $L(n)=k(n+1)-2^{k+1}+2$. The term test is linear in each group. Check its last permitted count, then solve for the least passing count in the first group that qualifies. Each chunk uses this count both to choose a method and to size the tree.

*Short cross terms.* To compute $\lfloor(Ar+Bs+t)/2^F\rfloor$, use the product remainder for $t$ in an exponential fold and $t=rs$ in a trigonometric ball product. Outside JavaScript, for $F\ge88$, $A,B<2^{F+2}$ and $r,s<2^{28}$, put $K=2^{F-32}$ and $H=\lfloor A/K\rfloor r+\lfloor B/K\rfloor s+\lfloor t/K\rfloor$. The scaled sum lies in $[H,H+r+s+1)$. If $H$ and $H+r+s$ have the same quotient on division by $2^{32}$, that quotient is exact. Otherwise use full products. This keeps both endpoints and radii unchanged.

*Implementation (`elementary_burst_exp.mbt`).* The kernel
`binary_exp_bounds_burst` uses $F=w+48$. With the original chunk boundaries at
$16, 64, 256, \dots$ (first chunk 16 bits, factor 4), a chunk is evaluated by
binary splitting when its term count (from the integer bound on
$2^F N^n < n!\, 2^{sn}$, using
$\log_2 n! \ge \sum_{i \le n} (\operatorname{bits}(i) - 1)$) is at least 40,
and by the fixed-point series otherwise. A failed reduction or width check
returns `None` and the caller falls back to the series. (Below the table
kernel's ceiling, next section, the table kernel is tried first.) It is used
from a per-target working precision, kept with the coefficient thresholds
(1024 bits on Native and LLVM, 1088 on Wasm, 640 on Wasm-GC, 256 on
JavaScript). The kernel is slower than the series below roughly 1000 bits on
Native, 600 on Wasm-GC. On JavaScript it wins already at 256. The three chunk
constants were swept on Native. In a repeat on a quiet machine the chosen
point (16, factor 4, split at 40 terms) was the fastest at 8256 bits (1.5 ms
against 1.6 to 2.3 ms for the other tried settings) and within about 15 % of
the fastest at 2112 bits.

The sweep was repeated after the binary-splitting trees and the fold became cheaper (36 settings, 1024 to 8192 bits of precision, `exp` and `sin`, three arguments per size, instructions by the two-count method). The constants (16, 4, 40) stay the best at 8192 bits, but below that a larger first chunk and fewer splitting stages win, and the spread between arguments at one setting is 25 to 30 percent, so a setting is judged by its ratio to the old one on the same argument. On Native the constants are therefore functions of the working precision `w`: for `w <= 3000` the first chunk is 24 bits, the factor 8 and the splitting starts at 80 terms; for `3000 < w <= 6000` the same with factor 4; above 6000 the constants above. Against (16, 4, 40) the instructions per call are 0.69 to 0.99 for `sin` and 0.81 to 0.98 for `exp` at working precisions up to 4160, and the two settings are the same code above 6000. The other targets keep (16, 4, 40) at every precision (not measured). A different chunking gives a different but valid enclosure, so the digest rows of the kernels pin the old constants explicitly and new rows pin the kernels with the constants of the working precision.

The sweep for `exp` alone was repeated after the assembly limb rows became the Native default, in both native states (the default rows and `LUNA_FLOATING_LIMBS=c`), on five arguments per size (three random values in [1, 2), one near $2^{-9}$, one at 0.69) and by the same executable with explicit settings, so that the comparison is not across builds (two builds of identical code differ by up to 3.5 percent in instruction counts). The setting (24, 8, 80) loses 6 to 15 percent on random arguments from 2300 bits of precision on, although it gains up to 2048 bits, and (24, 4, 80) loses 4 to 8 percent up to 2300 bits; so `exp` has its own constants on Native: for `w <= 2200` (24, 8, 80), for `2200 < w <= 2700` (24, 8, 120), for `2700 < w <= 6000` (24, 4, 80), above 6000 (16, 4, 40). Against (16, 4, 40), no argument at any measured size (1024, 1536, 2048, 2304, 2560, 2816, 3072, 3584, 4096, 5120, 6144 bits) is above 1.00 in the default state or above 1.01 in the C state. `sin` and `cos` keep the constants above.

*Evidence for the `exp` kernel.* In `elementary_burst_exp_wbtest.mbt` the
enclosure at $w$ must contain both directed MPFR results at $w+256$ for every
accepted input in a corpus of 224 signed values of 60 to 2000 bits and in
separate boundary cases. The corpus also checks that the enclosure is no wider
than the series enclosure at $w$. A separate test compares the value and flags
of `try_exp_ctx` in four rounding modes when both it and the MPFR reference
give a result.

Three mutations count as detected if the kernel declines or misses a reference
endpoint. They add 64 units to stage lower bounds, remove 40 terms from
splitting stages or take 128 fewer bits of $\ln 2$. A fourth test uses
$x=\pm L$ at $w=64$, with $F=112$ and $G=116$. The remainder is zero, so no
chunk adds width. Omitting the closing units returns singletons at $2$ and
$1/2$, yet $e^L<2$ and $e^{-L}>1/2$. This test requires both mutated calls to
return and miss a directed endpoint. The exact allowances and the fixed-point
stage slack still rely on the bounds above.

In the MPFR 4.2.2 comparison, 35,040 rows (precisions 256 to 4096, four
rounding directions, arguments from $2^{-60}$ to $2^{28}$ and next to
multiples of $\ln 2$) all match. The output is byte-identical on Native, Wasm,
Wasm-GC and JavaScript. The random differential run (`elem`) agrees on 100,000
cases on Native and 20,000 on each other target.

*Measured (native, release, this machine).* Kernel only, $w = p + 64$ bits,
$x \approx 0.7$: 20 ms to 1.97 ms at 8256 bits, 3.3 ms to 0.67 ms at 4160, 594
to 220 µs at 2112, 112 to 87 µs at 1088; below 1000 bits it is slower (37 to
41 µs at 576). End to end, `just bench external quick --ops exp` paired and
alternating with `origin/main` (four rounds, the quiet ones last), floating
time per call: 8192 bits 20.2 and 20.4 ms against 1.78 and 1.69 ms (paired
ratios 9.1 to 12.1), 2048 bits 508 and 517 µs against 187 and 196 µs (2.1 to
2.7), and 53 and 512 bits unchanged within the noise of the machine (0.92 to
1.19). Against the stored MPFR reference of that tool the ratio of the
8192-bit call moves from about 95 to about 8 on the machine of the run (the
machine reads about 1.4 times slower than the stored run, so the drift
corrected values are about 66 and 5.6).

*Ceiling.* At 8192 bits the kernel takes the time of 35 to 45 full-size products
(43 µs each) and spends most of it in products and divisions of $w$-bit
numbers. With a
multiplication and division kernel three times faster, and everything else
unchanged, a first estimate (not measured) is 0.6 to 0.8 ms at 8192 bits and
60 to 80 µs at 2048 bits, which is about 3 to 4 times the MPFR reference
(213 µs and 17 µs). The remaining gap would be allocation and the small-integer
steps of the fixed-point stages.

#### Native fixed-point certificates

For an eligible first attempt on the native C backend, the kernel can
certify a result from an integer center $M$, exponent $e$ and absolute
error radius $r$ in units of $2^e$. Let $b$ be the bit length of $M$.
At precision $p$ every representable value and midpoint in the binade
lies on the grid of spacing $2^{b-p-1}$ in these units, including the
binade boundaries. If $b\ge p+65$, the kernel reads the 64 bits below
the grid position. It requires room for the entire error radius on both
sides, with two extra units for discarded bits. A separate exponent
check keeps the result in the normal range even after a rounding carry.
All values in this open cell have the same rounded result for a given
mode and are inexact. A failed check leaves the ordinary enclosure and
refinement paths available.

For `exp` and `ln` the short attempt needs at least $p+94$ fractional
bits. It uses 192 or 256 bits when the input, exponent and refinement
budget allow it. The same center can supply both directed endpoints.

**Reducing the exponential and logarithm.** Both kernels can use the
same logarithm table. After the three dyadic factors described below,
additional factors $1+2^{-k}$ for $10\le k\le32$ can further reduce
the residual. For `ln`, choose a product $D$ below the normalized
argument $v$. Evaluate the residual as $2\operatorname{atanh}((v-D)/(v+D))$.
For `exp`, start with the reduced argument $R$. With $U=2^F$, let $T$
be the sum of the selected floors of $U\ln d$ for the factors $d$ of
$D$. The leading-word selection rounds the costs up. The full-width
subtraction checks $x=R-T/U\ge0$. At most 26 table entries give
$0\le\ln D-T/U<26/U$. The reconstructed $D\exp(x)$ overestimates
$\exp(R)$ by less than $104/U$ since both factors are below two.
The final bound also includes the series and scaling errors.

**Reducing a trigonometric argument.** After quadrant reduction the
nonnegative angle is below one radian. Up to 1,024 fractional bits
the kernel can use a nearby multiple of $1/64$. At higher precision
it selects angles $2\arctan(2^{-k})$ for $2\le k\le31$ whose sum fits
the residual. Let $A+iC$ be the product of the selected $2^k+i$.
The rotation is exact apart from the bounded error of the tabulated
angles. Its cosine and sine are

$$
\frac{A^2-C^2}{A^2+C^2},\qquad \frac{2AC}{A^2+C^2}.
$$

One rational linear combination recovers the requested component.
Each selected table floor costs less than one unit of angle error,
which also bounds its contribution to the sine or cosine error.
The series evaluator groups terms in blocks and shortens the low
precision blocks only when the omitted words fit its error budget.
The scripts `tools/generate_ln_words.py` and
`tools/generate_rotation_words.py` generate the tables. Their companion
`_test.py` files independently check the bounds.

**`exp`, by tables and rectangular splitting (medium precision).** Below
a per-target working precision (1536 to 3072 bits, see below) the enclosure of
$e^x$ comes from `binary_exp_bounds_table` (`elementary_table_exp.mbt`), the
scheme of Johansson, *Efficient implementation of elementary functions in the
medium-precision range*, ARITH 22 (2015), arXiv:1410.7176, on the integer
arithmetic of `Coeff`. Let $F = w + g$ rounded up to a multiple of 64
($\ge 128$; multiples of 256 above 1024), so $g \ge 16$. The reduction to
$R_t = \lfloor 2^F R \rfloor / 2^F \in [0, \ln 2)$ and the residual factor
$e^{\delta}$ are those of the bit-burst kernel above (3 units below, 6 above
in units of $2^{-F}$, valid because $e^{R_t} < 3$), the very code of
`fixed_exp_reduce` and `fixed_exp_finish` (toolkit piece 6). The Taylor series
of the remainder is the rectangular splitting of toolkit piece 5 with the
coefficients $N!/i!$; its error bound is stated there and not repeated below. Then, with
$K = k_1 + k_2$ ($(k_1,k_2) = (7,7)$ for $F \le 256$, $(6,6)$ up to 1024,
$(6,5)$ above),

$$
R_t = \frac{j_1}{2^{k_1}} + \frac{j_2}{2^{K}} + r,\qquad
j_1 = \lfloor 2^{k_1} R_t \rfloor,\quad
j_2 = \Bigl\lfloor 2^{K}\bigl(R_t - \tfrac{j_1}{2^{k_1}}\bigr)\Bigr\rfloor,\quad
0 \le r < 2^{-K},
$$

all three parts exact multiples of $2^{-F}$, so $e^{R_t} = T_1[j_1]\, T_2[j_2]\,
e^{r}$ with $T_1[j] = e^{j/2^{k_1}}$ ($j \le \lfloor 2^{k_1} \ln 2 \rfloor$) and
$T_2[j] = e^{j/2^{K}}$ ($j < 2^{k_2}$).

*Short Taylor series.* Outside JavaScript, for $N\le20$ and a reduction scale $F$ divisible by 64, the coefficients $N!/i!$ fit in a single word. A descending pass produces them in reverse order. Each term adds a multiple of one stored power to the accumulator. The constant term in each block touches only the high word. Because $0\le r<1/16$, each partial sum $S$ satisfies $S\le 2^F N!e^r<2^{F+64}$. The balanced powers and Horner steps keep the original floors. For $N\le12$ one division by $N!$ finishes the calculation. Otherwise divide first by $13!/2$ and then by $2N!/13!$. Both factors are below $2^{32}$ and $\lfloor\lfloor x/a\rfloor/b\rfloor=\lfloor x/(ab)\rfloor$ for positive integers $a,b$.

*Tables.* Built lazily, one set per value of $F$ (at most 24 sets are kept),
each entry an integer enclosure $L \le 2^{F} e^{j/2^k} \le H$ taken from the
certified kernels already in the library (`binary_exp_bounds_untabled`, the
bit-burst or series path, at $F + 8$ bits). This gives
$L = \lfloor 2^F \cdot \mathrm{low} \rfloor$ and
$H = \lfloor 2^F \cdot \mathrm{high} \rfloor + 1$. A test checks every entry
of two table sets against directed MPFR results at $F + 256$ bits.

*Taylor series of $r$.* Write $r = a / 2^F$, $0 \le a < 2^{F-K}$ (so
$r < 2^{-K}$, $K \ge 11$ in the shapes above). The number of terms $N$ is the
least with $K N + \sum_{i \le N} (\operatorname{bits}(i) - 1) \ge F + 1$; as
$N! \ge 2^{\sum (\operatorname{bits}(i)-1)}$ and the ratio of consecutive terms
is below $1/2$, the tail satisfies $\sum_{i \ge N} r^i/i! \le 2 r^N/N! \le
2^{-F}$: at most one unit. The sum is evaluated by the rectangular
(Paterson–Stockmeyer) splitting of toolkit piece 5, with $N$ rounded up to
$N' = b m$, the integer coefficients $C_i = N'!/i!$ (computed once per $N'$) and
one final division, $E = \lfloor \mathrm{Acc}_0 / N'! \rfloor$; the powers
$p_j$ and the recurrence for $\mathrm{Acc}_\beta$ are those defined there, with
$e_j := 2^F r^j - p_j < 2$ (so $e_0 = e_1 = 0$).

*Error of the series.* The exact counterpart is $\mathrm{Acc}^*_0 = N'!\, 2^F
\sum_{i<N'} r^i/i!$, and every computed quantity is a lower bound of its exact
counterpart. Let $\varepsilon_\beta = \mathrm{Acc}^*_\beta - \mathrm{Acc}_\beta$
in units of $N'!$. The deficit of $P_\beta$ is $\sum_{j\ge 2} C_{\beta m+j}
e_j / N'! < 2 \sum_{j \ge 2} 1/(\beta m + j)! \le 2(e - 2) < 1.44$ ($e_0 = e_1
= 0$). In the Horner step the error of $p_m$ contributes $e_m
\mathrm{Acc}^*_{\beta+1} / (2^F N'!) < 2 e^{r} < 3.4$ (because
$\mathrm{Acc}^*_{\beta+1} \le N'!\, 2^F e^{r}$), the propagated error
$p_m \varepsilon_{\beta+1} / 2^F < \varepsilon_{\beta+1}/16$, and the floor less
than one unit. So $\varepsilon_\beta < 1.44 + 3.4 + 1 + \varepsilon_{\beta+1}/16$,
whence $\varepsilon < 6.2 \cdot 16/15 < 7$ for every block. The final floor
loses less than one more unit, and the tail at most one:

$$
E \;\le\; 2^F e^{r} \;<\; E + 10 .
$$

*Assembly.* In units of $2^{-F}$ the lower bound is
$\lfloor \lfloor L_1 L_2 / 2^F \rfloor E / 2^F \rfloor - 3$ and the upper
bound is
$\lfloor (\lfloor H_1 H_2 / 2^F \rfloor + 1) (E + 10) / 2^F \rfloor + 1 + 6$.
All factors are positive, so the products preserve containment. The reduction
and width checks are shared with bit-burst, including the limit $q<2^{29}$
before the sign adjustment. If a check fails, the caller tries the other
kernels.

*Why results are bit-identical.* The kernel only supplies an enclosure of $e^x$
to the Ziv loop of `exp_ctx` and of the functions built on it (`exp2`, `exp10`,
`expm1`, `pow`, `compound`, `powr`, the hyperbolic functions, the decimal
elementary functions). Correct rounding is unique, so any valid enclosure gives
the same value and flags. A different enclosure can only change how many
precision steps the loop takes. The proof obligation is therefore exactly the
validity of the enclosure, which the analysis above establishes and the
white-box tests check against directed MPFR results at $w + 256$ bits.

*Evidence.* `elementary_table_exp_wbtest.mbt` checks containment of the MPFR
pair at $w+256$ for accepted inputs among 256 signed cases at working
precisions 53 to 1000. Other cases cover table nodes and their neighbors,
changes of table shape, multiples of $\ln 2$ up to $n=10^6$ and declined
inputs. The Taylor stage is checked on extreme and random remainders for $F$
from 80 to 2100, including its width bound of 10 units.

*Measured (release, this machine, kernel only, $x \approx 0.7$).* Native:
53 bits 7 µs against 10 µs for the series; 100 bits 2.5 against 5.6; 300 bits
4.9 against 12.6 (bit-burst 24); 1000 bits 20 against 42 (burst 69); 2000 bits
94 against 111 (burst 143); 3000 bits 245 against 208. The crossovers (table
kernel first up to 1792 bits on Native and LLVM, 2048 on Wasm, 1536 on Wasm-GC,
3072 on JavaScript) are per-target constants beside the bit-burst threshold.
Above them the bit-burst kernel (from its own threshold) and the series
are unchanged. The cost of the table kernel is dominated by a few
dozen `Coeff` operations of 100 to 250 ns each at these sizes, and by the
size of the integer coefficients $N'!/i!$ above 2000 bits, which is why it
loses there.

**`ln`, by verified Newton step.** Write $v = m\, 2^{k}$ with
$m \in [2^{-1/2}, 2^{1/2})$, so $\ln v = k \ln 2 + \ln m$. Take any dyadic
$y_0$ with about $w/2 + 16$ bits (from the same function at half the
precision, recursively, down to the existing series). Correctness does not
depend on how good $y_0$ is, only the speed does. Let $[E_\ell, E_u]$ be the
enclosure of $e^{y_0}$ from the kernel above and
$q_\ell = m / E_u$, $q_u = m / E_\ell$ (directed divisions). Since
$\ln$ is monotone, $\ln m = y_0 + \ln(m / e^{y_0}) \in y_0 + [\ln q_\ell, \ln q_u]$,
and for $|u| \le 1/2$ one has $u - u^2 \le \ln(1 + u) \le u$, so

$$
\ln m \in \bigl[\, y_0 + (q_\ell - 1) - (q_\ell - 1)^2,\;\; y_0 + (q_u - 1) \,\bigr]
$$

whenever $|q_\ell - 1|, |q_u - 1| \le 1/2$ (checked at run time, else `None`).
If $|\ln m - y_0| \le 2^{-(w/2+8)}$ the quadratic term is below
$2^{-(w+14)}$ and the width is that of $E$. Adding $k \ln 2$ uses the exact
integer product of $k$ with the dyadic bounds of $\ln 2$. For $|m - 1| <
2^{-16}$ the existing artanh series has $O(w/16)$ terms and stays in use. The
cost is that of one `exp` at $w$ plus the recursive call at about $w/2$
(about $1.5$ times one `exp` in total) plus two divisions. Projection at
8192 bits: 3 to 6 ms, against 164 ms today (41 ms projected for the fixed-point
branch).

*Implementation of the `ln` step (`elementary_burst_ln.mbt`).*
`binary_ln_unit_burst_bounds` encloses $\ln v$ for $1 + 2^{-16} < v \le 2$
(the unit enclosure that `binary_ln_bounds` adds $k \ln 2$ to). With
$\mathrm{inner} = w + \max(0, 2 - \operatorname{top}(v - 1))$ bits, so that an
argument near 1 keeps $w$ significant bits of the result, $y_0$ is the lower
end of the enclosure of $\ln v'$ at $\mathrm{inner}/2 + 16$ bits, where $v'$ is
$v$ rounded to that many bits (the same function one level down, so the
recursion ends in the series below the threshold); $[E_\ell, E_u]$ is the `exp`
kernel at $\mathrm{inner} + 8$ bits; the two divisions and the final
operations use $\mathrm{inner} + 24$ bits with directed rounding, and the result
is rounded outward to $w$ bits. It declines (and the series runs) for
$v \le 1 + 2^{-16}$ or $v > 2$, when $|q - 1| > 1/2$, and when the width of the
result exceeds 8 units of $2^{-\mathrm{inner}}$. The thresholds, kept with the
other coefficient-kernel thresholds, are 1152 bits on Native and LLVM, 1280 on
plain Wasm and on JavaScript and 576 on Wasm-GC (the kernel is slower than the
fixed-point series below roughly 1000 bits on Native, 500 on Wasm-GC and 1200 on
Wasm and JavaScript).

*Evidence for the `ln` step.* White-box tests
(`elementary_burst_ln_wbtest.mbt`): for every argument of a corpus of 158
values in $(1, 2]$ (random, near 1 down to $2^{-100}$, near 2, 3/2, 5/4) that the
kernel accepts, the enclosure at $w$ contains the series enclosure at $w + 256$;
it is no wider than the series enclosure at $w$; `ln_ctx` returns the same value
and flags as the Ziv loop on the series alone in four rounding directions; and
the kernel declines out of range. Two deliberately wrong variants are caught:
a bias of 8 units in the lower bound, and a poor start value (about $w/8$ bits)
with the quadratic term dropped. A poor start value with the quadratic term
kept only widens the enclosure and the test checks that it is still valid. One
obligation is not reached by the tests: dropping the quadratic term with the
real start value is not detected, because $u^2 \approx 2^{-(w+26)}$ is below the
width of the `exp` enclosure; its justification is the paper argument
($u - u^2 \le \ln(1+u)$ for $u \ge -1/2$), not the tests. MPFR 4.2.2
comparison: 13,200 rows (precisions 256 to 4096, four rounding directions,
arguments with binary exponents from $-1000$ to $10^5$, near 1 and near
powers of two; the threshold was set to 256 for this run so that every row used
the kernel) all match, and the output is byte-identical on Native, Wasm, Wasm-GC
and JavaScript.

*Measured for the `ln` step (native, release, this machine, on the 64-bit limbs,
the Karatsuba and the division of #324, #326 and #328).* Kernel only,
$w = p + 64$ bits, $v$ random in $[1, 2)$, against the fixed-point series of #319
(the machine was loaded, the ratios are the figure): 23.0 ms to 2.24 ms at 8256
bits (10.3 times), 3.27 ms to 0.75 ms at 4160 (4.4), 581 to 309 µs at 2112 (1.9),
equal at 1024; slower below about 1000 bits (0.5 to 0.8 times at 384 to 768).
End to end, `just bench external quick --ops ln` paired and alternating with
`origin/main`, four rounds on a loaded machine (load average about 10), the
floating time per call: 8192 bits 27.0, 25.6, 25.6 and 28.0 ms against 2.43,
2.40, 2.57 and 2.44 ms (paired ratios 11.1, 10.7, 10.0 and 11.5), 2048 bits 695,
565, 639 and 856 µs against 300, 295, 378 and 365 µs (2.3, 1.9, 1.7 and 2.35),
512 and 53 bits unchanged (0.98 to 1.07 at 53 bits, 0.99 to 1.36 at 512 bits,
where the code path is the old one and the machine was noisy). The raw ratio to the
stored MPFR medians (floating time of the day over the stored MPFR median) of the
8192-bit call goes from 221 to 243 to 21 to 22, and of the 2048-bit call from 37
to 57 to 20 to 25. MPFR re-measured on the machine at that time reads 1.9 to 2.0
times slower than the stored run at 8192 bits and 1.65 times at 2048 bits (the
load), so the drift-corrected ratios are about 10.7 to 11.4 at 8192 bits and
about 12 to 15 at 2048 bits; an earlier run on a quiet machine gave
11.5 to 13.6 at 8192 bits (on the previous division kernel).

**`ln`, by three-stage reduction and rectangular splitting.** On the C native backend, `binary_ln_unit_table_bounds` handles an outermost call with working precision $192\le w\le8290$ when the normalized input $1+2^{-9}\le v<2$ is exact at $w$ bits. The ordinary scalar call starts at $w=p+64$, so the first attempt is eligible for $128\le p\le8226$. Refinements recheck the working precision. Nested calls, other targets and declined enclosures retain the existing paths. A narrow interval may first evaluate its lower endpoint at $p+16$ bits. This gives $w=p+80$, so the first trial is eligible for $112\le p\le8210$, including $p=8192$.

Set $a=\lfloor8v\rfloor$, $b=\lfloor2^9v/a\rfloor$, $c=\lfloor2^{18}v/(ab)\rfloor$ and $d=abc/2^{18}$. Then $8\le a<16$, $64\le b<72$, $512\le c<520$ and $d\le v<d(1+1/c)$. Thus $z=(v-d)/(v+d)<2^{-10}$ and $\ln v=\ln(a/8)+\ln(b/64)+\ln(c/512)+2\operatorname{atanh}z$. Both integers in the ratio for $z$ are formed exactly after scaling by a common power of two.

For $x=1+j/2^s$, $s\in\{3,6,9\}$ and $1\le j\le7$, `tools/generate_ln_words.py` certifies $\lfloor2^{8320}\ln x\rfloor$ using integers. Put $t=j/(2^{s+1}+j)<1/3$ and evaluate $2\operatorname{atanh}t$ with $8384$ fractional bits. Before doubling, floor the first term. Multiply the previous term by $t^2(2n-1)/(2n+1)<1/9$ and round down at every step. Each term loses less than two units. At the first computed term below 64, the exact tail starting there is below $66/(1-1/9)<75$ units. For $n$ retained terms with integer sum $T$, both $2T$ and $2T+4n+150$ must give the same integer after shifting right by 64 bits.

One static array holds 21 nonzero rows of 130 words each, or 21,840 bytes of data. For $F=64\lceil(w+30)/64\rceil\le8320$, the most significant $F/64$ words of each row give $\lfloor2^F\ln x\rfloor$ exactly. The three selected rows add without overflow because $\ln d<1$. No runtime generation or mutable cache is needed. Other backends compile only an inline function returning `None`.

For $Z=\lfloor2^Fz\rfloor>0$, put $k=F-\operatorname{bits}(Z)$. Since $z<2^{-k}$, the tail after $N=\lceil F/(2k)\rceil$ terms of $\operatorname{atanh}z$ is below $2^{-F}$. For blocks of $m$ terms, block $\beta$ uses $F-64\beta\lfloor2km/64\rfloor$ fractional bits. Its weight $z^{2m\beta}$ ensures that one local unit contributes at most one final unit. The number of full-width products is at most $m+\lceil N/m\rceil-1$, in addition to the initial square.

With at least 24 words and three blocks, up to three adjacent blocks share one long division for the same power. Since $N\le416$, the product $D$ of their odd denominators is at most $831^3<2^{30}$. For the power $P$ at the first scale, let $X=\lfloor P/B^t\rfloor$ at a later scale, with $B=2^{64}$. Dropping $t$ words of $\lfloor P/D\rfloor$ gives $q=\lfloor X/D\rfloor$. As $0\le X-qD<D<B$, the low word alone gives the remainder $R=X-qD$. For each denominator $d$ the exact contribution is $\lfloor X/d\rfloor=q(D/d)+\lfloor R/d\rfloor$. The block sums and their error bounds are unchanged.

For a product divided by $B^h$ with $B=2^{64}$, each omitted limb pair $i+j\le h-3$ contributes less than $1/B$. At most $256^2$ such pairs and a final floor cost less than two units. The odd powers and the block multiplier each lose less than three units. Each block therefore loses less than $4m$ units in its terms and at most four more in the Horner step. This gives an error bound of $(4m+4)\lceil N/m\rceil+1$ units for $\operatorname{atanh}z$, including the tail. Double the bound and add three for the table floors. For $Z=0$ a total of seven units suffices.

**`ln`, by the arithmetic-geometric mean.** The following thresholds apply when the three-stage reduction above does not return an enclosure. For the outermost `ln` call (never for the constants, which the mean needs) and for $1 + 2^{-16} < v \le 2$ the enclosure of $\ln v$ is built from $\ln s = \pi / (2\, \mathrm{AG}(1, 4/s))$ up to a model term, with $s = v\, 2^{m}$, $m = \lceil p/2 \rceil + 2$ (so $s > 2^{p/2 + 2}$ and $4/s^2 < 2^{-(p+2)}$), $\ln v = \ln s - m \ln 2$.[^brent-agm] Every step below has a stated bound; none uses MPFR's constants.

1. *The argument.* $x = 4/s = (4/v)\, 2^{-m}$: one division rounded to nearest at $p$ bits, relative error at most $2^{-p}$, then an exact shift. $\mathrm{AG}$ is increasing in each argument and homogeneous of degree one (both maps $(a, b) \mapsto ((a+b)/2, \sqrt{ab})$ are), so for $\theta \ge 0$: $\mathrm{AG}(1, x) \le \mathrm{AG}(1, x(1+\theta)) \le \mathrm{AG}(1+\theta, x(1+\theta)) = (1+\theta)\, \mathrm{AG}(1, x)$, and symmetrically for $\theta < 0$: the relative error of $x$ moves $\mathrm{AG}$ by at most as much.
2. *The iteration.* $u' = \sqrt{u v}$, $v' = (u+v)/2$ from $(x, 1)$, every product, square root and sum rounded to nearest at $p$ bits (relative error $\delta = 2^{-p}$ each). The halving of the sum is exact and is made by changing the exponent of the already normalized coefficient, and the root is the correctly rounded one, taken from the limb-array kernel of the public square root (the context form gives the same value and costs 39 percent more at 2140 bits); neither changes a value, so the induction below is that of the plain iteration. With the exact sequence $(U_k, V_k)$ and $u_k = U_k (1 + a_k)$, $v_k = V_k (1 + b_k)$, $|a_k|, |b_k| \le \varepsilon_k$: the product has $(1+a)(1+b)(1+\eta_1)$, the root halves the exponent of that factor and adds one rounding, the sum is bounded by $(1 + \varepsilon)(1 + \eta_3)$ and halving is exact, so $\varepsilon_{k+1} \le \varepsilon_k + 2\delta + O(\delta\, \varepsilon_k)$, and $\varepsilon_n \le (3 n + 4)\delta$ for $n < 64$ (MPFR's analysis of the same iteration, with the Higham calculus, gives $3n/2$; ours is looser by 2).
3. *Stopping.* After each iteration stop when $|u - v| < 2^{\operatorname{top}(v) - p + 3} \le 16\,\delta v$ (tested on exponents; when the exponents of $u$ and $v$ differ by 2 or more the two differ by more than half of the larger, which is not below $16\,\delta v$, so the difference is formed only when they differ by at most 1). A tolerance of one unit would never stop: two nearest-rounded means can stay one unit apart. $\mathrm{AG}(U_n, V_n)$ lies between $U_n$ and $V_n$, which differ by at most $16\,\delta v + 2 \varepsilon_n v (1 + \varepsilon_n)$, so $|\mathrm{AG}(1, 4/s) - v_n| \le e\, v_n$ with $e = (9 n + 30)\delta$ (the $+1$ from step 1 included). The code forms $v_n (1 \pm e)$ with directed products.
4. *The model term.* With $F = \pi / (2\, \mathrm{AG}(1, 4/s))$ the lower bound uses $\ln s \ge F (1 - 4/s^2)$ and the upper bound $\ln s \le F$. Both follow from two equations of the NIST Digital Library of Mathematical Functions, for $0 < k < 1$ and $k' = \sqrt{1 - k^2}$: DLMF 19.8.5, $K(k) = \pi / (2\, \mathrm{AG}(1, k'))$, and DLMF 19.9.2, $1 + k'^2/8 < K(k) / \ln(4/k') < 1 + k'^2/4$. Put $k' = 4/s$ with $s > 4$ (so $0 < k' < 1$ and $\ln(4/k') = \ln s$): $F = K(k)$ by 19.8.5 and 19.9.2 reads $(1 + 2/s^2) \ln s < F < (1 + 4/s^2) \ln s$. Hence $\ln s < F$, and $\ln s > F / (1 + 4/s^2) > F (1 - 4/s^2)$ since $1/(1 + x) > 1 - x$ for $x > 0$. The same inequality gives the lower bound $F - \ln s > 2 \ln s / s^2$ as a by-product. The range is $s > 4$, and the kernel's $s > 2^{p/2 + 2}$ with $p \ge 64$ satisfies it. Numerically (exact decimal arithmetic, $s = 2^k$, $k = 1 \ldots 40$) the ratio $(F - \ln s) / (4 \ln s / s^2)$ is between 0.532 and 0.964, inside the interval $(0.5, 1)$ that 19.9.2 predicts (the values for $k = 1, 2$, that is $s \le 4$, are also inside, though DLMF does not cover them). The code subtracts $F\, 2^{-(p-2)}$, sixteen times the term $4/s^2 < 2^{-(p+2)}$ that the lemma needs, and the error margin $e F$ of step 3 is more than a hundred times that term: the factor is slack, not a need, and is kept as it is.
5. *The constants and the result.* $\pi_l \le \pi \le \pi_u$ at $p + 8$ bits and $\ln 2$ at $p + 16$ bits (the cached enclosures), $F_l = \pi_l / (2 v_n (1 + e))$ and $F_u = \pi_u / (2 v_n (1 - e))$ by directed divisions, $m \ln 2$ by directed products with the integer $m < 2^{\lceil \log_2 p \rceil}$, and the subtraction directed. Cancellation: $F$ and $m \ln 2$ are about $0.35 p$ and the result about $2^{\mathrm{lead}}$ with $\mathrm{lead} \ge -16$, so about $\log_2(0.35 p) + 16 \le 28$ bits are lost; they are paid once in the working precision $p = w + (2 - \mathrm{lead}) + \operatorname{bits}(w) + 16$ (no restart, as MPFR does). The width of the result is at most $2^{-(w + 3)}$ by this choice and is checked (as in the Newton step): a wider result returns `None` and the Newton step or the series runs.

*Cost.* $n$ iterations of one product, one square root and one sum: $n = 18$ at 2112 bits and 22 at 8256 bits (exact decimal AGM of $(1, 4/2^{p/2+1})$, 14 at 512), about $2 \log_2 p - 4$. Per call: $n$ products, $n$ square roots, 3 divisions (one for $4/v$, two for $F$), about 5 products by short numbers, the two cached constants. In multiplication units ($M$ of the same side, the 0.11.0 baseline) this is about 66 at 2048 bits and 61 at 8192 against 178 and 133 for the Newton step and 65 and 55 for MPFR: the count equals MPFR's, so the ratio to MPFR stays at the ratio of the product and square-root kernels (about 4).

*Choice of path.* The mean costs the same for every argument in $(1 + 2^{-16}, 2]$, the series of an argument $1 + d$ with $|d| \approx 2^{-k}$ needs about $p/(2k)$ terms: they meet at $k \approx 16$ at 2048 bits, which is the existing bound `binary_ln_burst_near_one_bits`, so the argument ranges of the Newton step and of the mean are the same, and below $1 + 2^{-16}$ the series remains. The threshold `binary_ln_agm_min_precision` (native: 1152 working bits, per target; it was 640 before the series ran on limb arrays, which made the series cost 0.27 to 0.39 of its former cost at 117 to 576 working bits) is chosen from the instruction counts below and from a re-measurement on both limb-row tiers (the series below 768 working bits, the Newton step from 768 to 1151, the mean from 1152; `binary_ln_entry_min_precision` is 768); the other targets are not measured and keep the kernel off (the constant is $2^{30}$ there), so their results are unchanged. The Newton step stays for working precisions below the threshold and as the fallback of the width check. The mean is returned at the working precision and a `Binary` holds at most `binary_precision_max` (268,435,456) bits, so above that working precision the route declines at once (before any computation) and the Newton step or the series decides, as for any other declined route; the result is a certified enclosure of the same value, only slow.

*Result* (native, instructions retired per call, Newton step before and mean after):

| `ln` precision (bits) | Newton step | mean | ratio |
| ---: | ---: | ---: | ---: |
| 512 | 501,445 | 509,327 | 1.016 |
| 640 | 680,378 | 566,571 | 0.833 |
| 1024 | 1,536,465 | 817,721 | 0.532 |
| 2048 | 4,096,676 | 1,798,574 | 0.439 |
| 4096 | 10,223,975 | 5,172,641 | 0.506 |
| 8192 | 27,924,307 | 17,172,621 | 0.615 |

The enclosure is verified by the same tests as the Newton step (containment of the exact result shown by the series at 256 bits more, no wider than the Newton enclosure, declined outside its range, mutated kernels caught). The results of `ln`, `log2`, `log10` and the inverse hyperbolic functions are correctly rounded from either enclosure, so they do not depend on which one ran.

**Integer reduction for sine and cosine.** For $k=1+\operatorname{top}(x)$
in $[-64,4096]$, `fixed_trig_reduce` uses a base scale $B$, $F_0=B+64$ and
$G=F_0+\max(1,k)+2$. It takes the cached bounds on $\pi$ at $G+3$ bits
rounded up to a multiple of 64 and floors both bounds on $\pi/2$ to the grid
of $2^{-G}$. It checks that the grid points are equal or adjacent. The lower
point $H$ therefore satisfies $0\le\pi/2-H<2^{1-G}$. One Euclidean division
on this grid gives the nearest integer $n$ to $|x|/H$ and the exact
remainder $R=|x|-nH$ with $|R|\le H/2$. Since $H>1$ and $|x|<2^k$,
$n\le 2^{\max(1,k)}$. For this same integer $n$ the true residual
$r=|x|-n\pi/2$ satisfies $|r-R|\le n\,2^{1-G}\le 2^{-F_0-1}$.

Set $\ell=\max(0,1-\operatorname{top}(R))$, $F=B+\ell$ and
$R_t=\lfloor2^F|R|\rfloor/2^F$. The reduction declines if the input
does not fit the grid exactly, $R=0$, $\ell>64$ or a bound check fails.
Otherwise $F\le F_0$ and $|r-\operatorname{sign}(R)R_t|\le1.5\cdot2^{-F}$.
Sine and cosine are 1-Lipschitz, so adding two units of $2^{-F}$ covers
the error in either component. The quadrant $n\bmod4$ and the signs of
$x$ and $R$ determine the component and sign. This identity holds for
any integer $n$, including near a tie of the nearest quotient.

**Sine and cosine by bit-burst.** `binary_trig_bounds_burst` takes $B=w+48$
and cuts $R_t$ into dyadic chunks. The first chunk size and growth factor
depend on the target and working precision. For a chunk $y=N/2^s<1$ with
fewer than `split_min_terms` terms, the even and odd terms of the fixed-point
series for $e^{iy}$ give $\cos y$ and $\sin y$. Each series alternates and
decreases in magnitude. The term deficit is below 3 as in the `exp` stage,
so stopping at $t_j<2^8$ gives radius $3j+t_j+3$ for each sum.

*Rotation in `elementary_burst_trig.mbt`.* Each component is a ball in
units of $2^{-F}$. For midpoints $a,b$ and radii $\alpha,\beta$ the product
has midpoint $\lfloor ab/2^F\rfloor$ and radius
$\lfloor(a\beta+b\alpha+\alpha\beta)/2^F\rfloor+2$. The first stage
initialises $(C,S)$. Each subsequent stage $(c,s)$ updates the pair to
$(Cc-Ss,Sc+Cs)$, checking that the midpoint of the difference is
nonnegative. The last fold uses just two products for the requested
component. After adding the two units of angle error, the kernel requires
a positive lower bound on the magnitude and an absolute width below
$2^{-(w+\ell+6)}$ before outward rounding. Bit-burst starts at 1536 working
bits on Native and LLVM, 2112 on Wasm, 640 on Wasm-GC and 256 on JavaScript.

*First rotation on native C.* For the default 24-bit first chunk $N/2^{24}$ with $0<N<2^{24}$, the native C backend can replace the first series by at most four table lookups and three rotations. This requires $w\ge1536$ and $1584\le F\le2240$, including the extra bits for cancellation. Other scales, explicit schedules and mutation tests keep the ordinary stage. A failed rotation also falls back to that stage.

Set $P_0=0$ and $P_i=\lfloor N\cdot64^i/2^{24}+1/2\rfloor$ for $1\le i\le4$. With $d_i=P_i-64P_{i-1}$ we have $\sum_i d_i/64^i=N/2^{24}$. The first digit is in $[0,64]$. Later digits satisfy $|d_i|<65/2$ by the two rounding errors, hence $|d_i|\le32$. For a negative digit, swap the sine and cosine before and after the usual rotation by $|d_i|/64^i$. Swapping conjugates a rotation to its inverse and preserves the error radii. Every partial angle $P_i/64^i$ lies in $[0,1]$.

The 160 nonzero magnitudes across the four positions use 89,600 bytes of table data. `tools/generate_trig_words.py` brackets each sine and cosine by consecutive rational Taylor sums until both give the same floor at 2240 bits. Keeping the leading $F$ bits therefore gives the exact floor at that scale. Each component starts with radius one. If the previous radius is at most $r$, the product bound above gives at most $r+3$ per product and $2r+6$ after a rotation. Three rotations give at most 50 units. The final width and sign checks still apply.

*Short final rotation.* Put $U=2^F$, $y=N/U$, $m=\operatorname{bits}(N)$ and $a=F-m$. For $3a\ge F$, project both midpoints onto $[0,U]$, which contains both true components. This cannot increase either input error. For the requested midpoint $J$ and the other midpoint $K$, the Taylor approximation $J(1-y^2/2)\pm Ky$ loses at most $U(y^3/6+y^4/24)<5/24$ units. Use the plus sign for sine. Truncating $K/U$ to $m$ fractional bits and flooring the linear term costs less than two units. With $c=2m-F$, omit the quadratic term if $c\le0$ since it is below half a unit. Otherwise truncate the three normalised factors in $2^{c-1}(J/U)(N/2^m)^2$ to $c$ fractional bits and floor the product. This costs less than $3/2+1$ units. The rotation coefficients have magnitude at most one, so the sum of the input radii plus five units suffices. A negative difference falls back to the ordinary fold.

*Tighter sine term count.* For $y=N/2^s$, choose $N\le A2^r$ with $A\le128$. The eighth power of $A$ fits in one word. Then $y^8\le2^{-b}$ for $b=8(s-r)-\operatorname{bits}(A^8-1)$. For $n\ge3$, put $h=2^k\le n<2h$ and $j=n-h$. Summing $\log_2(1+t)\ge t$ for $0\le t\le1$ over dyadic groups gives $\log_2(n!)>D=L(n)+(h-1-k)/2+j(j+1)/(2h)$. The inequality is strict at the factor three. When the original split count exceeds three, search from three to that count by bisection for the first $n$ with $nb+\lfloor8D\rfloor\ge8F$. Then $y^n/n!<2^{-F}$, so $\lfloor n/2\rfloor$ leaves suffice.

*Reference for binary splitting.* The tests retain the complex series as
a consistency check of the real tree. For an index $j\ge1$ the numerator
factor is $iN$ with $i^2=-1$, $p=N^{\mathrm{leaves}}$, $q=\prod j$, and
$t=t_L q_R 2^{s\,\mathrm{len}_R}+i^{\mathrm{leaves}_L}p_Lt_R$.
Multiplication by a power of $i$ only permutes and negates components.
The partial sums are exact rationals.

*The binary-splitting stages by the real series of the sine.* A stage whose chunk has at least `split_min_terms` terms does not evaluate the complex series $e^{iy}$, $y = N/2^s < 1$ (a tree with two signed components and five products per node), but the real series $\sin y = y\, S(y^2)$, $S(z) = \sum_{k \ge 0} (-z)^k / (2k+1)!$, as a tree over the indices $k = 0 \ldots n'-1$ with $p(k) = -N^2$, $q(k) = 2k (2k+1)\, 2^{2s}$ ($k \ge 1$) and a signed $T$, merged exactly as the tree of $e^{y}$ (powers of $N^2$ from the power table, sign $(-1)^{\ell}$ from the parity of the left leaves, the signed merge of `split_combine_t`). The exact partial sum is $T / (Q\, 2^{q_{\mathrm{shift}}})$ and the sine is $N T / (2^{s}\, Q\, 2^{q_{\mathrm{shift}}})$, the same rational as the imaginary part of the complex tree over $2n'$ indices (the test compares the two as integers).

*Term count.* Let $n$ be the term count of the exponential series from the integer bound of the `exp` stage: $2^F N^n < n!\, 2^{sn}$, which follows from $F + m n \le L(n) + s n$ with $m = \operatorname{bits}(N)$ and $L(n) = \sum_{i \le n} (\operatorname{bits}(i) - 1) \le \log_2 n!$. The bound holds for every larger count: going from $n$ to $n+1$ the left side grows by $m \le s$ (since $N < 2^s$ gives $m \le s$) and the right side by $\operatorname{bits}(n+1) - 1 + s \ge s$, so $F + m(n+1) \le L(n+1) + s(n+1)$. The first omitted term of the sine series has the exponent $2n' + 1$, and with $n' = \lfloor n/2 \rfloor$ this is at least $n$, so that term is $y^{2n'+1} / (2n'+1)! < 2^{-F}$, below one unit. The series alternates and its terms decrease ($y^2 < 1$, the ratio of consecutive terms is $y^2 / ((2k+2)(2k+3)) < 1$), so the whole tail is below one unit in size; the floor of the quotient loses less than one unit; the ball $[q - 1, q + 3]$ (midpoint $q + 1$, radius 2, as for the complex stage) contains $\sin y$.

*The cosine of the stage.* Each chunk satisfies $0 < y \le \pi/4$, so $\cos y = +\sqrt{1 - \sin^2 y}$. In units of $2^{-F}$, write $U = 2^F$ and clamp the sine ball $[L,H]$ to $[0,U]$. Since $c(s) = \sqrt{U^2-s^2}$ decreases on this interval, the cosine bounds are $\lfloor c(H)\rfloor$ and $\lfloor c(L)\rfloor+1$. When $L=0$, use $U$ as the upper bound. The first integer square root gives $U^2-H^2=q^2+r$ with $0\le r<2q+1$. For $L>0$, add $(H-L)(H+L)$ to $r$ to obtain $q^2+r=U^2-L^2$. While $r\ge 2q+1$, decrease $r$ by $2q+1$ and increment $q$. This preserves the equality and keeps $r$ nonnegative. As soon as $r<2q+1$, $q=\lfloor c(L)\rfloor$. If eight increments do not suffice, compute that integer square root directly. Both paths give the same bounds. The midpoint is the floor of their mean and the radius is the upper bound minus the midpoint.

*Evidence for the real stage.* The two trees are compared as integers (the real sine tree against the imaginary part of the complex tree, 390 combinations of numerator size, shift and term count), the stage balls against the balls of the complex stage kept in the test file as the reference (they intersect, and the sine radius is the same), the kernel against the series enclosure at working precision +256 bits by the existing burst tests, and the rounding rules by a deterministic test of the cosine ball: for a given $s$ the ends are the floor of the root and the floor plus one (so a cosine strictly between them is enclosed only with the plus one), for $s = 0$ the end is $2^F$; the mutations "ends swapped" and "plus one omitted" change the ends. Instructions per call of `sin` and `cos` at 2048, 4096 and 8192 bits: 0.68 to 0.83 of before on three arguments per size.

*Evidence for the `sin` and `cos` step.* White-box tests
(`elementary_burst_trig_wbtest.mbt`): for every argument the kernel accepts
in a corpus of 354 values (60 to 2000 bits, $|x|$ from $2^{-60}$ to $2^{100}$,
both signs, and the neighbourhood of nine multiples of $\pi/2$ for four
precisions) and for both functions, the enclosure at $w$ contains the series
enclosure at a precision 256 bits higher (and high enough for the series to
certify the quadrant); it is no wider than the series enclosure; `sin_ctx` and
`cos_ctx` return the value and flags of the series enclosure rounded at twice
the precision, in four rounding directions; and the kernel declines out of its
range. Three deliberately wrong variants are caught: a bias of $2^{64}$ units in
every stage, 40 terms fewer in the binary-splitting stages, and $\pi$ taken with
200 bits fewer for an argument near $2^{40}$. A bias below about $2^{40}$ units
is absorbed by the 48 guard bits and the final rounding, so the tests cannot see
it; likewise the radius of the fixed-point stages and the 2 units of the angle
error are dominated by worst-case terms elsewhere, so removing them leaves an
enclosure that still contains the value: their justification is the paper
argument above, not the tests. MPFR 4.2.2 comparison: 23,424 rows for each of
`sin` and `cos` (precisions 256 to 4096, four rounding directions, arguments from
$2^{-60}$ to $2^{1000}$, and neighbours of multiples of $\pi/2$; the thresholds
were set to 256 for this run so that every row used the kernel) all match, and
the output is byte-identical on Native, Wasm, Wasm-GC and JavaScript.

*Measured for the `sin` and `cos` step (native, release, this machine, with the
Karatsuba limbs and the division of #326 and #328).* Kernel only, $w = p + 40$
bits, $x \approx 0.7$ for the sine and $x \approx 16$ to $32$ for the cosine, against the
reduction and fixed-point series of #321: sine 8.37 ms to 1.39 ms at 8256 bits,
1.58 ms to 0.57 ms at 4160, 338 to 239 µs at 2112, equal at 1536; cosine
5.31 ms to 1.20 ms at 8256, 1.01 ms to 0.47 ms at 4160; slower below about
1500 bits (0.5 to 0.9 times at 256 to 1280). End to end,
`just bench external quick --ops sin` paired and alternating with
`origin/main`, four rounds on a quiet machine, floating time per call: 8192 bits
6.92, 6.66, 6.73 and 6.66 ms against 1.47, 1.32, 1.29 and 1.38 ms (paired
ratios 4.7, 5.1, 5.2 and 4.8), 2048 bits 282, 288, 276 and 268 µs against 203,
195, 183 and 204 µs (1.4, 1.5, 1.5 and 1.3), and 512 and 53 bits unchanged
(0.89 to 1.12, the old code path). The raw ratio to the stored MPFR medians
(floating time of the day over the stored MPFR median) of the 8192-bit call goes
from 34 to 35 to 6.5 to 7.4, and of the 2048-bit call from 19 to 20 to 13 to 14;
the machine reads about 1.45 times slower than the stored run (MPFR re-measured on
it), so the drift-corrected ratios are about 4.5 to 5.1 at 8192 bits and about
9 to 10 at 2048 bits.

**Constants by binary splitting.** `pi`, `ln 2` and `ln 10` are computed once
per working precision and cached, but a first call pays the cold cost above.
Binary splitting gives $O(M(w) \log^2 w)$ with rigorous bounds:

$$
\pi = \frac{426880\sqrt{10005}\, Q}{T}, \qquad
\ln 2 = 18\,\operatorname{artanh}\tfrac1{26} - 2\,\operatorname{artanh}\tfrac1{4801}
+ 8\,\operatorname{artanh}\tfrac1{8749}, \qquad
\ln 10 = 3 \ln 2 + 2\operatorname{artanh}\tfrac19 ,
$$

where $(P, Q, T)$ come from the Chudnovsky series (alternating, about 46
bits per term) and $\operatorname{artanh}(1/k) = \sum_j 1/((2j+1)k^{2j+1})$.

*Implementation (`elementary_constants_split.mbt`).* The state of a series on
an index range is $(p, q, t)$ with $p = \prod p(k)$, $q = \prod q(k)$ and
$t = q \cdot (\text{partial sum})$, combined as
$t = q_R t_L + p_L t_R$; the `artanh` series has $p(j) = 2j - 1$ and
$q(j) = (2j + 1) k^2$, which telescope to $1/((2j+1) k^{2j})$, and the
Chudnovsky series has $p(k) = (6k-5)(2k-1)(6k-1)$,
$q(k) = k^3\, 640320^3 / 24$ and the leaf $t = \pm p(k)(A + Bk)$. Only the
Chudnovsky $t$ is signed, so a sign-and-magnitude wrapper over the unsigned
`Coeff` suffices and the code is the same on every target. The partial sum
$t/q$ is exact; the only roundings are the final directed divisions and
$\sqrt{10005}$ (directed `sqrt_ctx`), done at $w + 16$ bits, and the result is
rounded outward to $w$ bits.

*Tail bounds.* For $\operatorname{artanh}(1/k)$ with $K = k^2$ take
$N$ terms with $K^N \ge 2^{F+9}$, $F = w + 16$ (using
$\lfloor \log_2 K \rfloor$): the first omitted term is at most
$2^{-(F+9)}$ and the omitted terms are positive and shrink by at least $1/K \le
1/4$, so they sum to less than $2^{-(F+8)}$, which is added to the upper end.
For Chudnovsky the ratio of the factorial parts of consecutive terms is
$8(6k+1)(6k+3)(6k+5)/(k+1)^3 \le 1728$, the linear factor grows by at most
41.11 from $k = 0$ to $1$ and by less than 2 after that, and
$640320^3 > 2^{57.8}$, so the ratios are below $2^{-41.7}$ and then $2^{-46.1}$,
the terms decrease in size, alternate in sign, and the first is below $2^{24}$.
The omitted sum from index $N$ is therefore at most the size of term $N$, below
$2^{-17 - 46(N-1)}$, which is at most $2^{-(F+4)}$ for $N = \lfloor F/46
\rfloor + 3$. Then $S \in [(t - e)/q, (t + e)/q]$ for the integer
$e = \lfloor q / 2^{F+4} \rfloor + 1$, and $\pi$ is enclosed by dividing
$426880 \sqrt{10005}\, q$ by $t \pm e$ with directed rounding. The
identities were checked numerically to 60 digits.

*Evidence.* Tests (`elementary_constants_split_wbtest.mbt`): the new enclosure
at $w$ contains the old series enclosure at $w + 256$ (an independent
computation) for $w$ from 64 to 1024; it is no wider than the old enclosure at
$w$ up to 2048; enclosures at $w$ and $w + 300$ nest up to 20000 bits; and
removing terms (a test hook) makes the containment test fail, so the tail
count is checked and not just assumed. A one-off comparison against MPFR 4.2.2
(`mpfr_const_pi`, `mpfr_const_log2`, `mpfr_log(10)` at $2w + 64$ bits) at 64,
100, 257, 1000, 4096, 8192, 30000 and 100000 bits found every enclosure
containing the MPFR value, one to two units of the last place wide. All
`binary` tests pass on native, wasm, wasm-gc and js, `just pr` passes, and
30000 (native) and 10000 (each of wasm, wasm-gc, js) random `elem` cases agree
with MPFR.

*Measured (native, release, cold enclosure at $w = p + 64$, this machine).*
`pi` 449 ms to 0.67 ms at $p = 8192$, 14 ms to 71 µs at 2048, 0.93 ms to 15 µs
at 512; `ln 2` 178 ms to 1.33 ms, 5.6 ms to 156 µs, 0.36 ms to 32 µs;
`ln 10` (with `ln 2` cached) 89 ms to 0.99 ms, 2.8 ms to 114 µs, 0.18 ms to
26 µs. At $p = 64$ the splitting is already 3 to 19 times faster, on wasm-gc
and js as well (js at 8192 bits: `pi` 0.63 ms, `ln 2` 0.67 ms), so the
threshold `binary_constants_split_min_precision` is 64 on every target. Warm
(cached) calls are unchanged. A first `sin` or `ln` at 8192 bits used to pay
the series cost on top of the warm time (about 450 ms for `pi`, about 180 ms
for `ln 2`); now a cold call costs at most about 7 ms more than a warm one
(`sin` 53.4 ms cold against 53.6 ms warm, `ln` 101.9 ms against 94.3 ms at
8192 bits).

The cache itself is unchanged. The design asks for requests for `ln 2` at a
canonical precision (the next multiple of 64 above
$F + \operatorname{bits}(n) + 2$) so that `exp`, `ln` and the trigonometric
reduction share entries instead of evicting each other; that belongs to the
`exp` kernel, which is the first caller with such an irregular precision, and
is not part of the constants step.

**Working-precision schedule and the Ziv loop.** The attempt precisions
$w_0 = p + 64$, $w_{i+1} = w_i + \max(32, \lfloor w_i/2 \rfloor)$ and the
budget of 12 attempts are unchanged. Each attempt picks the old or the new
kernel by comparing $w$ with a per-target constant and, for `ln` and the
sine, by the argument (the near-1 and tiny-argument cases above); a kernel that
returns `None` or an enclosure wider than the old series' falls through to the
old kernel at the same $w$. So an attempt never certifies less than before, and
the exact cases, the tiny-argument measures, the inner-bound rounding and
the flag argument of the loop are untouched. The result of a call is the
correctly rounded value whenever either path certifies, hence identical to the
current result; they can differ only in which inputs exhaust the budget, which
the corpus comparison below counts. The faster attempts make a longer budget
affordable, which is the point of
[#15](https://github.com/Luna-Flow/floating/issues/15): the limit is a policy
of the loop and does not interact with the kernels.

**Allocation and targets.** `Coeff` values are immutable, so each term of
a fixed-point stage allocates four arrays of up to $w/32$ limbs (product,
shift, quotient, sum); on native these are included in the measured unit costs
above (shift 0.2 µs, one-limb division 1.5 µs, addition 0.3 µs at 8192 bits).
The `ln` series loop already runs on limb arrays on the non-JavaScript targets
(see "The `ln` series loop on limb arrays"). A fused in-place
multiply-shift-divide loop on a mutable limb array for the other stages, which
still allocate per term, would remove most of that for the non-JavaScript
targets, and is a later optimization behind the same function, not part of the
design. On JavaScript `Coeff` is a
`bigint`: products, shifts and divisions are the engine's, with a larger
constant per operation and an asymptotically faster product, so the stage
boundaries and every threshold are measured separately on native, LLVM, Wasm,
Wasm-GC and JavaScript and kept next to the coefficient-kernel thresholds. The
source of the kernels is shared; only the constants differ.

**Evidence the new path must produce.** Each kernel carries its own
invariant tests: containment of the enclosure of the old path at $w + 256$
bits in the new enclosure at $w$ (an independent computation), the width bound,
and boundary cases (arguments at chunk boundaries, $R$ near $0$ and $1$, the
corrections of $n$, huge $|n|$, tiny and near-1 arguments). The end-to-end
check compares every result bit for bit with the old path and with MPFR on a
seeded random corpus plus the existing boundary corpus on all four targets,
and a deliberately biased kernel (one unit too narrow) must make the tests fail.

**Limits of the speed-up.** The model reaches algorithmic parity with MPFR
(`exp` at 8192 bits is about 65 to 100 products in MPFR and, projected, about
50 to 80 here), so
the remaining gap is the product kernel: 43 µs against 3.2 µs at 8192 bits,
a factor 13 (4 µs against 0.31 µs, a factor 12, at 2048 bits). Ratios to MPFR
at 8192 bits in the same run (MPFR: `exp` 326 µs, `ln` 177 µs, `sin` 291 µs):
today 55, 930 and 220; projected from this design about 6 to 11 for `exp`, 17
to 34 for `ln` and 14 to 21 for `sin`. A ratio below 10 at 8192 bits is
therefore within reach for `exp` only if the product kernel also improves.

**Measured result.** On main `8badc55` (all four kernels merged), Apple M4,
native, release, load average 1.3 to 3, three runs of
`just bench external quick --ops exp ln sin --binary-precisions 2048 8192` agreeing within
1 to 10 %, and a second check on `952600f` within 3 %: floating time over the
stored MPFR median is 6.0 to 6.6 (`exp`), 12.5 (`ln`) and 12.2 (`sin`) at 2048
bits, and 3.2 (`exp`), 10.6 (`ln`) and 5.8 (`sin`) at 8192 bits. The MPFR time
measured on the same machine at the same moment was within 6 % of the stored
one, so raw and drift-corrected ratios differ by at most 6 %. Three cells are
below 10 times MPFR (`exp` at 2048 and 8192 bits, `sin` at 8192 bits); `ln` at
2048 and 8192 bits and `sin` at 2048 bits are above it. This is one machine and the native target only: the Wasm, Wasm-GC and
JavaScript targets were not compared with MPFR. The projections above are
superseded by these numbers; the remaining gap is the multiplication and
division kernel and allocation, not the algorithm.

**Evidence checked and still to confirm.** The references were checked against
the sources on 2026-11-19. Brent, *J. ACM* 23(2), 1976, 242-251, exists as cited,
but it contains the AGM and ascending Landen transformation methods with cost
$O(M(n)\log n)$ (the logarithm by Landen transformations of incomplete elliptic
integrals); it contains neither bit-burst nor theta functions, nor the nome, and
it credits the $O(M(n)\log^2 n)$ bound to Brent, "The complexity of
multiple-precision arithmetic" (Proc. Seminar on Complexity of Computational
Problem Solving, 1975, pp. 126-165), which was not read. So the footnote below
supports the AGM logarithm only, and the bit-burst attribution is to be
replaced by that 1975 paper (not yet read). The formula with the theta
functions, $\ln(1/q) = \pi / \mathrm{AGM}(\theta_2^2(q), \theta_3^2(q))$, is
attributed to Sasaki and Kanada, *J. Inf. Process.* 5(4), 1982, 247-250, on the
authority of later notes by Brent (secondary sources); its normalization of the
nome (Brent's notes use $q^4$ and point out a typo in the $q$ form of the
Borwein book) and its truncation bound have not been checked against the
original, which the owner will obtain. Nothing in the design or in the code
depends on the theta-function formula; the `ln` enclosure by the AGM depends on
the model bound $F (1 - 4/s^2) \le \ln s \le F$ only (see "`ln`, by the
arithmetic-geometric mean" above), which follows from DLMF 19.8.5 and 19.9.2. The 1-ulp and 2-ulp widths quoted above come from the MPFR
comparison, which is secondary evidence for the enclosures; the proof is the
integer-bound argument in this section.

[^brent-agm]: R. P. Brent, "Fast multiple-precision evaluation of elementary
    functions", *J. ACM* 23(2), 1976 (bit-burst and the AGM logarithm; citation
    to be confirmed against the paper). The
    truncation bound of the AGM kernel is taken from DLMF 19.8.5 and 19.9.2
    (see "`ln`, by the arithmetic-geometric mean"), not from this paper. MPFR's
    `log.c` documents the same algorithm and is secondary evidence only.

### The coefficient kernel

**Problem.** Precision costs integer multiplication and division of
$p$-bit numbers, and $p$ ranges from 1 to $2^{28}$.

**Choice.** `BinCoeff` is a newtype over `Coeff` in [`internal/binary_kernel`](internal/binary_kernel.md).
JavaScript uses a host `bigint`. Other targets select algorithms by the
number $n$ of significant 64-bit words in little-endian order. All thresholds
below count these words, regardless of array capacity.

| Product or square | Native, LLVM | Wasm, Wasm-GC |
| --- | ---: | ---: |
| schoolbook product below | 32 | 32 |
| Karatsuba product from | 32 | 32 |
| Karatsuba product on 32-bit limbs from | never | 160 |
| Karatsuba square from | 36 | off |
| square on 32-bit limbs from | never | 80 |
| Toom-3 product from (balanced, where the NTT does not fit) | 4096 | 2048 |
| two-prime NTT product from | 4096 | 2048 |
| NTT square from | 3584 | 1536 |

The Native, LLVM column lists the values of the portable loops, which LLVM
uses (unmeasured there). Native with the C rows has the Karatsuba square from
64 limbs, and with the assembly rows (arm64 Apple, where they are the default)
the schoolbook product below and the Karatsuba product from 48 limbs and the
Karatsuba square from 96. A product with
$m > 2n$ limbs is cut inside the Karatsuba into $n$-limb blocks; a short
operand against a long one beyond the NTT cutoff uses the NTT overlap-add.
Squaring is a word-range Karatsuba square (three half-size squares $a_0^2$,
$a_1^2$ and $(a_0 - a_1)^2$ instead of three products) on Native and LLVM, and
the NTT square above its cutoff; Wasm keeps the 32-bit-limb route from 80
limbs, where a 64-bit product costs four `i64.mul`.

Operands with at least 4 limbs of which at most one eighth are nonzero use a
sparse product of the nonzero limbs. For a divisor $0 < d < 2^{32}$ and a
multiword dividend, Native and LLVM compute $m = \lfloor (2^{64}-1)/d \rfloor$ once.
Two high products with $m$ estimate each quotient limb to within one unit
from below. One comparison of the residual with $d$ decides the correction.
Wasm and Wasm-GC divide each limb in two halves. Larger divisors use Knuth's
algorithm D and then Burnikel–Ziegler recursion at a target-specific cutoff.
GCD switches from the binary (Stein) algorithm to Lehmer batches above two
limbs. The benchmark suite measures the thresholds for each target.

Burnikel–Ziegler division reads blocks of $w$ words from the high end.
Let $D$ be the normalized divisor and $R=2^{64w}$. For a remainder
$0\le r<D$ and the next block $0\le x<R$, the partial dividend satisfies
$rR+x<DR$. Each quotient digit therefore fits in its own block. The first
nonzero digit of length $\ell$ at word offset $i$ fixes the result length
at $i+\ell$. A single digit returns directly. Writing a quotient of $s$
words costs $O(s)$ in addition to the recursive divisions.

A Lehmer round is valid only when its single-word digits come from the same
bit window of both operands: digits taken from each operand's own top limb
have unrelated scales, and the cofactors they produce subtract only a small
multiple of the smaller operand per round. Each round therefore keeps
$a \ge b$, runs Euclid on the leading 63 bits of $a$ and the bits of $b$ in the
same window, and takes one division step $a \bmod b$ instead when $b$ has no
bits in that window (then $a / b \ge 2^{62}$) or when the cofactor matrix would
make an operand negative or shrink neither. Every matrix applied has
determinant $\pm 1$, so the gcd is unchanged, and a long $a$ is reduced
modulo a short $b$ in one step however different their lengths are; below
eight limbs of $b$ the loop finishes with plain Euclid.

**Why exactness is preserved.** Schoolbook, Karatsuba and Toom-3 evaluate
integer polynomial identities, for example

$$
(a_1 B + a_0)(b_1 B + b_0) = a_1 b_1 B^2 + \bigl[(a_1 + a_0)(b_1 + b_0) - a_1 b_1 - a_0 b_0\bigr] B + a_0 b_0,
$$

and Toom-3 (evaluation at $0, 1, -1, 2, \infty$) interpolates with exact
divisions by 2 and 3 of signed intermediates known to be multiples, so they are exact integer computations. The NTT is
the only modular step. It splits each operand into 16-bit digits, so each
coefficient of the digit convolution is at most

$$
\min(n_a, n_b)\,(2^{16} - 1)^2 < 2^{23} \cdot 2^{32} = 2^{55}
$$

for transform lengths up to $2^{23}$. It computes the convolution modulo the
primes $p_1 = 998244353 = 119 \cdot 2^{23} + 1$ and
$p_2 = 754974721 = 45 \cdot 2^{24} + 1$, both of which have $2^{23}$-th roots
of unity, and recombines by the Chinese remainder theorem, which is unique
in $[0, p_1 p_2)$ with $p_1 p_2 \approx 2^{59.4} > 2^{55}$. So the recombined
coefficients are the exact integers. The length check precedes every
transform; a longer product uses overlapping blocks of admissible length or
falls back to Toom-3. Division paths return $(q, r)$ with $n = qd + r$ and
$0 \le r < d$ by construction; the Newton path corrects its approximate
quotient with the remainder and aborts if more than two corrections would be
needed, which would indicate a bug rather than a numerical event. Because all
paths compute the same integers, the choice of algorithm cannot change any
rounded result, flag or encoding.

### Ordering NaN in `compare`

**Problem.** MoonBit's `Compare` trait asks for a three-way comparison that
sorting and ordered maps can rely on. IEEE comparison is a partial order:
NaN is unordered with everything, itself included.

**Options.** (1) Abort on NaN; every sort of data
that might contain a NaN then becomes a crash. (2) Use IEEE `totalOrder`,
which is total but distinguishes $-0 < +0$ and puts negative NaNs below
$-\infty$, so `compare` would disagree with numerical equality on zeros.
(3) Keep the numerical order on numbers and put all NaNs in one class above
it.

**Choice.** Option (3). Define the key $\kappa(x) = (0, x)$ for a number and
$\kappa(\mathrm{NaN}) = (1, 0)$, ordered lexicographically; `compare(x, y)`
is the comparison of $\kappa(x)$ and $\kappa(y)$, with $-0$ and $+0$ mapped to
the same number. A comparison of keys in a totally ordered set is reflexive,
transitive and total, so `compare` is a total preorder; it is not
antisymmetric ($-0$ and $+0$, or two NaNs with different payloads, compare
equal but are different values), which `Compare` does not require. The cost is
that `nan > 1` is true under `<`, so code that needs IEEE semantics must use
`compare_checked` (error on NaN), `compare_quiet` / `compare_signaling`
(four-valued, with flags) or `total_order`. `==` is `Eq`, which is
`compare(x, y) == 0`, so it ignores the sign of a zero, the precision and the
payload of a NaN; the structural equality, the only one that is a congruence for
every method (precision and payload included), is `identical`.

## Correctness and invariants

- **Canonical form.** Every finite value produced by the API has $c$ odd or
  $c = 0, e = 0$, and $\operatorname{bits}(c) \le$ its precision; stored
  exponents never saturate (a saturated exponent is classified as overflow or
  underflow first).
- **Correct rounding.** For every arithmetic operation, conversion and
  elementary function and every context, the returned finite value equals
  $\circ(r)$ for the exact real result $r$, with the range rules above. By
  (R1), $\circ(r) = r$ and no flag is raised whenever $r \in F$; `apply_ctx`
  is idempotent.
- **Flags.** `inexact` iff $\circ(r) \ne r$;
  `overflow` implies `inexact`; `underflow` iff tiny (per the context rule)
  and inexact; `division_by_zero` only for an exact infinite result of finite
  operands;
  `invalid_operation` iff a quiet NaN was produced from non-NaN operands or a
  signaling NaN was consumed. Exceptions to the last rule: `min_num` and
  `max_num` return a value and no flags; $\operatorname{pow}(x, \pm 0)$,
  $\operatorname{pown}(x, 0)$ and $\operatorname{pow}(1, y)$ return $1$ for a
  quiet NaN operand without the flag (a signaling NaN operand raises it).
  `combine` is associative, commutative and idempotent.
- **Error model.** Consequently, in the normal range,
  $|\circ(r) - r| \le u|r|$ for nearest and $< 2u|r|$ for directed rounding,
  with the absolute term $\eta/2$ (respectively $\eta$) below
  $2^{e_{\min}}$, and subnormal sums and differences are exact.
- **Monotonicity.** Each operation is monotone in each argument where the
  real function is, because it is $\circ \circ f$ with $\circ$ monotone; in
  particular RD and RU results bracket the exact result, which `interval`
  and the directed square roots of `sqrt_ctx` rely on.
- **Exactness theorems.** `remainder`, `scaleb` in the normal range,
  `copy_sign`, `neg`, `abs`, `logb` and decoding are exact; the integral
  roundings never need a second rounding; `fma(a, b, -RN(ab))` is exact
  without underflow.
- **Complexity.** Addition is linear in the operand length (and independent
  of the exponent gap, by the far-operand rule); multiplication follows the
  kernel table, $O(n^2)$ to $O(n \log n)$; division and square root cost a
  constant number of multiplications of the same size at large $n$;
  `remainder` costs $O(\log(q_x - q_y))$ modular multiplications; an
  elementary function evaluates its series at the working precision $w$, and
  because $w$ grows geometrically the total cost of all attempts is within a
  constant factor of the last one.

The longer proofs (the far-operand addition rule, `nextUp`, the remainder
reduction, the Ziv acceptance test and the NTT bound) are collected in the
attachment.

[Rounding and exactness proofs for the binary package](../../../attachments/design_binary_rounding_proofs.typ)

## Alternatives rejected

- **Host `Double` for anything but `from_double`.** Routing binary16,
  binary32 or binary128 through `Double` double-rounds, loses signaling NaNs
  on some targets and cannot represent binary128 at all. Interchange encoding
  is done on `BinCoeff` bit patterns instead.
- **A fixed number of guard bits.** Three guard bits suffice for addition of
  two $p$-bit operands, but not for division, square root, conversions from
  decimal or operands wider than the context. Deciding from exact integer data
  (round, sticky, remainder sign, midpoint comparison) works for all of them
  with one finalizer.
- **Rounding to $p$ bits, then to the subnormal grid.** This double rounding
  produces wrong subnormal results; the finalizer shifts once to the coarser
  of the two positions.
- **Ziv with an estimated error bound.** It requires a separate error analysis
  for every function and every reduction, and a mistake in it silently returns
  a wrong last bit. Outward-rounded enclosures make the bound a computed
  quantity, at the cost of evaluating every operation twice.
- **Global flags and rounding state.** IEEE 754 describes flags as sticky
  global state. A returned `BinaryFlags` value composes with pure code,
  concurrent code and the `Result` style of `@lf_arith`, and `combine`
  recovers the sticky behaviour where wanted.
- **`compare` aborting on NaN, or `compare` as `totalOrder`.** See
  [Ordering NaN in `compare`](#ordering-nan-in-compare).

## Boundaries

`binary` deliberately does not:

- provide interval or ball arithmetic: enclosures are internal to the
  certification loops; `interval` builds inf-sup interval arithmetic (a lower
  bound and an upper bound) on top of `Binary`;
- implement IEEE 754 alternate exception handling (traps, substitution) or
  sticky global flags: flags are returned values;
- implement decimal floating-point (`decimal`, `decimal_gda`) or the
  non-binary IEEE operations on them;
- promise any NaN payload for a newly generated NaN (it uses payload 0), or
  propagate payloads of more than one input;
- guarantee completion of an elementary function within any time for every
  input: certification has a budget, and an exhausted budget is reported, not
  hidden;
- expose limb layout, thresholds or transform parameters: they may change
  without notice as long as every result, flag and encoding stays the same;
- claim conformance beyond the finite corpus recorded in
  [conformance](../../conformance/binary.md).
