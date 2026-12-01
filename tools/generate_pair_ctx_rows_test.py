from __future__ import annotations

import random
import unittest
from fractions import Fraction

import generate_pair_ctx_rows as gen


class PairCtxRowsTest(unittest.TestCase):
    def test_add_tie_and_directions(self) -> None:
        # 3 + 1/2 = 3.5 at p = 2: a tie between 3 and 4, to even 4
        left, right = (False, 3, 0), (False, 1, -1)
        self.assertEqual(gen.expected("add", left, right, 2, "RNE"), ("1p2", "I--"))
        self.assertEqual(gen.expected("add", left, right, 2, "RNA"), ("1p2", "I--"))
        self.assertEqual(gen.expected("add", left, right, 2, "RTZ"), ("3p0", "I--"))
        self.assertEqual(gen.expected("add", left, right, 2, "RTP"), ("1p2", "I--"))
        self.assertEqual(gen.expected("add", left, right, 2, "RTN"), ("3p0", "I--"))

    def test_sub_flips_the_right_operand(self) -> None:
        self.assertEqual(gen.expected("sub", (False, 3, 0), (False, 1, 0), 4, "RNE"), ("1p1", "---"))
        self.assertEqual(gen.expected("add", (False, 3, 0), (True, 1, 0), 4, "RNE"), ("1p1", "---"))
        self.assertEqual(gen.expected("sub", (False, 1, 0), (True, 1, 0), 4, "RNE"), ("1p1", "---"))

    def test_cancellation_sign_of_zero(self) -> None:
        self.assertEqual(gen.expected("sub", (False, 5, 3), (False, 5, 3), 8, "RNE"), ("0", "---"))
        self.assertEqual(gen.expected("sub", (False, 5, 3), (False, 5, 3), 8, "RTN"), ("-0", "---"))
        self.assertEqual(gen.expected("add", (True, 5, 3), (False, 5, 3), 8, "RTZ"), ("0", "---"))

    def test_mul_exact_and_inexact(self) -> None:
        self.assertEqual(gen.expected("mul", (False, 3, 1), (False, 5, 0), 4, "RNE"), ("15p1", "---"))
        # 3 * 5 = 15 at p = 3: 15 = 8 + 4 + 2 + 1, the grid is 2: 15 / 2 = 7.5, a tie to even 8
        self.assertEqual(gen.expected("mul", (False, 3, 0), (False, 5, 0), 3, "RNE"), ("1p4", "I--"))
        self.assertEqual(gen.expected("mul", (True, 3, 0), (False, 5, 0), 3, "RTZ"), ("-7p1", "I--"))

    def test_div_third(self) -> None:
        self.assertEqual(gen.expected("div", (False, 1, 0), (False, 3, 0), 2, "RTP"), ("3p-3", "I--"))
        self.assertEqual(gen.expected("div", (False, 1, 0), (False, 3, 0), 2, "RTZ"), ("1p-2", "I--"))
        self.assertEqual(gen.expected("div", (True, 6, 0), (False, 3, 0), 4, "RNE"), ("-1p1", "---"))

    def test_exact_value_far_from_zero_exponent(self) -> None:
        # the offset E carries the exponent: the same rounding at 2^268435456
        text, flags = gen.expected("mul", (False, 3, gen.LIMIT), (False, 5, 0), 3, "RNE")
        self.assertEqual((text, flags), (f"1p{gen.LIMIT + 4}", "I--"))

    def test_value_of_the_pair_agrees_with_fractions(self) -> None:
        rng = random.Random(7)
        for op in ("add", "sub", "mul", "div"):
            for _ in range(50):
                left = (rng.random() < 0.5, rng.getrandbits(100) | 1, rng.randint(-30, 30))
                right = (rng.random() < 0.5, rng.getrandbits(90) | 1, rng.randint(-30, 30))
                value, shift = gen.exact(op, left, right)
                a, b = gen.base.value_of(left), gen.base.value_of(right)
                want = {"add": a + b, "sub": a - b, "mul": a * b, "div": a / b}[op]
                self.assertEqual(value * Fraction(2) ** shift, want)

    def test_build_is_deterministic_and_covers_every_cell(self) -> None:
        rows = gen.build()
        self.assertEqual(rows, gen.build())
        self.assertTrue(all(len(row) == 7 for row in rows))
        self.assertEqual({row[0] for row in rows}, {"add", "sub", "mul", "div"})
        self.assertEqual({row[2] for row in rows}, set(gen.MODES))
        self.assertTrue({row[1] for row in rows} >= set(gen.PRECISIONS))
        self.assertTrue(any(row[6] in ("I-O", "IU-") for row in rows))
        self.assertTrue(any(row[5] in ("0", "-0") for row in rows))


if __name__ == "__main__":
    unittest.main()
