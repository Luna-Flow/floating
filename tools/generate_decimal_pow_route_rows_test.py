"""Tests of tools/generate_decimal_pow_route_rows.py. Expected values are worked out by hand from the
General Decimal Arithmetic specification (power, rounding, flags), not computed by the generator."""

from __future__ import annotations

import contextlib
import io
import tempfile
import unittest
import unittest.mock
from pathlib import Path

import generate_decimal_pow_route_rows as gen

ROW_LINE = '    ("PI", 3, 99, "half_even", "2", "3", "8", "....."),'
HAND_TEXT = "///|\nfn pow_route_rows() -> Array[Int32] {\n  [\n" + ROW_LINE + "\n  ]\n}\n"


class RunTest(unittest.TestCase):
    def pw(self, base, exponent, p=3, e_max=99, rounding="half_even"):
        return gen.run(p, e_max, rounding, base, exponent)

    def test_exact_integer_powers(self) -> None:
        self.assertEqual(self.pw("2", "3"), ("8", "....."))
        self.assertEqual(self.pw("2", "-1"), ("0.5", "....."))
        self.assertEqual(self.pw("2", "-3"), ("0.125", "....."))
        self.assertEqual(self.pw("-3", "3"), ("-27", "....."))
        self.assertEqual(self.pw("10", "2"), ("100", "....."))
        self.assertEqual(self.pw("10", "-3"), ("0.001", "....."))
        self.assertEqual(self.pw("2", "10", p=7), ("1024", "....."))

    def test_one_rounding_of_an_integer_power(self) -> None:
        # 2^10 = 1024 at three digits
        self.assertEqual(self.pw("2", "10"), ("1.02E+3", "x...."))
        self.assertEqual(self.pw("2", "10", rounding="down"), ("1.02E+3", "x...."))
        self.assertEqual(self.pw("2", "10", rounding="ceiling"), ("1.03E+3", "x...."))
        # 2^-30 = 9.31322574615478515625E-10
        self.assertEqual(self.pw("0.5", "30"), ("9.31E-10", "x...."))
        self.assertEqual(self.pw("0.5", "30", rounding="ceiling"), ("9.32E-10", "x...."))

    def test_irrational_roots(self) -> None:
        # sqrt 2 = 1.41421356..., sqrt 3 = 1.7320508...
        self.assertEqual(self.pw("2", "0.5"), ("1.41", "x...."))
        self.assertEqual(self.pw("2", "0.5", rounding="ceiling"), ("1.42", "x...."))
        self.assertEqual(self.pw("3", "0.5"), ("1.73", "x...."))
        self.assertEqual(self.pw("3", "0.5", rounding="ceiling"), ("1.74", "x...."))
        # 4^0.75 = 2^1.5 = 2.828427...
        self.assertEqual(self.pw("4", "0.75"), ("2.83", "x...."))

    def test_overflow(self) -> None:
        # 2^1000 is about 1.07E+301, above Emax = 99
        self.assertEqual(self.pw("2", "1000"), ("inf", "x.o.."))
        self.assertEqual(self.pw("2", "1000", rounding="down"), ("9.99E+99", "x.o.."))

    def test_invalid_and_nan(self) -> None:
        self.assertEqual(self.pw("-3", "0.5"), ("nan", "....i"))
        self.assertEqual(self.pw("NaN", "2"), ("nan", "....."))
        self.assertEqual(self.pw("sNaN", "2"), ("nan", "....i"))


class RenderTest(unittest.TestCase):
    def test_one_row(self) -> None:
        patches = (
            unittest.mock.patch.object(gen, "PAIRS", {"PI": [("2", "3")]}),
            unittest.mock.patch.object(gen, "CONTEXTS", [(3, 99)]),
            unittest.mock.patch.object(gen, "ROUNDINGS", {"half_even": gen.ROUNDINGS["half_even"]}),
        )
        for patch in patches:
            patch.start()
            self.addCleanup(patch.stop)
        lines = gen.render().split("\n")
        self.assertEqual(lines[0], "///|")
        self.assertEqual(lines[1], "// oracle-file: A")
        self.assertEqual(lines[2], "// producer: tools/generate_decimal_pow_route_rows.py (CPython `decimal`, libmpdec)")
        self.assertEqual(
            lines[-6],
            "fn pow_route_rows() -> Array[(String, Int32, Int32, String, String, String, String, String)] {",
        )
        self.assertEqual(lines[-5:], ["  [", ROW_LINE, "  ]", "}", ""])

    def test_table_size_from_the_loops(self) -> None:
        # the rows are not computed here (the PH rows are slow); only the hand-counted pair lists are checked:
        # PI 17, PT 11, PH 9, PN 12, PQ 5 pairs; 4 contexts; 5 rounding modes
        self.assertEqual([len(v) for v in gen.PAIRS.values()], [17, 11, 9, 12, 5])
        self.assertEqual(len(gen.CONTEXTS) * len(gen.ROUNDINGS), 20)


class CheckPathTest(unittest.TestCase):
    """The unified `--check` and write paths, in process, on a temporary file."""

    def setUp(self) -> None:
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.target = Path(directory.name) / "pow_route_rows_wbtest.mbt"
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
        self.assertEqual(out, f"generate_decimal_pow_route_rows.py: wrote 1 file, {self.target.stat().st_size} bytes\n")
        self.assertEqual(self.run_main("--check"), (0, "generate_decimal_pow_route_rows.py: 1 file matches\n", ""))

    def test_a_rewrapped_file_passes_and_a_changed_digit_fails(self) -> None:
        self.run_main()
        text = self.target.read_text(encoding="utf-8")
        self.target.write_text(text.replace(ROW_LINE, ROW_LINE.replace(", ", ",\n    ")), encoding="utf-8")
        self.assertEqual(self.run_main("--check")[0], 0)
        self.target.write_text(text.replace('"8"', '"9"'), encoding="utf-8")
        code, out, err = self.run_main("--check")
        self.assertEqual((code, out), (1, ""))
        self.assertEqual(
            err,
            f"generate_decimal_pow_route_rows.py: stale: {self.target}; run python3 tools/generate_decimal_pow_route_rows.py\n",
        )


if __name__ == "__main__":
    unittest.main()
