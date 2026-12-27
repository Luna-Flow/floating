"""Rational certificates for the Chebyshev bounds, independent of MoonBit.

Run python3 tools/chebyshev_bounds_test.py. The analytic inputs are documented
in doc/manual/floating/design/experimental/{non_rh,asm_rh}.md.
"""

import unittest
from bisect import bisect_right
from fractions import Fraction as Q
from math import isqrt, lcm

LIMIT = 1422
SCALE = 10**8


def log_ratio(a, b, panels):
    """Enclose SCALE * ln(a/b) for b <= a <= 2*b, with integer divisions."""
    # Convexity of 1/x gives midpoint lower sums and trapezoidal upper sums.
    # The panel endpoints left and right are scaled by the panel count.
    lo = hi = 0
    span = a - b
    for j in range(panels):
        left = panels * b + j * span
        right = left + span
        lo += (2 * SCALE * span) // (left + right)
        hi += (SCALE * span + 2 * left - 1) // (2 * left)
        hi += (SCALE * span + 2 * right - 1) // (2 * right)
    return lo, hi


LOG2 = log_ratio(2, 1, 128)


def log_integer(x):
    bits = x.bit_length() - 1
    lo, hi = log_ratio(x, 1 << bits, 8)
    return bits * LOG2[0] + lo, bits * LOG2[1] + hi


def values():
    # psi(n) = ln(lcm(1,...,n)) = sum over k >= 1 of theta(floor(n^(1/k))).
    # Subtract terms for k >= 2, reversing bounds. All use smaller arguments.
    roots = range(isqrt(LIMIT) + 1)
    powers = {k: [i**k for i in roots] for k in range(2, LIMIT.bit_length())}
    theta = [(0, 0)]
    product = 1
    for n in range(1, LIMIT + 1):
        product = lcm(product, n)
        psi = log_integer(product)
        lo, hi = psi
        for k in range(2, n.bit_length()):
            r = bisect_right(powers[k], n) - 1
            lo -= theta[r][1]
            hi -= theta[r][0]
        theta.append((lo, hi))
        yield n, psi, theta[n]


class ChebyshevBoundsTest(unittest.TestCase):
    def test_transition_ranges(self):
        checked = 0
        for n, psi, theta in values():
            # Proposed endpoints in units of 1/64.
            if 74 <= n <= 129:
                low, high = 4 * (15 * n - 16), 32 * (2 * n + 9)
                (lo, hi), percent = psi, 80
            elif 599 <= n <= 1422:
                low, high = 61 * n - 736, 64 * (n - 20)
                (lo, hi), percent = theta, 37
            else:
                continue
            self.assertTrue(0 < low < high < 2**17, n)
            self.assertTrue(low * SCALE < 64 * lo <= 64 * hi < high * SCALE, n)
            # Since pi < 22/7, the old squared radius (in the same units)
            # exceeds num/den. Check strict inclusion and a width bound.
            num = (64 * 7)**2 * n * log_integer(n)[0]**4
            den = 176**2 * SCALE**4
            distance = max(abs(64 * n - low), abs(64 * n - high))
            self.assertLess(distance**2 * den, num, n)
            self.assertLess((100 * (high - low))**2 * den, (2 * percent)**2 * num, n)
            checked += 1
        self.assertEqual(checked, 880)

    def check_tangent(self, root, log_hi, c, offset):
        # sqrt(x) log(x) (log(x)-c) / (8 pi) has second derivative
        # (2 - log(x)(log(x)-c)/4) / (8 pi x^(3/2)), negative here.
        # Its tangent at t dominates the function. Both coefficients of
        # the tangent increase with log(t) and decrease with pi.
        t = root**2
        pi_lo = Q(3141, 1000)
        self.assertTrue(10**19 <= t <= 2**64)
        self.assertTrue(log_integer(10**19)[0] > 43 * SCALE and c < 4)
        # Positive Taylor series for exp(log_hi), truncated from below.
        term = series = Q(1)
        for j in range(1, 81):
            term *= log_hi / j
            series += term
        self.assertGreater(series, t)
        # Machin's formula. Truncate arctan(1/5) below and arctan(1/239) above.
        small = sum(Q((-1)**j, (2*j+1) * 5**(2*j+1)) for j in range(4))
        self.assertGreater(16 * small - Q(4, 239), pi_lo)
        a = log_hi * (log_hi - c)
        d = 4 * log_hi - 2 * c
        # Both sides are affine. Compare at the ends, leaving room for
        # truncation by the high-word product.
        for x in (10**19, 2**64):
            tangent = ((a + d) * x + (a - d) * t) / (16 * pi_lo * root)
            line = Q(87 * x, 2**33) + offset
            self.assertLess(tangent, line - 1)
            self.assertTrue(0 < line < 2**39 < x)

    def test_upper_range(self):
        for c, offset, old in ((3, 130_000_000_000, 74), (2, 135_200_000_000, 75)):
            self.check_tangent(4_000_000_000, Q(2211, 50), c, offset)
            for x in (10**19, 2**64):
                # The old radius minus the line is concave.
                line = Q(87 * x, 2**33) + offset
                self.assertLess(line**2, old**2 * x)

    def test_rh_word_bound(self):
        # Lee and Nosal (arXiv:2312.05628), Theorem 1.2. On this range
        # log n > 43.7 and log log n > 3.77 for both Chebyshev functions.
        self.assertGreater(10 * log_integer(10**19)[0], 437 * SCALE)
        log_437_10 = log_integer(437)[0] - log_integer(10)[1]
        self.assertGreater(100 * log_437_10, 377 * SCALE)
        self.check_tangent(3_850_000_000, Q(44143, 1000), Q(377, 100), 123_200_000_000)

    def test_rh_wide_constants(self):
        # Machin's formula with alternating lower and upper sums.
        def atan_inv(x, terms):
            return sum(Q((-1)**j, (2*j+1) * x**(2*j+1)) for j in range(terms))

        pi_lo = 16 * atan_inv(5, 8) - 4 * atan_inv(239, 3)
        # ln(2) = 2 atanh(1/3). Bound the omitted tail by a geometric sum.
        v = Q(1, 3)
        partial = sum(2 * v**(2*j+1) / (2*j+1) for j in range(12))
        log2_hi = partial + 2 * v**25 / (25 * (1 - v*v))
        self.assertLess(log2_hi**2 / (8 * pi_lo), Q(82_105_250, 2**32))
        # ln(2) > 2/3 > 2^(-5/8). For 1 <= u < 2 the tangent to ln(u)
        # at 3/2 is bounded by 2/3 (u - 7/8). Use the first three terms
        # of the alternating series for ln(3/2).
        self.assertGreater(partial, Q(2, 3))
        self.assertGreater(Q(2, 3)**8, Q(1, 2**5))
        self.assertLessEqual(Q(1, 2) - Q(1, 8) + Q(1, 24), Q(2, 3) * (Q(3, 2) - Q(7, 8)))

    def test_rh_wide_sizes(self):
        # The prefix has 61 or 62 bits. The successor of its floor
        # root is at most 2^31. Check the largest intermediate products.
        factor = 2**31 * 82_105_250
        self.assertLess(factor, 2**64)
        self.assertLess(factor * (16 * 2**30 + 2)**2, 2**128)
        # For each parity the majorant divided by the center decreases
        # from b to b+2 by a factor <= (1 + 32 / (16*b + 2))^2 / 2.
        # Rounding to the center scale adds at most one unit of a
        # coefficient with at least 65 bits.
        for b in (65, 66):
            k = 16*b + 2
            radius = Q(factor * k**2 * 2**((b-61)//2), 2**40)
            self.assertLess((k + 32)**2, 2 * k**2)
            self.assertLess(radius, 2**(b-1-24))


if __name__ == "__main__":
    unittest.main()
