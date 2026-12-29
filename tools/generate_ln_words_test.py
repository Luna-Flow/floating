"""Check the generated logarithm table and independently enclose its entries."""

import re
import unittest

import generate_ln_words as generator


class LnWordsTest(unittest.TestCase):
    def test_table_is_current(self) -> None:
        self.assertEqual(generator.OUTPUT.read_text(encoding="utf-8"), generator.render())

    def test_serialized_floors(self) -> None:
        # ln(1+j/2^k) = -ln(1-u) = sum u^n/n for u = j/(2^k+j) < 1/2.
        # This uses neither the atanh argument nor the generator's recurrence.
        text = generator.OUTPUT.read_text(encoding="utf-8")
        words = [int(w, 16) for w in re.findall(r"0x([0-9a-f]{16})UL", text)]
        self.assertEqual(len(words), 44 * 130)
        for row in range(44):
            k = 3 * (1 + row // 7) if row < 21 else row - 11
            j = row % 7 + 1 if row < 21 else 1
            with self.subTest(k=k, j=j):
                power = 1 << (8320 + 32)
                total = 0
                for n in range(1, 8320 + 32 + 1):
                    power = power * j // ((1 << k) + j)
                    if power == 0:
                        break
                    total += power // n
                # Each floored power loses < 2 units, each term < 3.
                # At zero the remaining tail is < 2/(1-u) < 4 units.
                self.assertEqual(power, 0)
                lower = total >> 32
                self.assertEqual(lower, (total + 3 * n + 4) >> 32)
                limbs = words[row * 130 : (row + 1) * 130]
                self.assertEqual(lower, sum(x << (64 * i) for i, x in enumerate(limbs)))


if __name__ == "__main__":
    unittest.main()
