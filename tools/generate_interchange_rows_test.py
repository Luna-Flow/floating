from __future__ import annotations

import unittest

import generate_interchange_rows as gen
import table_test_support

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


class CheckPathTest(table_test_support.SingleTableTest):
    generator = gen
    row_line = ROW_LINE
    oracle_header = True

    def setUp(self) -> None:
        super().setUp()
        self.replace(gen, "all_rows", lambda: [ROW])

    def test_a_rewrapped_file_passes_and_a_changed_value_fails(self) -> None:
        self.check_rewrap_and_change(CHANGE_FROM, CHANGE_TO)


if __name__ == "__main__":
    unittest.main()
