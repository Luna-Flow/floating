from __future__ import annotations

import contextlib
import decimal
import io
import tempfile
import unittest
import unittest.mock
from pathlib import Path

import generate_interchange_rows as gen

"""Tests of tools/generate_interchange_rows.py. Expected values are worked out by hand from IEEE 754-2019 3.5.2,
4.3.1, 7.4 and 7.5 (decimal32: p = 7, emax = 96, qmin = -101), not computed by the generator."""

ROW = ("1E0", "decimal32", "22500001", False, False, False)
ROW_LINE = '    ("1E0", "decimal32", "22500001", false, false, false),'
CHANGE_FROM, CHANGE_TO = '"22500001"', '"22500002"'


class TextTest(unittest.TestCase):
    def test_to_text(self) -> None:
        self.assertEqual(gen.to_text(750, -2), "750E-2")


class AllRowsTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.rows = gen.all_rows()

    def test_size(self) -> None:
        # per format: 29 values * 2 signs + 5 payloads * 2 signs * 2 kinds of NaN + 2 infinities = 80
        self.assertEqual(len(self.rows), 3 * 80)

    def test_the_first_finite_rows_of_decimal32(self) -> None:
        self.assertEqual([row[0] for row in self.rows[:4]], ["1E0", "-1E0", "750E-2", "-750E-2"])
        self.assertEqual({row[1] for row in self.rows[:80]}, {"decimal32"})
        self.assertEqual(self.rows[0][3:], (False, False, False))  # 1 is exact

    def test_overflow_one_decade_above_the_largest(self) -> None:
        row = self.rows[40]  # (1, emax + 1): 1E97 is above 9.999999E+96
        self.assertEqual((row[0], row[3:]), ("1E97", (True, True, False)))

    def test_underflow_to_zero_far_below_the_smallest(self) -> None:
        row = self.rows[56]  # (1, qmin - 5): 1E-106 is far below the smallest subnormal 1E-101
        self.assertEqual((row[0], row[3:]), ("1E-106", (True, False, True)))

    def test_nans_and_infinities(self) -> None:
        self.assertEqual([row[0] for row in self.rows[58:62]], ["NaN", "sNaN", "-NaN", "-sNaN"])
        self.assertEqual(self.rows[58][3:], (False, False, False))
        self.assertEqual([row[0] for row in self.rows[78:80]], ["Infinity", "-Infinity"])


class RenderTest(unittest.TestCase):
    def test_one_row(self) -> None:
        lines = gen.render([ROW]).split("\n")
        self.assertEqual(lines[:2], ["///|", "// oracle-file: A"])
        self.assertEqual(
            lines[-6:],
            ["fn interchange_rows() -> Array[(String, String, String, Bool, Bool, Bool)] {", "  [", ROW_LINE, "  ]", "}", ""],
        )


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
        self.assertEqual(self.run_main("--check"), (0, "generate_interchange_rows.py: 1 file matches\n", ""))

    def test_a_rewrapped_file_passes_and_a_changed_value_fails(self) -> None:
        self.run_main()
        text = self.target.read_text(encoding="utf-8")
        self.target.write_text(text.replace(ROW_LINE, ROW_LINE.replace(", ", ",\n    ")), encoding="utf-8")
        self.assertEqual(self.run_main("--check")[0], 0)
        self.target.write_text(text.replace(CHANGE_FROM, CHANGE_TO), encoding="utf-8")
        code, out, err = self.run_main("--check")
        self.assertEqual((code, out), (1, ""))
        self.assertEqual(err, f"generate_interchange_rows.py: stale: {self.target}; run python3 tools/generate_interchange_rows.py\n")


if __name__ == "__main__":
    unittest.main()
