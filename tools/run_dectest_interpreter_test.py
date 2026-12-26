#!/usr/bin/env python3

import importlib.util
import json
import tempfile
import unittest
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path
from unittest import mock


MODULE_PATH = Path(__file__).with_name("run_dectest_interpreter.py")
SPEC = importlib.util.spec_from_file_location("dectest_runner", MODULE_PATH)
RUNNER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(RUNNER)


class DecTestInterpreterRunnerTests(unittest.TestCase):
    def test_main_uses_decimal_gda_fetcher_directly(self):
        config = {"corpus": "official", "phases": []}
        manifest = {
            "corpora": {
                "official": {
                    "destination": ".tmp/official",
                    "url": "https://example.invalid/corpus.zip",
                    "sha256": "0" * 64,
                    "expectedDecTestFiles": 0,
                }
            }
        }
        with mock.patch.object(RUNNER, "load_json", side_effect=[config, manifest]):
            with mock.patch.object(
                RUNNER,
                "resolve_corpus",
                return_value=("official", RUNNER.REPO_ROOT / ".tmp/official"),
            ):
                with mock.patch.object(RUNNER, "ensure_available", return_value=0) as ensure:
                    with redirect_stdout(StringIO()):
                        self.assertEqual(RUNNER.main(["--plan"]), 0)
        self.assertIs(ensure.call_args.kwargs["fetcher"], RUNNER.fetch_decimal_corpora.main)
        self.assertEqual(ensure.call_args.kwargs["fetch_args"], ["official"])

    def test_phase_selection_preserves_prior_file_claims(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for name in ["add.decTest", "ddAdd.decTest", "base.decTest"]:
                (root / name).write_text("", encoding="utf-8")
            config = {
                "phases": [
                    {"name": "arithmetic", "include": ["*Add.decTest"]},
                    {"name": "remaining", "include": ["*.decTest"]},
                ]
            }
            phases = RUNNER.plan_phases(config, root, {"remaining"})
            self.assertEqual([path.name for path in phases[0]["files"]], ["base.decTest"])

    def test_worker_command_uses_interpreter_shards(self):
        command = RUNNER.worker_command(
            Path("gda-expr"),
            [Path("one.decTest")],
            4,
            2,
            "a1..a9",
            True,
        )
        self.assertIn("--shard-count", command)
        self.assertIn("4", command)
        self.assertIn("--shard-index", command)
        self.assertIn("2", command)
        self.assertIn("--strict-supported", command)

    def test_unknown_phase_is_rejected(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "add.decTest").write_text("", encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "unknown phase"):
                RUNNER.plan_phases(
                    {"phases": [{"name": "core", "include": ["*.decTest"]}]},
                    root,
                    {"missing"},
                )

    def test_aggregate_sums_shards_without_multiplying_total(self):
        first = {
            "totalCases": 8,
            "diagnosticCases": 1,
            "legacyConditionCases": 0,
            "unsupportedCases": 0,
            "execution": {
                "executableCases": 3,
                "passedCases": 3,
                "failedCases": 0,
                "skippedCases": 1,
                "failedIds": [],
            },
            "worker": {"elapsedSeconds": 0.2},
        }
        second = {
            "totalCases": 8,
            "diagnosticCases": 0,
            "legacyConditionCases": 0,
            "unsupportedCases": 0,
            "execution": {
                "executableCases": 4,
                "passedCases": 3,
                "failedCases": 1,
                "skippedCases": 0,
                "failedIds": ["x7"],
            },
            "worker": {"elapsedSeconds": 0.3},
        }
        summary = RUNNER.aggregate_phase("core", [Path("a")], [first, second])
        self.assertEqual(summary["totalCases"], 8)
        self.assertEqual(summary["executableCases"], 7)
        self.assertEqual(summary["passedCases"], 6)
        self.assertEqual(summary["failedIds"], ["x7"])


class DecTestPureFunctionTests(unittest.TestCase):
    def with_root(self, root: Path):
        return mock.patch.object(RUNNER, "REPO_ROOT", root.resolve())

    def test_repo_path_resolves_inside_and_refuses_outside_the_checkout(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            with self.with_root(root):
                self.assertEqual(RUNNER.repo_path("a/../b"), root / "b")
                self.assertEqual(RUNNER.repo_path("."), root)
                with self.assertRaisesRegex(ValueError, "path escapes repository: ../x"):
                    RUNNER.repo_path("../x")

    def test_resolve_corpus_takes_the_override_then_the_config_then_official(self):
        manifest = {"corpora": {"official": {"destination": "o"}, "extra": {"destination": "e"}}}
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            with self.with_root(root):
                self.assertEqual(RUNNER.resolve_corpus({}, manifest, ""), ("official", root / "o"))
                self.assertEqual(
                    RUNNER.resolve_corpus({"corpus": "extra"}, manifest, ""), ("extra", root / "e")
                )
                self.assertEqual(
                    RUNNER.resolve_corpus({"corpus": "extra"}, manifest, "official"),
                    ("official", root / "o"),
                )
                with self.assertRaisesRegex(ValueError, "unknown configured corpus: nope"):
                    RUNNER.resolve_corpus({}, manifest, "nope")

    def test_installed_corpus_ready_needs_the_stamp_and_every_file(self):
        spec = {"url": "u", "sha256": "s", "expectedDecTestFiles": 2}
        stamp = {"url": "u", "sha256": "s", "decTestFiles": 2}
        with tempfile.TemporaryDirectory() as directory:
            corpus = Path(directory) / "c"
            self.assertFalse(RUNNER.installed_corpus_ready(corpus, spec))  # no directory
            corpus.mkdir()
            self.assertFalse(RUNNER.installed_corpus_ready(corpus, spec))  # no stamp
            (corpus / ".corpus.json").write_text(json.dumps(stamp), encoding="utf-8")
            (corpus / "a.decTest").write_text("", encoding="utf-8")
            self.assertFalse(RUNNER.installed_corpus_ready(corpus, spec))  # one file of two
            (corpus / "b.decTest").write_text("", encoding="utf-8")
            self.assertTrue(RUNNER.installed_corpus_ready(corpus, spec))
            for key, wrong in (("url", "v"), ("sha256", "t"), ("decTestFiles", 3)):
                (corpus / ".corpus.json").write_text(
                    json.dumps({**stamp, key: wrong}), encoding="utf-8"
                )
                self.assertFalse(RUNNER.installed_corpus_ready(corpus, spec), key)
            (corpus / ".corpus.json").write_text("{not json", encoding="utf-8")
            self.assertFalse(RUNNER.installed_corpus_ready(corpus, spec))

    def test_a_file_that_no_phase_claims_is_an_error(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for name in ("add.decTest", "zzz.decTest"):
                (root / name).write_text("", encoding="utf-8")
            config = {"phases": [{"name": "arith", "include": ["add*"]}]}
            with self.assertRaisesRegex(ValueError, "leaves files unassigned: zzz.decTest"):
                RUNNER.plan_phases(config, root, set())

    def test_phase_patterns_ignore_case_and_files_sort_by_lowercase_name(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for name in ("Beta.decTest", "alpha.decTest"):
                (root / name).write_text("", encoding="utf-8")
            phases = RUNNER.plan_phases({"phases": [{"name": "all"}]}, root, set())
            self.assertEqual([p.name for p in phases[0]["files"]], ["alpha.decTest", "Beta.decTest"])
            upper = RUNNER.plan_phases({"phases": [{"name": "b", "include": ["BETA*"]}, {"name": "r"}]}, root, set())
            self.assertEqual([[p.name for p in ph["files"]] for ph in upper], [["Beta.decTest"], ["alpha.decTest"]])

    def test_worker_command_in_full_with_and_without_the_optional_parts(self):
        with tempfile.TemporaryDirectory() as directory:
            missing = Path(directory) / "none.tsv"
            present = Path(directory) / "dev.tsv"
            present.write_text("", encoding="utf-8")
            args = (Path("/x/gda"), [Path("a.decTest"), Path("b.decTest")], 3, 1, "", False)
            with mock.patch.object(RUNNER, "DEVIATIONS_PATH", missing):
                self.assertEqual(
                    RUNNER.worker_command(*args),
                    [str(args[0]), "--backend", "gda", "--json", "--shard-count", "3",
                     "--shard-index", "1", "a.decTest", "b.decTest"],
                )
            with mock.patch.object(RUNNER, "DEVIATIONS_PATH", present):
                self.assertEqual(
                    RUNNER.worker_command(Path("/x/gda"), [Path("a.decTest")], 3, 1, "a1", True),
                    [str(args[0]), "--backend", "gda", "--json", "--shard-count", "3",
                     "--shard-index", "1", "--cases", "a1", "--strict-supported",
                     "--deviations", str(present), "a.decTest"],
                )

    def test_read_deviations_skips_comments_and_pads_missing_columns(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "dev.tsv"
            path.write_text(
                "# comment\n\nc\tf\ti1\tcv\thv\nc2\tf2\ti2\tcv2\thv2\tdn\trest\n",
                encoding="utf-8",
            )
            with mock.patch.object(RUNNER, "DEVIATIONS_PATH", path):
                rows = RUNNER.read_deviations()
            self.assertEqual(
                rows,
                [
                    {"corpus": "c", "file": "f", "id": "i1", "corpus_value": "cv",
                     "held_value": "hv", "decnumber_value": "", "rests_on": ""},
                    {"corpus": "c2", "file": "f2", "id": "i2", "corpus_value": "cv2",
                     "held_value": "hv2", "decnumber_value": "dn", "rests_on": "rest"},
                ],
            )
            with mock.patch.object(RUNNER, "DEVIATIONS_PATH", Path(directory) / "absent.tsv"):
                self.assertEqual(RUNNER.read_deviations(), [])

    def test_sum_verdict_kinds_adds_by_name(self):
        self.assertEqual(
            RUNNER.sum_verdict_kinds([{"text": 2, "hex": 1}, {}, {"text": 3, "value": 4}]),
            {"text": 5, "hex": 1, "value": 4},
        )

    def test_aggregate_run_totals_the_phases_and_keeps_the_corpus_pin(self):
        def phase(name, executable, failed, unsupported, ids):
            return {
                "name": name, "files": 2, "selectedCases": executable + 1,
                "executableCases": executable, "passedCases": executable - failed,
                "failedCases": failed, "skippedCases": 1, "diagnosticCases": 0,
                "legacyConditionCases": 1, "unsupportedCases": unsupported,
                "failedIds": ids, "verdictKinds": {"text": executable},
            }

        report = RUNNER.aggregate_run(
            [phase("a", 10, 1, 0, ["x1"]), phase("b", 5, 0, 2, [])],
            1.23456, "official", {"sha256": "h", "expectedDecTestFiles": 4}, 3,
        )
        self.assertEqual(report["corpus"], {"name": "official", "sha256": "h", "expectedDecTestFiles": 4})
        self.assertEqual(report["jobs"], 3)
        self.assertEqual(
            report["summary"],
            {
                "files": 4, "selectedCases": 17, "executableCases": 15, "passedCases": 14,
                "failedCases": 1, "skippedCases": 2, "diagnosticCases": 0,
                "legacyConditionCases": 2, "unsupportedCases": 2, "failedIds": ["x1"],
                "verdictKinds": {"text": 15}, "elapsedSeconds": 1.235,
            },
        )

    def test_build_interpreter_rejects_a_missing_executable(self):
        with tempfile.TemporaryDirectory() as directory:
            missing = Path(directory) / "gda"
            with self.assertRaisesRegex(RuntimeError, "was not produced"):
                RUNNER.build_interpreter(missing)
            with mock.patch.object(RUNNER, "build_backend") as build:
                missing.write_text("", encoding="utf-8")
                RUNNER.build_interpreter(missing)  # a custom executable is never built
                build.assert_not_called()
                with mock.patch.object(RUNNER, "DEFAULT_EXECUTABLE", missing):
                    RUNNER.build_interpreter(missing)
                build.assert_called_once_with("gda")

    def test_run_worker_accepts_exit_0_and_1_and_rejects_the_rest(self):
        def completed(code, out):
            return mock.Mock(returncode=code, stdout=out, stderr="err")

        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory)
            with mock.patch.object(RUNNER.subprocess, "run", return_value=completed(1, '{"totalCases": 1}')):
                payload = RUNNER.run_worker("p", Path("x"), [], 2, 1, "", False, output)
            self.assertEqual(payload["worker"]["phase"], "p")
            self.assertEqual(payload["worker"]["shardIndex"], 1)
            self.assertEqual(payload["worker"]["exitCode"], 1)
            self.assertTrue((output / "p/shard-001.json").is_file())
            with mock.patch.object(RUNNER.subprocess, "run", return_value=completed(2, "")):
                with self.assertRaisesRegex(RuntimeError, r"p shard 0 failed to run \(2\)"):
                    RUNNER.run_worker("p", Path("x"), [], 2, 0, "", False, output)
            with mock.patch.object(RUNNER.subprocess, "run", return_value=completed(0, "not json")):
                with self.assertRaisesRegex(RuntimeError, "p shard 0 returned invalid JSON"):
                    RUNNER.run_worker("p", Path("x"), [], 2, 0, "", False, output)


class DecTestMainExitStatusTests(unittest.TestCase):
    def run_main(self, argv):
        err = StringIO()
        with mock.patch("sys.stderr", err), redirect_stdout(StringIO()):
            return RUNNER.main(argv), err.getvalue()

    def test_a_non_positive_job_count_is_status_2(self):
        for jobs in ("0", "-1"):
            code, err = self.run_main(["--jobs", jobs])
            self.assertEqual(code, 2)
            self.assertEqual(err, "dectest interpreter runner failed: --jobs must be positive\n")

    def test_smoke_with_fetch_is_status_2(self):
        code, err = self.run_main(["--smoke", "--fetch"])
        self.assertEqual(code, 2)
        self.assertIn("--fetch cannot be combined with --smoke", err)

    def test_smoke_without_build_needs_the_executable(self):
        code, err = self.run_main(["--smoke", "--no-build", "--interpreter", "/nonexistent/gda"])
        self.assertEqual(code, 2)
        self.assertIn("interpreter executable is missing", err)

    def test_smoke_returns_the_exit_status_of_the_interpreter_and_builds_its_command(self):
        with tempfile.TemporaryDirectory() as directory:
            exe = Path(directory) / "gda"
            exe.write_text("", encoding="utf-8")
            with mock.patch.object(RUNNER.subprocess, "run", return_value=mock.Mock(returncode=7)) as run:
                code, _ = self.run_main(
                    ["--smoke", "--no-build", "--interpreter", str(exe), "--json", "--cases", "a1", "--strict-supported"]
                )
            self.assertEqual(code, 7)
            self.assertEqual(
                run.call_args.args[0],
                [str(exe.resolve()), "--backend", "gda", "--json", "--strict-supported",
                 "--cases", "a1", str(RUNNER.REPO_ROOT / "testdata/decimal_gda/smoke.decTest")],
            )

    def test_a_failed_fetch_status_is_returned_unchanged(self):
        config = {"corpus": "official", "phases": []}
        manifest = {"corpora": {"official": {"destination": "d", "sha256": "s", "url": "u", "expectedDecTestFiles": 0}}}
        with mock.patch.object(RUNNER, "load_json", side_effect=[config, manifest]):
            with mock.patch.object(RUNNER, "ensure_available", return_value=9):
                code, _ = self.run_main([])
        self.assertEqual(code, 9)


if __name__ == "__main__":
    unittest.main()
