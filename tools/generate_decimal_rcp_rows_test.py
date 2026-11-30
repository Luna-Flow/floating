"""Tests of tools/generate_decimal_rcp_rows.py. Expected values are worked out by hand from the General
Decimal Arithmetic specification, IEEE 754-2019 (9.2.2 preferred exponents of rSqrt, compound and powr) and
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

import generate_decimal_rcp_rows as gen
import generate_mpfr_decimal_random as decm

D32 = gen.ctx(gen.DECIMAL32, "half_even")  # p = 7, emin = -95, emax = 96
ROW = ("rsqrt", D32, "4", "-", 0, "0.5", "-")
ROW_LINE = '  ("rsqrt", "half_even", 7, -95, 96, true, "b", "4", "-", 0, "0.5", "-"),'
ROW_TYPE = "(String, String, Int32, Int32, Int32, Bool, String, String, String, Int32, String, String)"


def one_row_rows() -> gen.Rows:
    rows = gen.Rows()
    rows.rows = [ROW]
    return rows


class IntegerHelpersTest(unittest.TestCase):
    def test_floor_div(self) -> None:
        self.assertEqual(gen.floor_div(7, 2), 3)
        self.assertEqual(gen.floor_div(-7, 2), -4)

    def test_nth_root(self) -> None:
        self.assertEqual(gen.nth_root(144, 2), 12)
        self.assertEqual(gen.nth_root(81, 4), 3)
        self.assertEqual(gen.nth_root(32, 5), 2)
        self.assertEqual(gen.nth_root(10**40, 2), 10**20)
        self.assertEqual(gen.nth_root(0, 2), 0)
        self.assertEqual(gen.nth_root(1, 3), 1)

    def test_nth_root_inexact(self) -> None:
        self.assertIsNone(gen.nth_root(80, 4))
        self.assertIsNone(gen.nth_root(2, 2))
        self.assertIsNone(gen.nth_root(10**40 + 1, 2))

    def test_terminating(self) -> None:
        self.assertTrue(gen.terminating(Fraction(1, 8)))
        self.assertTrue(gen.terminating(Fraction(3, 40)))
        self.assertTrue(gen.terminating(Fraction(7)))
        self.assertFalse(gen.terminating(Fraction(1, 3)))
        self.assertFalse(gen.terminating(Fraction(1, 7)))


class ExactValueTest(unittest.TestCase):
    def exact(self, op: str, x: str, y: str | None = None, n: int = 0) -> Fraction | None:
        return gen.exact_value(op, Decimal(x), None if y is None else Decimal(y), n)

    def test_rsqrt(self) -> None:
        self.assertEqual(self.exact("rsqrt", "4"), Fraction(1, 2))
        self.assertEqual(self.exact("rsqrt", "0.25"), Fraction(2))
        self.assertEqual(self.exact("rsqrt", "0.01"), Fraction(10))
        self.assertEqual(self.exact("rsqrt", "100"), Fraction(1, 10))
        self.assertEqual(self.exact("rsqrt", "1E+2"), Fraction(1, 10))

    def test_rsqrt_without_an_exact_result(self) -> None:
        self.assertIsNone(self.exact("rsqrt", "2"))
        self.assertIsNone(self.exact("rsqrt", "9"))  # 1/3 does not terminate
        self.assertIsNone(self.exact("rsqrt", "0.4"))  # 40 is not a square
        self.assertIsNone(self.exact("rsqrt", "-4"))
        self.assertIsNone(self.exact("rsqrt", "0"))

    def test_compound(self) -> None:
        self.assertEqual(self.exact("compound", "0.5", n=2), Fraction(9, 4))  # 1.5^2
        self.assertEqual(self.exact("compound", "1", n=-3), Fraction(1, 8))  # 2^-3
        self.assertEqual(self.exact("compound", "0.1", n=2), Fraction(121, 100))
        self.assertEqual(self.exact("compound", "0", n=7), Fraction(1))

    def test_compound_without_an_exact_result(self) -> None:
        self.assertIsNone(self.exact("compound", "2", n=-1))  # 1/3
        self.assertIsNone(self.exact("compound", "1", n=20001))  # beyond the cap
        self.assertIsNone(self.exact("compound", "1E+151", n=1))

    def test_powr(self) -> None:
        self.assertEqual(self.exact("powr", "4", "0.5"), Fraction(2))
        self.assertEqual(self.exact("powr", "4", "1.5"), Fraction(8))
        self.assertEqual(self.exact("powr", "32", "0.2"), Fraction(2))
        self.assertEqual(self.exact("powr", "0.25", "-0.5"), Fraction(2))  # (1/2)^-1
        self.assertEqual(self.exact("powr", "2", "10"), Fraction(1024))
        self.assertEqual(self.exact("powr", "10", "-3"), Fraction(1, 1000))
        self.assertEqual(self.exact("powr", "1", "1E+10"), Fraction(1))  # 1^y = 1

    def test_powr_without_an_exact_result(self) -> None:
        self.assertIsNone(self.exact("powr", "2", "0.5"))
        self.assertIsNone(self.exact("powr", "8", "1.5"))  # sqrt 8 is irrational
        self.assertIsNone(self.exact("powr", "3", "-1"))  # 1/3
        self.assertIsNone(self.exact("powr", "2", "1E+13"))


class PreferredExponentTest(unittest.TestCase):
    def preferred(self, op: str, x: str, y: str | None = None, n: int = 0) -> int:
        return gen.preferred_exponent(op, Decimal(x), None if y is None else Decimal(y), n)

    def test_rsqrt_is_minus_floor_of_half_the_quantum(self) -> None:
        self.assertEqual(self.preferred("rsqrt", "4"), 0)
        self.assertEqual(self.preferred("rsqrt", "4.00"), 1)  # Q = -2: -floor(-1)
        self.assertEqual(self.preferred("rsqrt", "4.0"), 1)  # Q = -1: -floor(-1/2) = 1
        self.assertEqual(self.preferred("rsqrt", "1E+3"), -1)  # Q = 3: -floor(3/2)

    def test_compound_is_floor_of_n_times_the_least_quantum(self) -> None:
        self.assertEqual(self.preferred("compound", "1.00", n=2), -4)
        self.assertEqual(self.preferred("compound", "1E+1", n=3), 0)  # min(0, Q) = 0

    def test_powr_is_floor_of_y_times_the_quantum(self) -> None:
        self.assertEqual(self.preferred("powr", "0.0400", "0.5"), -2)
        self.assertEqual(self.preferred("powr", "0.004", "0.5"), -2)  # floor(-1.5)
        self.assertEqual(self.preferred("powr", "1E+1", "1.5"), 1)  # floor(1.5)


class MemberTest(unittest.TestCase):
    def test_pads_down_to_the_preferred_exponent(self) -> None:
        self.assertEqual(str(gen.member(Fraction(2), -2)), "2.00")
        self.assertEqual(str(gen.member(Fraction(1, 10), -3)), "0.100")

    def test_never_goes_above_the_exact_exponent(self) -> None:
        self.assertEqual(str(gen.member(Fraction(1, 2), 0)), "0.5")
        self.assertEqual(str(gen.member(Fraction(25), 2)), "25")

    def test_strips_zeros_up_to_the_preferred_exponent(self) -> None:
        self.assertEqual(str(gen.member(Fraction(100), 0)), "100")
        self.assertEqual(str(gen.member(Fraction(100), 5)), "1E+2")
        self.assertEqual(str(gen.member(Fraction(-100), 1)), "-1.0E+2")


class RowsAddTest(unittest.TestCase):
    def test_rsqrt_exact(self) -> None:
        rows = gen.Rows()
        rows.add("rsqrt", D32, "4")  # 1/sqrt 4 = 0.5
        self.assertEqual(rows.rows, [("rsqrt", D32, "4", "-", 0, "0.5", "-")])

    def test_compound_pads_to_the_preferred_exponent(self) -> None:
        rows = gen.Rows()
        rows.add("compound", D32, "1.00", None, 2)  # (1 + 1.00)^2 = 4 at exponent 2 * -2
        self.assertEqual(rows.rows, [("compound", D32, "1.00", "-", 2, "4.0000", "-")])

    def test_powr_pads_to_the_preferred_exponent(self) -> None:
        rows = gen.Rows()
        rows.add("powr", D32, "0.0400", "0.5")  # 0.2 at exponent floor(0.5 * -4) = -2
        self.assertEqual(rows.rows, [("powr", D32, "0.0400", "0.5", 0, "0.20", "-")])

    def test_a_result_longer_than_the_precision_is_rounded_once(self) -> None:
        narrow = gen.ctx((3, -999998, 999999, 1), "half_even")
        rows = gen.Rows()
        rows.add("compound", narrow, "0.1", None, 4)  # 1.1^4 = 1.4641 -> 1.46, inexact
        self.assertEqual(rows.rows, [("compound", narrow, "0.1", "-", 4, "1.46", "x")])

    def test_an_irrational_row_waits_and_a_duplicate_is_dropped(self) -> None:
        rows = gen.Rows()
        rows.add("rsqrt", D32, "2")
        rows.add("rsqrt", D32, Decimal(2))
        self.assertEqual(rows.rows, [])
        self.assertEqual(rows.pending, [("rsqrt", D32, Decimal(2), None, 0)])

    def test_compound_needs_x_above_minus_one(self) -> None:
        with self.assertRaises(ValueError):
            gen.Rows().add("compound", D32, "-1", None, 2)


class KeepTest(unittest.TestCase):
    def test_a_certified_row(self) -> None:
        candidate = decm.Candidate(0, "powr", D32, (Decimal(4), Decimal("0.5")), 0)
        rows = gen.Rows()
        rows.keep(candidate, "fallback powr half_even 7 96 4 0.5 0 2 -")
        self.assertEqual(rows.rows, [("powr", D32, "4", "0.5", 0, "2", "-")])
        self.assertEqual(rows.dropped, 0)

    def test_an_uncertified_candidate_is_counted(self) -> None:
        candidate = decm.Candidate(0, "rsqrt", D32, (Decimal(2),), 0)
        rows = gen.Rows()
        rows.keep(candidate, None)
        self.assertEqual((rows.rows, rows.dropped), ([], 1))


class RenderTest(unittest.TestCase):
    def test_one_row(self) -> None:
        self.assertEqual(
            gen.render(one_row_rows()).split("\n"),
            [
                "///|",
                "// Generated by tools/generate_decimal_rcp_rows.py from exact rational arithmetic",
                "// and certified MPFR 4.2.2 enclosures rounded by libmpdec; do not edit.",
                "// Columns: op, rounding, precision, e_min, e_max, clamp, tininess, x, y, n,",
                "// expected (compared with total_order_compare), flags.",
                "",
                "///|",
                "fn rcp_rows_0() -> Array[",
                f"  {ROW_TYPE},",
                "] {",
                "  [",
                ROW_LINE,
                "  ]",
                "}",
                "",
                "///|",
                f"fn rcp_rows() -> Array[{ROW_TYPE}] {{",
                "  let rows = []",
                "  rows.append(rcp_rows_0())",
                "  rows",
                "}",
                "",
            ],
        )


class CheckPathTest(unittest.TestCase):
    """The unified `--check` and write paths, in process, on a temporary file."""

    PROGRESS = "1 rows, 0 candidates not certified\n"  # outputs() reports this on stderr

    def setUp(self) -> None:
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.target = Path(directory.name) / "elementary_rcp_rows_wbtest.mbt"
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

    def test_write_then_check(self) -> None:
        code, out, err = self.run_main()
        self.assertEqual((code, err), (0, self.PROGRESS))
        self.assertIn(ROW_LINE, self.target.read_text(encoding="utf-8"))
        self.assertEqual(out, f"generate_decimal_rcp_rows.py: wrote 1 file, {self.target.stat().st_size} bytes\n")
        self.assertEqual(
            self.run_main("--check"), (0, "generate_decimal_rcp_rows.py: 1 file matches\n", self.PROGRESS)
        )

    def test_a_rewrapped_file_passes_and_a_changed_digit_fails(self) -> None:
        self.run_main()
        text = self.target.read_text(encoding="utf-8")
        self.target.write_text(text.replace(ROW_LINE, ROW_LINE.replace(", ", ",\n    ")), encoding="utf-8")
        self.assertEqual(self.run_main("--check")[0], 0)
        self.target.write_text(text.replace('"0.5"', '"0.6"'), encoding="utf-8")
        code, out, err = self.run_main("--check")
        self.assertEqual((code, out), (1, ""))
        self.assertEqual(
            err,
            self.PROGRESS
            + f"generate_decimal_rcp_rows.py: stale: {self.target}; run python3 tools/generate_decimal_rcp_rows.py\n",
        )


if __name__ == "__main__":
    unittest.main()
