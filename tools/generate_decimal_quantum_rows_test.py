from __future__ import annotations

import contextlib
import io
import tempfile
import unittest
import unittest.mock
from pathlib import Path

import generate_decimal_quantum_rows as gen

"""Tests of tools/generate_decimal_quantum_rows.py. Expected values are worked out by hand from IEEE 754-2019
5.3.2 (quantum(x) = 1 x 10^q for the exponent q of x) and the text format of `Decimal::to_string`."""

TABLE = '///|\nlet quantum_rows : Array[(String, String)] = [\n  ("1E0", "1"),\n]\n'


class TextTest(unittest.TestCase):
    def test_operand_text_and_exponent(self) -> None:
        self.assertEqual(gen.operand_text("-", "5", 7), "-5E7")
        self.assertEqual(gen.operand_text("", "123", -5), "123E-5")
        self.assertEqual(gen.exponent_of("-123E-5"), -5)
        self.assertEqual(gen.exponent_of("5E+7"), 7)

    def test_quantum_text(self) -> None:
        self.assertEqual(gen.quantum_text(0), "1")
        self.assertEqual(gen.quantum_text(-2), "0.01")
        self.assertEqual(gen.quantum_text(2), "1E+2")
        self.assertEqual(gen.quantum_text(-6176), "1E-6176")


class RowsTest(unittest.TestCase):
    def test_size_and_first_rows(self) -> None:
        rows = gen.finite_rows()
        # 7 coefficients * 19 exponents * 2 signs (none is above the largest adjusted exponent), then 2 * 5 zeros
        self.assertEqual(len(rows), 7 * 19 * 2 + 10)
        self.assertEqual(rows[0], ("1E0", "1"))
        self.assertEqual(rows[1], ("-1E0", "1"))
        self.assertEqual(rows[2], ("1E1", "1E+1"))
        self.assertEqual(rows[-1], ("-0E6111", "1E+6111"))

    def test_table_text(self) -> None:
        text = gen.table_text()
        self.assertTrue(text.startswith('///|\nlet quantum_rows : Array[(String, String)] = [\n  ("1E0", "1"),\n'))
        self.assertTrue(text.endswith("]\n"))

    def test_the_versions_comment_names_the_interpreter(self) -> None:
        self.assertRegex(gen.versions_comment(), r"^// generated with Python \d+\.\d+\.\d+, libmpdec \S+\n$")


class CheckPathTest(unittest.TestCase):
    def setUp(self) -> None:
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.target = Path(directory.name) / "quantum_ctx_wbtest.mbt"
        for patch in (
            unittest.mock.patch.object(gen, "OUTPUT", self.target),
            unittest.mock.patch.object(gen, "table_text", lambda: TABLE),
            unittest.mock.patch.object(gen, "versions_comment", lambda: "// generated with Python 3, libmpdec 4\n"),
        ):
            patch.start()
            self.addCleanup(patch.stop)

    def run_main(self, *argv: str) -> tuple[int, str, str]:
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = gen.main(list(argv))
        return code, out.getvalue(), err.getvalue()

    def test_the_default_prints_the_table_and_writes_nothing(self) -> None:
        code, out, _ = self.run_main()
        self.assertEqual((code, out), (0, "// generated with Python 3, libmpdec 4\n" + TABLE))
        self.assertFalse(self.target.exists())

    def test_check_finds_the_table_in_a_larger_file(self) -> None:
        self.target.write_text('// header\n\n' + TABLE + '\ntest "t" { assert_eq(1, 1) }\n', encoding="utf-8")
        self.assertEqual(self.run_main("--check"), (0, "generate_decimal_quantum_rows.py: 1 file matches\n", ""))

    def test_check_fails_on_a_changed_row(self) -> None:
        self.target.write_text(TABLE.replace('"1"', '"2"'), encoding="utf-8")
        code, out, err = self.run_main("--check")
        self.assertEqual((code, out), (1, ""))
        self.assertEqual(err, f"generate_decimal_quantum_rows.py: stale: {self.target}; run python3 tools/generate_decimal_quantum_rows.py\n")


if __name__ == "__main__":
    unittest.main()
