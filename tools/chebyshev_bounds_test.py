"""Rational certificates for the Chebyshev bounds, independent of MoonBit.

Run python3 tools/chebyshev_bounds_test.py. The analytic inputs are documented
in doc/manual/floating/design/experimental/{non_rh,assume_rh}.md.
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

    def test_rh_word_rounding(self):
        # n is exactly representable at 25 bits, inside the binade [2^63, 2^64).
        n = 25 * 2**59
        spacing = 2**(64 - 25)
        self.assertEqual(n % spacing, 0)
        part = 87 * n // 2**33
        radii = [part + d for d in (123_200_000_000, 130_000_000_000, 135_200_000_000)]
        self.assertEqual(radii, [269_161_779_200, 275_961_779_200, 281_161_779_200])
        self.assertTrue(radii[0] < spacing // 2 < radii[1] < radii[2] < spacing)
        self.assertTrue(2**63 < n - spacing < n + spacing < 2**64)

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

    def test_rh_prefix_certificate(self):
        # For fixed j, both B and D increase with t and m. Check the complete
        # range 65 <= t <= 2^30 in 24 blocks. Cancel 2^(s-40) before comparing.
        factor = 2**31 * 82_105_250
        for j in range(6, 30):
            first, last = 2**j + 1, 2**(j + 1)
            self.assertGreater(16 * first + 16 - 29 - 16 * j + 10, 0)
            b = 16 * last + 31 - 29
            d = b - 16 * j + 10
            self.assertLess(b * d, (16 * last)**2)
            if last <= 2**28:
                self.assertLess(b * d, 2**64)
            self.assertLess(8 * factor * b * d, 5 * 2**(28 + 2*j + 40))
        # One spacing contains 2^(64-p) units of the leading word. Check
        # all possible exponents of the margin and every machine shift.
        for p in range(1, 63):
            width = 1 << (64 - p)
            for d in range(63 - p):
                limit = 5 << d
                self.assertLess(limit + 7, 2**64)
                margin = (limit + 7) >> 3
                self.assertTrue(8*(margin-1) < limit <= 8*margin)
                self.assertLess(2*margin, width)
                if p <= 60:  # Includes every old four-bit success.
                    self.assertLessEqual(16*margin, 3*width)

    def test_rh_unit_neighbors(self):
        # In a half-spacing representation check both powers of two and
        # interior endpoints. Between the exceptional tails the true
        # endpoints are monotone. Checking the extremes covers the range.
        def outward(x, p, up):
            step = 1 << (x.bit_length() - p)
            return ((x + (step - 1 if up else 0)) // step) * step

        word = 2**64
        for p in range(1, 63):
            for f in {2**(p-1), 3*2**(p-1)//2, 2**p-1}:
                for r in (0, 1, word-2, word-1):
                    center = f*word + r
                    low = 2*f - (r == 0)
                    high = 2*(f+1) + (r == word-1)
                    self.assertLess(high, word)
                    self.assertEqual(outward(low << 63, p, False),
                                     outward(center-1, p, False))
                    self.assertEqual(outward(high << 63, p, True),
                                     outward(center+2, p, True))

    def test_rh_prefix_witnesses(self):
        # Each fixture lies in the last p-bit spacing below 2^t. The extreme
        # prefixes have identical floor roots and identical leading five bits.
        for t, p in ((128, 53), (146, 60), (148, 61), (150, 62), (256, 53)):
            lo, hi = 2**t - 2**(t - p), 2**t - 1
            s = (t - 61) // 2
            self.assertEqual(isqrt(lo >> (2*s)), isqrt(hi >> (2*s)))
            self.assertEqual(lo >> (t - 5), 31)
            self.assertEqual(hi >> (t - 5), 31)
            b = 16 * t + 2
            d = b - 16 * ((t - 1).bit_length() - 1) + 10
            a = 1 + isqrt(hi >> (2*s))
            h = Q(a * 82_105_250 * b * d * 2**s, 2**40)
            error = 2 * 2**max(0, t - p - 64)
            if t == 128:
                self.assertTrue(300 * 2**64 + error < h < 301 * 2**64 - error)
            elif t == 256:
                self.assertTrue(2**138 < h < 2**139)
            else:
                self.assertLess(h + error, 2**(t - p - 2))

    def test_rh_unit_radius_after_prefix(self):
        # An all-ones prefix needs the low word of the center. Derive Q
        # from the full formula and round across the change in spacing.
        n, p = 2**276 - 1, 61
        t = n.bit_length()
        s, j = (t - 61) // 2, (t - 1).bit_length() - 1
        e, w = t - p - 64, s + 28 + 2*j
        self.assertEqual((e, w), (151, 151))
        a = 1 + isqrt(n >> (2*s))
        b = 16 * t + (n >> (t - 5)) - 29
        d = b - 16 * j + 10
        h = a * 82_105_250 * b * d * 2**(s - 40)
        c, q = n >> e, 1 + (h >> e)
        self.assertEqual(q, 1)
        lo, hi = (c - q) << e, (c + q + 1) << e
        self.assertEqual((lo, hi), (2**276 - 2**152, 2**276 + 2**151))
        self.assertEqual((lo.bit_length() - p, hi.bit_length() - p), (215, 216))
        self.assertEqual(lo >> 215, 0x1FFFFFFFFFFFFFFF)
        self.assertEqual(-(-hi >> 216), 0x1000000000000001)

    def test_rh_log_product_widths(self):
        # For n=2^t-1, the top t-2s bits are all ones. Never construct n.
        # Choose e=s-40 so Q is exactly the product before scaling.
        for t, s, j, width, expected in (
            (268435456, 134217697, 27, 64, "27269cd012f38b5f894ca3800000000"),
            (268435457, 134217698, 28, 64, "1baf0eace648c448fff117c536e1660"),
            (268435470, 134217704, 28, 65, "27269d12241c7a40ad3cc5800000000"),
            (536870898, 268435418, 28, 66, "9c9a733239ee1547bc35bd800000000"),
        ):
            self.assertEqual((s, j), ((t - 61) // 2, (t - 1).bit_length() - 1))
            p = t - (s - 40) - 64
            self.assertTrue(1 <= p <= 2**28)
            a = 1 + isqrt(2**(t - 2*s) - 1)
            b = 16 * t + 2
            d = b - 16 * j + 10
            self.assertEqual((b * d).bit_length(), width)
            self.assertEqual(format(a * 82_105_250 * b * d, "x"), expected)

    def test_rh_exact_division(self):
        # t=139, s=39, e=0, j=7. The top five bits encode 16.
        n = 2**138
        a = 1 + isqrt(n >> 78)
        b = 16 * 139 + 16 - 29
        d = b - 16 * 7 + 10
        h = Q(a * 82_105_250 * b * d, 2)
        self.assertEqual(h, 205_544_625_158_144_445_834_375)
        q = h.numerator + 1
        self.assertEqual(n - q, 0x7FFFFFFFFFFFFFFA8F2CE9D3187BA7A36F << 3)
        self.assertEqual(n + q, 0x800000000000000570D3162CE784585C91 << 3)


if __name__ == "__main__":
    unittest.main()
