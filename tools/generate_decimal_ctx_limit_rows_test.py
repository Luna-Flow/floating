"""Tests of tools/generate_decimal_ctx_limit_rows.py. Expected values are worked out by hand from the
General Decimal Arithmetic specification (rounding, overflow, subnormal results, flags), not computed by
the generator."""

from __future__ import annotations

import contextlib
import decimal
import io
import tempfile
import unittest
import unittest.mock
from pathlib import Path

import generate_decimal_ctx_limit_rows as gen

ROW = ("add", "HalfEven", "3", "-9", "10", "1", "2", "0", "3", "-")
ROW_LINE = '  ("add", HalfEven, 3, -9, 10, "1", "2", "0", "3", "-"),'
ROW_TYPE = "(String, DecimalRound, Int32, Int32, Int32, String, String, String, String, String)"


class FakeRandom:
    """A random source with fixed answers: `choice` returns `pick`, `randint` returns `offset`."""

    def __init__(self, pick: int, offset: int, sign_draw: float) -> None:
        self.pick, self.offset, self.sign_draw = pick, offset, sign_draw

    def choice(self, _items):
        return self.pick

    def randint(self, _low: int, _high: int) -> int:
        return self.offset

    def random(self) -> float:
        return self.sign_draw


class ContextTest(unittest.TestCase):
    def test_context_fields(self) -> None:
        ctx = gen.context("Down", 5, -20, 30)
        self.assertEqual((ctx.prec, ctx.Emin, ctx.Emax, ctx.clamp), (5, -20, 30, 0))
        self.assertEqual(ctx.rounding, decimal.ROUND_DOWN)

    def test_the_eight_rounding_names(self) -> None:
        self.assertEqual(
            list(gen.ROUNDINGS),
            ["HalfEven", "HalfUp", "HalfDown", "Down", "Ceiling", "Floor", "Up", "ZeroFiveUp"],
        )


class EvaluateTest(unittest.TestCase):
    """Precision 3, e_min = -10, e_max = 10 unless said otherwise; largest finite number 9.99E+10,
    smallest exponent etiny = e_min - p + 1 = -12."""

    def ev(self, op, rounding, a, b="0", c="0", p=3, lo=-10, hi=10):
        return gen.evaluate(op, rounding, p, lo, hi, a, b, c)

    def test_exact_operations(self) -> None:
        self.assertEqual(self.ev("add", "HalfEven", "1", "2"), ("3", "-"))
        self.assertEqual(self.ev("sub", "HalfEven", "5", "7"), ("-2", "-"))
        self.assertEqual(self.ev("mul", "HalfEven", "6", "7"), ("42", "-"))
        self.assertEqual(self.ev("fma", "HalfEven", "2", "3", "4"), ("10", "-"))

    def test_inexact_results(self) -> None:
        self.assertEqual(self.ev("div", "HalfEven", "1", "3"), ("0.333", "x"))
        # 1.5 in one digit: a tie, to even is 2; toward zero is 1
        self.assertEqual(self.ev("add", "HalfEven", "1", "0.5", p=1), ("2", "x"))
        self.assertEqual(self.ev("add", "Down", "1", "0.5", p=1), ("1", "x"))
        self.assertEqual(self.ev("add", "HalfDown", "1", "0.5", p=1), ("1", "x"))
        self.assertEqual(self.ev("add", "HalfUp", "1", "0.5", p=1), ("2", "x"))

    def test_overflow(self) -> None:
        # 1E10 * 10 = 1E11 > 9.99E+10
        self.assertEqual(self.ev("mul", "HalfEven", "1E10", "10"), ("inf", "xo"))
        self.assertEqual(self.ev("mul", "Down", "1E10", "10"), ("9.99E+10", "xo"))
        self.assertEqual(self.ev("mul", "HalfEven", "-1E10", "10"), ("-inf", "xo"))
        self.assertEqual(self.ev("mul", "Floor", "1E10", "10"), ("9.99E+10", "xo"))

    def test_underflow_to_zero(self) -> None:
        # 1E-15 is below etiny = -12: rounds to a zero with exponent -12
        self.assertEqual(self.ev("mul", "HalfEven", "1E-10", "1E-5"), ("0E-12", "xu"))
        self.assertEqual(self.ev("mul", "Up", "1E-10", "1E-5"), ("1E-12", "xu"))


class OperandTest(unittest.TestCase):
    def test_high_operand(self) -> None:
        # 12345 has 5 digits; adjusted exponent e_max - 2; exponent = adjusted - 4
        self.assertEqual(gen.operand(FakeRandom(12345, 2, 0.5), True), "12345E2147483640")
        self.assertEqual(gen.operand(FakeRandom(12345, 2, 0.1), True), "-12345E2147483640")

    def test_low_operand(self) -> None:
        self.assertEqual(gen.operand(FakeRandom(12345, 2, 0.5), False), "12345E-2147483643")

    def test_small_operand(self) -> None:
        self.assertEqual(gen.small(FakeRandom(99, 2, 0.5)), "99E2")
        self.assertEqual(gen.small(FakeRandom(99, -3, 0.1)), "-99E-3")


class StoredTest(unittest.TestCase):
    def test_limits(self) -> None:
        self.assertTrue(gen.stored("1", "1", "1", "add"))
        self.assertTrue(gen.stored("99999E2147483642", "1", "1", "add"))  # adjusted 2147483646
        self.assertFalse(gen.stored("99999E2147483643", "1", "1", "add"))  # adjusted 2147483647
        self.assertTrue(gen.stored("1E-2147483645", "1", "1", "add"))
        self.assertFalse(gen.stored("1E-2147483646", "1", "1", "add"))

    def test_the_third_operand_counts_only_for_fma(self) -> None:
        self.assertTrue(gen.stored("1", "1", "1E2147483647", "add"))
        self.assertFalse(gen.stored("1", "1", "1E2147483647", "fma"))


class FinishTest(unittest.TestCase):
    def test_finish_is_a_tuple_of_strings(self) -> None:
        self.assertEqual(
            gen.finish("add", "Down", 1, -10, 10, "1", "0.5", "0"),
            ("add", "Down", "1", "-10", "10", "1", "0.5", "0", "1", "x"),
        )


class BuildTest(unittest.TestCase):
    """The rows of issue 806 come first. p = 3, e_min = -2147483643, e_max = 2147483646."""

    @classmethod
    def setUpClass(cls) -> None:
        cls.rows = gen.build()

    def test_size_lower_bound(self) -> None:
        # 8 roundings * 3 operand pairs * 2 rows, then 2 e_max values * 8 roundings * 12 rows
        self.assertGreaterEqual(len(self.rows), 48 + 192)
        self.assertLessEqual(len(self.rows), 48 + 192 + 5 * 320)

    def test_issue_rows_half_even(self) -> None:
        # 99999E2147483642 - 5E2147483643 = 99999E2147483642 - 50E2147483642 = 99949E2147483642;
        # to 3 digits: 999|49 -> 999E2147483644 = 9.99E+2147483646, inexact, adjusted exponent = e_max
        expected = ("sub", "HalfEven", "3", "-2147483643", "2147483646",
                    "99999E2147483642", "5E2147483643", "0", "9.99E+2147483646", "x")
        self.assertEqual(self.rows[0], expected)
        self.assertEqual(self.rows[1], ("add", "HalfEven", "3", "-2147483643", "2147483646",
                                        "99999E2147483642", "-5E2147483643", "0", "9.99E+2147483646", "x"))
        # 99999 - 99 = 99900: 999|00 is exact in value, no inexact flag
        self.assertEqual(self.rows[4][5:], ("99999E2147483642", "99E2147483642", "0", "9.99E+2147483646", "-"))

    def test_issue_rows_by_direction(self) -> None:
        # rounding index 3 is Down: 99949 -> 999E2147483644, inexact (rows 18 and 19)
        self.assertEqual(self.rows[18][1], "Down")
        self.assertEqual(self.rows[18][8:], ("9.99E+2147483646", "x"))
        # rounding index 6 is Up: 99949 -> 1000, i.e. 1E+2147483647 > e_max: overflow (rows 36 and 37)
        self.assertEqual(self.rows[36][1], "Up")
        self.assertEqual(self.rows[36][8:], ("inf", "xo"))

    def test_carry_out_at_the_top(self) -> None:
        # first top row: 999999999999E2147483632 / 1E-3 = 9.99999999999E+2147483646 (12 digits);
        # to 5 digits it carries to 1.0000E+2147483647: overflow. Down keeps 9.9999E+2147483646.
        half_even = self.rows[48]
        self.assertEqual(half_even, ("div", "HalfEven", "5", "-2147483641", "2147483646",
                                     "999999999999E2147483632", "1E-3", "0", "inf", "xo"))
        down = self.rows[48 + 3 * 12]
        self.assertEqual(down[1], "Down")
        self.assertEqual(down[8:], ("9.9999E+2147483646", "x"))


class RenderTest(unittest.TestCase):
    def test_one_row(self) -> None:
        self.assertEqual(
            gen.render([ROW]).split("\n"),
            [
                "///|",
                "// Generated by tools/generate_decimal_ctx_limit_rows.py from CPython `decimal` (libmpdec); do not edit.",
                "// Columns: op, rounding, precision, e_min, e_max, a, b, c (fma only), result, flags (x o u, or -).",
                "",
                "///|",
                "",
                "///|",
                f"let ctx_limit_rows_0 : Array[{ROW_TYPE}] = [",
                ROW_LINE,
                "]",
                "",
                "///|",
                f"let ctx_limit_chunks : Array[Array[{ROW_TYPE}]] = [",
                "  ctx_limit_rows_0",
                "]",
                "",
            ],
        )

    def test_a_hundred_and_one_rows_make_two_chunks(self) -> None:
        text = gen.render([ROW] * 101)
        self.assertEqual(text.count(ROW_LINE), 101)
        self.assertIn(f"let ctx_limit_rows_1 : Array[{ROW_TYPE}] = [\n{ROW_LINE}\n]\n", text)
        self.assertIn("  ctx_limit_rows_0, ctx_limit_rows_1\n", text)


class CheckPathTest(unittest.TestCase):
    """The unified `--check` and write paths, in process, on a temporary file."""

    def setUp(self) -> None:
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.target = Path(directory.name) / "ctx_limit_rows_wbtest.mbt"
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
        self.assertEqual(out, f"generate_decimal_ctx_limit_rows.py: wrote 1 file, {self.target.stat().st_size} bytes\n")
        self.assertEqual(self.run_main("--check"), (0, "generate_decimal_ctx_limit_rows.py: 1 file matches\n", ""))

    def test_a_rewrapped_file_passes_and_a_changed_digit_fails(self) -> None:
        self.run_main()
        text = self.target.read_text(encoding="utf-8")
        self.target.write_text(text.replace(ROW_LINE, ROW_LINE.replace(", ", ",\n    ")), encoding="utf-8")
        self.assertEqual(self.run_main("--check")[0], 0)
        self.target.write_text(text.replace('"3", "-"', '"4", "-"'), encoding="utf-8")
        code, out, err = self.run_main("--check")
        self.assertEqual((code, out), (1, ""))
        self.assertEqual(
            err,
            f"generate_decimal_ctx_limit_rows.py: stale: {self.target}; run python3 tools/generate_decimal_ctx_limit_rows.py\n",
        )


if __name__ == "__main__":
    unittest.main()
