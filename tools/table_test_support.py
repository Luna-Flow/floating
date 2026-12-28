"""Exercise a single MoonBit table through its real CLI with a small, hand-written fixture.

Import this module (not the base class) so unittest discovers only the concrete
cases. Keep expected rows and the choice of which field to corrupt in each test.
"""

from __future__ import annotations

import contextlib
import io
import tempfile
import unittest
from pathlib import Path
from types import ModuleType
from unittest.mock import patch


class SingleTableTest(unittest.TestCase):
    generator: ModuleType
    row_line: str
    expected_text: str | None = None
    progress = ""
    oracle_header = False

    def setUp(self) -> None:
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.tool = self.generator.__name__ + ".py"
        self.target = Path(directory.name) / self.generator.OUTPUT.name
        self.replace(self.generator, "OUTPUT", self.target)

    def replace(self, module: ModuleType, name: str, value: object) -> None:
        replacement = patch.object(module, name, value)
        replacement.start()
        self.addCleanup(replacement.stop)

    def run_main(self, *argv: str) -> tuple[int, str, str]:
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = self.generator.main(list(argv))
        return code, out.getvalue(), err.getvalue()

    def test_write_then_check(self) -> None:
        code, out, err = self.run_main()
        self.assertEqual((code, err), (0, self.progress))
        text = self.target.read_text(encoding="utf-8")
        if self.expected_text is not None:
            self.assertEqual(text, self.expected_text)
        if self.oracle_header:
            self.assertEqual(text.splitlines()[:2], ["///|", "// oracle-file: A"])
        self.assertIn(self.row_line, text.splitlines())
        self.assertEqual(out, f"{self.tool}: wrote 1 file, {self.target.stat().st_size} bytes\n")
        self.assertEqual(self.run_main("--check"), (0, f"{self.tool}: 1 file matches\n", self.progress))

    def assert_stale(self) -> None:
        message = f"{self.tool}: stale: {self.target}; run python3 tools/{self.tool}\n"
        self.assertEqual(self.run_main("--check"), (1, "", self.progress + message))

    def test_a_missing_file_is_stale(self) -> None:
        self.assert_stale()

    def check_rewrap_and_change(self, before: str, after: str) -> None:
        self.assertEqual(self.run_main()[0], 0)
        text = self.target.read_text(encoding="utf-8")
        wrapped = text.replace(self.row_line, self.row_line.replace(", ", ",\n      "))
        self.assertNotEqual(wrapped, text)
        self.target.write_text(wrapped, encoding="utf-8")
        self.assertEqual(self.run_main("--check"), (0, f"{self.tool}: 1 file matches\n", self.progress))
        self.assertIn(before, self.row_line)
        self.target.write_text(text.replace(before, after), encoding="utf-8")
        self.assert_stale()
