import contextlib
import io
import os
import re
import signal
import unittest
import json
import subprocess
import tempfile
from contextlib import redirect_stdout
from pathlib import Path
from io import StringIO
from unittest.mock import patch

import run_ieee_decimal
import run_python_tests


class IeeeDecimalCorpusTests(unittest.TestCase):
    def test_split_fixture_test_keeps_every_test_and_the_prelude_once(self) -> None:
        source = "fn helper() -> Unit {\n}\n\ntest \"a\" {\n}\n\ntest \"b\" {\n}\n\ntest \"c\" {\n}\n"
        chunks = run_ieee_decimal.split_fixture_test(source, per_file=2)
        self.assertEqual(len(chunks), 2)
        self.assertTrue(chunks[0].startswith("fn helper()"))
        self.assertNotIn("fn helper()", chunks[1])
        joined = "".join(chunks)
        for name in ('"a"', '"b"', '"c"'):
            self.assertEqual(joined.count(name), 1)

    def test_plan_uses_unified_runner_shape(self) -> None:
        output = StringIO()
        with redirect_stdout(output):
            self.assertEqual(run_ieee_decimal.main(["--plan", "--target", "wasm"]), 0)
        plan = json.loads(output.getvalue())
        self.assertEqual(plan["runner"], "ieee-decimal-oracles")
        self.assertEqual(plan["targets"], ["wasm"])
        self.assertEqual(plan["checks"]["dpdDeclets"], 1024)
        self.assertEqual(plan["checks"]["certifiedElementaryOracle"], 3060)

    def test_json_report_uses_unified_summary_shape(self) -> None:
        checks = {
            "cases": 23,
            "operations": 36,
            "declets": 1024,
            "encodingBridge": 11,
            "staticExamples": 19,
            "elementaryOracle": 2784,
            "totalOrderPairs": 18816,
        }
        targets = [{"target": "native", "totalCases": 2, "passedCases": 2, "failedCases": 0, "exitCode": 0}]
        with tempfile.TemporaryDirectory() as directory, patch.object(
            run_ieee_decimal, "collect_corpus_checks", return_value=checks
        ), patch.object(
            run_ieee_decimal, "check_standard_excerpt", return_value=42
        ), patch.object(
            run_ieee_decimal, "decimal_oracles"
        ) as oracles, patch.object(
            run_ieee_decimal, "run_targets", return_value=targets
        ), patch.object(
            run_ieee_decimal, "run_row_tables", return_value=[]
        ):
            oracles.probe.return_value = {"exact-gmp-rational": {"available": True}}
            output = StringIO()
            with redirect_stdout(output):
                self.assertEqual(
                    run_ieee_decimal.main(["--json", "--output", directory]),
                    0,
                )
            report = json.loads(output.getvalue())
            self.assertEqual(report["runner"], "ieee-decimal-oracles")
            self.assertEqual(report["summary"]["failedCases"], 0)
            self.assertTrue((Path(directory) / "summary.json").exists())

    def test_smoke_skips_the_full_row_table_and_full_gate_runs_it(self) -> None:
        checks = {"cases": 23, "operations": 36, "declets": 1024, "encodingBridge": 11,
                  "staticExamples": 19, "elementaryOracle": 3060, "totalOrderPairs": 18816}
        targets = [{"target": "native", "totalCases": 2, "passedCases": 2, "failedCases": 0, "exitCode": 0}]
        table = [{"target": "native", "table": "pi_inverse", "totalCases": 9691,
                  "passedCases": 9691, "failedCases": 0, "failedIds": []}]
        for smoke, expected_calls in ((True, 0), (False, 1)):
            with tempfile.TemporaryDirectory() as directory, patch.object(
                run_ieee_decimal, "collect_corpus_checks", return_value=checks
            ), patch.object(run_ieee_decimal, "check_standard_excerpt", return_value=42), patch.object(
                run_ieee_decimal, "decimal_oracles"
            ) as oracles, patch.object(
                run_ieee_decimal, "run_targets", return_value=targets
            ), patch.object(
                run_ieee_decimal, "run_row_tables", return_value=table
            ) as runner:
                oracles.probe.return_value = {}
                arguments = ["--json", "--output", directory] + (["--smoke"] if smoke else [])
                output = StringIO()
                with redirect_stdout(output):
                    self.assertEqual(run_ieee_decimal.main(arguments), 0)
                self.assertEqual(runner.call_count, expected_calls)
                report = json.loads(output.getvalue())
                self.assertEqual(len(report["rowTables"]), expected_calls)

    def test_failed_row_table_fails_the_gate(self) -> None:
        checks = {"cases": 1, "operations": 1, "declets": 1, "encodingBridge": 1,
                  "staticExamples": 1, "elementaryOracle": 1, "totalOrderPairs": 1}
        targets = [{"target": "native", "totalCases": 2, "passedCases": 2, "failedCases": 0, "exitCode": 0}]
        table = [{"target": "js", "table": "pi_inverse", "totalCases": 10,
                  "passedCases": 9, "failedCases": 1, "failedIds": ["pi_inverse-00003"]}]
        report = run_ieee_decimal._report(checks, 42, targets, {}, 1.0, table)
        self.assertEqual(report["summary"]["failedCases"], 1)
        self.assertEqual(report["summary"]["failedIds"], ["pi_inverse@js"])

    def test_checked_in_corpus(self) -> None:
        cases, operations, declets = run_ieee_decimal.check_corpus()
        self.assertEqual(cases, 23)
        self.assertEqual(operations, 36)
        self.assertEqual(declets, 1024)

    def test_standard_excerpt_is_checked_against_decimal_context(self) -> None:
        self.assertEqual(run_ieee_decimal.check_standard_excerpt(), 42)

    def test_dpd_bid_bridge_round_trips_checked_cases(self) -> None:
        self.assertEqual(run_ieee_decimal.check_encoding_bridge(), 11)

    def test_conformance_matrix_is_explicit(self) -> None:
        required, recommended = run_ieee_decimal.check_conformance_matrix()
        self.assertGreaterEqual(required, 15)
        self.assertGreaterEqual(recommended, 8)

    def test_all_dpd_declets_round_trip(self) -> None:
        redundant = 0
        for code in range(1024):
            digits = run_ieee_decimal.dpd_decode(code)
            if run_ieee_decimal.dpd_encode(*digits) != code:
                redundant += 1
        self.assertEqual(redundant, 24)

    def test_runner_rejects_unknown_target(self) -> None:
        with self.assertRaises(run_ieee_decimal.CorpusError):
            run_ieee_decimal.run_targets(["llvm"])

    def test_target_sums_executed_cases_across_both_summary_formats_and_streams(self) -> None:
        process = subprocess.CompletedProcess(
            ["moon", "test"],
            0,
            stdout="Total tests: 5, passed: 2, failed: 1, skipped: 2.",
            stderr="Total tests: 4, passed: 4, failed: 0.\r\n",
        )
        self.assertEqual(
            run_ieee_decimal._target_result("native", process),
            {"target": "native", "totalCases": 7, "passedCases": 6, "failedCases": 1, "exitCode": 0},
        )

    def test_target_requires_a_summary(self) -> None:
        process = subprocess.CompletedProcess(["moon", "test"], 0, stdout="Finished.", stderr="")
        with self.assertRaisesRegex(run_ieee_decimal.CorpusError, "no summary for target native"):
            run_ieee_decimal._target_result("native", process)

    def test_a_pass_cannot_mask_an_empty_or_invalid_summary(self) -> None:
        good = "Total tests: 2, passed: 2, failed: 0."
        for bad in (
            "Total tests: 0, passed: 0, failed: 0.",
            "Total tests: 3, passed: 0, failed: 0, skipped: 3.",
            "Total tests: 3, passed: 2, failed: 0.",
            "Total tests: 2, passed: 2, failed: 0, skipped: 1.",
            "Total tests: 2, passed: 2, failed: 0, skipped: ?.",
            "Total tests: 2, passed: 2, failed: 0. trailing text",
        ):
            for output in (bad, bad + "\n" + good, good + "\n" + bad):
                with self.subTest(output=output), self.assertRaisesRegex(run_ieee_decimal.CorpusError, "native"):
                    process = subprocess.CompletedProcess(["moon", "test"], 0, stdout=output, stderr="")
                    run_ieee_decimal._target_result("native", process)

    def test_target_preserves_a_nonzero_exit_with_or_without_a_usable_summary(self) -> None:
        for output in ("", "Total tests: invalid", "Total tests: 1, passed: 0, failed: 1."):
            with self.subTest(output=output):
                process = subprocess.CompletedProcess(["moon", "test"], 3, stdout=output, stderr="backend failure")
                self.assertEqual(
                    run_ieee_decimal._target_result("wasm", process),
                    {"target": "wasm", "totalCases": 1, "passedCases": 0, "failedCases": 1, "exitCode": 3},
                )

    def test_target_process_failure_cannot_report_as_pass(self) -> None:
        process = subprocess.CompletedProcess(
            ["moon", "test"],
            2,
            stdout="Total tests: 2, passed: 2, failed: 0.\n",
            stderr="backend failure",
        )
        result = run_ieee_decimal._target_result("wasm", process)
        self.assertEqual(result["passedCases"], 2)
        self.assertEqual(result["failedCases"], 1)
        self.assertEqual(result["totalCases"], 3)

    def test_generated_count_survives_splitting(self) -> None:
        source = run_ieee_decimal.render_moon_fixture_test()
        chunks = run_ieee_decimal.split_fixture_test(source)
        self.assertGreater(len(chunks), 1)
        self.assertEqual(
            run_ieee_decimal.count_generated_tests(chunks),
            source.count("\ntest ") + source.startswith("test "),
        )

    def test_executed_count_must_equal_generated_count(self) -> None:
        ok = {"target": "js", "totalCases": 288, "passedCases": 288, "failedCases": 0, "exitCode": 0}
        self.assertEqual(run_ieee_decimal.check_executed_count(ok, 288), ok)
        for executed in (287, 289):
            short = {**ok, "totalCases": executed, "passedCases": executed}
            checked = run_ieee_decimal.check_executed_count(short, 288)
            self.assertEqual(checked["failedCases"], 1)
            self.assertNotEqual(checked["exitCode"], 0)

    def test_skipped_cases_cannot_satisfy_the_generated_count(self) -> None:
        process = subprocess.CompletedProcess(
            ["moon", "test"], 0, stdout="Total tests: 5, passed: 4, failed: 0, skipped: 1.\n", stderr=""
        )
        checked = run_ieee_decimal.check_executed_count(run_ieee_decimal._target_result("js", process), 5)
        self.assertEqual(checked["countMismatch"], {"expected": 5, "executed": 4})
        self.assertEqual(checked["failedCases"], 1)
        self.assertNotEqual(checked["exitCode"], 0)

    def temporary_root(self) -> tuple[tempfile.TemporaryDirectory[str], Path]:
        directory = tempfile.TemporaryDirectory()
        root = Path(directory.name)
        (root / "library/src/decimal").mkdir(parents=True)
        (root / "library/moon.mod").write_text('name = "Luna-Flow/floating"\n\nversion = "1.2.3"\n', encoding="utf-8")
        return directory, root

    @contextlib.contextmanager
    def no_write_to_the_real_tree(self) -> "contextlib.AbstractContextManager[None]":  # type: ignore[type-arg]
        # A test never writes into the real tree (#417). This is checked on what this process
        # does (the recorder of `run_python_tests`), not by looking at the tree: another stage of
        # the quick gate writes the same generated files there while these tests run (the IEEE
        # smoke, in the moon lane), so a file in the tree says nothing about this test.
        with run_python_tests.record_protected_writes() as hits:
            yield
        self.assertEqual(hits, [])

    def test_run_targets_runs_only_generated_files(self) -> None:
        calls: list[tuple[list[str], object]] = []

        def fake_run(command: list[str], **kwargs: object) -> subprocess.CompletedProcess[str]:
            calls.append((command, kwargs.get("cwd")))
            total = run_ieee_decimal.count_generated_tests(
                run_ieee_decimal.split_fixture_test(run_ieee_decimal.render_moon_fixture_test())
            )
            return subprocess.CompletedProcess(
                command, 0, stdout=f"Total tests: {total}, passed: {total}, failed: 0.\n", stderr=""
            )

        directory, root = self.temporary_root()
        (root / "tooling/src").mkdir(parents=True)

        def sources() -> list[str]:
            return sorted(str(path) for base in ("library/src", "tooling/src") for path in (root / base).rglob("*"))

        before = sources()
        with directory, patch.object(run_ieee_decimal.subprocess, "run", fake_run), self.no_write_to_the_real_tree():
            results = run_ieee_decimal.run_targets(["native"], generated_only=True, root=root)
            # nothing is written below `library/src` or `tooling/src`: the smoke has its own workspace
            self.assertEqual(sources(), before)
            scratch = root / run_ieee_decimal.SCRATCH_DIRECTORY
            files = sorted((scratch / run_ieee_decimal.SCRATCH_PACKAGE).glob("ieee_corpus_generated_*_test.mbt"))
        self.assertEqual(results[0]["failedCases"], 0)
        command, cwd = calls[0]
        self.assertEqual(cwd, scratch)  # moon scans the scratch workspace, not the repository
        self.assertIn(run_ieee_decimal.SCRATCH_PACKAGE, command)
        self.assertNotIn("library/src/decimal", command)
        self.assertIn("--no-parallelize", command)
        self.assertTrue(files)

    def test_the_smoke_fails_when_the_executed_count_differs_from_the_generated_count(self) -> None:
        def fake_run(command: list[str], **_: object) -> subprocess.CompletedProcess[str]:
            return subprocess.CompletedProcess(command, 0, stdout="Total tests: 5, passed: 5, failed: 0.\n", stderr="")

        directory, root = self.temporary_root()
        with directory, patch.object(run_ieee_decimal.subprocess, "run", fake_run):
            results = run_ieee_decimal.run_targets(["native"], generated_only=True, root=root)
        self.assertGreater(results[0]["failedCases"], 0)
        self.assertIn("countMismatch", results[0])

    def test_the_scratch_workspace_names_the_library_module_and_one_black_box_package(self) -> None:
        directory, root = self.temporary_root()
        with directory:
            scratch = run_ieee_decimal.write_scratch_workspace(root, ["test \"a\" {\n}\n", "test \"b\" {\n}\n"])
            stale = scratch / run_ieee_decimal.SCRATCH_PACKAGE / "ieee_corpus_generated_07_test.mbt"
            stale.write_text("old", encoding="utf-8")
            run_ieee_decimal.write_scratch_workspace(root, ["test \"a\" {\n}\n"])
            self.assertFalse(stale.exists())
            workspace = (scratch / "moon.work").read_text(encoding="utf-8")
            library = json.loads(workspace.splitlines()[1].strip().removesuffix(","))
            self.assertEqual(library, (root.resolve() / "library").as_posix())
            self.assertIn('"Luna-Flow/floating@1.2.3"', (scratch / "gen/moon.mod").read_text(encoding="utf-8"))
            pkg = (scratch / run_ieee_decimal.SCRATCH_PACKAGE / "moon.pkg").read_text(encoding="utf-8")
            self.assertIn('"Luna-Flow/floating/decimal" @decimal', pkg)
            self.assertIn('for "test"', pkg)
            names = [path.name for path in (scratch / run_ieee_decimal.SCRATCH_PACKAGE).glob("*_test.mbt")]
            self.assertEqual(names, ["ieee_corpus_generated_00_test.mbt"])
            self.assertEqual(list((root / "library/src/decimal").iterdir()), [])

    def test_public_names_are_qualified_outside_string_literals_only(self) -> None:
        source = 'let c = DecimalContext::decimal32()\nlet d = Decimal::from_string("Decimal DecimalFlags \\" Decimal").unwrap()\n'
        self.assertEqual(
            run_ieee_decimal.qualify_public_names(source),
            'let c = @decimal.DecimalContext::decimal32()\nlet d = @decimal.Decimal::from_string("Decimal DecimalFlags \\" Decimal").unwrap()\n',
        )

    def test_the_tail_after_the_last_string_literal_is_qualified_too(self) -> None:
        source = 'let a = "text"\nlet d = Decimal::from_int(1)\nlet c = DecimalContext::decimal64()\n'
        self.assertEqual(
            run_ieee_decimal.qualify_public_names(source),
            'let a = "text"\nlet d = @decimal.Decimal::from_int(1)\nlet c = @decimal.DecimalContext::decimal64()\n',
        )
        self.assertEqual(run_ieee_decimal.qualify_public_names("let d = Decimal::zero()"), "let d = @decimal.Decimal::zero()")

    def test_every_generated_type_name_is_qualified(self) -> None:
        qualified = run_ieee_decimal.qualify_public_names(run_ieee_decimal.render_moon_fixture_test())
        code = run_ieee_decimal.MOON_STRING_LITERAL.sub('""', qualified)
        self.assertEqual(re.findall(r"(?<!@decimal\.)\bDecimal(?:Context|Flags|RoundingMode|InterchangeFormat|InterchangeEncoding)?\b", code), [])

    def test_wasm_linker_default_is_local_to_the_test_process(self) -> None:
        key = "MOON_SEPARATE_COMPILATION"
        result = subprocess.CompletedProcess(["moon"], 0, stdout="Total tests: 1, passed: 1, failed: 0.", stderr="")
        with patch.dict(os.environ, {"SENTINEL": "preserved"}), patch.object(
            run_ieee_decimal.subprocess, "run", return_value=result
        ) as run:
            os.environ.pop(key, None)
            for target in ("wasm", "wasm-gc", "native", "js"):
                with self.subTest(target=target):
                    run_ieee_decimal._test_package(Path("work"), "gen/src", target)
                    child = run.call_args.kwargs["env"]
                    self.assertEqual(child.get(key), "0" if target == "wasm" else None)
                    self.assertEqual(child["SENTINEL"], "preserved")
                    self.assertNotIn(key, os.environ)
            for override, expected in (("", "0"), ("1", "1")):
                os.environ[key] = override
                run_ieee_decimal._test_package(Path("work"), "library/src/decimal", "wasm")
                self.assertEqual(run.call_args.kwargs["env"][key], expected)
                self.assertEqual(os.environ[key], override)

    def test_fixture_link_failure_reports_the_cause(self) -> None:
        result = subprocess.CompletedProcess(["moon"], 1, stdout="", stderr="Error: failed to link\n" + "a" * 2000)
        errors = io.StringIO()
        with patch.object(run_ieee_decimal.subprocess, "run", return_value=result), contextlib.redirect_stderr(errors):
            counts = run_ieee_decimal._test_package(Path("work"), "library/src/decimal", "wasm")
        self.assertEqual(counts["failedCases"], 1)
        self.assertIn("Error: failed to link", errors.getvalue())
        self.assertNotIn("a" * 301, errors.getvalue())

    def test_full_run_keeps_whole_package_on_every_target(self) -> None:
        calls: list[list[str]] = []

        def fake_run(command: list[str], **kwargs: object) -> subprocess.CompletedProcess[str]:
            calls.append(command)
            self.assertEqual(kwargs.get("cwd"), root)  # moon scans the temporary root, not the real tree
            summary = "Total tests: 518, passed: 518, failed: 0."
            if "native" in command:
                summary = "Total tests: 519, passed: 518, failed: 0, skipped: 1."
            return subprocess.CompletedProcess(command, 0, stdout=summary, stderr="")

        directory, root = self.temporary_root()
        with directory, patch.object(run_ieee_decimal.subprocess, "run", fake_run), self.no_write_to_the_real_tree():
            results = run_ieee_decimal.run_targets(["native", "js"], root=root)
        self.assertEqual([r["totalCases"] for r in results], [518, 518])
        self.assertTrue(all("library/src/decimal" in call for call in calls))

    def test_files_left_by_an_interrupted_run_are_removed_not_fatal(self) -> None:
        directory, root = self.temporary_root()
        with directory:
            decimal_directory = root / "library/src/decimal"
            stale = decimal_directory / "ieee_corpus_generated_99_wbtest.mbt"
            stale.write_text("stale", encoding="utf-8")
            kept = decimal_directory / "ordinary_wbtest.mbt"
            kept.write_text("kept", encoding="utf-8")

            def fake_run(command: list[str], **_: object) -> subprocess.CompletedProcess[str]:
                self.assertFalse(stale.exists())
                return subprocess.CompletedProcess(command, 0, stdout="Total tests: 1, passed: 1, failed: 0.\n", stderr="")

            with patch.object(run_ieee_decimal.subprocess, "run", fake_run), contextlib.redirect_stderr(io.StringIO()) as notice:
                run_ieee_decimal.run_targets(["native"], root=root)
            self.assertIn("removed 1 generated IEEE fixture files", notice.getvalue())
            self.assertEqual(sorted(path.name for path in decimal_directory.iterdir()), ["ordinary_wbtest.mbt"])

    def test_a_sigterm_still_removes_the_generated_files(self) -> None:
        directory, root = self.temporary_root()
        with directory:
            previous = signal.getsignal(signal.SIGTERM)

            def fake_run(command: list[str], **_: object) -> subprocess.CompletedProcess[str]:
                self.assertEqual(len(list((root / "library/src/decimal").glob(run_ieee_decimal.GENERATED_FIXTURE_GLOB))) > 0, True)
                signal.raise_signal(signal.SIGTERM)
                raise AssertionError("the SIGTERM handler should have exited")

            with patch.object(run_ieee_decimal.subprocess, "run", fake_run):
                with self.assertRaises(SystemExit) as raised:
                    run_ieee_decimal.run_targets(["native"], root=root)
            self.assertEqual(raised.exception.code, 143)
            self.assertEqual(list((root / "library/src/decimal").iterdir()), [])
            self.assertIs(signal.getsignal(signal.SIGTERM), previous)

    def test_format_context_uses_normal_exponent_bounds(self) -> None:
        self.assertEqual(run_ieee_decimal.decimal_context("decimal32").Emin, -95)
        self.assertEqual(run_ieee_decimal.decimal_context("decimal64").Emin, -383)
        self.assertEqual(run_ieee_decimal.decimal_context("decimal128").Emin, -6143)

    def test_fixture_rejects_flag_drift(self) -> None:
        source = run_ieee_decimal.FIXTURE_ROOT / "decimal32_dpd.json"
        fixture = json.loads(source.read_text(encoding="utf-8"))
        fixture["operations"][0]["flags"] = ["Inexact"]
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / source.name
            path.write_text(json.dumps(fixture), encoding="utf-8")
            with self.assertRaisesRegex(run_ieee_decimal.CorpusError, "expected flags"):
                run_ieee_decimal.check_fixture(path, {"format": "decimal32", "encoding": "DPD"})

    def test_fixture_rejects_case_drift(self) -> None:
        source = run_ieee_decimal.FIXTURE_ROOT / "decimal32_bid.json"
        fixture = json.loads(source.read_text(encoding="utf-8"))
        fixture["cases"][0]["coefficient"] = "1"
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / source.name
            path.write_text(json.dumps(fixture), encoding="utf-8")
            with self.assertRaisesRegex(run_ieee_decimal.CorpusError, "decoded coefficient"):
                run_ieee_decimal.check_fixture(path, {"format": "decimal32", "encoding": "BID"})


if __name__ == "__main__":
    unittest.main()
