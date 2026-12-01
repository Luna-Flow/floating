"""Tests of tools/generate_decimal_exp_range_rows.py. Expected values are worked out by hand from the
General Decimal Arithmetic specification, IEEE 754-2019 7.4 and 7.5, and plain arithmetic, not computed by
the generator. The heavy `all_rows` is not run; its cheap parts are."""

from __future__ import annotations

import contextlib
import decimal
import io
import math
import tempfile
import unittest
import unittest.mock
from decimal import Decimal
from pathlib import Path

import generate_decimal_exp_range_rows as gen

ROW = ("exp10", "down", 3, -10, 10, True, "11", "", "9.99E+10", "xo")
ROW_LINE = '    ("exp10", "down", 3, -10, 10, true, "11", "", "9.99E+10", "xo"),'
ROW_TYPE = "(String, String, Int32, Int32, Int32, Bool, String, String, String, String)"
NARROW = gen.CONTEXTS[0]  # the context of issue 363: p = 51, emin = -10, emax = 11, so etiny = -60
SMALL = ("small", 3, -10, 10, True)  # largest finite 9.99E+10, etiny = -12


class WorkingContextTest(unittest.TestCase):
    def setUp(self) -> None:
        # `range_boundary_rows` sets the precision of whatever context is current when it is imported, which can
        # be the working context of this generator if another test module imports it later: use a fresh one.
        saved = decimal.getcontext()
        self.addCleanup(decimal.setcontext, saved)
        fresh = gen.work()
        patch = unittest.mock.patch.object(gen, "W", fresh)
        patch.start()
        self.addCleanup(patch.stop)
        decimal.setcontext(fresh)

    def test_context_names_and_clamp(self) -> None:
        self.assertEqual([c[0] for c in gen.CONTEXTS], ["narrow", "decimal32", "decimal64", "decimal128", "wide", "wide1e6", "wide1e8", "widemax"])
        # the wide contexts of #967: IEEE formats (e_min = 1 - e_max) with e_max 10^6, 10^8 and 999,999,999
        self.assertEqual({c[0]: c[3] for c in gen.CONTEXTS if c[0] in gen.WIDE_967}, {"wide1e6": 1000000, "wide1e8": 100000000, "widemax": 999999999})
        self.assertTrue(all(c[4] for c in gen.CONTEXTS))
        self.assertEqual(gen.PREC, 400)

    def test_true_value_of_exact_powers_is_exact(self) -> None:
        # (1E+999999)^3 = 1E+2999997 exactly (no inexact flag in the table), and 10^n - 1 for n beyond the
        # 400 digits of the working context is the 450-nines representative, which rounds like 10^n - 1.
        self.assertEqual(gen.true_value("pown", Decimal("1E+999999"), None, 3), Decimal("1E+2999997"))
        self.assertEqual(gen.true_value("exp10m1", Decimal(3), None, None), Decimal(999))
        self.assertEqual(gen.true_value("exp10m1", Decimal(1000), None, None), Decimal("9" * 450 + "E+550"))

    def test_random_rows_are_seeded(self) -> None:
        spec = next(c for c in gen.CONTEXTS if c[0] == "widemax")
        first = gen.random_rows(spec, "half_even")
        self.assertEqual(first, gen.random_rows(spec, "half_even"))
        self.assertNotEqual(first, gen.random_rows(spec, "ceiling"))
        self.assertEqual({row[0] for row in first}, set(gen.RANDOM_UNARY) | {"pow"})
        self.assertLessEqual(len(first), 9 * gen.RANDOM_PER_OP)

    def test_letters(self) -> None:
        self.assertEqual(gen.letters({}), "-")
        self.assertEqual(gen.letters({decimal.Inexact: True}), "x")
        self.assertEqual(gen.letters({decimal.Underflow: True}), "u")
        self.assertEqual(gen.letters({decimal.Overflow: True, decimal.Inexact: True}), "xo")
        self.assertEqual(gen.letters({decimal.Underflow: True, decimal.Overflow: True, decimal.Inexact: True}), "xou")
        self.assertEqual(gen.letters({decimal.Inexact: False}), "-")

    def test_fmt(self) -> None:
        self.assertEqual(gen.fmt(Decimal("1.5")), "1.5")
        self.assertEqual(gen.fmt(Decimal("1E+11")), "100000000000")
        self.assertEqual(gen.fmt(Decimal("1E+12")), "1E+12")
        self.assertEqual(gen.fmt(Decimal("1E-11")), "0.00000000001")
        self.assertEqual(gen.fmt(Decimal("1E-12")), "1E-12")

    def test_trim(self) -> None:
        self.assertEqual(gen.trim(Decimal(123456), 2), Decimal(120000))
        self.assertEqual(gen.trim(Decimal(125), 2), Decimal(120))  # tie to even
        self.assertEqual(gen.trim(Decimal(135), 2), Decimal(140))
        self.assertEqual(gen.trim(Decimal("3.14159"), 3), Decimal("3.14"))
        self.assertEqual(gen.trim(Decimal(0), 3), Decimal(0))

    def test_quote(self) -> None:
        self.assertEqual(gen.quote("abc"), '"abc"')
        self.assertEqual(gen.quote('a"b\\c'), '"a\\"b\\\\c"')


class RoundedTest(unittest.TestCase):
    """Precision 3, emin = -10, emax = 10, clamp: etiny = -12, largest finite 9.99E+10."""

    def test_ties_by_direction(self) -> None:
        one_digit = ("t", 1, -10, 10, True)
        self.assertEqual(gen.rounded(Decimal("1.5"), one_digit, "half_even"), ("2", "x"))
        self.assertEqual(gen.rounded(Decimal("2.5"), one_digit, "half_even"), ("2", "x"))
        self.assertEqual(gen.rounded(Decimal("2.5"), one_digit, "half_up"), ("3", "x"))
        self.assertEqual(gen.rounded(Decimal("1.5"), one_digit, "down"), ("1", "x"))
        self.assertEqual(gen.rounded(Decimal("1.5"), one_digit, "ceiling"), ("2", "x"))
        self.assertEqual(gen.rounded(Decimal("-1.5"), one_digit, "ceiling"), ("-1", "x"))
        self.assertEqual(gen.rounded(Decimal("-1.5"), one_digit, "floor"), ("-2", "x"))

    def test_overflow_by_direction(self) -> None:
        # IEEE 754-2019 7.4: to nearest gives infinity, toward zero the largest finite number
        self.assertEqual(gen.rounded(Decimal("1E11"), SMALL, "half_even"), ("Infinity", "xo"))
        self.assertEqual(gen.rounded(Decimal("1E11"), SMALL, "down"), ("9.99E+10", "xo"))
        self.assertEqual(gen.rounded(Decimal("1E11"), SMALL, "floor"), ("9.99E+10", "xo"))
        self.assertEqual(gen.rounded(Decimal("1E11"), SMALL, "ceiling"), ("Infinity", "xo"))
        self.assertEqual(gen.rounded(Decimal("-1E11"), SMALL, "floor"), ("-Infinity", "xo"))

    def test_underflow(self) -> None:
        # 1E-14 is below etiny = -12: a zero with exponent -12; 1.4E-12 rounds to 1E-12, subnormal and inexact
        self.assertEqual(gen.rounded(Decimal("1E-14"), SMALL, "half_even"), ("0E-12", "xu"))
        self.assertEqual(gen.rounded(Decimal("1.4E-12"), SMALL, "half_even"), ("1E-12", "xu"))
        self.assertEqual(gen.rounded(Decimal("1E-14"), SMALL, "ceiling"), ("1E-12", "xu"))

    def test_exact_values_have_no_letters(self) -> None:
        self.assertEqual(gen.rounded(Decimal("5"), SMALL, "half_even")[1], "-")
        # the clamp fold-down of 1E+10 (exponent above emax - p + 1 = 8) is not one of the letters
        self.assertEqual(gen.rounded(Decimal("1E10"), SMALL, "half_even")[1], "-")


class TrueValueTest(unittest.TestCase):
    def setUp(self) -> None:
        # `range_boundary_rows` sets the precision of whatever context is current when it is imported, which can
        # be the working context of this generator if another test module imports it later: use a fresh one.
        saved = decimal.getcontext()
        self.addCleanup(decimal.setcontext, saved)
        fresh = gen.work()
        patch = unittest.mock.patch.object(gen, "W", fresh)
        patch.start()
        self.addCleanup(patch.stop)
        decimal.setcontext(fresh)

    def close(self, value: Decimal, expected: int | str) -> None:
        self.assertLess(abs(value - Decimal(expected)), Decimal("1E-390"))

    def test_exact_powers(self) -> None:
        self.assertEqual(gen.true_value("exp10", Decimal(3), None, None), Decimal("1E3"))
        self.assertEqual(gen.true_value("exp10", Decimal(-4), None, None), Decimal("1E-4"))
        self.assertEqual(gen.true_value("exp2", Decimal(3), None, None), Decimal(8))
        self.assertEqual(gen.true_value("exp2", Decimal(-2), None, None), Decimal("0.25"))

    def test_values_at_simple_points(self) -> None:
        self.close(gen.true_value("exp", Decimal(0), None, None), 1)
        self.close(gen.true_value("pow", Decimal(3), Decimal(2), None), 9)  # 3^2
        self.close(gen.true_value("powr", Decimal(2), Decimal(3), None), 8)  # 2^3
        self.close(gen.true_value("pown", Decimal(2), None, 10), 1024)
        self.close(gen.true_value("compound", Decimal(1), None, 3), 8)  # (1 + 1)^3
        self.close(gen.true_value("rsqrt", Decimal(4), None, None), "0.5")
        self.close(gen.true_value("rootn", Decimal(8), None, 3), 2)
        self.assertEqual(gen.true_value("sinh", Decimal(0), None, None), 0)
        self.close(gen.true_value("cosh", Decimal(0), None, None), 1)
        self.close(gen.true_value("expm1", Decimal(0), None, None), 0)

    def test_sinh_is_odd(self) -> None:
        self.assertEqual(gen.true_value("sinh", Decimal(-5), None, None), -gen.true_value("sinh", Decimal(5), None, None))

    def test_tiny_arguments_are_one_sided_next_to_one(self) -> None:
        # exp(1E-200) = 1 + 1E-200 + ...: the value used is 1 + 1E-200 exactly
        self.assertEqual(gen.true_value("exp", Decimal("1E-200"), None, None), Decimal("1." + "0" * 199 + "1"))
        # beyond 1E-390: 1 + 10^-439 on the side of x
        self.assertEqual(gen.true_value("exp", Decimal("1E-400"), None, None), Decimal("1." + "0" * 438 + "1"))
        self.assertEqual(gen.true_value("exp", Decimal("-1E-400"), None, None), Decimal("0." + "9" * 439))

    def test_tiny_expm1_is_above_x(self) -> None:
        # x (1 + 1E-440) = 1E-200 + 1E-640
        self.assertEqual(
            gen.true_value("expm1", Decimal("1E-200"), None, None), Decimal("1." + "0" * 439 + "1E-200")
        )

    def test_unknown_operation(self) -> None:
        with self.assertRaises(ValueError):
            gen.true_value("bogus", Decimal(1), None, None)


class ArgsForTest(unittest.TestCase):
    def setUp(self) -> None:
        # `range_boundary_rows` sets the precision of whatever context is current when it is imported, which can
        # be the working context of this generator if another test module imports it later: use a fresh one.
        saved = decimal.getcontext()
        self.addCleanup(decimal.setcontext, saved)
        fresh = gen.work()
        patch = unittest.mock.patch.object(gen, "W", fresh)
        patch.start()
        self.addCleanup(patch.stop)
        decimal.setcontext(fresh)

    def test_exp_count_and_thresholds(self) -> None:
        xs = gen.args_for("exp", NARROW)
        # 6 underflow targets + 4 overflow targets + 5 * 2 threshold points + 7 constants
        self.assertEqual(len(xs), 6 + 4 + 10 + 7)
        # the first target is 1.1E-60 = 1.1 * 10^etiny: x = ln(1.1E-60)
        self.assertAlmostEqual(float(xs[0]), math.log(1.1e-60), places=9)
        self.assertLessEqual(len(xs[0].as_tuple().digits), 40)
        # thresholds: down = 3 (1 - etiny) = 3 * 61 = 183, up = 3 (e_max + 1) = 36
        self.assertEqual(xs[10:14], [Decimal(-182), Decimal(37), Decimal("-182.5"), Decimal("36.5")])
        self.assertEqual(xs[-2:], [Decimal("-3E+9"), Decimal("-7.5E+4")])

    def test_exp10_thresholds(self) -> None:
        xs = gen.args_for("exp10", NARROW)
        # factor 1: down = 61, up = 12
        self.assertEqual(xs[10:12], [Decimal(-60), Decimal(13)])

    def test_other_unary_counts(self) -> None:
        self.assertEqual(len(gen.args_for("expm1", NARROW)), 4 + 2 + 2)
        self.assertEqual(len(gen.args_for("cosh", NARROW)), 4 + 2 + 2)
        sinh = gen.args_for("sinh", NARROW)
        self.assertEqual(len(sinh), 2 * (4 + 2))
        self.assertEqual(sinh[6:], [-x for x in sinh[:6]])
        self.assertEqual(gen.args_for("expm1", NARROW)[-2:], [Decimal("-6773329072.88"), Decimal("-1E+12")])

    def test_binary_args_pow(self) -> None:
        rows = gen.binary_args("pow", NARROW)
        self.assertEqual(len(rows), 6)
        x, y, n = rows[0]
        self.assertEqual((x, n), (Decimal(3), None))
        self.assertAlmostEqual(float(y), math.log(1.1e-60) / math.log(3), places=8)

    def test_binary_args_pown_degrees(self) -> None:
        rows = gen.binary_args("pown", NARROW)
        self.assertEqual(len(rows), 6)
        x, y, n = rows[0]
        self.assertEqual((x, y), (Decimal("1.5"), None))
        self.assertLessEqual(abs(n - math.log(1.1e-60) / math.log(1.5)), 0.5 + 1e-9)

    def test_rsqrt_adds_the_smallest_subnormal_times_three(self) -> None:
        self.assertEqual(gen.binary_args("rsqrt", NARROW)[-1], (Decimal("3E-60"), None, None))


class TinyArgsTest(unittest.TestCase):
    def test_counts_and_order(self) -> None:
        xs = gen.tiny_args("exp", NARROW)
        # 12 exponents * 2 mantissas * 2 signs; edge = -(p + 5) = -56, the first exponent edge - 40 = -96
        self.assertEqual(len(xs), 48)
        self.assertEqual(xs[:4], [Decimal("3E-96"), Decimal("-3E-96"), Decimal("7.5E-96"), Decimal("-7.5E-96")])
        # expm1 and log1p: edge = -(p + 12) = -63
        self.assertEqual(gen.tiny_args("expm1", NARROW)[0], Decimal("3E-103"))

    def test_the_subnormal_exponents_are_present(self) -> None:
        xs = gen.tiny_args("exp", NARROW)  # etiny = -60: etiny - 3 and etiny - 2
        self.assertIn(Decimal("3E-63"), xs)
        self.assertIn(Decimal("-7.5E-62"), xs)

    def test_tables(self) -> None:
        self.assertEqual(len(gen.ROOTN_ARGS), 9)
        self.assertEqual([c[0] for c in gen.TINY_CONTEXTS], ["narrow", "decimal32", "decimal128"])


class RowTest(unittest.TestCase):
    def setUp(self) -> None:
        # `range_boundary_rows` sets the precision of whatever context is current when it is imported, which can
        # be the working context of this generator if another test module imports it later: use a fresh one.
        saved = decimal.getcontext()
        self.addCleanup(decimal.setcontext, saved)
        fresh = gen.work()
        patch = unittest.mock.patch.object(gen, "W", fresh)
        patch.start()
        self.addCleanup(patch.stop)
        decimal.setcontext(fresh)

    def test_overflow_row(self) -> None:
        self.assertEqual(
            gen.row(SMALL, "down", "exp10", Decimal(11), None, None),
            ("exp10", "down", 3, -10, 10, True, "11", "", "9.99E+10", "xo"),
        )

    def test_underflow_row(self) -> None:
        self.assertEqual(
            gen.row(SMALL, "half_even", "exp10", Decimal(-14), None, None),
            ("exp10", "half_even", 3, -10, 10, True, "-14", "", "0E-12", "xu"),
        )

    def test_exact_results_are_dropped(self) -> None:
        self.assertIsNone(gen.row(SMALL, "half_even", "exp10", Decimal(2), None, None))

    def test_degree_column(self) -> None:
        # 1.5^100 = 4.07E+17 > 9.99E+10
        self.assertEqual(
            gen.row(SMALL, "down", "pown", Decimal("1.5"), None, 100),
            ("pown", "down", 3, -10, 10, True, "1.5", "100", "9.99E+10", "xo"),
        )


class RenderTest(unittest.TestCase):
    def test_one_row(self) -> None:
        self.assertEqual(
            gen.render([ROW]).split("\n"),
            [
                "///|",
                "// Generated by tools/generate_decimal_exp_range_rows.py from Python decimal",
                "// (libmpdec) at 400 digits, a cross-check only; do not edit.",
                "// Columns: op, rounding, precision, e_min, e_max, clamp, x, y (or n),",
                "// expected (compared with total_order_compare), flags.",
                "",
                "///|",
                f"fn exp_range_rows_0() -> Array[{ROW_TYPE}] {{",
                "  [",
                ROW_LINE,
                "  ]",
                "}",
                "",
                "///|",
                f"fn exp_range_rows() -> Array[{ROW_TYPE}] {{",
                f"  let rows : Array[{ROW_TYPE}] = []",
                "  for row in exp_range_rows_0() { rows.push(row) }",
                "  rows",
                "}",
                "",
            ],
        )

    def test_501_rows_make_two_chunks(self) -> None:
        text = gen.render([ROW] * 501)
        self.assertEqual(text.count(ROW_LINE), 501)
        self.assertIn("fn exp_range_rows_1()", text)
        self.assertNotIn("fn exp_range_rows_2()", text)


class CheckPathTest(unittest.TestCase):
    """The unified `--check` and write paths, in process, on a temporary file."""

    def setUp(self) -> None:
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.target = Path(directory.name) / "exp_range_rows_wbtest.mbt"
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
        self.assertEqual(out, f"generate_decimal_exp_range_rows.py: wrote 1 file, {self.target.stat().st_size} bytes\n")
        self.assertEqual(self.run_main("--check"), (0, "generate_decimal_exp_range_rows.py: 1 file matches\n", ""))

    def test_a_rewrapped_file_passes_and_a_changed_digit_fails(self) -> None:
        self.run_main()
        text = self.target.read_text(encoding="utf-8")
        self.target.write_text(text.replace(ROW_LINE, ROW_LINE.replace(", ", ",\n      ")), encoding="utf-8")
        self.assertEqual(self.run_main("--check")[0], 0)
        self.target.write_text(text.replace("9.99E+10", "9.98E+10"), encoding="utf-8")
        code, out, err = self.run_main("--check")
        self.assertEqual((code, out), (1, ""))
        self.assertEqual(
            err,
            f"generate_decimal_exp_range_rows.py: stale: {self.target}; run python3 tools/generate_decimal_exp_range_rows.py\n",
        )


if __name__ == "__main__":
    unittest.main()
