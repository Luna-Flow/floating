"""Tests of `generate_decimal_div_range_rows.py`."""

from __future__ import annotations

import decimal
import unittest

import generate_decimal_div_range_rows as generator


class GeneratorTest(unittest.TestCase):
    def test_row_count(self) -> None:
        expected = len(generator.ISSUE_ROWS) + 4 * generator.ROWS_PER_OPERATOR
        self.assertEqual(len(generator.rows()), expected)

    def test_operands_stay_in_the_stored_range(self) -> None:
        for row in generator.rows():
            for text in (row.left, row.right):
                value = decimal.Decimal(text)
                exponent = value.as_tuple().exponent
                adjusted = value.adjusted()
                self.assertGreaterEqual(exponent, generator.TINY)
                self.assertLessEqual(adjusted, generator.EMAX)

    def test_issue_row_expected_values(self) -> None:
        context = generator.plain_context()
        first = generator.rows()[0]
        self.assertEqual(
            generator.expected(first, context), "4.9382715604938E-2147483632"
        )
        last = generator.rows()[7]
        self.assertEqual(generator.expected(last, context), "0E-2147483645")

    def test_special_values_are_spelled_as_the_library_does(self) -> None:
        self.assertEqual(generator.library_text(decimal.Decimal("Infinity")), "inf")
        self.assertEqual(generator.library_text(decimal.Decimal("-Infinity")), "-inf")



class CheckPathTest(unittest.TestCase):
    TABLE = '///|\nlet sweep_676_rows : Array[(String, String, String, String)] = [\n  ("/", "1", "2", "0.5"),\n]\n'

    def test_the_table_is_looked_for_in_the_committed_file(self) -> None:
        import contextlib
        import io
        import tempfile
        import unittest.mock
        from pathlib import Path

        with tempfile.TemporaryDirectory() as name:
            target = Path(name) / "div_range_wbtest.mbt"
            target.write_text("// header\n" + self.TABLE.replace(", ", ",\n    ") + '\ntest "t" {}\n', encoding="utf-8")
            with unittest.mock.patch.object(generator, "OUTPUT", target), unittest.mock.patch.object(generator, "table_text", lambda: self.TABLE):
                out, err = io.StringIO(), io.StringIO()
                with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
                    self.assertEqual(generator.main(["--check"]), 0)
                    target.write_text(target.read_text(encoding="utf-8").replace('"0.5"', '"0.6"'), encoding="utf-8")
                    self.assertEqual(generator.main(["--check"]), 1)
            self.assertEqual(out.getvalue(), "generate_decimal_div_range_rows.py: 1 file matches\n")
            self.assertEqual(err.getvalue(), f"generate_decimal_div_range_rows.py: stale: {target}; run python3 tools/generate_decimal_div_range_rows.py\n")


if __name__ == "__main__":
    unittest.main()
