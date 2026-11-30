"""Tests of tools/generate_decimal_add_sub_rows.py. Expected values are worked out by hand from the
General Decimal Arithmetic specification (addition, rounding, overflow, underflow, clamp, sign of zero),
not computed by the generator."""

from __future__ import annotations

import contextlib
import io
import tempfile
import unittest
import unittest.mock
from pathlib import Path

import generate_decimal_add_sub_rows as gen

INPUT = ("R1", "add", 1, -30, 40, "half_even", False, "550E-2", "76E-1")
# 5.50 + 7.6 = 13.10; one digit: 1E+1, inexact
ROW_LINE = '    ("R1", "add", 1, -30, 40, "half_even", false, "550E-2", "76E-1", "1E+1", "x.."),'
SMALL_TEXT = '///|\nfn f() -> Array[(String, String)] {\n  [\n    ("R1", "add", 1, "1E+1", "x.."),\n  ]\n}\n'


class ExpectedTest(unittest.TestCase):
    def ex(self, op, a, b, p=1, rounding="half_even", clamp=False, e_min=-30, e_max=40):
        return gen.expected(op, p, e_min, e_max, rounding, clamp, a, b)

    def test_exact_sum_has_no_flags(self) -> None:
        # 1.5 + 2.25 = 3.75; the exponent is the smaller one, -2
        self.assertEqual(self.ex("add", "15E-1", "225E-2", p=5), ("3.75", "..."))
        self.assertEqual(self.ex("sub", "15E-1", "225E-2", p=5), ("-0.75", "..."))

    def test_inexact_rounding_to_one_digit(self) -> None:
        # 5.50 + 7.6 = 13.10 -> 1E+1; 5.50 - 7.6 = -2.10 -> -2
        self.assertEqual(self.ex("add", "550E-2", "76E-1"), ("1E+1", "x.."))
        self.assertEqual(self.ex("sub", "550E-2", "76E-1"), ("-2", "x.."))

    def test_every_rounding_direction_on_a_tie(self) -> None:
        # 2 + 0.5 = 2.5 to one digit; the dropped part is exactly half
        want = {"half_even": "2", "half_up": "3", "half_down": "2", "down": "2",
                "ceiling": "3", "floor": "2", "up": "3", "zero_five_up": "2"}
        self.assertEqual(sorted(want), sorted(gen.ROUNDINGS))
        for mode, text in want.items():
            self.assertEqual(self.ex("add", "2E0", "5E-1", rounding=mode), (text, "x.."), mode)

    def test_negative_tie_directions(self) -> None:
        # -2.5: ceiling is toward +inf (-2), floor toward -inf (-3), up is away from zero (-3)
        want = {"ceiling": "-2", "floor": "-3", "up": "-3", "down": "-2", "half_up": "-3"}
        for mode, text in want.items():
            self.assertEqual(self.ex("add", "-2E0", "-5E-1", rounding=mode), (text, "x.."), mode)

    def test_overflow(self) -> None:
        # 9E+40 - (-5550E+39) = 5.559E+42 > the largest 9E+40; nearest rounding gives infinity
        self.assertEqual(self.ex("sub", "9E40", "-5550E39"), ("inf", "x.o"))
        # toward zero the largest finite number is returned; the sign is kept
        self.assertEqual(self.ex("add", "-1E39", "-2E41", rounding="down"), ("-9E+40", "x.o"))

    def test_underflow(self) -> None:
        # Etiny = Emin - p + 1 = -30; 1E-30 - 4E-31 = 6E-31 -> 1E-30, subnormal and inexact
        self.assertEqual(self.ex("add", "1E-30", "-4E-31"), ("1E-30", "xu."))

    def test_clamp(self) -> None:
        # p = 2, Emax = 40: the largest exponent is 39; 1E+40 is padded to 10E+39 only when clamping
        self.assertEqual(self.ex("add", "1E40", "0E40", p=2), ("1E+40", "..."))
        self.assertEqual(self.ex("add", "1E40", "0E40", p=2, clamp=True), ("1.0E+40", "..."))

    def test_sign_of_zero(self) -> None:
        # -0 + -0 = -0 with the smaller exponent; x + (-x) is +0 except rounding toward -inf
        self.assertEqual(self.ex("add", "-0E93", "-0E33", e_min=-95, e_max=96), ("-0E+33", "..."))
        self.assertEqual(self.ex("add", "0E0", "-0E0"), ("0", "..."))
        self.assertEqual(self.ex("add", "0E0", "-0E0", rounding="floor"), ("-0", "..."))

    def test_absorption_of_a_tiny_operand(self) -> None:
        # 1 + 1E-99995 to one digit: the tiny addend only makes it inexact
        self.assertEqual(self.ex("add", "1E0", "1E-99995"), ("1", "x.."))
        self.assertEqual(self.ex("add", "1E0", "1E-99995", rounding="up"), ("2", "x.."))


class InputsTest(unittest.TestCase):
    def test_table_size_and_classes(self) -> None:
        # counted from the source text of INPUTS
        counts = {}
        for row in gen.INPUTS:
            counts[row[0]] = counts.get(row[0], 0) + 1
        self.assertEqual(len(gen.INPUTS), 172)
        self.assertEqual(counts, {"R1": 10, "R3": 10, "R3o": 10, "R4": 40, "R5": 40, "Z1": 10, "Z2p": 52})

    def test_rows_are_well_formed(self) -> None:
        for tag, op, p, e_min, e_max, rounding, clamp, a, b in gen.INPUTS:
            self.assertIn(op, ("add", "sub"))
            self.assertIn(rounding, gen.ROUNDINGS)
            self.assertIsInstance(clamp, bool)
            self.assertLess(e_min, 0)
            self.assertGreater(e_max, 0)
            self.assertGreaterEqual(p, 1)


class RenderTest(unittest.TestCase):
    def test_one_row(self) -> None:
        with unittest.mock.patch.object(gen, "INPUTS", [INPUT]):
            lines = gen.render().split("\n")
        self.assertEqual(lines[0], "///|")
        self.assertEqual(lines[1], "// oracle-file: A")
        self.assertEqual(lines[2], "// producer: tools/generate_decimal_add_sub_rows.py (CPython `decimal`, libmpdec)")
        self.assertEqual(lines[6], "// check: python3 tools/generate_decimal_add_sub_rows.py --check")
        self.assertEqual(lines[7:], [
            "",
            "///|",
            "fn add_sub_route_rows() -> Array[(String, String, Int32, Int32, Int32, String, Bool, String, String, String, String)] {",
            "  [",
            ROW_LINE,
            "  ]",
            "}",
            "",
        ])

    def test_clamp_prints_true(self) -> None:
        row = ("R3o", "sub", 1, -30, 40, "half_even", True, "9E40", "-5550E39")
        with unittest.mock.patch.object(gen, "INPUTS", [row]):
            text = gen.render()
        self.assertIn(
            '    ("R3o", "sub", 1, -30, 40, "half_even", true, "9E40", "-5550E39", "inf", "x.o"),', text.split("\n")
        )


class CheckPathTest(unittest.TestCase):
    """The unified `--check` and write paths, in process, on a temporary file."""

    def setUp(self) -> None:
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.target = Path(directory.name) / "add_sub_rows_wbtest.mbt"
        for patch in (
            unittest.mock.patch.object(gen, "OUTPUT", self.target),
            unittest.mock.patch.object(gen, "render", lambda: SMALL_TEXT),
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
        self.assertEqual(self.target.read_text(encoding="utf-8"), SMALL_TEXT)
        self.assertEqual(out, f"generate_decimal_add_sub_rows.py: wrote 1 file, {self.target.stat().st_size} bytes\n")
        self.assertEqual(self.run_main("--check"), (0, "generate_decimal_add_sub_rows.py: 1 file matches\n", ""))

    def test_a_rewrapped_file_passes_and_a_changed_digit_fails(self) -> None:
        self.run_main()
        line = '    ("R1", "add", 1, "1E+1", "x.."),'
        self.target.write_text(SMALL_TEXT.replace(line, line.replace(", ", ",\n      ")), encoding="utf-8")
        self.assertEqual(self.run_main("--check")[0], 0)
        self.target.write_text(SMALL_TEXT.replace('"1E+1"', '"2E+1"'), encoding="utf-8")
        code, out, err = self.run_main("--check")
        self.assertEqual((code, out), (1, ""))
        self.assertEqual(
            err,
            f"generate_decimal_add_sub_rows.py: stale: {self.target}; run python3 tools/generate_decimal_add_sub_rows.py\n",
        )


if __name__ == "__main__":
    unittest.main()
