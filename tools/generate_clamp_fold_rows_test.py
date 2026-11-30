from __future__ import annotations

import contextlib
import decimal
import io
import tempfile
import unittest
import unittest.mock
from pathlib import Path

import generate_clamp_fold_rows as gen

"""Tests of tools/generate_clamp_fold_rows.py. Expected values are worked out by hand from the General Decimal
Arithmetic specification (quantize, clamp = 1 folds a large exponent of a zero down), not computed by the generator."""

ROW = ("small", "0", -1, "0.0", ".....")
ROW_LINE = '  ("small", "0", -1, "0.0", "....."),'
CHANGE_FROM, CHANGE_TO = '"0.0"', '"0.1"'


class TargetsTest(unittest.TestCase):
    def test_targets_of_the_small_context(self) -> None:
        # p = 5, emin = -2, emax = 3: top = emax - p + 1 = -1; etiny = emin - p + 1 = -6
        self.assertEqual(gen.targets(5, -2, 3), [-6, -1, 0, 1, -3, -2, -1, 0, 1, 1, 2, 3, 4])


class QuantizeZeroTest(unittest.TestCase):
    def test_a_zero_keeps_its_sign_and_takes_the_target(self) -> None:
        self.assertEqual(gen.quantize_zero(5, -2, 3, "0", -1), ("0.0", "....."))
        self.assertEqual(gen.quantize_zero(5, -2, 3, "-0", -1), ("-0.0", "....."))
        self.assertEqual(gen.quantize_zero(5, -2, 3, "0E+5", -3), ("0.000", "....."))

    def test_a_large_exponent_is_folded_down_and_clamped(self) -> None:
        # exponent 3 > emax - p + 1 = -1: with clamp = 1 the zero is 0E-1 and Clamped is raised
        self.assertEqual(gen.quantize_zero(5, -2, 3, "0", 3), ("0.0", "....c"))
        self.assertEqual(gen.quantize_zero(5, -2, 3, "-0", 0), ("-0.0", "....c"))  # 0 > -1 as well


class AllRowsTest(unittest.TestCase):
    def test_size_and_first_row(self) -> None:
        rows = gen.all_rows()
        self.assertEqual(len(rows), 4 * 5 * 13)  # contexts, zeros, targets
        self.assertEqual(rows[0][:3], ("decimal32", "0", -101))  # etiny of decimal32 = -95 - 7 + 1 = -101


class RenderTest(unittest.TestCase):
    def test_one_row(self) -> None:
        lines = gen.render([ROW]).split("\n")
        self.assertEqual(lines[:2], ["///|", "// oracle-file: A"])
        self.assertEqual(lines[7:], ["", "///|", "let clamp_fold_rows : Array[(String, String, Int32, String, String)] = [", ROW_LINE, "]", ""])


class CheckPathTest(unittest.TestCase):
    """The unified `--check` and write paths, in process, on a temporary file."""

    def setUp(self) -> None:
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.target = Path(directory.name) / "rows_wbtest.mbt"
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
        self.assertEqual(self.run_main()[0], 0)
        written = self.target.read_text(encoding="utf-8").split("\n")
        self.assertEqual(written[:2], ["///|", "// oracle-file: A"])
        self.assertIn(ROW_LINE, written)
        self.assertEqual(self.run_main("--check"), (0, "generate_clamp_fold_rows.py: 1 file matches\n", ""))

    def test_a_rewrapped_file_passes_and_a_changed_value_fails(self) -> None:
        self.run_main()
        text = self.target.read_text(encoding="utf-8")
        self.target.write_text(text.replace(ROW_LINE, ROW_LINE.replace(", ", ",\n    ")), encoding="utf-8")
        self.assertEqual(self.run_main("--check")[0], 0)
        self.target.write_text(text.replace(CHANGE_FROM, CHANGE_TO), encoding="utf-8")
        code, out, err = self.run_main("--check")
        self.assertEqual((code, out), (1, ""))
        self.assertEqual(err, f"generate_clamp_fold_rows.py: stale: {self.target}; run python3 tools/generate_clamp_fold_rows.py\n")


if __name__ == "__main__":
    unittest.main()
