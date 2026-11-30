"""Tests of tools/generate_decimal_pm1_rows.py. Expected values are worked out by hand from the General
Decimal Arithmetic specification, IEEE 754-2019 (9.2.2 preferred exponent, 7.4 overflow, 7.5 underflow) and
plain arithmetic, not computed by the generator. The MPFR-backed `certify_pending` and the full `build` are
too heavy for a unit test and are not run here."""

from __future__ import annotations

import contextlib
import io
import tempfile
import unittest
import unittest.mock
from decimal import Decimal
from fractions import Fraction
from pathlib import Path

import generate_decimal_pm1_rows as gen
import generate_mpfr_decimal_random as decm

D32 = gen.ctx(gen.DECIMAL32, "half_even")  # p = 7, emin = -95, emax = 96
ROW = ("exp2m1", D32, "3", "7", "-")
ROW_LINE = '  ("exp2m1", "half_even", 7, -95, 96, true, "b", "3", "7", "-"),'
ROW_TYPE = "(String, String, Int32, Int32, Int32, Bool, String, String, String, String)"


def one_row_rows() -> gen.Rows:
    rows = gen.Rows()
    rows.rows = [ROW]
    return rows


class IntegerMemberTest(unittest.TestCase):
    def test_trailing_zeros_move_into_the_exponent(self) -> None:
        self.assertEqual(gen.integer_member(1200, 2), Decimal((0, (1, 2), 2)))  # 12E+2
        self.assertEqual(gen.integer_member(-50, 1), Decimal((1, (5,), 1)))  # -5E+1

    def test_too_many_digits(self) -> None:
        self.assertIsNone(gen.integer_member(1234, 3))
        self.assertEqual(gen.integer_member(1234, 4), Decimal((0, (1, 2, 3, 4), 0)))


class ExactValueTest(unittest.TestCase):
    def test_exp_of_an_integer(self) -> None:
        self.assertEqual(gen.exact_value("exp2m1", Decimal(3)), Fraction(7))  # 2^3 - 1
        self.assertEqual(gen.exact_value("exp10m1", Decimal(-2)), Fraction(-99, 100))  # 10^-2 - 1
        self.assertEqual(gen.exact_value("exp2m1", Decimal(0)), Fraction(0))

    def test_exp_irrational_or_out_of_reach(self) -> None:
        self.assertIsNone(gen.exact_value("exp2m1", Decimal("0.5")))  # 2^0.5 - 1
        self.assertIsNone(gen.exact_value("exp10m1", Decimal("2.5")))
        self.assertIsNone(gen.exact_value("exp2m1", Decimal(300000)))  # beyond the 200000 cap

    def test_log_of_a_power_of_the_base(self) -> None:
        self.assertEqual(gen.exact_value("log2p1", Decimal(7)), Fraction(3))  # log2 8
        self.assertEqual(gen.exact_value("log2p1", Decimal(1)), Fraction(1))  # log2 2
        self.assertEqual(gen.exact_value("log10p1", Decimal(99)), Fraction(2))  # log10 100
        self.assertEqual(gen.exact_value("log10p1", Decimal("-0.9")), Fraction(-1))  # log10 0.1
        self.assertEqual(gen.exact_value("log2p1", Decimal("-0.5")), Fraction(-1))  # log2 0.5

    def test_log_not_a_power_or_out_of_domain(self) -> None:
        self.assertIsNone(gen.exact_value("log2p1", Decimal(2)))  # log2 3
        self.assertIsNone(gen.exact_value("log10p1", Decimal(8)))  # log10 9
        self.assertIsNone(gen.exact_value("log2p1", Decimal(-2)))  # 1 + x < 0
        self.assertIsNone(gen.exact_value("log2p1", Decimal("0.25")))  # |x| < 1/2 is rejected early


class FractionDecimalTest(unittest.TestCase):
    def test_integers_keep_exponent_zero(self) -> None:
        self.assertEqual(gen.fraction_decimal(Fraction(7)).as_tuple(), (0, (7,), 0))
        self.assertEqual(gen.fraction_decimal(Fraction(1000)).as_tuple(), (0, (1, 0, 0, 0), 0))

    def test_fractions_use_the_fewest_fraction_digits(self) -> None:
        self.assertEqual(gen.fraction_decimal(Fraction(1, 4)).as_tuple(), (0, (2, 5), -2))
        self.assertEqual(gen.fraction_decimal(Fraction(1, 8)).as_tuple(), (0, (1, 2, 5), -3))
        self.assertEqual(gen.fraction_decimal(Fraction(-99, 100)).as_tuple(), (1, (9, 9), -2))
        self.assertEqual(gen.fraction_decimal(Fraction(-1, 2)).as_tuple(), (1, (5,), -1))


class LettersTest(unittest.TestCase):
    def test_letters(self) -> None:
        self.assertEqual(gen.letters(set(), False, False, False), "-")
        self.assertEqual(gen.letters(set(), True, False, False), "x")
        self.assertEqual(gen.letters({"Overflow"}, True, False, True), "xo")
        self.assertEqual(gen.letters(set(), True, True, False), "xu")

    def test_underflow_needs_a_finite_inexact_tiny_result(self) -> None:
        self.assertEqual(gen.letters(set(), False, True, False), "-")  # tiny but exact
        self.assertEqual(gen.letters({"Overflow"}, True, True, True), "xo")  # infinite


class RoundExactTest(unittest.TestCase):
    """decimal32: p = 7, emin = -95, emax = 96; the least subnormal exponent is -101."""

    def test_exact(self) -> None:
        self.assertEqual(gen.round_exact(Decimal(7), D32), ("7", "-"))

    def test_inexact_rounds_to_seven_digits(self) -> None:
        # 12345678 -> 1234568 * 10 (the digit 8 rounds the 7 up)
        self.assertEqual(gen.round_exact(Decimal(12345678), D32), ("1.234568E+7", "x"))

    def test_overflow(self) -> None:
        self.assertEqual(gen.round_exact(Decimal("1E+97"), D32), ("Infinity", "xo"))
        toward_zero = gen.ctx(gen.DECIMAL32, "down")
        self.assertEqual(gen.round_exact(Decimal("1E+97"), toward_zero), ("9.999999E+96", "xo"))

    def test_subnormal_exact_is_not_underflow(self) -> None:
        self.assertEqual(gen.round_exact(Decimal("1E-101"), D32), ("1E-101", "-"))

    def test_subnormal_inexact_is_underflow(self) -> None:
        # 1.5E-101 is a tie between 1E-101 and 2E-101: to even is 2E-101
        self.assertEqual(gen.round_exact(Decimal("1.5E-101"), D32), ("2E-101", "xu"))

    def test_zero_is_never_tiny(self) -> None:
        self.assertEqual(gen.round_exact(Decimal(0), D32), ("0", "-"))


class RowsAddTest(unittest.TestCase):
    def test_an_exact_row(self) -> None:
        rows = gen.Rows()
        rows.add("exp2m1", D32, "3")
        self.assertEqual(rows.rows, [("exp2m1", D32, "3", "7", "-")])
        self.assertEqual(rows.pending, [])

    def test_exact_values_are_written_at_the_preferred_exponent_zero(self) -> None:
        rows = gen.Rows()
        rows.add("log10p1", D32, "99")  # log10(100) = 2
        rows.add("exp10m1", D32, "-2")  # 10^-2 - 1 = -0.99
        rows.add("log2p1", D32, "-0.5")  # log2(0.5) = -1
        self.assertEqual([row[2:] for row in rows.rows], [("99", "2", "-"), ("-2", "-0.99", "-"), ("-0.5", "-1", "-")])

    def test_a_duplicate_is_dropped(self) -> None:
        rows = gen.Rows()
        rows.add("exp2m1", D32, "3")
        rows.add("exp2m1", D32, Decimal(3))
        self.assertEqual(len(rows.rows), 1)

    def test_an_irrational_row_waits_for_certification(self) -> None:
        rows = gen.Rows()
        rows.add("exp2m1", D32, "0.5")
        self.assertEqual(rows.rows, [])
        self.assertEqual(rows.pending, [("exp2m1", D32, Decimal("0.5"))])

    def test_rejected_operands(self) -> None:
        rows = gen.Rows()
        with self.assertRaises(ValueError):
            rows.add("exp2m1", D32, "0")
        with self.assertRaises(ValueError):
            rows.add("exp2m1", D32, "Infinity")
        with self.assertRaises(ValueError):
            rows.add("exp2m1", D32, "1.2345678")  # eight digits, not a decimal32 member
        with self.assertRaises(ValueError):
            rows.add("log2p1", D32, "-1")
        outside = gen.Rows()
        outside.add("exp2m1", D32, "1.2345678", member=False)  # exact operands outside the format are allowed
        self.assertEqual(len(outside.pending), 1)


class LibmpdecCertifyTest(unittest.TestCase):
    def test_only_exp_rows_have_a_fallback(self) -> None:
        candidate = decm.Candidate(0, "log2p1", D32, (Decimal("0.5"),), 0)
        self.assertIsNone(gen.libmpdec_certify(candidate))


class RenderTest(unittest.TestCase):
    def test_one_row(self) -> None:
        self.assertEqual(
            gen.render(one_row_rows()).split("\n"),
            [
                "///|",
                "// Generated by tools/generate_decimal_pm1_rows.py from exact rational arithmetic",
                "// and certified MPFR 4.2.2 enclosures rounded by libmpdec; do not edit.",
                "// Columns: op, rounding, precision, e_min, e_max, clamp, tininess, x,",
                "// expected (compared with total_order_compare), flags.",
                "",
                "///|",
                "fn pm1_rows_0() -> Array[",
                f"  {ROW_TYPE},",
                "] {",
                "  [",
                ROW_LINE,
                "  ]",
                "}",
                "",
                "///|",
                f"fn pm1_rows() -> Array[{ROW_TYPE}] {{",
                "  let rows = []",
                "  rows.append(pm1_rows_0())",
                "  rows",
                "}",
                "",
            ],
        )

    def test_rows_are_chunked_by_five_hundred(self) -> None:
        rows = gen.Rows()
        rows.rows = [ROW] * 501
        text = gen.render(rows)
        self.assertIn("fn pm1_rows_1()", text)
        self.assertNotIn("fn pm1_rows_2()", text)
        self.assertEqual(text.count(ROW_LINE), 501)


class CheckPathTest(unittest.TestCase):
    """The unified `--check` and write paths, in process, on a temporary file."""

    def setUp(self) -> None:
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.target = Path(directory.name) / "elementary_pm1_rows_wbtest.mbt"
        for patch in (
            unittest.mock.patch.object(gen, "OUTPUT", self.target),
            unittest.mock.patch.object(gen, "build", one_row_rows),
        ):
            patch.start()
            self.addCleanup(patch.stop)

    def run_main(self, *argv: str) -> tuple[int, str, str]:
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = gen.main(list(argv))
        return code, out.getvalue(), err.getvalue()

    # outputs() reports "<rows> rows, <n> candidates not certified" on stderr before anything else.
    PROGRESS = "1 rows, 0 candidates not certified\n"

    def test_write_then_check(self) -> None:
        code, out, err = self.run_main()
        self.assertEqual((code, err), (0, self.PROGRESS))
        self.assertIn(ROW_LINE, self.target.read_text(encoding="utf-8"))
        self.assertEqual(out, f"generate_decimal_pm1_rows.py: wrote 1 file, {self.target.stat().st_size} bytes\n")
        self.assertEqual(
            self.run_main("--check"), (0, "generate_decimal_pm1_rows.py: 1 file matches\n", self.PROGRESS)
        )

    def test_a_rewrapped_file_passes_and_a_changed_digit_fails(self) -> None:
        self.run_main()
        text = self.target.read_text(encoding="utf-8")
        self.target.write_text(text.replace(ROW_LINE, ROW_LINE.replace(", ", ",\n    ")), encoding="utf-8")
        self.assertEqual(self.run_main("--check")[0], 0)
        self.target.write_text(text.replace('"7", "-")', '"8", "-")'), encoding="utf-8")
        code, out, err = self.run_main("--check")
        self.assertEqual((code, out), (1, ""))
        self.assertEqual(
            err,
            self.PROGRESS
            + f"generate_decimal_pm1_rows.py: stale: {self.target}; run python3 tools/generate_decimal_pm1_rows.py\n",
        )

    def test_a_missing_file_is_stale(self) -> None:
        code, out, err = self.run_main("--check")
        self.assertEqual((code, out), (1, ""))
        self.assertIn(f"stale: {self.target};", err)


if __name__ == "__main__":
    unittest.main()
