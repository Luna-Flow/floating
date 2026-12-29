# internal/binary_kernel design

## Design goal

`Binary` is a rounding layer on top of one arithmetic: non-negative integers
of up to $2^{28}$ bits. The integer part should be one package with one
contract, so that an algorithm can be measured, replaced and tested without the
floating-point layer, and so that the rounding layer cannot reach into it. The
package therefore contains only functions from integers to integers.

## Mathematical background

On non-JS targets a coefficient $c \ge 0$ has $n$ significant words, with
$c = \sum_{i<n} w_i 2^{64 i}$ and $0 \le w_i < 2^{64}$. The highest word
is nonzero unless $c = 0$, which uses one zero word. The following operations
give exact results.

- $\operatorname{add}(a,b) = a + b$, $\operatorname{sub}(a,b) = a - b$ for
  $a \ge b$, $\operatorname{mul}(a,b) = ab$;
- $\operatorname{divrem}(a,b) = (q,r)$ with $a = qb + r$ and $0 \le r < b$;
- $\operatorname{shift}(a,k) = a \cdot 2^{k}$ and $\lfloor a / 2^{k} \rfloor$;
- the integer square root $s = \lfloor \sqrt{a} \rfloor$ with remainder
  $a - s^2$, the GCD, and the digits of $a$ in any radix.

The algorithms behind them (schoolbook, Karatsuba, Toom-3, the two-prime NTT,
Knuth's algorithm D, Burnikel-Ziegler, the Zimmermann square root, Lehmer GCD
and the in-place radix conversion), their cutoffs and the argument that they
all compute the same integers are in the section
[The coefficient kernel](../binary.md#the-coefficient-kernel) of the
`binary` design page. Because every path computes the same integers, the
choice of algorithm cannot change a rounded result, a flag or an encoding.

## Package boundary

| Decision | Choice | Reason |
| --- | --- | --- |
| Where the type lives | `Coeff` is defined here; `BinCoeff` in `binary` is a newtype `struct BinCoeff(@binary_kernel.Coeff)` | A re-export of an internal type (`pub using`) does not give another module (the tools module) the methods of the type; a newtype does, and it is erased. |
| Unwrapping | `struct BinCoeff(@binary_kernel.Coeff)` (abstract, printed as `type BinCoeff` in the interface); `BinCoeff` has no arithmetic | The other library packages (`interval`) do arithmetic on coefficients: `value.to_kernel()` gives them the kernel type and `BinCoeff::from_kernel(c)` wraps a result. Neither the constructor nor the field is visible outside `binary`, so no other package builds or reads a `BinCoeff` by hand, and both bridge functions are marked in the API page as internal (`#internal` has no effect on the generated interface or on the documentation tool). Outside the module the inner type is inert: a method call, `==` and a qualified call on it are compile errors, and the import is refused by the solver, so the field exposes no operation and no compatibility promise. |
| Why not a record wrapper | A newtype, never `struct BinCoeff { kernel : Coeff }` | A record wrapper allocates a second object per value: +49% retired instructions on a small `add` in the throwaway measurement. A newtype and a call across the package boundary cost nothing measurable. |
| Representation | On non-JS targets `Coeff` is a value type with a word array `words` and an effective length `used` | `FinBig` holds both fields directly. `Fin64` and `Fin128` still store the coefficient in one or two scalar fields. |
| JavaScript | `Coeff` is a host `bigint` (`coeff_js.mbt`); no kernel algorithms | The host's arbitrary-precision integers are the kernel there. |
| Machine words | `binary_fast_*` live here | The word-wide `mul_high` and `div_wide` are used by the kernel and by the single-word paths of `binary`. |

## Limb rows and the native C stub

The inner loops of the schoolbook product and square are row primitives on
64-bit limbs: `mul_1`, `addmul_1`, `submul_1` (each takes arrays and offsets in
limbs and returns a carry limb), the whole-call `school` and `sqr_school`.
Each has a portable MoonBit function (`coeff_limbs_portable_nonjs.mbt`,
`coeff_words_nonjs.mbt`), which is the reference, and a C function of the same
name in `luna_limbs.c`. On the native target the wrappers of
`coeff_limbs_native.mbt` check every range once per call, then call the C
function; on wasm, wasm-gc and llvm the wrappers of `coeff_limbs_other_nonjs.mbt`
call the portable one; JavaScript has no limb loops. The results are the same bit
for bit; a differential test per primitive (`coeff_limbs_native_wbtest.mbt`)
compares the two on lengths 1 to 200, edge limbs, carries through every position
and the aliasing the callers use.

For a subtraction row in C with `unsigned __int128`, let $B=2^{64}$, $P=ab+c$ and $r$ be the current destination limb. The accumulator $T=P+(B-1-r)$ fits in two words because $T\le(B-1)^2+2(B-1)=B^2-1$. Complementing the low word gives $(r-P)\bmod B$. The high word equals $\lceil(P-r)/B\rceil$, including the outgoing borrow.

**Overlapping rows on Apple arm64.** The scalar loop operates from low to high. The assembly loop reads four source words before writing a block of four results. If the destination in the same array starts one, two or three words after the source, a later input can depend on an earlier result in that block. In this case the row uses the scalar loop. With a displacement of four words or more, the needed writes have already completed in the scalar prefix or an earlier block. The schoolbook product, square and short product require separate output storage and bypass this check.

- The C file uses `unsigned __int128` where the compiler defines
  `__SIZEOF_INT128__` (gcc, clang) and four 32-bit products elsewhere. The
  intrinsics of MSVC (`_umul128`, `__umulh`) are not used: they have not been
  compiled and run, so `cl` takes the 32-bit branch (known follow-up).
- Test and benchmark knob: the environment variable `LUNA_FLOATING_PORTABLE`,
  read once at start, set to anything but empty or `0`, makes the native build
  run the portable loops. It changes speed only. `getenv` may warn on MSVC; that
  platform is untested.
- Measured on arm64 (Apple clang, release): about 21 to 23 instructions per limb
  pair in the portable loop, 11 to 12 in C. x86-64: the stub compiles and its
  tests run in CI, no instruction table (not measured).
- Rows are not worth a C version for add, subtract and shifts: the portable loop
  is as short.
- Assembly tier: on Apple arm64 (clang or gcc) the three rows, and through them
  `school` and `sqr_school`, have a third implementation in inline assembly in
  `luna_limbs.c`, written from the AArch64 instruction definitions. Four limbs
  per iteration, two carry chains in sequence: chain A adds the low words of the
  products and the high words of the previous limbs (`adds`, `adcs`, `adc`),
  chain B adds or subtracts the destination limbs, and the carry of chain B
  enters the next block as the initial flag (`cmp x, #1`). The lengths below a
  multiple of four are done first by the C row. Measured instructions per limb
  (arm64, row of 128 limbs): `mul_1` 4.9, `addmul_1` 6.9, `submul_1` 7.0 in
  assembly, 9.2, 12.1 and 13.1 in C. The floor of the loop: each limb needs a
  `mul`, a `umulh`, two carry additions and about 1.5 memory operations, 5.5 for
  `addmul_1`; the block adds 1.25 (finishing the chain A carry, the flag rebuild,
  the chain B carry, the loop). AArch64 has one carry flag and no
  multiply-accumulate with carry, so the two chains cannot be interleaved.
  Anywhere else the assembly entry points are the C rows.
- On x86-64 with SSE2, the C window row can shift two adjacent limbs together using compiler vector operations. Each pair is copied from the source with `__builtin_memcpy`, so the source need only be aligned for a limb. A shifted pair also reads the preceding limb, which exists throughout the interior. Where the compiler provides the carry intrinsic, four additions share a carry chain without requiring ADX. Subtraction uses the complemented second operand and the same chain. The two sources may coincide. The destination must be disjoint from both.
- The hardware carry chains accept one bit. The binary operations always supply a bit. For a larger initial addend or borrow the window kernel uses scalar arithmetic throughout the row. Each limb adds the two overflow bits because both additions can overflow. For subtraction it complements the first operand and the result, so the same sum of overflow bits gives the outgoing borrow, which can be two.
- Window row in assembly: the interior of the window pass of the wide sum
  (`bin_limbs_window_combine`) has an assembly body on Apple arm64: four limbs
  per iteration, one carry chain through the four sums (`adcs`, or `sbcs` for a
  subtraction) with a loop counter that does not touch the flags, so the chain
  runs through every block boundary. There are twelve out-of-line loops, by add
  or subtract and by which operands are shifted (a shifted limb costs `lsr`,
  `lsl`, `orr`). Per limb: 3.0 with no operand shifted, 6.0 with one, 9.0 with
  both (12, 24 and 36 instructions per block in the disassembly), and 2.5 and
  5.5 without a second operand (10 and 22 per block). The carry
  enters a loop as the C flag (`cmp x, #1`) and leaves it as
  `adc x, xzr, xzr`. The head, the tail and the remainder of up to three limbs
  stay the C code. A call costs about 55 instructions more than the C body
  and the interior saves 2.8 per limb at 16,384 bits, so the break-even is near
  20 limbs; the assembly interior is used from 24 limbs
  (`bin_limbs_window_asm_min_count`) and the C body from 14. `add` and `sub` take 0.98 to 0.99 of the C tier's
  instructions at 2,048 bits, 0.93 at 4,096 and 0.80 at 16,384; below 1,792 bits
  the difference is within the spread of the runs.
- `bin_limbs_product` (public, for the limb-array loops of `binary`): `r[ro ..< ro + an + bn] = a * b` in one call, rows over the limbs of `a` (pass the shorter operand or the multiplier as `a`), both lengths at least 1, `r` not overlapping the operands, every result limb written. On the native tiers with the C or assembly rows it is the schoolbook entry behind one set of range checks; on the portable tier and the other targets it is the loop of portable `mul_1` and `addmul_1` rows, so no target pays more. At 10 by 9 limbs it costs 868 instructions on the assembly tier and 1,145 on the C tier against 1,028 and 1,292 for `mul_1` and eight `addmul_1` through their wrappers (the wrappers and their checks are 134 of the C figure).
- Selection: `LUNA_FLOATING_PORTABLE` (portable loops) and
  `LUNA_FLOATING_LIMBS=c` (C rows) are read once at start; the default is
  assembly where the tier exists, else C. The differential test compares all
  three on the same arrays and logs the tier that ran. Linux arm64 has not been
  run; the tier is enabled for Apple arm64 only.

### A short product on its original grid

With $B=2^{64}$, let $m=\lceil p/64\rceil+1$ and let $L,R$ be the operand bit
lengths. The short product uses scale $E=L+R-64m$. For an eligible width,
`bin_words_mul_short` keeps the terms $a_j b_i B^{i+j}$ with $i+j\ge d$,
where $d=\lfloor(E-32)/64\rfloor$. It writes their sum in units of $B^d$
and leaves the retained array at this natural alignment. The offset
$h=E-64d$ is between 32 and 95 bits. Each row of the omitted triangle
is below $B^{d+1}$. The total is below $(d+1) B^{d+1}$.

Two inexpensive tests usually settle the rounding.

1. Every rounding boundary in the retained array is a multiple of
   $2^{h+62}$. On the finer grid of spacing $2^{\max(h,64)+30}$, read the
   30-bit residue above bit $\max(h,64)-1$. If it is nonzero and leaves
   room for the omitted triangle and the fractional unit, both ends lie
   strictly in the same cell. The final rounding loop alone shifts the
   retained words.
2. Near a fine-grid boundary, form the relevant low bits of
   $H=\lfloor \mathrm{retained}/2^E\rfloor$. The error after scaling and
   flooring is strictly less than $1+(d+1)2^{\max(64-h,0)}$. Check the
   actual half-ulp grid, whose spacing in these units is
   $2^{\operatorname{bits}(H)-p-1}$. This covers directed rounding,
   halfway points and binade transitions.

If the second test is inconclusive and $h<64$, add the high halves of
the products with $i+j=d-1$ that the central product has not already
included. The remaining low halves and smaller diagonals total less than
$2d B^d<2^E$. After scaling and flooring the error is below two. This
repair takes linear work. A remaining ambiguity, including a possible
exact result, goes to full multiplication.

#### Balancing the central product and the corners

Below four times the Karatsuba cutoff, `luna_short` handles the retained
rows on native targets. At and above that width, write $w$ for the
retained word count. Multiply the leading $k$ words of each operand in
full, then add the two remaining triangular regions. The central
product may include extra terms below diagonal $d$. Discard its low
$2k-w$ words. Each extra term is nonnegative, so the resulting lower
bound lies between the original retained sum and the exact product in
units of $B^d$. This preserves the error bound. During repair, skip the
$2k-w$ indices already covered on diagonal $d-1$.

With two Karatsuba levels, a word-product count for this choice is

$$
C(k) = 9k^2/16 + (w-k)^2.
$$

The first term counts nine square leaves. The second estimates two
triangular corners and omits terms linear in the widths. The minimum
is at $k=16w/25$. Round to a multiple of four so the two splits are
balanced. If this would consume a whole operand, use two leading blocks
whose lengths sum to $w$ and differ by at most one. The model selects
a split. Actual costs also include carries, copies and the row kernels.

When the central product has two balanced Karatsuba levels, the
native x86-64 kernel can reuse the first $k$ words of the unpublished
result as scratch space. This requires grouped rows and a positive
overlap. The three local blocks of at most 128 words hold two differences
and their product. Once the differences have been multiplied, their
storage is available for the low and high products. The two inputs may
coincide. The output must be separate from both.

The retained central product and the two corners have a combined carry
of at most two because $3(B-1)+2<3B$. After combining the sides, only
the carry needs to propagate through the remaining central words. The
rounding certificate and diagonal repair are unchanged. If the block
does not fit or the native kernel declines, the general split overwrites
the entire result.

#### Combining Karatsuba blocks

For an $m$-word block let $R=B^m$. Write the low and high products as
$A+RC$ and $D+RE$ and the absolute difference product as $P+RQ$.
The signed cross term is the sum of the two outer products plus or
minus the difference product. Before carrying, the two middle blocks
of the result are

$$
(C+D)+A\pm P,\qquad (C+D)+E\pm Q.
$$

Read $C+D$ once before replacing either middle block. Two carry chains
can proceed together and meet at the end. A shorter high block is
zero-extended. Computing the absolute differences directly from
consecutive input blocks leaves two $m$-word differences and their
$2m$-word product in the local scratch area. Squaring needs one
difference and its square.

#### Compact native products

On x86-64 with an unsigned 128-bit integer type, `bin_compact_product`
can round products of two equally long coefficients with $4\le n\le10$
words and a requested precision in $64(n-1)+1$ through $64n$. Here the
cutoff is $d=n-1$. Each growing row starts with the high half of the
preceding product on diagonal $d-1$. In units of $B^d$ the omitted low
halves sum to less than $d$. The lower parts of the rows also sum to
less than $d$. If the retained integer is $W$, the scaled exact result
lies in $[W,W+2d)$.

For a rounding cut from 17 to 64 bits, every half-ulp boundary lies
on the grid of spacing $2^{16}$. A nonzero low residue with room for
the error interval proves inexactness and determines the guard bit.
The kernel combines rounding and removal of trailing zeros into one
shift. If the grid, extent or low-word checks fail, the caller tries
the ordinary short product and then exact multiplication. The output
buffer remains untouched on a miss.

Larger native C rows can group three multiplier words and update a
column before storing it. Each step fits an unsigned double word since
$(B-1)^2+2(B-1)=B^2-1$. A full product initializes its first strip
without reading old result words. In a truncated triangle any leftover
scalar rows come first, where the rows are shortest. The portable
rows retain the same integer sums.

In a compact product, a group of three rows starts with two or three
high halves from the preceding diagonal. When the group ends at the
operand boundary, its last row has no preceding product. That carry
starts at zero. Two scalar rows initialize the first three words.
Each group then extends the initialized prefix by three words.

### Short division in groups of three

The long triangular division loop can predict three quotient words
from the leading four words of the divisor. It subtracts the remaining
parts of the three rows together. If this produces a borrow past the
window, the kernel declines the trial. Otherwise the corrected remainder
is still below the same prefix. The grouped rows subtract exactly the
same truncated divisor multiples as the individual rows for these
digits. The error estimate depends on the omitted low terms, so it
continues to hold even when a trial digit changes.

### A quotient on a single rounding grid

For two $n$-word coefficients $a,b$ with $4\le n\le16$, put $B=2^{64}$,
$U=B^n$, $A=a2^{63}$ and $D=b2^s$. Choose $s$ so that $U/2\le D<U$.
Use the leading two words $T$ of $D$ to form the usual reciprocal
$M=\lfloor(B^3-1)/T\rfloor$. Compute $AM$ and $MD$ together.
Require word $n$ of $MD$ to be $B-1$. The final sum is at most $2B-2$,
so it cannot wrap to $B-1$. Thus $R=BU-MD$ lies in $[1,U]$, and the
complement of the low $n$ words gives $R-1$.

Set $t=R/U$. The target $AU/D$ equals $AM/(B-t)$. Start with residual
$C=AM$. At step $j=n,\ldots,1$, take the $j$ leading words of $R-1$
as $P_j$. This gives $0<tB^j-P_j\le1$. Predict the carry from the
leading product and form a one-word digit $q_j$. Check that the digit
fits and that the actual carry agrees with the prediction. The update

$$
C \gets C-q_j(B^{j+1}-P_j)
$$

then leaves $0\le C<B^{j+1}$. A failed check discards the trial.
Writing the final residual as $hB+l$ and setting
$Q=h+\sum_{j=1}^n q_jB^j$ gives

$$
AM-Q(B-t)=l+ht+\sum_{j=1}^n q_j(tB^j-P_j).
$$

Every term is between zero and $B-1$. Because $B-t\ge B-1$, the exact
scaled quotient is in $[Q,Q+n+2]$. The compact path accepts only an
interval strictly inside one open cell of width $2^{16}$ with a cut
of 17 through 64 bits. It uses the same final shift as the product.
For directed endpoints a coarser grid can instead use
$q=\lfloor(Q+n+2)/2^u\rfloor$ for a nonnegative shift $u$. Since
$n+2<2n$, this recovers the bound $q-2n<AU/(D2^u)<q+1$ needed by
the short quotient test. Any unresolved case retains the ordinary
division path.

## Thresholds

The cutoffs are named `*_min_words` or `*_words` (64-bit limbs) and chosen per
target in `coeff_thresholds_<target>.mbt`. They are policy, not semantics: the
dispatch tests cross every one of them and compare with the schoolbook result.
The cutoffs of the elementary functions are not kernel policy and stay in
`binary`.

## Invariants

- On non-JS targets, `1 <= used <= words.length()`. Readers ignore all words
  beyond `used`, even when those words are nonzero.
- Treat every operand array as read-only. `Coeff::zero()` and `Coeff::one()` share their respective arrays across calls. A shift by zero can return its input. Copying a `Coeff` copies the array reference and length.
- `bin_words_mul` returns a writable array. It copies one or two words and
  reuses a wider product's exclusive array after clearing its unused tail.
- No function aborts except on a violated precondition (a negative shift, a
  radix of `to_radix_string` outside `2..=36`).
