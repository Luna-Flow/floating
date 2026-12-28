#!/usr/bin/env python3
"""Search for misrounding when the short quotient loses its lower margin.

The short loop requires every trial to fit in one word. Its last trial
divides the remaining window by the leading two words of D with all lower
words zero. It follows that Q - 2 n < N / D < Q + 1. A short quotient may
be returned when its residue modulo the rounding grid exceeds 2 n.

Compare the kernel with a variant that sets the lower margin to zero.
With seed 20261118, 2.4 million cases near rounding boundaries produced
no misrounding in the kernel and 6,823 in the weakened variant. The
div-sw rows of kernel_oracle.py include witnesses for this check.

    python3 tools/short_quotient_bound_search.py 20261118 2400000
"""
import random, sys
B = 1 << 64
M = B - 1

def short_div(N, D, precision, *, lower_mult=2):
    dl = (D.bit_length() + 63) // 64
    shift = 64 * dl - D.bit_length()
    v = D << shift
    w = N << shift
    nl = (N.bit_length() + 63) // 64
    ql = nl - dl + 1
    two = v >> (64 * (dl - 2))
    q = 0
    for off in range(ql - 1, -1, -1):
        window = w >> (64 * off)
        # Exact Python arithmetic includes the equal-high-word case.
        trial = (window >> (64 * (dl - 2))) // two
        if trial >= B:
            return "decline", None
        if off == 0:
            # The final trial is exact for the two-word prefix.
            q |= trial
            break
        skip = max(0, dl - 1 - off)
        piece = v >> (64 * skip)  # divisor limbs from skip
        sub = (trial * piece) << (64 * (off + skip))
        if sub > w:  # borrow out of the limb above the row: add back once
            trial -= 1
            sub -= piece << (64 * (off + skip))
            if sub > w:
                return "bad", None
        w -= sub
        q |= trial << (64 * off)
    assert (q - 2 * dl) * D < N < (q + 1) * D
    lower = lower_mult * dl
    bits = q.bit_length()
    if bits == 0 or precision <= 0:
        return "decline", None
    m = bits - precision - 1
    if m < 32:
        return "decline", None
    r = q & ((1 << m) - 1)
    if r <= lower:
        return "decline", None
    return "ok", q

def rounds(q, sticky, precision):
    s = q.bit_length() - precision
    kept = q >> s
    low = q - (kept << s)
    half = 1 << (s - 1)
    near = kept + 1 if (low > half or (low == half and (sticky or kept & 1))) else kept
    up = kept + 1 if (low or sticky) else kept
    return (near, kept, up), s

def kernel_rounds(q, precision):
    s = q.bit_length() - precision
    kept = q >> s
    near = kept + 1 if (q >> (s - 1)) & 1 else kept
    return (near, kept, kept + 1), s

def main(seed, count):
    rnd = random.Random(seed)
    stats = {}
    for it in range(count):
        dl = rnd.choice([2, 3, 4])
        kind = rnd.choice(["rand", "ones", "min", "minmid", "onesmid"])
        if kind == "rand": D = rnd.getrandbits(64 * dl) | (1 << (64 * dl - 1))
        elif kind == "ones": D = (1 << (64 * dl)) - 1 - rnd.choice([0, 0, 1, rnd.getrandbits(8)])
        elif kind == "min": D = (1 << (64 * dl - 1)) + rnd.choice([0, 1, rnd.getrandbits(8)])
        elif kind == "minmid": D = (1 << (64 * dl - 1)) | rnd.getrandbits(64 * (dl - 1))
        else: D = (M << (64 * (dl - 1))) | rnd.getrandbits(64 * (dl - 1))
        if rnd.random() < 0.3:
            D >>= rnd.choice([1, 7, 31, 63])
            if D.bit_length() <= 64 * (dl - 1): continue
        qbits_extra = rnd.choice([0, 1, 2, 3])
        m = rnd.choice([32, 33, 34, 40])
        precision = 64 * dl + rnd.choice([-63, -1, 0, 1, 5])
        if precision < 4: continue
        total = precision + m + 1 + (64 * qbits_extra) % 7
        # a quotient next to a grid point (multiple of 2^m) in [2^(total-1), 2^total)
        g = (rnd.getrandbits(total - m - 1) | (1 << (total - m - 1))) << m
        t = rnd.choice([-1, 0, 1, 2, 3, -2, -3, rnd.randint(-8 * dl, 8 * dl), rnd.randint(-40, 40)])
        E = g + t
        if E.bit_length() != total or E <= 0: continue
        r = rnd.choice([0, 1, D - 1, rnd.randrange(D)])
        N = D * E + r
        if N.bit_length() < D.bit_length(): continue
        exact, remainder = divmod(N, D)
        sticky = remainder != 0
        for name, lm in (("base", 2), ("M15", 0)):
            status, q = short_div(N, D, precision, lower_mult=lm)
            key = (name, status)
            stats[key] = stats.get(key, 0) + 1
            if status == "ok":
                er, es = rounds(exact, sticky, precision)
                kr, ks = kernel_rounds(q, precision)
                if (er, es) != (kr, ks):
                    stats[(name, "WRONG")] = stats.get((name, "WRONG"), 0) + 1
                    if stats[(name, "WRONG")] <= 3:
                        print("WITNESS", name, "D=%x" % D, "N=%x" % N, "precision", precision, "dl", dl, "t", t, flush=True)
    print(sorted(stats.items()))

if __name__ == "__main__":
    main(int(sys.argv[1]), int(sys.argv[2]))
