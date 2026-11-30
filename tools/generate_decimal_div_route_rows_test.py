"""Tests of tools/generate_decimal_div_route_rows.py. Expected values are worked out by hand from the
General Decimal Arithmetic specification (division, rounding, flags), not computed by the generator."""

from __future__ import annotations

import contextlib
import io
import tempfile
import unittest
import unittest.mock
from pathlib import Path

import generate_decimal_div_route_rows as gen

ROW_LINE = '    ("FC", 3, -8, 9, "half_even", false, "1", "8", "0.125", "....."),'
HAND_TEXT = "///|\nfn div_route_rows() -> Array[Int32] {\n  [\n" + ROW_LINE + "\n  ]\n}\n"


class ExpectedTest(unittest.TestCase):
    def ex(self, a, b, p=7, e_min=-95, e_max=96, rounding="half_even", clamp=True):
        return gen.expected(p, e_min, e_max, rounding, clamp, a, b)

    def test_exact_quotients(self) -> None:
        self.assertEqual(self.ex("1", "8"), ("0.125", "....."))
        self.assertEqual(self.ex("7", "7"), ("1", "....."))
        self.assertEqual(self.ex("22", "-4"), ("-5.5", "....."))
        self.assertEqual(self.ex("12345", "100"), ("123.45", "....."))
        # ideal exponent 0 - 5 = -5: 99E-5
        self.assertEqual(self.ex("99", "1E+5"), ("0.00099", "....."))

    def test_inexact_rounding_modes(self) -> None:
        # 1/3 = 0.3333..., 2/3 = 0.6666... at three digits
        self.assertEqual(self.ex("1", "3", p=3), ("0.333", "x...."))
        self.assertEqual(self.ex("2", "3", p=3), ("0.667", "x...."))
        self.assertEqual(self.ex("2", "3", p=3, rounding="down"), ("0.666", "x...."))
        self.assertEqual(self.ex("2", "3", p=3, rounding="ceiling"), ("0.667", "x...."))
        self.assertEqual(self.ex("-2", "3", p=3, rounding="ceiling"), ("-0.666", "x...."))
        self.assertEqual(self.ex("-2", "3", p=3, rounding="floor"), ("-0.667", "x...."))
        # 1/8 = 0.125 at one digit: below the midpoint 0.15, so half_up gives 0.1, up gives 0.2
        self.assertEqual(self.ex("1", "8", p=1, rounding="half_up"), ("0.1", "x...."))
        self.assertEqual(self.ex("1", "8", p=1, rounding="up"), ("0.2", "x...."))

    def test_division_by_zero_and_invalid(self) -> None:
        self.assertEqual(self.ex("1", "0"), ("inf", "...z."))
        self.assertEqual(self.ex("-1", "0E-3"), ("-inf", "...z."))
        self.assertEqual(self.ex("0", "0"), ("nan", "....i"))
        self.assertEqual(self.ex("Infinity", "-Infinity"), ("nan", "....i"))

    def test_nan_handling(self) -> None:
        self.assertEqual(self.ex("NaN", "2"), ("nan", "....."))
        self.assertEqual(self.ex("sNaN", "3"), ("nan", "....i"))

    def test_infinities(self) -> None:
        self.assertEqual(self.ex("Infinity", "3"), ("inf", "....."))
        self.assertEqual(self.ex("-Infinity", "-3"), ("inf", "....."))

    def test_zero_dividend_keeps_ideal_exponent(self) -> None:
        # ideal exponent 5 - 0 = 5; and -0 / 7E-3 has exponent 0 - (-3) = 3 and sign minus
        self.assertEqual(self.ex("0E5", "7"), ("0E+5", "....."))
        self.assertEqual(self.ex("-0", "7E-3"), ("-0E+3", "....."))

    def test_overflow(self) -> None:
        # p = 1, Emax = 3: 1E+99 / 3 is far above 9E+3
        self.assertEqual(self.ex("1E+99", "3", p=1, e_min=-2, e_max=3, clamp=False), ("inf", "x.o.."))
        self.assertEqual(
            self.ex("1E+99", "3", p=1, e_min=-2, e_max=3, clamp=False, rounding="down"), ("9E+3", "x.o..")
        )


class RenderTest(unittest.TestCase):
    def test_one_row(self) -> None:
        patches = (
            unittest.mock.patch.object(gen, "PAIRS", {"FC": [("1", "8")]}),
            unittest.mock.patch.object(gen, "CONTEXTS", [(3, -8, 9, False)]),
            unittest.mock.patch.object(gen, "ROUNDINGS", {"half_even": gen.ROUNDINGS["half_even"]}),
        )
        for patch in patches:
            patch.start()
            self.addCleanup(patch.stop)
        lines = gen.render().split("\n")
        self.assertEqual(lines[0], "///|")
        self.assertEqual(lines[1], "// oracle-file: A")
        self.assertEqual(lines[2], "// producer: tools/generate_decimal_div_route_rows.py (CPython `decimal`, libmpdec)")
        self.assertEqual(lines[-5:], ["  [", ROW_LINE, "  ]", "}", ""])
        self.assertEqual(
            lines[-6],
            "fn div_route_rows() -> Array[(String, Int32, Int32, Int32, String, Bool, String, String, String, String)] {",
        )

    def test_full_table_size(self) -> None:
        # 15 + 4 + 8 + 9 + 6 + 5 + 5 = 52 pairs, 5 contexts, 8 rounding modes
        rows = [line for line in gen.render().split("\n") if line.startswith('    ("')]
        self.assertEqual(len(rows), 52 * 5 * 8)
        self.assertEqual(rows[0], '    ("S", 7, -95, 96, "half_even", true, "sNaN", "3", "nan", "....i"),')


class CheckPathTest(unittest.TestCase):
    """The unified `--check` and write paths, in process, on a temporary file."""

    def setUp(self) -> None:
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.target = Path(directory.name) / "div_route_rows_wbtest.mbt"
        for patch in (
            unittest.mock.patch.object(gen, "OUTPUT", self.target),
            unittest.mock.patch.object(gen, "render", lambda: HAND_TEXT),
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
        self.assertEqual(self.target.read_text(encoding="utf-8"), HAND_TEXT)
        self.assertEqual(out, f"generate_decimal_div_route_rows.py: wrote 1 file, {self.target.stat().st_size} bytes\n")
        self.assertEqual(self.run_main("--check"), (0, "generate_decimal_div_route_rows.py: 1 file matches\n", ""))

    def test_a_rewrapped_file_passes_and_a_changed_digit_fails(self) -> None:
        self.run_main()
        text = self.target.read_text(encoding="utf-8")
        self.target.write_text(text.replace(ROW_LINE, ROW_LINE.replace(", ", ",\n    ")), encoding="utf-8")
        self.assertEqual(self.run_main("--check")[0], 0)
        self.target.write_text(text.replace('"0.125"', '"0.126"'), encoding="utf-8")
        code, out, err = self.run_main("--check")
        self.assertEqual((code, out), (1, ""))
        self.assertEqual(
            err,
            f"generate_decimal_div_route_rows.py: stale: {self.target}; run python3 tools/generate_decimal_div_route_rows.py\n",
        )


if __name__ == "__main__":
    unittest.main()
