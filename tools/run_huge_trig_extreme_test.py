#!/usr/bin/env python3

import json
import tempfile
import unittest
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

import run_huge_trig_extreme as runner


class FakeRun:
    """Stands in for `subprocess.run`: returns the canned process of each call, records the calls."""

    def __init__(self, *processes: SimpleNamespace) -> None:
        self.processes = list(processes)
        self.calls: list[tuple[list[str], dict]] = []

    def __call__(self, command, **options):
        self.calls.append((command, options))
        return self.processes.pop(0)


def process(returncode: int, payload: object = None, stderr: str = "") -> SimpleNamespace:
    stdout = "" if payload is None else json.dumps(payload)
    return SimpleNamespace(returncode=returncode, stdout=stdout, stderr=stderr)


class RunTablesTests(unittest.TestCase):
    def setUp(self) -> None:
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.base = Path(self.directory.name)
        # two data rows and a comment line: the table holds 2 rows
        (self.base / "t.txt").write_text("# header\nrow one\nrow two\n", encoding="utf-8")

    def run_one(self, fake: FakeRun) -> tuple[list[str], int]:
        return runner.run_tables(
            ["cli", "--x"], "native", ("t",),
            root=self.base, table_path=lambda name: self.base / f"{name}.txt", run=fake,
        )

    def test_a_clean_run_passes_and_calls_the_cli_on_the_table(self) -> None:
        fake = FakeRun(process(0, {"totalCases": 2, "failedIds": []}))
        lines, status = self.run_one(fake)
        self.assertEqual(status, 0)
        self.assertEqual(
            lines,
            ["t on native: {'table': 't', 'totalCases': 2, 'passedCases': 2, 'failedCases': 0, 'failedIds': []}"],
        )
        command, options = fake.calls[0]
        self.assertEqual(command, ["cli", "--x", "--backend", "mpfr", "--json", str(self.base / "t.txt")])
        self.assertEqual(options["cwd"], self.base)
        self.assertIs(options["check"], False)

    def test_a_failed_row_gives_status_1(self) -> None:
        fake = FakeRun(process(1, {"totalCases": 2, "failedIds": ["r1"]}))
        lines, status = self.run_one(fake)
        self.assertEqual(status, 1)
        self.assertIn("'failedCases': 1", lines[0])

    def test_a_row_count_that_differs_from_the_file_fails(self) -> None:
        lines, status = self.run_one(FakeRun(process(0, {"totalCases": 1, "failedIds": []})))
        self.assertEqual(status, 1)
        self.assertIn("executed 1 rows, expected 2", lines[0])

    def test_a_crash_of_the_cli_fails_with_its_message(self) -> None:
        lines, status = self.run_one(FakeRun(process(139, None, stderr="boom")))
        self.assertEqual(status, 1)
        self.assertIn("runner exited 139: boom", lines[0])

    def test_one_failure_keeps_the_status_but_every_table_is_run(self) -> None:
        (self.base / "u.txt").write_text("only\n", encoding="utf-8")
        fake = FakeRun(
            process(1, {"totalCases": 2, "failedIds": ["r1"]}),
            process(0, {"totalCases": 1, "failedIds": []}),
        )
        lines, status = runner.run_tables(
            ["cli"], "wasm", ("t", "u"),
            root=self.base, table_path=lambda name: self.base / f"{name}.txt", run=fake,
        )
        self.assertEqual(status, 1)
        self.assertEqual(len(lines), 2)
        self.assertTrue(lines[1].startswith("u on wasm: "))


class MainTests(unittest.TestCase):
    def test_main_prints_each_line_and_returns_the_status(self) -> None:
        with mock.patch.object(runner.random_differential, "conformance_cli", return_value=["c"]) as cli:
            with mock.patch.object(runner, "run_tables", return_value=(["a", "b"], 1)) as tables:
                out = StringIO()
                with redirect_stdout(out):
                    self.assertEqual(runner.main(["--target", "wasm"]), 1)
        cli.assert_called_once_with("wasm")
        self.assertEqual(tables.call_args.args, (["c"], "wasm", ("huge_trig_extreme",)))
        self.assertEqual(out.getvalue(), "a\nb\n")

    def test_an_unknown_target_is_an_argument_error(self) -> None:
        with mock.patch("sys.stderr", new=StringIO()):
            with self.assertRaises(SystemExit) as raised:
                runner.main(["--target", "fortran"])
        self.assertEqual(raised.exception.code, 2)


if __name__ == "__main__":
    unittest.main()
