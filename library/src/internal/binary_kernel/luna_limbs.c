/*
 * Row primitives on 64-bit limbs for the native backend of the binary
 * coefficient kernel (issue 438, section 8). Each function is the C form of a
 * MoonBit function of the same name in `coeff_limbs_portable_nonjs.mbt`, which
 * stays the reference: the results are bit for bit the same.
 *
 * Rules: unsigned arithmetic only, no assembly outside the Apple arm64 tier (`LUNA_ASM_ARM64`), no `restrict` (a row keeps the
 * sequential semantics of the MoonBit loop under any overlap, except the window
 * row `luna_window_combine`, which reads four source limbs before it writes
 * four and so requires that its output does not overlap its inputs), no static data
 * but the switch below, nothing beyond <stdint.h>, <stdlib.h> and moonbit.h.
 * The 64 by 64 to 128 bit product uses `unsigned __int128` where the compiler
 * has it and four 32-bit products otherwise (tcc, 32-bit targets, MSVC `cl`
 * until its intrinsics are tested).
 *
 * The caller passes arrays and offsets in limbs; lengths are checked by the
 * MoonBit wrapper, not here.
 */
#include "moonbit.h"
#include <stdint.h>
#include <stdlib.h>
/* The assembly tier is enabled only where its code has been compiled and run (Apple arm64, clang or
 * gcc; tcc defines __GNUC__ but has no AArch64 inline assembly, so it takes the C rows);
 * -DLUNA_NO_ASM turns it off for a test build. */
#if defined(__aarch64__) && defined(__APPLE__) && (defined(__clang__) || defined(__GNUC__)) && !defined(__TINYC__) && !defined(LUNA_NO_ASM)
#define LUNA_ASM_ARM64 1
#endif
#if (defined(__x86_64__) || defined(__i386__)) && (defined(__GNUC__) || defined(__clang__)) && !defined(__TINYC__)
#include <cpuid.h>
#define LUNA_HAVE_CPUID 1
#endif

#if defined(__SIZEOF_INT128__)
__extension__ typedef unsigned __int128 luna_u128;
static inline void luna_mul64(uint64_t a, uint64_t b, uint64_t *hi, uint64_t *lo) {
  luna_u128 t = (luna_u128)a * b;
  *lo = (uint64_t)t;
  *hi = (uint64_t)(t >> 64);
}
#else
static inline void luna_mul64(uint64_t a, uint64_t b, uint64_t *hi, uint64_t *lo) {
  uint64_t al = a & 0xFFFFFFFFu, ah = a >> 32, bl = b & 0xFFFFFFFFu, bh = b >> 32;
  uint64_t ll = al * bl, lh = al * bh, hl = ah * bl, hh = ah * bh;
  uint64_t cross = (ll >> 32) + (lh & 0xFFFFFFFFu) + hl;
  *lo = (cross << 32) | (ll & 0xFFFFFFFFu);
  *hi = hh + (lh >> 32) + (cross >> 32);
}
#endif

/* 1 when the assembly tier is compiled in (arm64 Apple), 0 when the "asm" entries are the C rows */
MOONBIT_FFI_EXPORT int32_t luna_limbs_tier(void) {
#if defined(LUNA_ASM_ARM64)
  return 1;
#else
  return 0;
#endif
}

/* 1 when this build is Apple arm64 with clang or gcc, i.e. where the tier is expected to be
 * compiled in (independent of -DLUNA_NO_ASM, so that a build that lost it is visible). */
MOONBIT_FFI_EXPORT int32_t luna_limbs_expects_asm(void) {
#if defined(__aarch64__) && defined(__APPLE__) && (defined(__clang__) || defined(__GNUC__)) && !defined(__TINYC__)
  return 1;
#else
  return 0;
#endif
}

/* 1 when LUNA_FLOATING_PORTABLE (set, not "0" or empty) or LUNA_FLOATING_LIMBS is set */
MOONBIT_FFI_EXPORT int32_t luna_limbs_override_set(void) {
  const char *portable = getenv("LUNA_FLOATING_PORTABLE");
  const char *limbs = getenv("LUNA_FLOATING_LIMBS");
  if (portable != NULL && portable[0] != '\0' && !(portable[0] == '0' && portable[1] == '\0')) {
    return 1;
  }
  return limbs != NULL && limbs[0] != '\0';
}

/* Row implementation: 0 portable MoonBit loops (LUNA_FLOATING_PORTABLE set and not "0" or empty),
 * 1 C rows (LUNA_FLOATING_LIMBS=c), 2 assembly rows (the default where the tier exists, else 1) */
MOONBIT_FFI_EXPORT int32_t luna_limbs_mode(void) {
  const char *portable = getenv("LUNA_FLOATING_PORTABLE");
  if (portable != NULL && portable[0] != '\0' && !(portable[0] == '0' && portable[1] == '\0')) {
    return 0;
  }
  const char *limbs = getenv("LUNA_FLOATING_LIMBS");
  if (limbs != NULL && limbs[0] == 'c' && limbs[1] == '\0') {
    return 1;
  }
  return luna_limbs_tier() != 0 ? 2 : 1;
}

/* build information for the log of the differential test */
MOONBIT_FFI_EXPORT int32_t luna_limbs_has_int128(void) {
#if defined(__SIZEOF_INT128__)
  return 1;
#else
  return 0;
#endif
}

/* bit 0: BMI2, bit 1: ADX (x86-64 only; 0 elsewhere). Logged by the differential test
 * so that CI tells which instruction sets its runner has; no code uses them yet. */
MOONBIT_FFI_EXPORT int32_t luna_limbs_cpu_features(void) {
#if defined(LUNA_HAVE_CPUID)
  unsigned int eax = 0, ebx = 0, ecx = 0, edx = 0;
  if (__get_cpuid_count(7, 0, &eax, &ebx, &ecx, &edx)) {
    return (int32_t)((((ebx >> 8) & 1u)) | (((ebx >> 19) & 1u) << 1));
  }
#endif
  return 0;
}

/* 1 clang, 2 gcc, 3 MSVC, 4 tcc, 0 other */
MOONBIT_FFI_EXPORT int32_t luna_limbs_cc_id(void) {
#if defined(__clang__)
  return 1;
#elif defined(__GNUC__)
  return 2;
#elif defined(_MSC_VER)
  return 3;
#elif defined(__TINYC__)
  return 4;
#else
  return 0;
#endif
}

/* 1 x86-64, 2 arm64, 0 other */
MOONBIT_FFI_EXPORT int32_t luna_limbs_arch_id(void) {
#if defined(__x86_64__) || defined(_M_X64)
  return 1;
#elif defined(__aarch64__) || defined(_M_ARM64)
  return 2;
#else
  return 0;
#endif
}

/* The checked MoonBit caller only selects this path for a native
 * double-width integer and high < divisor. This also rules out zero. */
MOONBIT_FFI_EXPORT uint64_t luna_div_wide(uint64_t high, uint64_t low, uint64_t divisor) {
#if defined(__SIZEOF_INT128__)
  return (uint64_t)((((luna_u128)high << 64) | low) / divisor);
#else
  (void)high;
  (void)low;
  (void)divisor;
  abort();
#endif
}

/* r[0 .. n) = a[0 .. n) * b; returns the carry limb */
static uint64_t luna_row_mul_1(uint64_t *r, const uint64_t *a, int32_t n, uint64_t b) {
  uint64_t carry = 0;
  for (int32_t i = 0; i < n; i++) {
    uint64_t hi, lo;
    luna_mul64(a[i], b, &hi, &lo);
    lo += carry;
    hi += lo < carry;
    r[i] = lo;
    carry = hi;
  }
  return carry;
}

/* On x86-64, keep the multiply and the accumulation of the destination
 * independent of the incoming carry. Each step then depends on its
 * predecessor only through one add (or subtract) and the carry flag.
 * The four steps still read and write in index order, including when
 * r overlaps a. No load of the next step may be hoisted across an alias. */
#if defined(__x86_64__) && defined(__SIZEOF_INT128__) && !defined(__TINYC__) && (defined(__GNUC__) || defined(__clang__))
#define LUNA_X64_WIDE 1
static inline __attribute__((always_inline)) uint64_t
luna_step_addmul(uint64_t *r, uint64_t a, uint64_t b, uint64_t carry) {
  /* (B-1)^2 + (B-1) + carry < B^2. */
  luna_u128 t = (luna_u128)a * b + *r;
  uint64_t sum = (uint64_t)t + carry;
  uint64_t high = (uint64_t)(t >> 64) + (sum < (uint64_t)t);
  *r = sum;
  return high;
}

static inline __attribute__((always_inline)) uint64_t
luna_step_submul(uint64_t *r, uint64_t a, uint64_t b, uint64_t carry) {
  luna_u128 t = (luna_u128)a * b;
  uint64_t old = *r;
  uint64_t diff = old - (uint64_t)t;
  /* The high product and the two borrows represent ceil((a*b + carry - old)/B).
   * Even if both are set, the total fits because a*b + carry <= B*(B-1). */
  uint64_t high = (uint64_t)(t >> 64) + (old < (uint64_t)t);
  high += diff < carry;
  *r = diff - carry;
  return high;
}
#endif

/* r[0 .. n) += a[0 .. n) * b; returns the carry limb */
static uint64_t luna_row_addmul_1(uint64_t *r, const uint64_t *a, int32_t n, uint64_t b) {
  uint64_t carry = 0;
#if defined(LUNA_X64_WIDE)
  for (; n >= 4; n -= 4, r += 4, a += 4) {
    carry = luna_step_addmul(r,     a[0], b, carry);
    carry = luna_step_addmul(r + 1, a[1], b, carry);
    carry = luna_step_addmul(r + 2, a[2], b, carry);
    carry = luna_step_addmul(r + 3, a[3], b, carry);
  }
  for (int64_t i = 0; i < n; ++i)
    carry = luna_step_addmul(r + i, a[i], b, carry);
#else
  for (int32_t i = 0; i < n; i++) {
#if defined(__SIZEOF_INT128__)
    /* The product and both additions fit: (B-1)^2 + 2(B-1) == B^2-1. */
    luna_u128 t = (luna_u128)a[i] * b + carry + r[i];
    r[i] = (uint64_t)t;
    carry = (uint64_t)(t >> 64);
#else
    uint64_t hi, lo;
    luna_mul64(a[i], b, &hi, &lo);
    lo += carry;
    hi += lo < carry;
    uint64_t sum = lo + r[i];
    hi += sum < lo;
    r[i] = sum;
    carry = hi;
#endif
  }
#endif
  return carry;
}

/* r[0 .. n) -= a[0 .. n) * b; returns the carry limb plus the borrow out of the row */
static uint64_t luna_row_submul_1(uint64_t *r, const uint64_t *a, int32_t n, uint64_t b) {
  uint64_t carry = 0;
#if defined(LUNA_X64_WIDE)
  for (; n >= 4; n -= 4, r += 4, a += 4) {
    carry = luna_step_submul(r,     a[0], b, carry);
    carry = luna_step_submul(r + 1, a[1], b, carry);
    carry = luna_step_submul(r + 2, a[2], b, carry);
    carry = luna_step_submul(r + 3, a[3], b, carry);
  }
  for (int64_t i = 0; i < n; ++i)
    carry = luna_step_submul(r + i, a[i], b, carry);
#else
  for (int32_t i = 0; i < n; i++) {
#if defined(__SIZEOF_INT128__)
    /* For P = a[i]*b + carry, t = P + (B-1-r[i]) fits in two words.
     * Complementing its low word gives r[i]-P modulo B. Its high word
     * is ceil((P-r[i])/B), the carry including the outgoing borrow. */
    luna_u128 t = (luna_u128)a[i] * b + (uint64_t)~r[i] + carry;
    r[i] = ~(uint64_t)t;
    carry = (uint64_t)(t >> 64);
#else
    uint64_t hi, lo;
    luna_mul64(a[i], b, &hi, &lo);
    lo += carry;
    hi += lo < carry;
    uint64_t current = r[i];
    uint64_t difference = current - lo;
    hi += current < lo;
    r[i] = difference;
    carry = hi;
#endif
  }
#endif
  return carry;
}

/* ---- arm64 assembly tier (Apple clang or gcc; written from the AArch64 instruction definitions) ----
 *
 * Four limbs per iteration, two separate carry chains in sequence so that each uses the one
 * flag register in turn: chain A adds the products' low words and the previous limb's high
 * words (`adds`, `adcs`, `adcs`, `adcs`, `adc` for the carry limb: the high word is at most
 * 2^64 - 2, so adding a flag cannot overflow), chain B adds (or subtracts) the destination
 * limbs. The carry of chain B of one block enters chain B of the next as the initial flag
 * (`cmp x, #1` sets C to x), so the loop-carried dependency of chain A does not wait for
 * chain B. n mod 4 limbs are done first by the C row. The macro is set only where the code
 * has been compiled and run (Apple arm64); Linux arm64 is untested and takes the C rows. */
#if defined(LUNA_ASM_ARM64)

#define LUNA_A64_LOAD "ldp x4, x5, [%[a]], #16\n ldp x6, x7, [%[a]], #16\n"
#define LUNA_A64_MUL \
  "umulh x8, x4, %[b]\n mul x4, x4, %[b]\n umulh x9, x5, %[b]\n mul x5, x5, %[b]\n" \
  "umulh x10, x6, %[b]\n mul x6, x6, %[b]\n umulh x11, x7, %[b]\n mul x7, x7, %[b]\n"
#define LUNA_A64_CHAIN_A \
  "adds x4, x4, %[ca]\n adcs x5, x5, x8\n adcs x6, x6, x9\n adcs x7, x7, x10\n adc %[ca], x11, xzr\n"
#define LUNA_A64_LOAD_R "ldp x12, x13, [%[r]]\n ldp x14, x15, [%[r], #16]\n"
#define LUNA_A64_STORE_R "stp x12, x13, [%[r]], #16\n stp x14, x15, [%[r]], #16\n"
#define LUNA_A64_STORE_S "stp x4, x5, [%[r]], #16\n stp x6, x7, [%[r]], #16\n"
#define LUNA_A64_LOOP "subs %[k], %[k], #1\n b.ne 1b\n"

/* k blocks of 4 limbs, k >= 1; ca is the carry limb in */
static uint64_t luna_a64_mul_blocks(uint64_t *r, const uint64_t *a, int64_t k, uint64_t b, uint64_t ca) {
  __asm__ volatile("1:\n" LUNA_A64_LOAD LUNA_A64_MUL LUNA_A64_CHAIN_A LUNA_A64_STORE_S LUNA_A64_LOOP
                   : [a] "+r"(a), [r] "+r"(r), [k] "+r"(k), [ca] "+r"(ca)
                   : [b] "r"(b)
                   : "x4", "x5", "x6", "x7", "x8", "x9", "x10", "x11", "cc", "memory");
  return ca;
}

static uint64_t luna_a64_addmul_blocks(uint64_t *r, const uint64_t *a, int64_t k, uint64_t b, uint64_t ca) {
  uint64_t cb = 0;
  __asm__ volatile("1:\n" LUNA_A64_LOAD LUNA_A64_LOAD_R LUNA_A64_MUL LUNA_A64_CHAIN_A
                   "cmp %[cb], #1\n adcs x12, x12, x4\n adcs x13, x13, x5\n adcs x14, x14, x6\n"
                   "adcs x15, x15, x7\n adc %[cb], xzr, xzr\n" LUNA_A64_STORE_R LUNA_A64_LOOP
                   : [a] "+r"(a), [r] "+r"(r), [k] "+r"(k), [ca] "+r"(ca), [cb] "+r"(cb)
                   : [b] "r"(b)
                   : "x4", "x5", "x6", "x7", "x8", "x9", "x10", "x11", "x12", "x13", "x14", "x15", "cc", "memory");
  return ca + cb;
}

/* returns the carry limb plus the borrow out of the row, as the C row does */
static uint64_t luna_a64_submul_blocks(uint64_t *r, const uint64_t *a, int64_t k, uint64_t b, uint64_t ca) {
  uint64_t nb = 1; /* 1: no borrow */
  __asm__ volatile("1:\n" LUNA_A64_LOAD LUNA_A64_LOAD_R LUNA_A64_MUL LUNA_A64_CHAIN_A
                   "cmp %[nb], #1\n sbcs x12, x12, x4\n sbcs x13, x13, x5\n sbcs x14, x14, x6\n"
                   "sbcs x15, x15, x7\n adc %[nb], xzr, xzr\n" LUNA_A64_STORE_R LUNA_A64_LOOP
                   : [a] "+r"(a), [r] "+r"(r), [k] "+r"(k), [ca] "+r"(ca), [nb] "+r"(nb)
                   : [b] "r"(b)
                   : "x4", "x5", "x6", "x7", "x8", "x9", "x10", "x11", "x12", "x13", "x14", "x15", "cc", "memory");
  return ca + 1 - nb;
}

static uint64_t luna_row_mul_1_asm(uint64_t *r, const uint64_t *a, int32_t n, uint64_t b) {
  int32_t head = n & 3;
  uint64_t carry = luna_row_mul_1(r, a, head, b);
  int64_t blocks = n >> 2;
  return blocks ? luna_a64_mul_blocks(r + head, a + head, blocks, b, carry) : carry;
}
static uint64_t luna_row_addmul_1_asm(uint64_t *r, const uint64_t *a, int32_t n, uint64_t b) {
  int32_t head = n & 3;
  uint64_t carry = luna_row_addmul_1(r, a, head, b);
  int64_t blocks = n >> 2;
  return blocks ? luna_a64_addmul_blocks(r + head, a + head, blocks, b, carry) : carry;
}
static uint64_t luna_row_submul_1_asm(uint64_t *r, const uint64_t *a, int32_t n, uint64_t b) {
  int32_t head = n & 3;
  uint64_t carry = luna_row_submul_1(r, a, head, b);
  int64_t blocks = n >> 2;
  return blocks ? luna_a64_submul_blocks(r + head, a + head, blocks, b, carry) : carry;
}

/* Check the three direct entries, outside the disjoint product loops.
 * A block reads four source words before it writes. With the destination
 * 1..3 words ahead, a source word must instead see a write from the same
 * block. At distance >= 4 all required writes have already completed in
 * an earlier block or in the scalar head.
 * Compare the original array bases for equality, then the checked offsets. */
static inline int luna_row_needs_serial(const uint64_t *r, int32_t ro, const uint64_t *a, int32_t ao, int32_t n) {
  return __builtin_expect(r == a, 0) && n >= 4 && ro > ao && ro - ao < 4;
}
#else
/* no assembly tier here: the "asm" entry points are the C rows */
#define luna_row_needs_serial(r, ro, a, ao, n) 0
#define luna_row_mul_1_asm luna_row_mul_1
#define luna_row_addmul_1_asm luna_row_addmul_1
#define luna_row_submul_1_asm luna_row_submul_1
#endif

MOONBIT_FFI_EXPORT uint64_t luna_mul_1(uint64_t *r, int32_t ro, const uint64_t *a, int32_t ao, int32_t n, uint64_t b) {
  return luna_row_mul_1(r + ro, a + ao, n, b);
}

MOONBIT_FFI_EXPORT uint64_t luna_addmul_1(uint64_t *r, int32_t ro, const uint64_t *a, int32_t ao, int32_t n, uint64_t b) {
  return luna_row_addmul_1(r + ro, a + ao, n, b);
}

MOONBIT_FFI_EXPORT uint64_t luna_submul_1(uint64_t *r, int32_t ro, const uint64_t *a, int32_t ao, int32_t n, uint64_t b) {
  return luna_row_submul_1(r + ro, a + ao, n, b);
}

MOONBIT_FFI_EXPORT uint64_t luna_mul_1_asm(uint64_t *r, int32_t ro, const uint64_t *a, int32_t ao, int32_t n, uint64_t b) {
  if (luna_row_needs_serial(r, ro, a, ao, n)) {
    return luna_row_mul_1(r + ro, a + ao, n, b);
  }
  return luna_row_mul_1_asm(r + ro, a + ao, n, b);
}

MOONBIT_FFI_EXPORT uint64_t luna_addmul_1_asm(uint64_t *r, int32_t ro, const uint64_t *a, int32_t ao, int32_t n, uint64_t b) {
  if (luna_row_needs_serial(r, ro, a, ao, n)) {
    return luna_row_addmul_1(r + ro, a + ao, n, b);
  }
  return luna_row_addmul_1_asm(r + ro, a + ao, n, b);
}

MOONBIT_FFI_EXPORT uint64_t luna_submul_1_asm(uint64_t *r, int32_t ro, const uint64_t *a, int32_t ao, int32_t n, uint64_t b) {
  if (luna_row_needs_serial(r, ro, a, ao, n)) {
    return luna_row_submul_1(r + ro, a + ao, n, b);
  }
  return luna_row_submul_1_asm(r + ro, a + ao, n, b);
}

/* r[0 .. an + bn) = a[0 .. an) * b[0 .. bn); `r` does not overlap `a` or `b` */
typedef uint64_t (*luna_row_fn)(uint64_t *, const uint64_t *, int32_t, uint64_t);

static inline void luna_school_with(luna_row_fn mul_row, luna_row_fn addmul_row, uint64_t *r, int32_t ro, const uint64_t *a, int32_t ao, int32_t an, const uint64_t *b, int32_t bo, int32_t bn) {
  r += ro;
  a += ao;
  b += bo;
  r[bn] = mul_row(r, b, bn, a[0]);
  for (int32_t i = 1; i < an; i++) {
    r[i + bn] = addmul_row(r + i, b, bn, a[i]);
  }
}

/* Accumulate terms i+j >= drop, rebased so that the first retained
 * diagonal starts at r[0]. Of an - drop + bn output limbs only the
 * first an - drop must start at zero. Each row initializes one more
 * limb with its carry. Requires 0 <= drop < an and bn > 0. */
static inline void luna_short_with(luna_row_fn row, uint64_t *r, const uint64_t *a, int32_t an, const uint64_t *b, int32_t bn, int32_t drop) {
  for (int32_t i = 0; i < bn; ++i) {
    int32_t ao = i < drop ? drop - i : 0;
    int32_t ro = i > drop ? i - drop : 0;
    r[an - drop + i] = row(r + ro, a + ao, an - ao, b[i]);
  }
}

#if defined(LUNA_X64_WIDE)
/* A short product with a small full row has a predictable sequence of
 * increasing lengths, followed by full rows. Dispatch once per shape.
 * The bound is constant at every call site, including the last row. */
static inline __attribute__((always_inline)) uint64_t
luna_short_row(uint64_t *r, const uint64_t *a, int n, uint64_t b,
               uint64_t carry) {
#define LUNA_STEP(i) if ((i) < n) carry = luna_step_addmul(r + (i), a[i], b, carry)
  LUNA_STEP(0); LUNA_STEP(1); LUNA_STEP(2); LUNA_STEP(3);
  LUNA_STEP(4); LUNA_STEP(5); LUNA_STEP(6); LUNA_STEP(7);
  LUNA_STEP(8); LUNA_STEP(9);
#undef LUNA_STEP
  return carry;
}

/* 3 <= an <= 10, bn >= drop. All growing rows start at r[0] and
 * initialize exactly one new carry limb. After drop rows, move the
 * destination one word per full row. The two inputs may coincide. */
static void luna_short_small(uint64_t *r, const uint64_t *a, int32_t an,
                             const uint64_t *b, int32_t bn, int32_t drop) {
  int32_t i = 0;
#define LUNA_GROW(n) if (an == (n)) break; \
  r[n] = luna_short_row(r, a + an - (n), n, b[i++], 0)
  switch (an - drop) {
    case 1: LUNA_GROW(1); /* fall through */
    case 2: LUNA_GROW(2); /* fall through */
    case 3: LUNA_GROW(3); /* fall through */
    case 4: LUNA_GROW(4); /* fall through */
    case 5: LUNA_GROW(5); /* fall through */
    case 6: LUNA_GROW(6); /* fall through */
    case 7: LUNA_GROW(7); /* fall through */
    case 8: LUNA_GROW(8); /* fall through */
    case 9: LUNA_GROW(9);
  }
#undef LUNA_GROW
#define LUNA_FULL(n) case n: \
  for (; i < bn; ++i, ++r) r[n] = luna_short_row(r, a, n, b[i], 0); \
  break
  switch (an) {
    LUNA_FULL(3); LUNA_FULL(4); LUNA_FULL(5); LUNA_FULL(6);
    LUNA_FULL(7); LUNA_FULL(8); LUNA_FULL(9); LUNA_FULL(10);
  }
#undef LUNA_FULL
}

/* Group three rows only inside disjoint products. A full product starts
 * with a one-term and a two-term column. A growing triangle begins two
 * words into the same pattern. Each input word feeds three columns.
 * The three carry chains remain independent between columns.
 * A seeded strip starts at the first retained word of its first row.
 * Exactly 'seeds' (2 or 3) preceding words are available for the
 * high halves. A strip ending at the operand boundary has only two. */
#if defined(__GNUC__) && !defined(__clang__)
#define LUNA_UNROLL_PRODUCT __attribute__((optimize("O3", "unroll-loops")))
#else
#define LUNA_UNROLL_PRODUCT
#endif
static inline __attribute__((always_inline)) void
luna_product_strip(uint64_t *r, const uint64_t *a, int32_t n,
                   const uint64_t *b, int full, int initial, int seeds) {
  uint64_t b0 = b[0], b1 = b[1], b2 = b[2];
  uint64_t c0 = 0, c1 = 0, c2 = 0;
  if (seeds) {
    c0 = (uint64_t)(((luna_u128)a[-1] * b0) >> 64);
    c1 = (uint64_t)(((luna_u128)a[-2] * b1) >> 64);
    if (seeds == 3) c2 = (uint64_t)(((luna_u128)a[-3] * b2) >> 64);
  }
  if (full) {
    uint64_t first = initial ? 0 : r[0];
    c0 = luna_step_addmul(&first, a[0], b0, c0);
    r[0] = first;
    uint64_t t = initial ? 0 : r[1];
    c0 = luna_step_addmul(&t, a[1], b0, c0);
    c1 = luna_step_addmul(&t, a[0], b1, c1);
    r[1] = t;
    r += 2;
    a += 2;
    n -= 2;
  }
  for (int32_t j = 0; j < n; ++j) {
    uint64_t t = initial ? 0 : r[j];
    c0 = luna_step_addmul(&t, a[j],     b0, c0);
    c1 = luna_step_addmul(&t, a[j - 1], b1, c1);
    c2 = luna_step_addmul(&t, a[j - 2], b2, c2);
    r[j] = t;
  }
  /* Final columns start with the preceding row's high word. */
  c1 = luna_step_addmul(&c0, a[n - 1], b1, c1);
  c2 = luna_step_addmul(&c0, a[n - 2], b2, c2);
  c2 = luna_step_addmul(&c1, a[n - 1], b2, c2);
  r[n] = c0;
  r[n + 1] = c1;
  r[n + 2] = c2;
}

static LUNA_UNROLL_PRODUCT void
luna_short_groups(uint64_t *r, const uint64_t *a, int32_t an,
                  const uint64_t *b, int32_t bn, int32_t drop) {
  /* Leave any ungrouped triangle rows at the narrow end. */
  int32_t length = drop < bn ? drop : bn;
  int32_t prefix = length % 3;
  for (int32_t i = 0; i < prefix; ++i, --drop, ++b)
    r[an - drop] = luna_row_addmul_1(r, a + drop, an - drop, *b);
  for (int32_t i = prefix; i < length; i += 3, drop -= 3, b += 3)
    luna_product_strip(r, a + drop, an - drop, b, 0, 0, 0);
  if (bn > length)
    luna_short_with(luna_row_addmul_1, r, a, an, b, bn - length, 0);
}

static LUNA_UNROLL_PRODUCT void
luna_school_groups(uint64_t *r, const uint64_t *a, int32_t an,
                   const uint64_t *b, int32_t bn) {
  /* Choose the initial strip so that every remaining group is full.
   * Its input area in r is uninitialized. */
  int32_t i = an % 3;
  if (!i) {
    luna_product_strip(r, b, bn, a, 1, 1, 0);
    i = 3;
  } else {
    r[bn] = luna_row_mul_1(r, b, bn, a[0]);
    if (i == 2) r[bn + 1] = luna_row_addmul_1(r + 1, b, bn, a[1]);
  }
  for (; i < an; i += 3)
    luna_product_strip(r + i, b, bn, a + i, 1, 0, 0);
}
#undef LUNA_UNROLL_PRODUCT
#endif

MOONBIT_FFI_EXPORT void luna_short(uint64_t *r, const uint64_t *a, int32_t an, const uint64_t *b, int32_t bn, int32_t drop, int32_t mode) {
  if (mode == 2) {
    luna_short_with(luna_row_addmul_1_asm, r, a, an, b, bn, drop);
#if defined(LUNA_X64_WIDE)
  } else if (an >= 3 && an <= 10 && bn >= drop) {
    luna_short_small(r, a, an, b, bn, drop);
  } else if (drop >= 3 && bn >= 3) {
    luna_short_groups(r, a, an, b, bn, drop);
#endif
  } else {
    luna_short_with(luna_row_addmul_1, r, a, an, b, bn, drop);
  }
}

#if defined(LUNA_X64_WIDE)
/* Write the high triangle in units B^d where B=2^64, d=n-1. Start
 * each growing row with the high word of its preceding product.
 * This folds the next diagonal into the carry inputs. There is no
 * separate summation or carry propagation along that diagonal.
 * Row k reads k initialized words and initializes the next one. */
static inline __attribute__((always_inline)) void
luna_seeded_triangle(uint64_t *w, const uint64_t *a, const uint64_t *b, int n) {
  w[0] = 0;
#define LUNA_SEEDED(k) do { \
  if (n > (k)) { \
    uint64_t digit = b[(k) - 1]; \
    uint64_t seed = (uint64_t)(((luna_u128)a[n - (k) - 1] * digit) >> 64); \
    w[k] = luna_short_row(w, a + n - (k), k, digit, seed); \
  } else { \
    w[k] = luna_short_row(w, a, k, b[(k) - 1], 0); \
    return; \
  } \
} while (0)
  LUNA_SEEDED(1); LUNA_SEEDED(2);
  /* After two rows w[0..2] is initialized. Each strip consumes that
   * initialized prefix and extends it by three words. No uninitialized
   * suffix or word preceding a[0] is read on the short final strip. */
  if (n < 5) { LUNA_SEEDED(3); LUNA_SEEDED(4); return; }
  luna_product_strip(w, a + n - 3, 3, b + 2, 0, 0, n == 5 ? 2 : 3);
  if (n == 5) return;
  if (n < 8) { LUNA_SEEDED(6); LUNA_SEEDED(7); return; }
  luna_product_strip(w, a + n - 6, 6, b + 5, 0, 0, n == 8 ? 2 : 3);
  if (n == 8) return;
  LUNA_SEEDED(9);
#undef LUNA_SEEDED
  w[10] = luna_short_row(w, a, 10, b[9], 0);
}

/* Both compact paths supply w <= exact <= w + error, error < 65536.
 * The open 16-bit cell excludes exact results, midpoints and powers
 * of two when cut >= 17. Its high edge is never attained. */
static inline __attribute__((always_inline)) int32_t
luna_round_grid(uint64_t *out, uint64_t *w, int32_t n, int32_t precision,
                int32_t rounding, uint32_t error) {
  uint64_t top = w[n], guard = w[0] & 65535u;
  if (!top || !guard || guard > 65535u - error) return -1;
  int32_t cut = 64 * (n + 1) - __builtin_clzll(top) - precision;
  if (cut < 17 || cut > 64) return -1;
  int32_t off = cut - 1;
  uint64_t head = (w[0] >> off) | (w[1] << (64 - off));
  uint64_t increment = rounding == 1 ? (head & 1u) : (rounding == 2);
  uint64_t low = (head >> 1) + increment;
  if (!low) return -1;
  int32_t zeros = __builtin_ctzll(low);
  /* Check the low-word witness and the requested output width. */
  if (zeros >= 63 || precision - zeros <= 64 * (n - 1)) return -1;
  w[n + 1] = 0;
  int32_t pos = cut + zeros, shift = pos & 63;
  const uint64_t *p = w + (pos >> 6);
  for (int32_t i = 0; i < n; ++i)
    out[i] = (p[i] >> shift) | ((p[i + 1] << 1) << (63 - shift));
  out[0] |= 1;
  return pos;
}
#endif

/* Try a compact n-word result (4 <= n <= 10) on the natural grid.
 * In units B^d each of the d omitted low halves contributes < 1.
 * Each lower row prefix also contributes < 1. Thus w <= a*b/B^d
 * < w+2d. A nonzero residue with enough headroom certifies a single
 * open cell of spacing 2^16. At cut >= 17 its endpoints include all
 * possible rounding boundaries on this grid, including half ulps.
 * Return the total shift, or -1 before writing anything on a miss. */
#if defined(__GNUC__) && !defined(__clang__) && !defined(__TINYC__)
__attribute__((optimize("O3")))
#endif
MOONBIT_FFI_EXPORT int32_t luna_compact_product(uint64_t *out,
    const uint64_t *a, const uint64_t *b, int32_t n, int32_t precision,
    int32_t rounding) {
#if defined(LUNA_X64_WIDE)
  uint64_t w[12];
  int32_t drop = n - 1;
  luna_seeded_triangle(w, a, b, n);
  int32_t pos = luna_round_grid(out, w, n, precision, rounding, 2u * (uint32_t)drop);
  return pos < 0 ? -1 : 64 * drop + pos;
#else
  (void)out; (void)a; (void)b; (void)n; (void)precision; (void)rounding;
  return -1;
#endif
}

#if defined(LUNA_X64_WIDE)
/* Same reciprocal as bin_knuth_reciprocal_3by2. In particular the high
 * dividend word is strictly below the normalized divisor. */
static inline uint64_t luna_reciprocal(uint64_t d1, uint64_t d0) {
  uint64_t v = (uint64_t)((((luna_u128)~d1 << 64) | ~d0) / d1);
  luna_u128 t = (luna_u128)v * d0;
  uint64_t p = d1 * v + d0 + (uint64_t)(t >> 64);
  if (p < (uint64_t)(t >> 64)) {
    --v;
    if (p > d1 || (p == d1 && (uint64_t)t >= d0)) --v;
  }
  return v;
}

/* B=2^64, U=B^n. Set A=a*2^63, D=b*2^s and M=B+v. Accept the
 * preconditioner only when MD has word n equal to B-1 with no
 * overflow. Then R=BU-MD is in [1,U], and r[] stores R-1.
 * AM fits n+2 words since A < BU/2. Each product plus the two
 * incoming words is bounded by (B-1)^2 + 2(B-1) = B^2-1. */
static inline __attribute__((always_inline)) int
luna_quotient_grid(uint64_t *w, const uint64_t *a, const uint64_t *b,
                   unsigned n, unsigned s, uint64_t *inverse) {
  uint64_t r[16];
  uint64_t d1 = (b[n - 1] << s) | ((b[n - 2] >> 1) >> (63 - s));
  uint64_t d0 = (b[n - 2] << s) | ((b[n - 3] >> 1) >> (63 - s));
  uint64_t v = luna_reciprocal(d1, d0);
  if (inverse) *inverse = v;
  uint64_t pd = 0, cd = 0, prev = 0, carry = 0, hi_a = 0, hi_b = 0;
  for (unsigned i = 0; i < n; ++i) {
    uint64_t d = (b[i] << s) | hi_b;
    uint64_t x = (a[i] << 63) | hi_a;
    hi_a = a[i] >> 1;
    hi_b = (b[i] >> 1) >> (63 - s);
    luna_u128 da = (luna_u128)v * d + pd + cd;
    luna_u128 na = (luna_u128)v * x + prev + carry;
    r[i] = ~(uint64_t)da;
    w[i] = (uint64_t)na;
    cd = (uint64_t)(da >> 64);
    carry = (uint64_t)(na >> 64);
    pd = d;
    prev = x;
  }
  if (pd + cd != UINT64_MAX) return 0;
  luna_u128 z = (luna_u128)v * hi_a + prev + carry;
  w[n] = (uint64_t)z;
  uint64_t h = hi_a + (uint64_t)(z >> 64), top = r[n - 1], bad = 0;
  /* Let t=R/U. At step j use P=floor((R-1)/B^(n-j)), so that
   * 0 < t B^j-P <= 1. Subtract q*(B^(j+1)-P) from the current
   * residual. A correct carry prediction makes it fit j+1 words. */
  for (unsigned j = n; j > 0; --j) {
    /* Remove the predicted carry from the two-word prefix. The
     * remaining correction is below 3B. A second wrap means the
     * trial was short. All rows are unsigned even on a failed trial. */
    uint64_t y = w[j];
    luna_u128 p = (luna_u128)h * top + ((luna_u128)y << 64);
    uint64_t trial = (uint64_t)(p >> 64);
    uint64_t inc = trial < y, q = h + inc;
    bad |= q < h;
    p += top & (0 - inc);
    carry = 0;
#if defined(__GNUC__) && !defined(__clang__) && __GNUC__ >= 8
#pragma GCC unroll 16
#endif
    for (unsigned i = 0; i < j - 1; ++i) {
      luna_u128 z = (luna_u128)q * r[n - j + i] + w[i] + carry;
      w[i] = (uint64_t)z;
      carry = (uint64_t)(z >> 64);
    }
    p += (luna_u128)w[j - 1] + carry;
    w[j - 1] = (uint64_t)p;
    h = (uint64_t)(p >> 64);
    bad |= h < trial;
    w[j] = q;
  }
  /* Telescoping leaves a final residual hB+l. For Q with low
   * digit h, AM-Q(B-t) = l + ht + sum(q_j*(t B^j-P_j)).
   * Each of those n+2 terms is <= B-1, so Q <= AU/D <= Q+n+2. */
  w[0] = h;
  return !bad;
}
#endif

/* Return a positive exponent decrement on success. The caller checks
 * 4 <= n <= 16, and a fresh n-word result. Never write on a miss. */
#if defined(LUNA_X64_WIDE) && defined(__GNUC__) && !defined(__clang__)
__attribute__((optimize("O3")))
#endif
MOONBIT_FFI_EXPORT int32_t luna_compact_quotient(uint64_t *out,
    const uint64_t *a, const uint64_t *b, int32_t n, int32_t precision,
    int32_t rounding) {
#if defined(LUNA_X64_WIDE)
  uint64_t w[18];
  if (!b[n - 1]) return -1;
  unsigned s = (unsigned)__builtin_clzll(b[n - 1]);
  if (!luna_quotient_grid(w, a, b, (unsigned)n, s, NULL)) return -1;
  int32_t pos = luna_round_grid(out, w, n, precision, rounding, (uint32_t)n + 2);
  return pos < 0 ? -1 : 64 * n + 63 - (int32_t)s - pos;
#else
  (void)out; (void)a; (void)b; (void)n; (void)precision; (void)rounding;
  return -1;
#endif
}

/* Return the approximate n+1 digit quotient for a caller that needs
 * guard bits for two directed endpoints. The caller has a fresh w.
 * If Q <= X <= Q+n+2 on the fine grid, set q=floor((Q+n+2)/2^off).
 * Then q-2n < X/2^off < q+1 since n+2 < 2n for n >= 4.
 * An uncertain trial discards the scratch array. */
#if defined(LUNA_X64_WIDE) && defined(__GNUC__) && !defined(__clang__)
__attribute__((optimize("O3")))
#endif
MOONBIT_FFI_EXPORT int32_t luna_guarded_quotient(uint64_t *w,
    const uint64_t *a, const uint64_t *b, int32_t n, int32_t s, int32_t off) {
#if defined(LUNA_X64_WIDE)
  if (!luna_quotient_grid(w, a, b, (unsigned)n, (unsigned)s, NULL)) return 0;
  w[0] += (uint32_t)n + 2;
  if (w[0] < (uint32_t)n + 2) return 0;
  if (off) {
    for (int32_t i = 0; i < n; ++i)
      w[i] = (w[i] >> off) | (w[i+1] << (64 - off));
    w[n] >>= off;
  }
  return 1;
#else
  (void)w; (void)a; (void)b; (void)n; (void)s; (void)off;
  return 0;
#endif
}

MOONBIT_FFI_EXPORT void luna_school(uint64_t *r, int32_t ro, const uint64_t *a, int32_t ao, int32_t an, const uint64_t *b, int32_t bo, int32_t bn) {
#if defined(LUNA_X64_WIDE)
  if (an >= 12 && bn >= 12) {
    luna_school_groups(r + ro, a + ao, an, b + bo, bn);
    return;
  }
#endif
  luna_school_with(luna_row_mul_1, luna_row_addmul_1, r, ro, a, ao, an, b, bo, bn);
}

MOONBIT_FFI_EXPORT void luna_school_asm(uint64_t *r, int32_t ro, const uint64_t *a, int32_t ao, int32_t an, const uint64_t *b, int32_t bo, int32_t bn) {
  luna_school_with(luna_row_mul_1_asm, luna_row_addmul_1_asm, r, ro, a, ao, an, b, bo, bn);
}

/* Recompose the two outer products with the signed cross term
 * shifted by m words. The two middle blocks both need B+C. Produce
 * them in parallel, then fold the first carry through the second
 * block. D is zero-padded and 3m <= len <= 4m. P and Q are the two
 * m-word blocks of the unsigned difference product. */
#if defined(__GNUC__) && !defined(__clang__) && !defined(__TINYC__)
__attribute__((optimize("O3")))
#endif
MOONBIT_FFI_EXPORT int32_t luna_join(uint64_t *result, int32_t ro, int32_t len,
    int32_t m, const uint64_t *product, int32_t qo, int32_t sub) {
#if defined(__SIZEOF_INT128__)
  uint64_t *r = result + ro, *b = r + m, *c = b + m, *d = c + m;
  const uint64_t *p = product + qo, *q = p + m;
  int32_t tail = len - 3 * m;
  uint64_t low = (uint64_t)sub, high = 0, mask = (uint64_t)0 - low;
  for (int32_t i = 0; i < m; ++i) {
    luna_u128 common = (luna_u128)b[i] + c[i];
    luna_u128 x = common + r[i] + (p[i] ^ mask) + low;
    luna_u128 y = common + (i < tail ? d[i] : 0) + (q[i] ^ mask) + high;
    b[i] = (uint64_t)x;
    c[i] = (uint64_t)y;
    low = (uint64_t)(x >> 64);
    high = (uint64_t)(y >> 64);
  }
  for (int32_t i = 0; i < m && low; ++i) {
    c[i] += low;
    low = c[i] < low;
  }
  high += low;
  if (high < (uint64_t)sub) return 1;
  high -= (uint64_t)sub;
  for (int32_t i = 0; i < tail && high; ++i) {
    d[i] += high;
    high = d[i] < high;
  }
  return high != 0;
#else
  (void)result; (void)ro; (void)len; (void)m; (void)product; (void)qo; (void)sub;
  return 1;
#endif
}


/* r[0 .. 2 len) = s[0 .. len)^2; `r` does not overlap `s` */
static inline void luna_sqr_school_with(luna_row_fn addmul_row, uint64_t *r, int32_t ro, const uint64_t *s, int32_t so, int32_t len) {
  r += ro;
  s += so;
  for (int32_t i = 0; i < 2 * len; i++) {
    r[i] = 0;
  }
  /* the cross products s_i * s_j, i < j, once */
  for (int32_t i = 0; i + 1 < len; i++) {
    r[i + len] = addmul_row(r + 2 * i + 1, s + i + 1, len - 1 - i, s[i]);
  }
  /* double them */
  uint64_t shifted = 0;
  for (int32_t i = 0; i < 2 * len; i++) {
    uint64_t word = r[i];
    r[i] = (word << 1) | shifted;
    shifted = word >> 63;
  }
  /* add the squares s_i * s_i at 2 i */
  uint64_t carry = 0;
  for (int32_t i = 0; i < len; i++) {
    uint64_t hi, lo;
    luna_mul64(s[i], s[i], &hi, &lo);
    uint64_t sum = r[2 * i] + lo;
    uint64_t c1 = sum < lo;
    uint64_t total = sum + carry;
    c1 += total < sum;
    r[2 * i] = total;
    uint64_t high_sum = r[2 * i + 1] + hi;
    uint64_t c2 = high_sum < hi;
    uint64_t high_total = high_sum + c1;
    c2 += high_total < high_sum;
    r[2 * i + 1] = high_total;
    carry = c2;
  }
}

MOONBIT_FFI_EXPORT void luna_sqr_school(uint64_t *r, int32_t ro, const uint64_t *s, int32_t so, int32_t len) {
  luna_sqr_school_with(luna_row_addmul_1, r, ro, s, so, len);
}

MOONBIT_FFI_EXPORT void luna_sqr_school_asm(uint64_t *r, int32_t ro, const uint64_t *s, int32_t so, int32_t len) {
  luna_sqr_school_with(luna_row_addmul_1_asm, r, ro, s, so, len);
}

/* Forced inlining of the two helpers below, so that each call of `luna_win_interior` with
 * constant flags becomes its own specialised loop. Only clang and gcc get the attribute; any
 * other compiler (MSVC `cl`, tcc) takes plain `static inline`, which compiles everywhere: without
 * inlining the specialisation is lost (the flags are tested per limb) and the results are the
 * same. */
#if defined(__clang__) || defined(__GNUC__)
#define LUNA_FORCE_INLINE static inline __attribute__((always_inline))
#else
#define LUNA_FORCE_INLINE static inline
#endif

/* ---- the window row of the wide sum (`bin_limbs_window_combine`) ----
 *
 * words[0 .. count) = x_window + (y_window ^ mask) + carry, limb by limb, where
 * the window of an operand `w` (`len` limbs) with word shift `ws` and bit shift
 * `bs` (0 <= bs < 64) has limb i = (w[i - ws] << bs) | (w[i - ws - 1] >> (64 - bs)),
 * a source limb outside 0 .. len - 1 reading as zero; mask is all ones for a
 * subtraction (x + !y + 1 - borrow_in). Returns the carry out (the borrow out
 * for a subtraction). The contract and the semantics are those of the MoonBit
 * function of the same name in `coeff_limbs_portable_nonjs.mbt`, which is the
 * reference of the differential test. `words` must not overlap `x` or `y`; `x`
 * and `y` are only read. Index arithmetic is in 64 bits (the MoonBit wrapper bounds the word
 * shifts and the lengths, see `bin_limbs_window_max`, so that the portable body's 32-bit index
 * arithmetic cannot wrap either). */
#if defined(__has_builtin) && !defined(__TINYC__)
#if defined(__x86_64__) && __has_builtin(__builtin_ia32_addcarryx_u64)
#define LUNA_HAVE_ADC64 1
#elif defined(__clang__) && __has_builtin(__builtin_addcll)
#define LUNA_HAVE_ADDCLL 1
#endif
#endif
LUNA_FORCE_INLINE uint64_t luna_add3(uint64_t a, uint64_t b, uint64_t *carry) {
#if defined(LUNA_HAVE_ADDCLL)
  unsigned long long out;
  uint64_t sum = (uint64_t)__builtin_addcll(a, b, *carry, &out);
  *carry = out;
  return sum;
#else
  uint64_t partial = a + b;
  uint64_t c1 = partial < a;
  uint64_t sum = partial + *carry;
  c1 |= sum < partial;
  *carry = c1;
  return sum;
#endif
}

/* In a four-word block the incoming carry is one bit. Keep the
 * intrinsic's destination type even when uint64_t is unsigned long. */
LUNA_FORCE_INLINE uint64_t luna_row_adc(uint64_t a, uint64_t b, uint64_t *carry) {
#if defined(LUNA_HAVE_ADC64)
  unsigned long long sum;
  *carry = __builtin_ia32_addcarryx_u64((unsigned char)*carry, a, b, &sum);
  return sum;
#else
  return luna_add3(a, b, carry);
#endif
}

/* Difference of the two halves of a Karatsuba operand. Compare
 * downwards only to the first unequal word. All unmatched words
 * belong to the low half. If the high half is larger they are zero
 * and the common-length subtraction ends without a borrow. */
#if defined(__GNUC__) && !defined(__clang__) && !defined(__TINYC__)
__attribute__((optimize("O3", "unroll-loops")))
#endif
MOONBIT_FFI_EXPORT int32_t luna_split_difference(uint64_t *result, int32_t ro,
    const uint64_t *s, int32_t so, int32_t m, int32_t high) {
  uint64_t *r = result + ro;
  const uint64_t *a = s + so, *b = a + m;
  int32_t i = m;
  while (i > high && a[i - 1] == 0) --i;
  int negative = 0;
  if (i == high) {
    while (i > 0 && a[i - 1] == b[i - 1]) --i;
    negative = i > 0 && a[i - 1] < b[i - 1];
  }
  const uint64_t *x = negative ? b : a, *y = negative ? a : b;
  uint64_t carry = 1;
  for (i = 0; i < high; ++i) r[i] = luna_row_adc(x[i], ~y[i], &carry);
  for (; i < m; ++i) r[i] = luna_row_adc(a[i], UINT64_MAX, &carry);
  return negative;
}

static inline uint64_t luna_win_word(const uint64_t *w, int64_t len, int64_t ws, int bs, int64_t index) {
  int64_t source = index - ws;
  uint64_t low = (source >= 0 && source < len) ? w[source] : 0;
  if (bs == 0) {
    return low;
  }
  uint64_t below = (source >= 1 && source <= len) ? w[source - 1] : 0;
  return (low << bs) | (below >> (64 - bs));
}

/* the limb of a window from the current and the previous source limb */
#define LUNA_SH(cur, prev, sh, bs, up) ((sh) ? (((cur) << (bs)) | ((prev) >> (up))) : (cur))

#if defined(__x86_64__) && defined(__SSE2__) && (defined(__GNUC__) || defined(__clang__)) && !defined(__TINYC__)
#define LUNA_PAIR_SHIFT 1
typedef uint64_t luna_u64x2 __attribute__((vector_size(16)));

/* The interior has two consecutive limbs at p and, for a shifted
 * operand, a predecessor. memcpy permits 8-byte aligned sources. */
LUNA_FORCE_INLINE luna_u64x2 luna_win_pair(const uint64_t *p, int shifted, int bs, uint64_t mask) {
  luna_u64x2 cur;
  __builtin_memcpy(&cur, p, sizeof cur);
  if (shifted) {
    luna_u64x2 prev;
    __builtin_memcpy(&prev, p - 1, sizeof prev);
    cur = (cur << bs) | (prev >> (64 - bs));
  }
  luna_u64x2 flip = {mask, mask};
  return cur ^ flip;
}
#endif

/* The interior of the pass, limbs `low .. high` where every source limb of both operands exists
 * (no bounds test), four limbs per iteration with one carry chain through the four sums (with
 * clang this is `adds`, `adcs`, `adcs`, `adcs`), then the remaining limbs one at a time. The
 * flags are constants at every call, so each call is its own specialised loop: `xbs`, `ybs` zero
 * means that operand is read unshifted, `use_y` zero means no second operand. */
LUNA_FORCE_INLINE void luna_win_interior(uint64_t *words, int64_t low, int64_t high, const uint64_t *x, int64_t xws, int xsh, int xbs, const uint64_t *y, int64_t yws, int ysh, int ybs, int use_y, uint64_t mask, uint64_t *carry_io) {
  uint64_t carry = *carry_io;
  int xup = 64 - xbs;
  int yup = 64 - ybs;
  uint64_t xp = xsh ? x[low - xws - 1] : 0;
  uint64_t yp = (use_y && ysh) ? y[low - yws - 1] : 0;
  int64_t i = low;
  for (; i + 4 <= high; i += 4) {
#if defined(LUNA_PAIR_SHIFT)
    const uint64_t *px = x + (i - xws);
    luna_u64x2 xa = luna_win_pair(px, xsh, xbs, 0);
    luna_u64x2 xb = luna_win_pair(px + 2, xsh, xbs, 0);
    uint64_t a0 = xa[0], a1 = xa[1], a2 = xb[0], a3 = xb[1];
    xp = px[3];
    uint64_t b0 = mask, b1 = mask, b2 = mask, b3 = mask;
    if (use_y) {
      const uint64_t *py = y + (i - yws);
      luna_u64x2 ya = luna_win_pair(py, ysh, ybs, mask);
      luna_u64x2 yb = luna_win_pair(py + 2, ysh, ybs, mask);
      b0 = ya[0]; b1 = ya[1]; b2 = yb[0]; b3 = yb[1];
      yp = py[3];
    }
#else
    uint64_t x0 = x[i - xws], x1 = x[i - xws + 1], x2 = x[i - xws + 2], x3 = x[i - xws + 3];
    uint64_t a0 = LUNA_SH(x0, xp, xsh, xbs, xup), a1 = LUNA_SH(x1, x0, xsh, xbs, xup);
    uint64_t a2 = LUNA_SH(x2, x1, xsh, xbs, xup), a3 = LUNA_SH(x3, x2, xsh, xbs, xup);
    xp = x3;
    uint64_t b0 = mask, b1 = mask, b2 = mask, b3 = mask;
    if (use_y) {
      uint64_t y0 = y[i - yws], y1 = y[i - yws + 1], y2 = y[i - yws + 2], y3 = y[i - yws + 3];
      b0 = LUNA_SH(y0, yp, ysh, ybs, yup) ^ mask;
      b1 = LUNA_SH(y1, y0, ysh, ybs, yup) ^ mask;
      b2 = LUNA_SH(y2, y1, ysh, ybs, yup) ^ mask;
      b3 = LUNA_SH(y3, y2, ysh, ybs, yup) ^ mask;
      yp = y3;
    }
#endif
    words[i] = luna_row_adc(a0, b0, &carry);
    words[i + 1] = luna_row_adc(a1, b1, &carry);
    words[i + 2] = luna_row_adc(a2, b2, &carry);
    words[i + 3] = luna_row_adc(a3, b3, &carry);
  }
  for (; i < high; i++) {
    uint64_t xc = x[i - xws];
    uint64_t a = LUNA_SH(xc, xp, xsh, xbs, xup);
    xp = xc;
    uint64_t b = mask;
    if (use_y) {
      uint64_t yc = y[i - yws];
      b = LUNA_SH(yc, yp, ysh, ybs, yup) ^ mask;
      yp = yc;
    }
    words[i] = luna_add3(a, b, &carry);
  }
  *carry_io = carry;
}

#if defined(LUNA_ASM_ARM64)
/* ---- arm64 assembly interior of the window row ----------------------------------------------
 * Carry convention (written once): the carry is the AArch64 C flag with the add-with-carry meaning,
 * x + y + C. Before a loop `cmp c, #1` sets C to c (0 or 1); after it `adc c, xzr, xzr` reads C back.
 * A subtraction runs `sbcs` (x - y - !C), which is x + ~y + C, so C = 1 means "no borrow", the same
 * convention as the C code's `carry` (which holds 1 - borrow for a subtraction). The loop counter
 * uses `sub` and `cbnz`, which do not touch the flags, so one carry chain runs through all four
 * limbs of a block and through every block boundary. A shifted limb is (limb << bs) | (previous >> up)
 * with up = 64 - bs, written as a shift by -bs (the shift uses the low six bits); the previous limb's
 * high part stays in one register across blocks. Each loop is its own out-of-line function with seven
 * arguments, all in registers (destination, the two sources at the first limb of the first block, the
 * block count, the carry in, the two bit shifts), so the twelve loops are not inlined into the head and
 * the tail of the pass and the interface costs no stack. Add or subtract and the shifted operands are
 * chosen by the caller, one function per loop. */
#define LUNA_W_LDX "ldp x0, x1, [%[px]], #16\n ldp x2, x3, [%[px]], #16\n"
#define LUNA_W_LDY "ldp x8, x9, [%[py]], #16\n ldp x10, x11, [%[py]], #16\n"
#define LUNA_W_STO "stp x0, x1, [%[po]], #16\n stp x2, x3, [%[po]], #16\n"
#define LUNA_W_LOOP "sub %[k], %[k], #1\n cbnz %[k], 1b\n"
/* x16 = 64 - xbs and x17 = 64 - ybs as shift amounts (the shift uses the low six bits, so -bs works) */
#define LUNA_W_SHX \
  "lsr x4, x0, x16\n lsl x0, x0, %[xbs]\n orr x0, x0, x7\n" \
  "lsr x5, x1, x16\n lsl x1, x1, %[xbs]\n orr x1, x1, x4\n" \
  "lsr x6, x2, x16\n lsl x2, x2, %[xbs]\n orr x2, x2, x5\n" \
  "lsr x7, x3, x16\n lsl x3, x3, %[xbs]\n orr x3, x3, x6\n"
#define LUNA_W_SHY \
  "lsr x12, x8, x17\n lsl x8, x8, %[ybs]\n orr x8, x8, x15\n" \
  "lsr x13, x9, x17\n lsl x9, x9, %[ybs]\n orr x9, x9, x12\n" \
  "lsr x14, x10, x17\n lsl x10, x10, %[ybs]\n orr x10, x10, x13\n" \
  "lsr x15, x11, x17\n lsl x11, x11, %[ybs]\n orr x11, x11, x14\n"
#define LUNA_W_CHAIN(OP) OP " x0, x0, x8\n " OP " x1, x1, x9\n " OP " x2, x2, x10\n " OP " x3, x3, x11\n"
#define LUNA_W_CHAIN0(OP) OP " x0, x0, xzr\n " OP " x1, x1, xzr\n " OP " x2, x2, xzr\n " OP " x3, x3, xzr\n"
#define LUNA_W_CLOBBER "x0","x1","x2","x3","x4","x5","x6","x7","x8","x9","x10","x11","x12","x13","x14","x15","x16","x17","cc","memory"
/* seven arguments, all in registers: destination, the two sources (at the first limb of the first block),
 * the block count, the carry limb in (0 or 1), the two bit shifts. The previous limbs of a shifted operand are
 * read from px[-1] and py[-1]. Returns the carry out. */
#define LUNA_W_FN(NAME, PRE, BODY) \
__attribute__((noinline)) static uint64_t NAME(uint64_t *po, const uint64_t *px, const uint64_t *py, int64_t k, uint64_t c, uint64_t xbs, uint64_t ybs) { \
  __asm__ volatile("neg x16, %[xbs]\n neg x17, %[ybs]\n" PRE "cmp %[c], #1\n 1:\n" BODY "adc %[c], xzr, xzr\n" \
    : [po] "+r"(po), [px] "+r"(px), [py] "+r"(py), [k] "+r"(k), [c] "+r"(c) : [xbs] "r"(xbs), [ybs] "r"(ybs) : LUNA_W_CLOBBER); \
  return c; \
}
#define PRE_X "ldur x7, [%[px], #-8]\n lsr x7, x7, x16\n"
#define PRE_Y "ldur x15, [%[py], #-8]\n lsr x15, x15, x17\n"
#define LUNA_W_ADD "adcs"
#define LUNA_W_SUB "sbcs"
LUNA_W_FN(luna_w_add_nn, "", LUNA_W_LDX LUNA_W_LDY LUNA_W_CHAIN(LUNA_W_ADD) LUNA_W_STO LUNA_W_LOOP)
LUNA_W_FN(luna_w_sub_nn, "", LUNA_W_LDX LUNA_W_LDY LUNA_W_CHAIN(LUNA_W_SUB) LUNA_W_STO LUNA_W_LOOP)
LUNA_W_FN(luna_w_add_sx, PRE_X, LUNA_W_LDX LUNA_W_SHX LUNA_W_LDY LUNA_W_CHAIN(LUNA_W_ADD) LUNA_W_STO LUNA_W_LOOP)
LUNA_W_FN(luna_w_sub_sx, PRE_X, LUNA_W_LDX LUNA_W_SHX LUNA_W_LDY LUNA_W_CHAIN(LUNA_W_SUB) LUNA_W_STO LUNA_W_LOOP)
LUNA_W_FN(luna_w_add_sy, PRE_Y, LUNA_W_LDX LUNA_W_LDY LUNA_W_SHY LUNA_W_CHAIN(LUNA_W_ADD) LUNA_W_STO LUNA_W_LOOP)
LUNA_W_FN(luna_w_sub_sy, PRE_Y, LUNA_W_LDX LUNA_W_LDY LUNA_W_SHY LUNA_W_CHAIN(LUNA_W_SUB) LUNA_W_STO LUNA_W_LOOP)
LUNA_W_FN(luna_w_add_sxy, PRE_X PRE_Y, LUNA_W_LDX LUNA_W_LDY LUNA_W_SHX LUNA_W_SHY LUNA_W_CHAIN(LUNA_W_ADD) LUNA_W_STO LUNA_W_LOOP)
LUNA_W_FN(luna_w_sub_sxy, PRE_X PRE_Y, LUNA_W_LDX LUNA_W_LDY LUNA_W_SHX LUNA_W_SHY LUNA_W_CHAIN(LUNA_W_SUB) LUNA_W_STO LUNA_W_LOOP)
LUNA_W_FN(luna_w_add_noy, "", LUNA_W_LDX LUNA_W_CHAIN0(LUNA_W_ADD) LUNA_W_STO LUNA_W_LOOP)
LUNA_W_FN(luna_w_sub_noy, "", LUNA_W_LDX LUNA_W_CHAIN0(LUNA_W_SUB) LUNA_W_STO LUNA_W_LOOP)
LUNA_W_FN(luna_w_add_noy_sx, PRE_X, LUNA_W_LDX LUNA_W_SHX LUNA_W_CHAIN0(LUNA_W_ADD) LUNA_W_STO LUNA_W_LOOP)
LUNA_W_FN(luna_w_sub_noy_sx, PRE_X, LUNA_W_LDX LUNA_W_SHX LUNA_W_CHAIN0(LUNA_W_SUB) LUNA_W_STO LUNA_W_LOOP)

/* The interior of the pass in assembly: whole blocks of four limbs, then the remaining zero to three
 * limbs through the C interior with constant flags, as the C body does (a call with run-time flags
 * would keep every branch). */
static void luna_win_interior_asm(uint64_t *words, int64_t low, int64_t high, const uint64_t *x, int64_t xws, int xsh, int xbs, const uint64_t *y, int64_t yws, int ysh, int ybs, int use_y, uint64_t mask, uint64_t *carry_io) {
  int64_t blocks = (high - low) >> 2;
  if (blocks > 0) {
    const uint64_t *px = x + (low - xws);
    const uint64_t *py = use_y ? y + (low - yws) : x;
    uint64_t c = *carry_io, sub = mask != 0;
    uint64_t *po = words + low;
    if (!use_y) {
      if (!xsh) c = sub ? luna_w_sub_noy(po, px, py, blocks, c, xbs, ybs) : luna_w_add_noy(po, px, py, blocks, c, xbs, ybs);
      else c = sub ? luna_w_sub_noy_sx(po, px, py, blocks, c, xbs, ybs) : luna_w_add_noy_sx(po, px, py, blocks, c, xbs, ybs);
    } else if (!xsh && !ysh) c = sub ? luna_w_sub_nn(po, px, py, blocks, c, xbs, ybs) : luna_w_add_nn(po, px, py, blocks, c, xbs, ybs);
    else if (xsh && !ysh) c = sub ? luna_w_sub_sx(po, px, py, blocks, c, xbs, ybs) : luna_w_add_sx(po, px, py, blocks, c, xbs, ybs);
    else if (!xsh && ysh) c = sub ? luna_w_sub_sy(po, px, py, blocks, c, xbs, ybs) : luna_w_add_sy(po, px, py, blocks, c, xbs, ybs);
    else c = sub ? luna_w_sub_sxy(po, px, py, blocks, c, xbs, ybs) : luna_w_add_sxy(po, px, py, blocks, c, xbs, ybs);
    *carry_io = c;
    low += 4 * blocks;
  }
  if (low < high) {
    if (!use_y) {
      if (!xsh) luna_win_interior(words, low, high, x, xws, 0, 0, y, yws, 0, 0, 0, mask, carry_io);
      else luna_win_interior(words, low, high, x, xws, 1, xbs, y, yws, 0, 0, 0, mask, carry_io);
    } else if (!xsh && !ysh) luna_win_interior(words, low, high, x, xws, 0, 0, y, yws, 0, 0, 1, mask, carry_io);
    else if (!xsh) luna_win_interior(words, low, high, x, xws, 0, 0, y, yws, 1, ybs, 1, mask, carry_io);
    else if (!ysh) luna_win_interior(words, low, high, x, xws, 1, xbs, y, yws, 0, 0, 1, mask, carry_io);
    else luna_win_interior(words, low, high, x, xws, 1, xbs, y, yws, 1, ybs, 1, mask, carry_io);
  }
}
#endif

LUNA_FORCE_INLINE uint64_t luna_window_combine_impl(int use_asm, uint64_t *words, int32_t count, const uint64_t *x, int32_t x_len, int32_t x_ws, int32_t x_bs, const uint64_t *y, int32_t y_len, int32_t y_ws, int32_t y_bs, int32_t subtract, uint64_t carry_in) {
  (void)use_asm;
  uint64_t mask = subtract ? ~(uint64_t)0 : 0;
  /* The hardware carry chains take one bit. A full initial addend can
   * overflow twice, even on successive limbs. For subtraction complement
   * x and the result: ~(~x + y + borrow) = x - y - borrow modulo 2^64.
   * The high part of that sum is exactly the outgoing borrow. */
  if (carry_in > 1) {
    for (int64_t i = 0; i < count; i++) {
      uint64_t a = luna_win_word(x, x_len, x_ws, x_bs, i) ^ mask;
      uint64_t b = luna_win_word(y, y_len, y_ws, y_bs, i);
      uint64_t partial = a + b;
      uint64_t sum = partial + carry_in;
      carry_in = (uint64_t)(partial < a) + (uint64_t)(sum < partial);
      words[i] = sum ^ mask;
    }
    return carry_in;
  }
  uint64_t carry = subtract ? 1 - carry_in : carry_in;
  int use_y = y_len > 0;
  int64_t low = (int64_t)x_ws + 1;
  int64_t high = (int64_t)x_ws + x_len;
  if (use_y) {
    int64_t ylow = (int64_t)y_ws + 1;
    int64_t yhigh = (int64_t)y_ws + y_len;
    low = low > ylow ? low : ylow;
    high = high < yhigh ? high : yhigh;
  }
  if (low > count) low = count;
  if (low < 0) low = 0;
  if (high > count) high = count;
  if (high < low) high = low;
  for (int64_t i = 0; i < low; i++) {
    uint64_t a = luna_win_word(x, x_len, x_ws, x_bs, i);
    uint64_t b = luna_win_word(y, y_len, y_ws, y_bs, i) ^ mask;
    words[i] = luna_add3(a, b, &carry);
  }
  if (low < high) {
#if defined(LUNA_ASM_ARM64)
    if (use_asm) {
      luna_win_interior_asm(words, low, high, x, x_ws, x_bs != 0, x_bs, y, y_ws, use_y && y_bs != 0, y_bs, use_y, mask, &carry);
    } else
#endif
    if (!use_y) {
      if (x_bs == 0) {
        luna_win_interior(words, low, high, x, x_ws, 0, 0, y, y_ws, 0, 0, 0, mask, &carry);
      } else {
        luna_win_interior(words, low, high, x, x_ws, 1, x_bs, y, y_ws, 0, 0, 0, mask, &carry);
      }
    } else if (x_bs == 0 && y_bs == 0) {
      luna_win_interior(words, low, high, x, x_ws, 0, 0, y, y_ws, 0, 0, 1, mask, &carry);
    } else if (x_bs == 0) {
      luna_win_interior(words, low, high, x, x_ws, 0, 0, y, y_ws, 1, y_bs, 1, mask, &carry);
    } else if (y_bs == 0) {
      luna_win_interior(words, low, high, x, x_ws, 1, x_bs, y, y_ws, 0, 0, 1, mask, &carry);
    } else {
      luna_win_interior(words, low, high, x, x_ws, 1, x_bs, y, y_ws, 1, y_bs, 1, mask, &carry);
    }
  }
  for (int64_t i = high; i < count; i++) {
    uint64_t a = luna_win_word(x, x_len, x_ws, x_bs, i);
    uint64_t b = luna_win_word(y, y_len, y_ws, y_bs, i) ^ mask;
    words[i] = luna_add3(a, b, &carry);
  }
  return subtract ? 1 - carry : carry;
}

MOONBIT_FFI_EXPORT uint64_t luna_window_combine(uint64_t *words, int32_t count, const uint64_t *x, int32_t x_len, int32_t x_ws, int32_t x_bs, const uint64_t *y, int32_t y_len, int32_t y_ws, int32_t y_bs, int32_t subtract, uint64_t carry_in) {
  return luna_window_combine_impl(0, words, count, x, x_len, x_ws, x_bs, y, y_len, y_ws, y_bs, subtract, carry_in);
}

/* the same pass with the assembly interior where the tier exists, else the C body */
MOONBIT_FFI_EXPORT uint64_t luna_window_combine_asm(uint64_t *words, int32_t count, const uint64_t *x, int32_t x_len, int32_t x_ws, int32_t x_bs, const uint64_t *y, int32_t y_len, int32_t y_ws, int32_t y_bs, int32_t subtract, uint64_t carry_in) {
  return luna_window_combine_impl(1, words, count, x, x_len, x_ws, x_bs, y, y_len, y_ws, y_bs, subtract, carry_in);
}

#if defined(LUNA_PAIR_SHIFT)
/* The lane shift instructions use the full low 64-bit count and
 * return zero for 64. No out-of-range vector shift in C. */
typedef long long luna_s64x2 __attribute__((vector_size(16)));
LUNA_FORCE_INLINE luna_u64x2 luna_psll(luna_u64x2 x, int bits) {
  return (luna_u64x2)__builtin_ia32_psllq128((luna_s64x2)x, (luna_s64x2){bits, 0});
}
LUNA_FORCE_INLINE luna_u64x2 luna_psrl(luna_u64x2 x, int bits) {
  return (luna_u64x2)__builtin_ia32_psrlq128((luna_s64x2)x, (luna_s64x2){bits, 0});
}

/* Two aligned words, including either edge of the equal-length sources.
 * The complementary lane shift accepts a count of 64.
 * memcpy accepts sources that are only eight-byte aligned. */
LUNA_FORCE_INLINE luna_u64x2
luna_edge_pair(const uint64_t *p, int i, int n, int left, int bits) {
  luna_u64x2 v, other;
  __builtin_memcpy(&v, p + i, sizeof v);
  if (left) {
    if (i == 0) other = (luna_u64x2){0, v[0]};
    else __builtin_memcpy(&other, p + i - 1, sizeof other);
    return (v << bits) | luna_psrl(other, 64 - bits);
  }
  if (i + 2 == n) other = (luna_u64x2){v[1], 0};
  else __builtin_memcpy(&other, p + i + 1, sizeof other);
  return (v >> bits) | luna_psll(other, 64 - bits);
}

/* The first and last four words of a normalized sum use zero
 * extension at the ends. Both source words exist for each interior
 * shift. Rows can have identical input arrays and a fresh output. */
LUNA_FORCE_INLINE void
luna_window_four(uint64_t *r, const uint64_t *x, const uint64_t *y,
                 int i, int n, int dx, int q, uint64_t mask, uint64_t *carry) {
  luna_u64x2 flip = {mask, mask};
  int left = dx >= 0, bits = left ? dx : -dx;
  luna_u64x2 u = luna_edge_pair(x, i, n, left, bits);
  luna_u64x2 v = luna_edge_pair(y, i, n, 0, q) ^ flip;
  luna_u64x2 w = luna_edge_pair(x, i + 2, n, left, bits);
  luna_u64x2 z = luna_edge_pair(y, i + 2, n, 0, q) ^ flip;
  r[i] = luna_row_adc(u[0], v[0], carry);
  r[i + 1] = luna_row_adc(u[1], v[1], carry);
  r[i + 2] = luna_row_adc(w[0], z[0], carry);
  r[i + 3] = luna_row_adc(w[1], z[1], carry);
}

/* In a window of four or at least eight words the two blocks
 * coincide or are disjoint. Process the middle only when it exists. */
LUNA_FORCE_INLINE void
luna_window_groups(uint64_t *r, const uint64_t *x, const uint64_t *y,
                   int n, int d, int q, uint64_t mask, uint64_t carry) {
  /* When the two shifts cancel, X already lies on the output grid.
   * For subtraction the discarded Y bits decide the incoming borrow. */
  if (d == q && n <= 8) {
    carry &= (y[0] & (((uint64_t)1 << q) - 1)) == 0;
    luna_u64x2 flip = {mask, mask};
    for (int i = 0; i < n; i += 4) {
      luna_u64x2 v = luna_edge_pair(y, i, n, 0, q) ^ flip;
      luna_u64x2 z = luna_edge_pair(y, i + 2, n, 0, q) ^ flip;
      r[i] = luna_row_adc(x[i], v[0], &carry);
      r[i + 1] = luna_row_adc(x[i + 1], v[1], &carry);
      r[i + 2] = luna_row_adc(x[i + 2], z[0], &carry);
      r[i + 3] = luna_row_adc(x[i + 3], z[1], &carry);
    }
    return;
  }
  /* At q the two input bits xor the result bit give the carry in. */
  uint64_t a = x[0] << d, b = y[0] ^ mask;
  carry = ((a ^ b ^ (a + b + carry)) >> q) & 1;
  int dx = d - q;
  luna_window_four(r, x, y, 0, n, dx, q, mask, &carry);
  if (n == 4) return;
  if (n > 8) {
    /* Constant shift flags avoid rechecking either alignment per word. */
    if (q == 0 && d == 0) {
      luna_win_interior(r, 4, n - 4, x, 0, 0, 0, y, 0, 0, 0, 1, mask, &carry);
    } else if (q == 0) {
      luna_win_interior(r, 4, n - 4, x, 0, 1, d, y, 0, 0, 0, 1, mask, &carry);
    } else if (dx == 0) {
      luna_win_interior(r, 4, n - 4, x, 0, 0, 0, y, -1, 1, 64 - q, 1, mask, &carry);
    } else {
      int right = dx < 0, shift = right ? 64 + dx : dx;
      luna_win_interior(r, 4, n - 4, x, -right, 1, shift,
                        y, -1, 1, 64 - q, 1, mask, &carry);
    }
  }
  luna_window_four(r, x, y, n - 4, n, dx, q, mask, &carry);
}
#endif

/* Equal-width window. The caller checks n >= 1, d and q in 0..63,
 * and at least n readable words in each source. All paths write all
 * n words of fresh storage before exposing it to the caller. */
#if defined(LUNA_PAIR_SHIFT) && defined(__GNUC__) && !defined(__clang__)
__attribute__((optimize("O3")))
#endif
MOONBIT_FFI_EXPORT uint64_t *luna_window_sum(const uint64_t *x, const uint64_t *y,
    int32_t n, int32_t d, int32_t q, int32_t subtract) {
  uint64_t *words = (uint64_t *)moonbit_make_int64_array_raw(n);
  uint64_t carry = (uint64_t)subtract, mask = (uint64_t)0 - carry;
#if defined(LUNA_PAIR_SHIFT)
  if (n == 8) {
    luna_window_groups(words, x, y, 8, d, q, mask, carry);
    return words;
  }
  if (n == 4) {
    luna_window_groups(words, x, y, 4, d, q, mask, carry);
    return words;
  }
  if (n > 8) {
    luna_window_groups(words, x, y, n, d, q, mask, carry);
    return words;
  }
#endif
  if (q >= d && q != 0 && n >= 5) {
    /* Both rows shift right. All but the final output limb have both
     * source words, allowing full four-word blocks from index zero.
     * Move the two discarded tails to bit 64-q. Their carry out is
     * the carry at q, or one minus the borrow with complemented Y. */
    uint64_t tail = y[0] << (64 - q);
    if (q == d) {
      /* X loses nothing. Only a nonzero tail can borrow. */
      carry &= tail == 0;
      luna_win_interior(words, 0, n - 1, x, 0, 0, 0,
                        y, -1, 1, 64 - q, 1, mask, &carry);
    } else {
      (void)luna_row_adc(x[0] << (64 + d - q), tail ^ mask, &carry);
      luna_win_interior(words, 0, n - 1, x, -1, 1, 64 + d - q,
                        y, -1, 1, 64 - q, 1, mask, &carry);
    }
    words[n - 1] = luna_row_adc(x[n - 1] >> (q - d),
                                (y[n - 1] >> q) ^ mask, &carry);
  } else if (n >= 14) {
    /* Here q <= d. The generic row expects the borrow itself. */
    uint64_t in = subtract && (y[0] & (((uint64_t)1 << q) - 1)) != 0;
    luna_window_combine(words, n, x, n, 0, d - q,
                        y, n, q ? -1 : 0, (64 - q) & 63, subtract, in);
  } else {
    /* Short rows splice consecutive sum words. Split complementary
     * shifts to avoid a shift by 64 even for d or q equal to zero. */
    uint64_t prev = luna_row_adc(x[0] << d, y[0] ^ mask, &carry);
    int down = 63 - d, up = 63 - q;
    for (int32_t i = 1; i < n; i++) {
      uint64_t limb = (x[i] << d) | ((x[i - 1] >> 1) >> down);
      uint64_t sum = luna_row_adc(limb, y[i] ^ mask, &carry);
      words[i - 1] = (prev >> q) | ((sum << 1) << up);
      prev = sum;
    }
    uint64_t spill = ((x[n - 1] >> 1) >> down) + mask + carry;
    words[n - 1] = (prev >> q) | ((spill << 1) << up);
  }
  return words;
}

/* Add the three low parts of consecutive short-division rows.
 * The first n words at r + 1 are live. The three words above
 * them are scratch, filled by the three successive carry-outs.
 * a[skip..skip+n+2) and r[1..n+4) must be disjoint, n >= 1. */
#if defined(LUNA_X64_WIDE) && defined(__GNUC__) && !defined(__clang__)
__attribute__((optimize("O3", "unroll-loops")))
#endif
MOONBIT_FFI_EXPORT void luna_short_three(uint64_t *r, const uint64_t *a,
    int32_t skip, int32_t n, uint64_t q0, uint64_t q1, uint64_t q2) {
  ++r;
  a += skip;
#if defined(LUNA_X64_WIDE)
  const uint64_t q[3] = {q0, q1, q2};
  luna_product_strip(r, a + 2, n, q, 0, 0, 0);
#else
  r[n]     = luna_row_addmul_1(r, a + 2, n,     q0);
  r[n + 1] = luna_row_addmul_1(r, a + 1, n + 1, q1);
  r[n + 2] = luna_row_addmul_1(r, a,     n + 2, q2);
#endif
}

#if defined(LUNA_X64_WIDE)
/* One balanced Karatsuba level on 2m-word inputs.  Both r and work
 * have 4m words.  They are disjoint from each other and the operands.
 * The read-only operands may be identical. */
static int luna_short_child(uint64_t *r, const uint64_t *a,
    const uint64_t *b, int32_t m, uint64_t *work) {
  int sa = luna_split_difference(work, 0, a, 0, m, m);
  int sb = luna_split_difference(work, m, b, 0, m, m);
  luna_school_groups(work + 2*m, work, m, work + m, m);
  luna_school_groups(r, a, m, b, m);
  luna_school_groups(r + 2*m, a + m, m, b + m, m);
  return luna_join(r, 0, 4*m, m, work, 2*m, sa == sb);
}
#endif

/* Wide scalar division can exist without the grouped x86-64 rows. */
MOONBIT_FFI_EXPORT int32_t luna_has_short_block(void) {
#if defined(LUNA_X64_WIDE)
  return 1;
#else
  return 0;
#endif
}

/* Produce exactly the same words as bin_limbs_short_split for a
 * k-by-k central product and positive overlap.  No rounding decisions
 * move here.  On failure the caller rewrites the whole output.
 *
 * Write w = an + bn - drop.  Both corners have length s = w-k, and
 * 0 < s < k since k < min(an,bn) and max(an,bn) < w < 2k.  A single
 * pass adds both to the retained w words of the centre.  Carry <= 2
 * since 3(B-1)+2 < 3B.  The total is bounded by the full product
 * divided by B^drop, strictly below B^w.
 *
 * Compute the difference product first.  Its inputs are dead when
 * the low and high products take their place.  Each child uses the
 * first k words of the unpublished output as scratch.  After the
 * join the difference product and this scratch hold the two corners.
 * No recursion or variable-length stack allocation. */
#if defined(LUNA_X64_WIDE) && defined(__GNUC__) && !defined(__clang__)
__attribute__((optimize("O3")))
#endif
MOONBIT_FFI_EXPORT int32_t luna_short_block(uint64_t *r,
    const uint64_t *a, int32_t an, const uint64_t *b, int32_t bn,
    int32_t drop, int32_t k) {
#if defined(LUNA_X64_WIDE)
  if (k < 48 || k > 128 || k % 4 || an <= k || bn <= k ||
      drop < 0 || drop >= an || drop >= bn || an - drop >= 2*k - bn ||
      r == a || r == b) return 0;
  uint64_t w[3 * 128], *diff = w + 2*k;
  const uint64_t *x = a + (an - k), *y = b + (bn - k);
  int32_t m = k/4;
  int sa = luna_split_difference(w, 0, x, 0, 2*m, 2*m);
  int sb = luna_split_difference(w, 2*m, y, 0, 2*m, 2*m);
  if (luna_short_child(diff, w, w + 2*m, m, r) ||
      luna_short_child(w, x, y, m, r) ||
      luna_short_child(w + k, x + 2*m, y + 2*m, m, r) ||
      luna_join(w, 0, 2*k, 2*m, diff, 0, sa == sb)) return 0;
  for (int32_t i = 0; i < an - drop; ++i) r[i] = 0;
  for (int32_t i = 0; i < bn - drop; ++i) diff[i] = 0;
  luna_short_groups(r, a, an, b, bn - k, drop);
  luna_short_groups(diff, b, bn, a, an - k, drop);
  int32_t width = an - drop + bn, side = width - k;
  const uint64_t *centre = w + (k - side);
  uint64_t carry = 0;
  int32_t i = 0;
  for (; i < side; ++i) {
    luna_u128 sum = (luna_u128)centre[i] + r[i] + diff[i] + carry;
    r[i] = (uint64_t)sum;
    carry = (uint64_t)(sum >> 64);
  }
  for (; carry && i < width; ++i) {
    r[i] = centre[i] + carry;
    carry = r[i] < carry;
  }
  for (; i < width; ++i) r[i] = centre[i];
  return carry == 0;
#else
  (void)r; (void)a; (void)an; (void)b; (void)bn; (void)drop; (void)k;
  return 0;
#endif
}

#if defined(LUNA_X64_WIDE)
/* W is an upper approximation to 2^g Y with error below 32, g >= 40.
 * Put T=2^28 and u=floor(W/2^g). A positive f=floor(T frac(W/2^g))
 * leaves at least 2^(g-28) >= 4096 to subtract the error without a
 * borrow from u. Thus u=floor(Y), |f-T(Y-u)| < 1. The prefix
 * t=floor(T W/2^(p+g)) selects the grid spacing. Decline the last
 * prefix below either binade boundary. The width is less than six
 * fine steps and p >= 193. The error in f+span is below 1+4 units
 * on the T-scaled grid. Keep the 16-unit margin at both ends. */
static inline __attribute__((always_inline)) int32_t
luna_narrow_project(uint64_t *lo, uint64_t *hi, uint64_t *w, unsigned n,
    unsigned p, unsigned g, uint64_t t, uint64_t span) {
  const uint64_t T = UINT64_C(1) << 28;
  if (t < T/2 || t == T-1 || t >= 2*T-1) return -1;
  uint64_t f = (w[0] >> (g-28)) & (T-1);
  uint64_t sum = f + span, tail = sum & (T-1);
  if (!f || tail <= 16 || tail >= T-16) return -1;
  uint64_t steps = (sum >> 28) + 1;
  /* At 2^p the grid spacing doubles. A carry out of the low word
   * or a shorter normalized coefficient uses the usual interval path. */
  unsigned coarse = t >= T;
  uint64_t word = (w[0] >> g) | (w[1] << (64-g));
  uint64_t lower = word & ~(uint64_t)coarse;
  uint64_t upper = (word + steps + coarse) & ~(uint64_t)coarse;
  if (!lower || upper <= word) return -1;
  unsigned down = (unsigned)__builtin_ctzll(lower);
  unsigned up = (unsigned)__builtin_ctzll(upper);
  unsigned keep = p + coarse - 64*(n-1);
  if (down >= keep || up >= keep) return -1;
  /* Shifts lie in 40..126. Only the bottom source word after g
   * changes. Removing trailing zeros discards the lower adjustment.
   * The upper adjustment stays inside the first destination word. */
  w[n+1] = 0;
  unsigned dl = g + down, du = g + up;
  const uint64_t *x = w + (dl >> 6), *y = w + (du >> 6);
  for (unsigned i = 0; i < n; ++i) {
    lo[i] = (uint64_t)((((luna_u128)x[i+1] << 64) | x[i]) >> (dl & 63));
    hi[i] = (uint64_t)((((luna_u128)y[i+1] << 64) | y[i]) >> (du & 63));
  }
  hi[0] ^= (word ^ upper) >> up;
  return (int32_t)(down + 64*up);
}

/* The top two words contain this entire prefix since
 * 1 <= p-64*(n-1) <= 64 and 40 <= g <= 63. */
static inline uint64_t luna_narrow_prefix(const uint64_t *w, unsigned n,
    unsigned p, unsigned g) {
  luna_u128 pair = ((luna_u128)w[n] << 64) | w[n-1];
  return (uint64_t)(pair >> (p - 64*(n-1) + g - 28));
}
#endif

/* A=x*2^xs and D+beta=b*2^ds are normalized p-bit integers.
 * The extremes are L=A/(D+beta) and L+(alpha+beta*L)/D.
 * With s=64n-p+ds, the monic grid directly estimates 2^g Y for
 * Y=2^p L and g=63-xs. Bias its lower estimate by n+2. The carry
 * and trial checks of luna_quotient_grid remain mandatory.
 *
 * Its reciprocal M=B+v satisfies M*(D+beta)*U/2^p=BU-R,
 * with B=2^64, U=B^n and 0<R<=U. Thus M/B underestimates
 * 2^p/(D+beta) by at most 2/B. Replacing D+beta by D costs at
 * most 4/2^p since D>=2^(p-1). For T=2^28, |t-TL|<1, so
 * floor((alpha*T+beta*t)*M/B) differs from T times the width
 * on the Y grid by < 2 + 3T*(2/B+4/2^p) + 1 < 4. */
#if defined(LUNA_X64_WIDE) && defined(__GNUC__) && !defined(__clang__)
__attribute__((optimize("O3")))
#endif
MOONBIT_FFI_EXPORT int32_t luna_narrow_quotient(uint64_t *lo, uint64_t *hi,
    const uint64_t *x, const uint64_t *b, int32_t length, int32_t precision,
    int32_t rise, int32_t fall) {
#if defined(LUNA_X64_WIDE)
  unsigned n = (unsigned)length, p = (unsigned)precision;
  unsigned alpha = (unsigned)rise, beta = (unsigned)fall;
  if (n < 4 || n > 16 || p <= 64*(n-1) || p > 64*n ||
      alpha > 1 || beta > 1 || !x[n-1] || !b[n-1] || !(b[0] & 1u)) return -1;
  unsigned pad = 64*n - p;
  unsigned sx = (unsigned)__builtin_clzll(x[n-1]);
  unsigned s = (unsigned)__builtin_clzll(b[n-1]);
  if (sx < pad || s < pad || sx - pad > 23) return -1;
  unsigned g = 63 - (sx - pad);
  uint64_t w[18], v;
  if (!luna_quotient_grid(w, x, b, n, s, &v)) return -1;
  w[0] += n + 2;
  if (w[0] < n + 2) return -1;
  uint64_t t = luna_narrow_prefix(w, n, p, g);
  uint64_t a = ((uint64_t)alpha << 28) + (beta ? t : 0);
  uint64_t span = a + (uint64_t)(((luna_u128)a * v) >> 64);
  return luna_narrow_project(lo, hi, w, n, p, g, t, span);
#else
  (void)lo; (void)hi; (void)x; (void)b; (void)length; (void)precision;
  (void)rise; (void)fall;
  return -1;
#endif
}
