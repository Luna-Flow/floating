"""Tests of tools/generate_decimal_atan2pi_scaled_rows.py. Expected values are worked out by hand from
IEEE 754-2019 9.2 (atan2Pi), the known digits of pi, the exact angles (45, 60, 135 degrees) and the
condition `3 t >= 8 max(digits, p) + 400` of the module docstring, not computed by the generator. The heavy
`all_rows` is not run; its cheap parts are."""

from __future__ import annotations

import contextlib
import decimal
import io
import tempfile
import unittest
import unittest.mock
from decimal import Decimal
from pathlib import Path

import generate_decimal_atan2pi_scaled_rows as gen

ROW = ("atan2pi", "half_even", 7, -95, 96, True, "1", "1", "0.25", "x")
ROW_LINE = '    ("atan2pi", "half_even", 7, -95, 96, true, "1", "1", "0.25", "x"),'
ROW_TYPE = "(String, String, Int32, Int32, Int32, Bool, String, String, String, String)"
SPEC7 = (7, -95, 96, True)
SMALL = (3, -10, 10, True)  # largest finite 9.99E+10, etiny = -12
# pi, 200 digits of the decimal expansion (the next digits are 4428810975...)
PI200 = Decimal(
    "3.14159265358979323846264338327950288419716939937510"
    "58209749445923078164062862089986280348253421170679"
    "82148086513282306647093844609550582231725359408128"
    "48111745028410270193852110555964462294895493038196"
)
TOL200 = Decimal("1E-199")


class WorkingContextTestCase(unittest.TestCase):
    def setUp(self) -> None:
        saved = decimal.getcontext()
        self.addCleanup(decimal.setcontext, saved)
        decimal.setcontext(gen.W)


class ArctangentTest(WorkingContextTestCase):
    def test_pi_digits(self) -> None:
        self.assertTrue(0 < gen.PI - PI200 < Decimal("1E-200"))

    def test_atan_small(self) -> None:
        self.assertEqual(gen.atan_small(Decimal(0)), 0)
        # atan 0.1 = 0.1 - 0.1^3/3 + 0.1^5/5 - ... = 0.09966865249116202...
        self.assertLess(abs(gen.atan_small(Decimal("0.1")) - Decimal("0.09966865249116202")), Decimal("1E-16"))
        self.assertEqual(gen.atan_small(Decimal("-0.1")), -gen.atan_small(Decimal("0.1")))

    def test_atan_pos_exact_angles(self) -> None:
        self.assertEqual(gen.atan_pos(Decimal(0)), 0)
        self.assertLess(abs(gen.atan_pos(Decimal(1)) - PI200 / 4), TOL200)  # 45 degrees
        self.assertLess(abs(gen.atan_pos(Decimal(3).sqrt()) - PI200 / 3), TOL200)  # tan 60 degrees = sqrt 3
        self.assertLess(abs(gen.atan_pos(1 / Decimal(3).sqrt()) - PI200 / 6), TOL200)  # tan 30 degrees

    def test_atan_ratio_tiny_is_just_below_r(self) -> None:
        # r (1 - 1E-440) with r = 1E-200: 0.(200 zeros)(440 nines)
        self.assertEqual(gen.atan_ratio(Decimal("1E-200")), Decimal("0." + "0" * 200 + "9" * 440))
        self.assertLess(abs(gen.atan_ratio(Decimal(1)) - PI200 / 4), TOL200)


class TrueValueTest(WorkingContextTestCase):
    def test_true_atan2_quadrants(self) -> None:
        one = Decimal(1)
        self.assertLess(abs(gen.true_atan2(one, one) - PI200 / 4), TOL200)
        self.assertLess(abs(gen.true_atan2(one, -one) - 3 * PI200 / 4), TOL200)
        self.assertLess(abs(gen.true_atan2(-one, one) + PI200 / 4), TOL200)
        self.assertLess(abs(gen.true_atan2(-one, -one) + 3 * PI200 / 4), TOL200)

    def test_atan2pi_of_the_diagonals(self) -> None:
        tol = Decimal("1E-430")
        one = Decimal(1)
        self.assertLess(abs(gen.true_value(one, one) - Decimal("0.25")), tol)
        self.assertLess(abs(gen.true_value(one, -one) - Decimal("0.75")), tol)
        self.assertLess(abs(gen.true_value(-one, one) + Decimal("0.25")), tol)
        self.assertLess(abs(gen.true_value(-one, -one) + Decimal("0.75")), tol)
        self.assertLess(abs(gen.true_value(Decimal(3).sqrt(), one) - Decimal(1) / 3), tol)  # 60 degrees

    def test_regression_378_behind_the_origin(self) -> None:
        # atan2pi(1E-1999996, -1) is just below 1: the value used is 1 - 10^-430
        self.assertEqual(gen.true_value(Decimal("1E-1999996"), Decimal(-1)), Decimal("0." + "9" * 430))
        self.assertEqual(gen.true_value(Decimal("-1E-1999996"), Decimal(-1)), -Decimal("0." + "9" * 430))

    def test_regression_378_in_front_of_the_origin(self) -> None:
        # atan2pi(1E-1999996, 1) = 1E-1999996 / pi to far more digits than the table keeps
        value = gen.true_value(Decimal("1E-1999996"), Decimal(1))
        self.assertLess(abs(value * PI200 / Decimal("1E-1999996") - 1), Decimal("1E-190"))


class RoundedTest(unittest.TestCase):
    def test_ties_and_directions(self) -> None:
        one_digit = (1, -10, 10, True)
        self.assertEqual(gen.rounded(Decimal("0.25"), one_digit, "half_even"), ("0.2", "x"))
        self.assertEqual(gen.rounded(Decimal("0.25"), one_digit, "half_up"), ("0.3", "x"))
        self.assertEqual(gen.rounded(Decimal("0.25"), one_digit, "ceiling"), ("0.3", "x"))
        self.assertEqual(gen.rounded(Decimal("-0.25"), one_digit, "ceiling"), ("-0.2", "x"))
        self.assertEqual(gen.rounded(Decimal("-0.25"), one_digit, "floor"), ("-0.3", "x"))
        self.assertEqual(gen.rounded(Decimal("0.29"), one_digit, "down"), ("0.2", "x"))

    def test_overflow_and_underflow(self) -> None:
        self.assertEqual(gen.rounded(Decimal("1E11"), SMALL, "half_even"), ("Infinity", "xo"))
        self.assertEqual(gen.rounded(Decimal("1E11"), SMALL, "down"), ("9.99E+10", "xo"))
        self.assertEqual(gen.rounded(Decimal("1E-14"), SMALL, "half_even"), ("0E-12", "xu"))

    def test_exact(self) -> None:
        self.assertEqual(gen.rounded(Decimal("0.5"), SMALL, "half_even"), ("0.5", "-"))

    def test_letters(self) -> None:
        self.assertEqual(gen.letters({}), "-")
        self.assertEqual(gen.letters({decimal.Underflow: True, decimal.Inexact: True}), "xu")
        self.assertEqual(gen.letters({decimal.Overflow: True, decimal.Inexact: True}), "xo")

    def test_quote(self) -> None:
        self.assertEqual(gen.quote('a"b\\c'), '"a\\"b\\\\c"')


class ThresholdTest(unittest.TestCase):
    """t = -(2 D + 2) with 3 t >= 8 p + 400: the largest D with 2 D + 2 <= -ceil((8 p + 400) / 3)."""

    def test_by_precision(self) -> None:
        # p = 7: 3 t >= 456, t >= 152, 2 D <= -154, D <= -77
        self.assertEqual(gen.threshold(7), -77)
        # p = 16: 3 t >= 528, t >= 176, D <= -89
        self.assertEqual(gen.threshold(16), -89)
        # p = 34: 3 t >= 672, t >= 224, D <= -113
        self.assertEqual(gen.threshold(34), -113)
        # p = 51: 3 t >= 808, t >= 270 (269.33 rounded up), D <= -136
        self.assertEqual(gen.threshold(51), -136)

    def test_the_condition_holds_at_the_threshold_and_fails_above(self) -> None:
        for p in (7, 16, 34, 51):
            d = gen.threshold(p)
            self.assertGreaterEqual(3 * -(2 * d + 2), 8 * p + 400)
            self.assertLess(3 * -(2 * (d + 1) + 2), 8 * p + 400)


class OperandsTest(unittest.TestCase):
    def test_atan2pi_operands(self) -> None:
        rows = gen.operands(SPEC7)
        # 15 exponents * 3 mantissa pairs * 4 sign pairs + 4 sign pairs * 3 extreme cases
        self.assertEqual(len(rows), 15 * 12 + 12)
        # the first exponent is dmax - 40 = -117; the signs run y outer, x inner
        self.assertEqual(rows[:5], [("3E-117", "1"), ("3E-117", "-1"), ("-3E-117", "1"), ("-3E-117", "-1"), ("7.5E-117", "2")])
        # the fourth exponent is dmax itself
        self.assertEqual(rows[36], ("3E-77", "1"))
        self.assertEqual(
            rows[180:186],
            [("1E-1999996", "1"), ("3E-1999996", "2E-1999996"), ("5E-5000", "4E-5000"),
             ("1E-1999996", "-1"), ("3E-1999996", "-2E-1999996"), ("5E-5000", "-4E-5000")],
        )

    def test_abs_exp(self) -> None:
        self.assertEqual(gen.abs_exp("3E-117"), 117)
        self.assertEqual(gen.abs_exp("-2E5"), 5)
        self.assertEqual(gen.abs_exp("7.5"), 0)
        self.assertEqual(gen.abs_exp("1"), 0)

    def test_atan2_operands(self) -> None:
        rows = gen.atan2_operands(SPEC7)
        # d runs from (-15 // 2) - 4 = -12 to 2: 15 values, 8 rows each, then 2 extreme exponents * 2 signs
        self.assertEqual(len(rows), 15 * 8 + 4)
        self.assertEqual(rows[0], ("3E-12", "1"))
        self.assertEqual(rows[-4:], [("3E-30", "1"), ("3E-30", "-1"), ("3E-300", "1"), ("3E-300", "-1")])
        self.assertEqual(len(gen.atan2_operands((51, -10, 11, True))), 37 * 8 + 4)


class RenderTest(unittest.TestCase):
    def test_one_row(self) -> None:
        self.assertEqual(
            gen.render([ROW]).split("\n"),
            [
                "///|",
                "// Generated by tools/generate_decimal_atan2pi_scaled_rows.py from Python decimal",
                "// (libmpdec) at 450 digits, a cross-check only; do not edit.",
                "// Columns: op, rounding, precision, e_min, e_max, clamp, y, x, expected",
                "// (compared with total_order_compare), flags.",
                "",
                "///|",
                f"fn atan2pi_scaled_rows_0() -> Array[{ROW_TYPE}] {{",
                "  [",
                ROW_LINE,
                "  ]",
                "}",
                "",
                "///|",
                f"fn atan2pi_scaled_rows() -> Array[{ROW_TYPE}] {{",
                f"  let rows : Array[{ROW_TYPE}] = []",
                "  for row in atan2pi_scaled_rows_0() { rows.push(row) }",
                "  rows",
                "}",
                "",
            ],
        )

    def test_401_rows_make_two_chunks(self) -> None:
        text = gen.render([ROW] * 401)
        self.assertEqual(text.count(ROW_LINE), 401)
        self.assertIn("fn atan2pi_scaled_rows_1()", text)
        self.assertNotIn("fn atan2pi_scaled_rows_2()", text)


class CheckPathTest(unittest.TestCase):
    """The unified `--check` and write paths, in process, on a temporary file."""

    def setUp(self) -> None:
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.target = Path(directory.name) / "atan2pi_scaled_rows_wbtest.mbt"
        for patch in (
            unittest.mock.patch.object(gen, "OUTPUT", self.target),
            unittest.mock.patch.object(gen, "all_rows", lambda: [ROW]),
        ):
            patch.start()
            self.addCleanup(patch.stop)

    def run_main(self, *argv: str) -> tuple[int, str, str]:
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = gen.main(list(argv))
        return code, out.getvalue(), err.getvalue()

    def test_write_then_check(self) -> None:
        code, out, _ = self.run_main()
        self.assertEqual(code, 0)
        self.assertIn(ROW_LINE, self.target.read_text(encoding="utf-8"))
        self.assertEqual(out, f"generate_decimal_atan2pi_scaled_rows.py: wrote 1 file, {self.target.stat().st_size} bytes\n")
        self.assertEqual(self.run_main("--check"), (0, "generate_decimal_atan2pi_scaled_rows.py: 1 file matches\n", ""))

    def test_a_rewrapped_file_passes_and_a_changed_digit_fails(self) -> None:
        self.run_main()
        text = self.target.read_text(encoding="utf-8")
        self.target.write_text(text.replace(ROW_LINE, ROW_LINE.replace(", ", ",\n      ")), encoding="utf-8")
        self.assertEqual(self.run_main("--check")[0], 0)
        self.target.write_text(text.replace('"0.25"', '"0.26"'), encoding="utf-8")
        code, out, err = self.run_main("--check")
        self.assertEqual((code, out), (1, ""))
        self.assertEqual(
            err,
            f"generate_decimal_atan2pi_scaled_rows.py: stale: {self.target}; run python3 tools/generate_decimal_atan2pi_scaled_rows.py\n",
        )


if __name__ == "__main__":
    unittest.main()
