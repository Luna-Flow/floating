"""Tests of tools/generate_decimal_ieee_ops_rows.py. Expected values are worked out by hand from the
General Decimal Arithmetic specification and IEEE 754-2019 (formats, rounding, flags), not computed by
the generator."""

from __future__ import annotations

import contextlib
import decimal
import io
import tempfile
import unittest
import unittest.mock
from pathlib import Path

import generate_decimal_ieee_ops_rows as gen

ROW = ("add", 3, 5, "half_even", "1", "2", "-", "3", ".....")
ROW_LINE = '  ("add", 3, 5, "half_even", "1", "2", "-", "3", "....."),'


class OperandsTest(unittest.TestCase):
    def test_one_digit_format(self) -> None:
        # p = 1, emax = 3: emin = -2, etiny = emin - p + 1 = -2, etop = emax - p + 1 = 3
        self.assertEqual(
            gen.operands(1, 3),
            ["0", "-0", "0E-2", "-0E3", "1", "-1", "1E-2", "-1E-2", "9E-2", "-9E3", "1E3", "9E3",
             "5E-2", "3E-1", "Infinity", "-Infinity", "NaN", "-NaN", "sNaN"],
        )

    def test_two_digit_format(self) -> None:
        # p = 2, emax = 3: emin = -2, etiny = -3, etop = 2; payload NaNs have p - 1 = 1 digit
        self.assertEqual(
            gen.operands(2, 3),
            ["0", "-0", "0E-3", "-0E2", "1", "-1", "1E-3", "-1E-3", "99E-3", "-99E2", "1E2", "99E2",
             "5E-3", "1E-2", "10E-3", "Infinity", "-Infinity", "NaN", "-NaN", "sNaN", "NaN7", "-sNaN4"],
        )

    def test_every_finite_operand_fits_the_format(self) -> None:
        for p, emax in gen.FORMATS:
            etiny, etop = 1 - emax - p + 1, emax - p + 1
            for text in gen.operands(p, emax):
                value = decimal.Decimal(text)
                if value.is_finite():
                    parts = value.as_tuple()
                    self.assertLessEqual(len(parts.digits), p, (p, emax, text))
                    self.assertTrue(etiny <= parts.exponent <= etop, (p, emax, text))

    def test_no_duplicates(self) -> None:
        ops = gen.operands(7, 96)
        self.assertEqual(len(ops), len(set(ops)))


class FlagsTextTest(unittest.TestCase):
    def test_order_is_x_u_o_z_i(self) -> None:
        ctx = decimal.Context(traps=[])
        self.assertEqual(gen.flags_text(ctx), ".....")
        ctx.flags[decimal.Inexact] = True
        ctx.flags[decimal.Overflow] = True
        ctx.flags[decimal.InvalidOperation] = True
        self.assertEqual(gen.flags_text(ctx), "x.o.i")
        ctx.flags[decimal.Underflow] = True
        ctx.flags[decimal.DivisionByZero] = True
        self.assertEqual(gen.flags_text(ctx), "xuozi")


class EvaluateTest(unittest.TestCase):
    """p = 3, emax = 5 (emin = -4, etiny = -6, largest finite 9.99E+5) unless said otherwise."""

    def ev(self, op, *args, p=3, emax=5, mode="half_even"):
        return gen.evaluate(op, p, emax, mode, list(args))

    def test_exact_and_inexact_arithmetic(self) -> None:
        self.assertEqual(self.ev("add", "1", "2"), ("3", "....."))
        self.assertEqual(self.ev("subtract", "1", "3"), ("-2", "....."))
        self.assertEqual(self.ev("multiply", "6", "7"), ("42", "....."))
        self.assertEqual(self.ev("divide", "1", "3"), ("0.333", "x...."))
        self.assertEqual(self.ev("fma", "2", "3", "4"), ("10", "....."))

    def test_division_by_zero_and_invalid(self) -> None:
        self.assertEqual(self.ev("divide", "1", "0"), ("Infinity", "...z."))
        self.assertEqual(self.ev("divide", "0", "0"), ("NaN", "....i"))

    def test_overflow_with_one_digit(self) -> None:
        # p = 1, emax = 3: 9E+3 * 2 = 1.8E+4 > 9E+3
        self.assertEqual(self.ev("multiply", "9E3", "2", p=1, emax=3), ("Infinity", "x.o.."))
        self.assertEqual(self.ev("multiply", "9E3", "2", p=1, emax=3, mode="down"), ("9E+3", "x.o.."))

    def test_next_neighbours(self) -> None:
        # the next number above 1.00 with three digits is 1.01
        self.assertEqual(self.ev("next_up", "1"), ("1.01", "....."))
        self.assertEqual(self.ev("next_down", "1"), ("0.999", "....."))
        # next above zero is the smallest subnormal 10^etiny = 1E-6
        self.assertEqual(self.ev("next_up", "0"), ("0.000001", "....."))

    def test_logb_scaleb_remainder_quantize(self) -> None:
        self.assertEqual(self.ev("logb", "100"), ("2", "....."))
        self.assertEqual(self.ev("scaleb", "5", "2"), ("5E+2", "....."))
        # 5 / 3 = 1.67, nearest integer 2: remainder 5 - 2 * 3 = -1
        self.assertEqual(self.ev("remainder", "5", "3"), ("-1", "....."))
        self.assertEqual(self.ev("quantize", "1.25", "0.1"), ("1.2", "x...."))

    def test_integral_rounding_and_sqrt(self) -> None:
        # 2.5 is a tie: to even is 2; only the exact variant signals inexact
        self.assertEqual(self.ev("to_integral_exact", "2.5"), ("2", "x...."))
        self.assertEqual(self.ev("to_integral_value", "2.5"), ("2", "....."))
        self.assertEqual(self.ev("sqrt", "4"), ("2", "....."))

    def test_nan_payload(self) -> None:
        self.assertEqual(self.ev("nan_payload", "NaN5"), ("NaN5", "....."))
        self.assertEqual(self.ev("nan_payload", "sNaN4"), ("NaN4", "....i"))

    def test_unknown_operation(self) -> None:
        self.assertIsNone(self.ev("bogus", "1"))


class SampleTest(unittest.TestCase):
    def test_few_rows_are_kept_whole(self) -> None:
        rows = [("add", 1), ("add", 2), ("divide", 3)]
        self.assertEqual(gen.sample(rows), rows)

    def test_stride_per_operation(self) -> None:
        # 1200 rows // 500 = stride 2: every second row; 700 rows // 500 = stride 1: all of them
        rows = [("add", i) for i in range(1200)] + [("divide", i) for i in range(700)]
        out = gen.sample(rows)
        self.assertEqual(out[:600], [("add", i) for i in range(0, 1200, 2)])
        self.assertEqual(out[600:], [("divide", i) for i in range(700)])


class BuildTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.rows = gen.build()

    def test_first_row(self) -> None:
        # format (1, 3), next_up of zero: the smallest subnormal 10^etiny = 1E-2, printed 0.01
        self.assertEqual(self.rows[0], ("next_up", 1, 3, "half_even", "0", "-", "-", "0.01", "....."))

    def test_operations_in_order_and_bounded(self) -> None:
        names = []
        for row in self.rows:
            if row[0] not in names:
                names.append(row[0])
        self.assertEqual(names, gen.UNARY + gen.BINARY + gen.TERNARY)
        for name in names:
            count = sum(1 for row in self.rows if row[0] == name)
            self.assertTrue(0 < count < 2 * gen.ROWS_PER_OPERATION, (name, count))

    def test_rows_are_well_formed(self) -> None:
        formats = set(gen.FORMATS)
        for op, p, emax, mode, a, b, c, expected, flags in self.rows:
            self.assertIn((p, emax), formats)
            self.assertIn(mode, gen.ROUNDINGS)
            self.assertRegex(flags, r"^[x.][u.][o.][z.][i.]$")
            if op not in gen.DIRECTED:
                self.assertEqual(mode, "half_even")


class RenderTest(unittest.TestCase):
    def test_one_row(self) -> None:
        self.assertEqual(
            gen.render([ROW]).split("\n"),
            [
                "///|",
                "// Generated by tools/generate_decimal_ieee_ops_rows.py from Python `decimal`; do not edit.",
                "// Columns: op, precision, e_max, rounding, a, b, c, expected, flags (x u o z i).",
                "",
                "///|",
                "let ieee_ops_rows : Array[(String, Int32, Int32, String, String, String, String, String, String)] = [",
                ROW_LINE,
                "]",
                "",
            ],
        )


class CheckPathTest(unittest.TestCase):
    """The unified `--check` and write paths, in process, on a temporary file."""

    def setUp(self) -> None:
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.target = Path(directory.name) / "ieee_ops_rows_wbtest.mbt"
        for patch in (
            unittest.mock.patch.object(gen, "OUTPUT", self.target),
            unittest.mock.patch.object(gen, "build", lambda: [ROW]),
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
        self.assertEqual(out, f"generate_decimal_ieee_ops_rows.py: wrote 1 file, {self.target.stat().st_size} bytes\n")
        self.assertEqual(self.run_main("--check"), (0, "generate_decimal_ieee_ops_rows.py: 1 file matches\n", ""))

    def test_a_rewrapped_file_passes_and_a_changed_digit_fails(self) -> None:
        self.run_main()
        text = self.target.read_text(encoding="utf-8")
        self.target.write_text(text.replace(ROW_LINE, ROW_LINE.replace(", ", ",\n    ")), encoding="utf-8")
        self.assertEqual(self.run_main("--check")[0], 0)
        self.target.write_text(text.replace('"3", "....."', '"4", "....."'), encoding="utf-8")
        code, out, err = self.run_main("--check")
        self.assertEqual((code, out), (1, ""))
        self.assertEqual(
            err,
            f"generate_decimal_ieee_ops_rows.py: stale: {self.target}; run python3 tools/generate_decimal_ieee_ops_rows.py\n",
        )


if __name__ == "__main__":
    unittest.main()
