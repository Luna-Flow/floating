from __future__ import annotations

import unittest
from fractions import Fraction

import generate_expm1_rows as gen


class Expm1RowsTest(unittest.TestCase):
    def test_hex_text_and_value(self) -> None:
        self.assertEqual(gen.hex_text(True, 0xAB, -3), "-0xabp-3")
        self.assertEqual(gen.value_of(True, 3, -1), Fraction(-3, 2))

    def test_expm1_of_one_to_a_hundred_digits(self) -> None:
        # e - 1 = 1.718281828459045235360287471352662497757247093699959574966967627724...
        value = gen.minus_one_exact("expm1", Fraction(1), 80)
        self.assertEqual(f"{float(value):.15f}", "1.718281828459045")
        self.assertLess(abs(value - Fraction("1.71828182845904523536028747135266249775724709369995957496696762772407663035354759")), Fraction(1, 10**70))

    def test_exp2m1_and_exp10m1_of_small_integers(self) -> None:
        self.assertLess(abs(gen.minus_one_exact("exp2m1", Fraction(3), 60) - 7), Fraction(1, 10**50))
        self.assertLess(abs(gen.minus_one_exact("exp10m1", Fraction(2), 60) - 99), Fraction(1, 10**50))

    def test_rounded_tie_and_overflow(self) -> None:
        # 2^53 + 1 is a tie of 53 bits
        self.assertEqual(gen.rounded(Fraction(2**53 + 1), 53, gen.IMPL_EMAX, "RNE")[0], "9007199254740992p0".replace("9007199254740992p0", "1p53"))
        self.assertEqual(gen.rounded(Fraction(2) ** 1100, 53, 1023, "RNE"), ("inf", "I-O"))

    def test_rows_are_well_formed(self) -> None:
        rows = gen.build()
        self.assertGreater(len(rows), 1000)
        for op, p, emax, mode, x, expected, flags in rows:
            self.assertIn(op, gen.OPS)
            self.assertIn(mode, gen.MODES)
            digits = x.lstrip("-")[2:].split("p")[0]
            self.assertLessEqual(int(digits, 16).bit_length(), p)
            self.assertIn(flags, ("I--", "I-O", "IU-", "---"))


if __name__ == "__main__":
    unittest.main()
