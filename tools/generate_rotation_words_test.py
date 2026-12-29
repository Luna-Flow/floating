"""Check each rotation floor by the double-angle identity for tangent."""

import re
import unittest

import generate_rotation_words as generator


class RotationWordsTest(unittest.TestCase):
    def test_table_is_current(self) -> None:
        self.assertEqual(generator.OUTPUT.read_text(encoding="utf-8"), generator.render())

    def test_serialized_floors(self) -> None:
        # 2 atan(2^-k) = atan(t) with t = 2^(k+1)/(2^(2k)-1) <= 8/15.
        # Floored odd powers lose < 2 units since t^2 < 1/3. Each divided
        # term thus loses < 3 units. Once the power vanishes the alternating
        # tail starting at this term is below two units.
        text = generator.OUTPUT.read_text(encoding="utf-8").split("binary_half_pi_words")[0]
        words = [int(w, 16) for w in re.findall(r"0x([0-9a-f]{16})UL", text)]
        self.assertEqual(len(words), 30 * 132)
        for k in range(2, 32):
            with self.subTest(k=k):
                d = (1 << (2 * k)) - 1
                power = (1 << (8448 + 32 + k + 1)) // d
                n = total = 0
                while power:
                    term = power // (2 * n + 1)
                    total += term if n % 2 == 0 else -term
                    power = (power << (2 * k + 2)) // (d * d)
                    n += 1
                lo, hi = (total - 3 * n - 2) >> 32, (total + 3 * n + 2) >> 32
                self.assertEqual(lo, hi)
                row = words[(k - 2) * 132 : (k - 1) * 132]
                self.assertEqual(lo, sum(t << (64 * i) for i, t in enumerate(row)))

    def test_half_pi_floor(self) -> None:
        # pi/2 = 2 (atan(1/2) + atan(1/3)). Each term and the
        # alternating tail after the first zero cost < 1 unit.
        total = error = 0
        for d in (2, 3):
            n = 0
            while term := (1 << (8448 + 33)) // (d ** (2 * n + 1) * (2 * n + 1)):
                total += term if n % 2 == 0 else -term
                n += 1
            error += n + 1
        lo, hi = (total - error) >> 32, (total + error) >> 32
        self.assertEqual(lo, hi)
        self.assertEqual(generator.half_pi_floor(), lo)
        text = generator.OUTPUT.read_text(encoding="utf-8").split("binary_half_pi_words")[1]
        words = [int(w, 0) for w in re.findall(r"(0x[0-9a-f]{16}|1)UL", text)]
        self.assertEqual(len(words), 133)
        self.assertEqual(lo, sum(t << (64 * i) for i, t in enumerate(words)))


if __name__ == "__main__":
    unittest.main()
