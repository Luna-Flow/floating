"""Independently check each serialized sine and cosine floor by fixed-point arithmetic."""

import re
import unittest

import generate_trig_words as generator


def fixed_bounds(j: int, k: int, sine: bool) -> tuple[int, int]:
    # The generator compares exact fractions. Instead, truncate each Taylor
    # term at a fixed scale. The initial term is exact, and each subsequent
    # term loses < 2 units since the ratio is <= 1/2. Once a term truncates
    # to zero the entire alternating tail is smaller than 2 units.
    unit = 1 << (2240 + 64)
    term = total = (unit * j >> k) if sine else unit
    degree = int(sine)
    sign = -1
    for i in range(1, 2240 + 65):
        degree += 2
        term = term * j * j // ((degree - 1) * degree << (2 * k))
        if term == 0:
            return (total - 2 * i) >> 64, (total + 2 * i) >> 64
        total += sign * term
        sign = -sign
    raise AssertionError("Taylor terms failed to decrease")


class TrigWordsTest(unittest.TestCase):
    def test_table_is_current(self) -> None:
        self.assertEqual(generator.OUTPUT.read_text(encoding="utf-8"), generator.render())

    def test_serialized_floors(self) -> None:
        text = generator.OUTPUT.read_text(encoding="utf-8")
        words = [int(w, 16) for w in re.findall(r"0x([0-9a-f]{16})UL", text)]
        self.assertEqual(len(words), 320 * 35)
        i = 0
        for k, count in ((6, 64), (12, 32), (18, 32), (24, 32)):
            for j in range(1, count + 1):
                for sine in (False, True):
                    with self.subTest(k=k, j=j, sine=sine):
                        lo, hi = fixed_bounds(j, k, sine)
                        self.assertEqual(lo, hi)
                        self.assertEqual(lo, sum(word << (64 * n) for n, word in enumerate(words[i : i + 35])))
                    i += 35
        self.assertEqual(i, len(words))


if __name__ == "__main__":
    unittest.main()
