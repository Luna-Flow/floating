#!/usr/bin/env python3

import importlib.util
import hashlib
import json
import tempfile
import unittest
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path
from types import SimpleNamespace
from unittest import mock


MODULE_PATH = Path(__file__).with_name("run_binary_interpreter.py")
SPEC = importlib.util.spec_from_file_location("binary_runner", MODULE_PATH)
RUNNER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(RUNNER)


class BinaryInterpreterRunnerTests(unittest.TestCase):
    def test_task_matrix_keeps_both_tininess_modes_distinct(self):
        arguments = SimpleNamespace(
            formats=["f16"],
            operations=["mul"],
            roundings=["rnear_even"],
            tininess_modes=["after", "before"],
            level=1,
            seed=1,
        )
        tasks = RUNNER.task_matrix(arguments)
        self.assertEqual(len(tasks), 2)
        self.assertEqual(
            [task["tininess"] for task in tasks], ["after", "before"]
        )

    def test_task_matrix_skips_irrelevant_rounding_tininess_and_exact_axes(self):
        arguments = SimpleNamespace(
            formats=["f64"],
            operations=["mulAdd", "rem", "roundToInt", "to_i32", "le_quiet"],
            roundings=["rnear_even", "rmin"],
            tininess_modes=["after", "before"],
            level=1,
            seed=1,
        )
        counts = {}
        for task in RUNNER.task_matrix(arguments):
            counts[task["operation"]] = counts.get(task["operation"], 0) + 1
        # mulAdd: 2 roundings x 2 tininess; rem/le_quiet: one task;
        # roundToInt/to_i32: 2 roundings x {notexact, exact}.
        self.assertEqual(
            counts,
            {"mulAdd": 4, "rem": 1, "roundToInt": 4, "to_i32": 4, "le_quiet": 1},
        )

    def test_conversion_tasks_skip_the_source_format_and_the_rounding_of_exact_ones(self):
        arguments = SimpleNamespace(
            formats=["f16", "f64"],
            operations=["to_f16", "to_f32", "to_f128"],
            roundings=["rnear_even", "rmin"],
            tininess_modes=["after", "before"],
            level=1,
            seed=1,
        )
        tasks = RUNNER.task_matrix(arguments)
        functions = {}
        for task in tasks:
            functions[task["function"]] = functions.get(task["function"], 0) + 1
        # f16_to_f16 and f64_to_f16 exist only as f64_to_f16 (no identical pair);
        # a widening conversion is exact: one task; a narrowing one: 2 roundings x 2 tininess.
        self.assertEqual(
            functions,
            {
                "f16_to_f32": 1,
                "f16_to_f128": 1,
                "f64_to_f16": 4,
                "f64_to_f32": 4,
                "f64_to_f128": 1,
            },
        )

    def test_exact_tasks_pass_exact_to_generator_and_interpreter(self):
        task = {
            "function": "f32_to_i64",
            "operation": "to_i64",
            "rounding": "rminMag",
            "tininess": "after",
            "exact": True,
            "level": 1,
            "seed": 1,
        }
        self.assertIn("-exact", RUNNER.testfloat_generator_command(task))
        self.assertIn(
            "--exact", RUNNER.testfloat_interpreter_command(task, Path("v"))
        )
        self.assertIn("-exact-", RUNNER.task_name(task))
        task["exact"] = False
        self.assertIn("-notexact", RUNNER.testfloat_generator_command(task))
        self.assertNotIn(
            "--exact", RUNNER.testfloat_interpreter_command(task, Path("v"))
        )

    def test_chunk_merge_preserves_global_failure_line_numbers(self):
        task = {"function": "f16_mul"}
        aggregate = {
            "totalCases": 0,
            "selectedCases": 0,
            "passedCases": 0,
            "failedCases": 0,
            "failedIds": [],
            "chunks": 0,
        }
        payload = {
            "totalCases": 3,
            "selectedCases": 3,
            "passedCases": 2,
            "failedCases": 1,
            "failedIds": ["f16_mul:2"],
        }
        RUNNER.merge_testfloat_chunk(aggregate, payload, task, 100, 3)
        self.assertEqual(aggregate["totalCases"], 3)
        self.assertEqual(aggregate["selectedCases"], 3)
        self.assertEqual(aggregate["passedCases"], 2)
        self.assertEqual(aggregate["failedIds"], ["f16_mul:102"])
        self.assertEqual(aggregate["chunks"], 1)

    def test_chunk_merge_rejects_partial_interpreter_execution(self):
        aggregate = {
            "totalCases": 0,
            "selectedCases": 0,
            "passedCases": 0,
            "failedCases": 0,
            "failedIds": [],
            "chunks": 0,
        }
        payload = {
            "totalCases": 2,
            "selectedCases": 1,
            "passedCases": 1,
            "failedCases": 0,
            "failedIds": [],
        }
        with self.assertRaisesRegex(RuntimeError, "did not execute every"):
            RUNNER.merge_testfloat_chunk(
                aggregate,
                payload,
                {
                    "function": "f16_add",
                    "rounding": "rnear_even",
                    "tininess": "after",
                    "level": 1,
                },
                0,
                2,
            )

    def test_fetch_artifacts_uses_binary_fetcher_directly(self):
        with mock.patch.object(RUNNER, "artifacts_ready", side_effect=[False, True]):
            with mock.patch.object(
                RUNNER.fetch_binary_corpora, "main", return_value=0
            ) as fetch:
                RUNNER.fetch_artifacts({}, False)
        fetch.assert_called_once_with([])

    def test_smoke_manifest_entry_becomes_a_concrete_task(self):
        task = RUNNER.smoke_task(
            {
                "function": "f16_sqrt",
                "rounding": "rnear_even",
                "tininess": "after",
                "expectedCases": 12,
            }
        )
        self.assertEqual(task["function"], "f16_sqrt")
        self.assertEqual(task["rounding"], "rnear_even")
        self.assertEqual(task["tininess"], "after")
        self.assertEqual(task["level"], 1)
        self.assertEqual(task["seed"], 1)

    def test_elementary_mpfr_corpus_is_hash_pinned(self):
        manifest = RUNNER.load_json(RUNNER.DEFAULT_MANIFEST)
        spec = manifest["mpfrCorpora"]["mpfr-4.2.2-elementary"]
        path = RUNNER.repo_path(spec["path"])
        digest = hashlib.sha256(path.read_bytes()).hexdigest()
        self.assertEqual(digest, spec["sha256"])
        self.assertEqual(spec["expectedCases"], 1740)

    def test_wide_logarithm_mpfr_corpus_is_hash_pinned(self):
        manifest = RUNNER.load_json(RUNNER.DEFAULT_MANIFEST)
        spec = manifest["mpfrCorpora"]["mpfr-4.2.2-ln-wide"]
        path = RUNNER.repo_path(spec["path"])
        self.assertEqual(hashlib.sha256(path.read_bytes()).hexdigest(), spec["sha256"])
        self.assertEqual(spec["expectedCases"], 3040)
        rows = [
            line.split()
            for line in path.read_text(encoding="utf-8").splitlines()
            if line and not line.startswith("#")
        ]
        self.assertEqual(len(rows), 3040)
        precisions = {int(row[1]) for row in rows}
        # both sides of the ln kernel thresholds at 768 and 1152 working bits
        # (result precision + 64): 704 and 1088
        for precision in (320, 640, 688, 700, 704, 720, 768, 1072, 1088, 1104, 1152):
            self.assertIn(precision, precisions)
        self.assertEqual({row[0] for row in rows}, {"ln", "log2", "log10", "log1p"})

    def test_decimal_string_mpfr_corpora_are_hash_pinned(self):
        manifest = RUNNER.load_json(RUNNER.DEFAULT_MANIFEST)
        expected = {
            "mpfr-4.2.2-strtofr": 3699,
            "mpfr-4.2.2-decimal-output": 2688,
        }
        for name, cases in expected.items():
            spec = manifest["mpfrCorpora"][name]
            path = RUNNER.repo_path(spec["path"])
            digest = hashlib.sha256(path.read_bytes()).hexdigest()
            self.assertEqual(digest, spec["sha256"], name)
            self.assertEqual(spec["expectedCases"], cases, name)
            rows = [
                line
                for line in path.read_text(encoding="utf-8").splitlines()
                if line and not line.startswith("#")
            ]
            self.assertEqual(len(rows), cases, name)
        smoke = RUNNER.load_json(RUNNER.DEFAULT_SMOKE_MANIFEST)
        smoke_paths = {entry["path"]: entry["expectedCases"] for entry in smoke["mpfr"]}
        for name, cases in expected.items():
            spec = manifest["mpfrCorpora"][name]
            self.assertEqual(smoke_paths[spec["path"]], cases, name)

    def test_chunk_merge_collects_the_arms_of_every_chunk_once(self):
        task = {"function": "f16_mul"}
        aggregate = {
            "totalCases": 0, "selectedCases": 0, "passedCases": 0, "failedCases": 0,
            "failedIds": [], "chunks": 0, "arms": [],
        }
        payload = {"totalCases": 1, "selectedCases": 1, "passedCases": 1, "failedCases": 0, "failedIds": [], "arms": ["mul"]}
        RUNNER.merge_testfloat_chunk(aggregate, payload, task, 0, 1)
        RUNNER.merge_testfloat_chunk(aggregate, payload, task, 1, 1)
        self.assertEqual(aggregate["arms"], ["mul"])

    def test_testfloat_unit_names_the_generator_and_the_interpreter_arguments(self):
        task = {
            "function": "f16_add", "operation": "add", "rounding": "rnear_even",
            "tininess": "after", "exact": False, "level": 1, "seed": 1,
        }
        unit = RUNNER.testfloat_unit(task, "abc")
        self.assertEqual(unit.frontend, "testfloat")
        self.assertIn("testfloat_gen:abc:", unit.input_id)
        self.assertIn("-level 1 -seed 1", unit.input_id)
        self.assertIn("--function f16_add", unit.args)
        self.assertNotIn(str(RUNNER.TESTFLOAT_INTERPRETER), unit.args)
        other = RUNNER.testfloat_unit({**task, "rounding": "rmax"}, "abc")
        self.assertNotEqual((unit.input_id, unit.args), (other.input_id, other.args))

    def test_the_incremental_report_separates_executed_from_reused_units(self):
        import contextlib
        import io

        passed = {"passedCases": 10, "totalCases": 10, "failedCases": 0}
        outcomes = [
            RUNNER.incremental.Outcome("a", "ran", dict(passed)),
            RUNNER.incremental.Outcome("b", "reused", dict(passed), "c0ffee"),
            RUNNER.incremental.Outcome("c", "sampled", dict(passed), "c0ffee"),
        ]
        report = {
            "testfloat": {"tasks": [], "passedCases": 30, "totalCases": 30, "failedCases": 0},
            "mpfr": [],
            "summary": {"passedCases": 30, "totalCases": 30, "failedCases": 0, "failedIds": [], "elapsedSeconds": 1.0},
        }
        buffer = io.StringIO()
        with contextlib.redirect_stdout(buffer):
            RUNNER.print_text(report, outcomes)
        text = buffer.getvalue()
        self.assertIn("reused, not executed", text)
        self.assertIn("20/20 passed", text)  # the total counts what was executed (ran + sampled)
        self.assertIn("TOTAL executed (reused units not included)", text)
        self.assertNotIn("30/30", text)

    def test_an_interpreter_crash_is_a_failure_of_its_unit_in_an_incremental_run(self):
        error = RuntimeError("MPFR interpreter failed (-6)")
        payload = RUNNER.crash_payload(error, "mpfr")
        self.assertEqual(payload["failedCases"], 1)
        self.assertEqual(payload["frontend"], "mpfr")
        with mock.patch.object(RUNNER, "run_mpfr_path", side_effect=error):
            self.assertEqual(RUNNER.guarded_mpfr_path(Path("x"), 1, Path("o"), "n.json")["failedCases"], 1)
        with mock.patch.object(RUNNER, "run_testfloat_task", side_effect=error):
            self.assertEqual(RUNNER.guarded_testfloat_task({"function": "f"}, Path("o"), 1)["failedCases"], 1)

    def test_a_commit_is_shortened_with_its_dirty_mark(self):
        self.assertEqual(RUNNER.short_commit("0123456789abcdef"), "0123456789")
        self.assertEqual(RUNNER.short_commit("0123456789abcdef+dirty"), "0123456789+dirty")


class BinaryPureFunctionTests(unittest.TestCase):
    def test_a_conversion_to_the_same_format_does_not_apply(self):
        self.assertFalse(RUNNER.conversion_applies("f32", "to_f32"))
        self.assertTrue(RUNNER.conversion_applies("f32", "to_f64"))
        self.assertTrue(RUNNER.conversion_applies("f32", "add"))

    def test_a_conversion_is_exact_only_to_a_wider_format(self):
        self.assertTrue(RUNNER.conversion_is_exact("f16", "to_f32"))
        self.assertTrue(RUNNER.conversion_is_exact("f64", "to_f128"))
        self.assertFalse(RUNNER.conversion_is_exact("f64", "to_f32"))
        self.assertFalse(RUNNER.conversion_is_exact("f64", "to_f64"))
        self.assertFalse(RUNNER.conversion_is_exact("f64", "mul"))

    def test_task_name_marks_exact_and_names_every_axis(self):
        task = {"function": "f32_roundToInt", "rounding": "rmin", "tininess": "before", "level": 2}
        self.assertEqual(RUNNER.task_name(task), "f32_roundToInt-rmin-tininess-before-level-2")
        self.assertEqual(
            RUNNER.task_name({**task, "exact": True}),
            "f32_roundToInt-rmin-tininess-before-exact-level-2",
        )

    def test_generator_command_adds_exactness_only_for_the_sensitive_operations(self):
        base = {"function": "f32_add", "operation": "add", "rounding": "rnear_even",
                "tininess": "after", "level": 1, "seed": 7, "exact": True}
        self.assertEqual(
            RUNNER.testfloat_generator_command(base)[1:],
            ["-level", "1", "-seed", "7", "-rnear_even", "-tininessafter", "f32_add"],
        )
        rounding = {**base, "function": "f32_roundToInt", "operation": "roundToInt"}
        self.assertEqual(
            RUNNER.testfloat_generator_command(rounding)[1:],
            ["-level", "1", "-seed", "7", "-rnear_even", "-tininessafter", "-exact", "f32_roundToInt"],
        )
        self.assertEqual(
            RUNNER.testfloat_generator_command({**rounding, "exact": False})[1:],
            ["-level", "1", "-seed", "7", "-rnear_even", "-tininessafter", "-notexact", "f32_roundToInt"],
        )

    def test_interpreter_command_passes_exact_only_when_set(self):
        task = {"function": "f16_add", "rounding": "rmax", "tininess": "after"}
        self.assertEqual(
            RUNNER.testfloat_interpreter_command(task, Path("v.txt"))[1:],
            ["--backend", "testfloat", "--function", "f16_add", "--rounding", "rmax",
             "--tininess", "after", "--json", "v.txt"],
        )
        self.assertIn("--exact", RUNNER.testfloat_interpreter_command({**task, "exact": True}, Path("v")))

    def test_failed_ids_of_other_functions_and_non_numeric_suffixes_are_kept(self):
        task = {"function": "f16_mul"}
        self.assertEqual(
            RUNNER.remap_failed_ids(task, ["f16_mul:3", "f16_mul:x", "f32_mul:3", "odd"], 10),
            ["f16_mul:13", "f16_mul:x", "f32_mul:3", "odd"],
        )

    def test_repo_path_refuses_a_path_outside_the_checkout(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            with mock.patch.object(RUNNER, "REPO_ROOT", root):
                self.assertEqual(RUNNER.repo_path("a/../b"), root / "b")
                with self.assertRaisesRegex(ValueError, "path escapes repository: ../x"):
                    RUNNER.repo_path("../x")

    def test_sha256_of_a_known_file(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "abc"
            path.write_bytes(b"abc")
            self.assertEqual(
                RUNNER.sha256(path),
                "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
            )

    def test_artifacts_are_ready_only_with_headers_sources_and_the_pinned_mpfr_file(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            manifest = {
                "artifacts": {
                    "softfloat-3e": {"destination": "sf"},
                    "testfloat-3e": {"destination": "tf"},
                    "mpfr-4.2.2-sqrt": {
                        "destination": "m.txt",
                        "sha256": "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
                    },
                }
            }
            with mock.patch.object(RUNNER, "REPO_ROOT", root):
                self.assertFalse(RUNNER.artifacts_ready(manifest))
                (root / "sf/source/include").mkdir(parents=True)
                (root / "sf/source/include/softfloat.h").write_text("")
                (root / "tf/source").mkdir(parents=True)
                (root / "tf/source/testfloat_gen.c").write_text("")
                self.assertFalse(RUNNER.artifacts_ready(manifest))  # no MPFR file
                (root / "m.txt").write_bytes(b"abd")
                self.assertFalse(RUNNER.artifacts_ready(manifest))  # wrong hash
                (root / "m.txt").write_bytes(b"abc")
                self.assertTrue(RUNNER.artifacts_ready(manifest))

    def test_build_interpreters_builds_testfloat_then_mpfr(self):
        with mock.patch.object(RUNNER, "build_backend") as build:
            RUNNER.build_interpreters()
        self.assertEqual(build.call_args_list, [mock.call("testfloat"), mock.call("mpfr")])

    def test_fetch_artifacts_fails_when_the_fetcher_fails(self):
        with mock.patch.object(RUNNER, "ensure_available", return_value=3):
            with self.assertRaisesRegex(RuntimeError, "failed to fetch binary conformance artifacts"):
                RUNNER.fetch_artifacts({}, True)

    def test_crash_payload_is_one_failed_case_with_a_truncated_message(self):
        payload = RUNNER.crash_payload(RuntimeError("x" * 300), "mpfr")
        self.assertEqual(payload["frontend"], "mpfr")
        self.assertEqual(payload["failedCases"], 1)
        self.assertEqual(payload["totalCases"], 0)
        self.assertEqual(payload["failedIds"], ["interpreter failed: " + "x" * 200])

    def test_aggregate_adds_the_testfloat_and_mpfr_cases(self):
        report = RUNNER.aggregate(
            [{"totalCases": 10, "passedCases": 9, "failedCases": 1, "failedIds": ["a:1"]}],
            [{"totalCases": 5, "passedCases": 5, "failedCases": 0, "failedIds": []},
             {"totalCases": 2, "passedCases": 1, "failedCases": 1, "failedIds": ["m:2"]}],
            1.23456,
        )
        self.assertEqual(
            report["summary"],
            {"totalCases": 17, "passedCases": 15, "failedCases": 2,
             "failedIds": ["a:1", "m:2"], "elapsedSeconds": 1.235},
        )
        self.assertEqual(report["testfloat"]["totalCases"], 10)

    def test_the_smoke_task_defaults_to_not_exact_at_level_1_seed_1(self):
        self.assertEqual(
            RUNNER.smoke_task({"function": "f16_add", "rounding": "rmin", "tininess": "after"}),
            {"function": "f16_add", "rounding": "rmin", "tininess": "after",
             "exact": False, "level": 1, "seed": 1},
        )

    def test_run_testfloat_chunk_accepts_exit_0_and_1_and_rejects_other_output(self):
        task = {"function": "f16_add", "rounding": "rmin", "tininess": "after", "level": 1}

        def completed(code, out):
            return mock.Mock(returncode=code, stdout=out, stderr="err")

        with mock.patch.object(RUNNER.subprocess, "run", return_value=completed(1, '{"totalCases": 1}')):
            self.assertEqual(RUNNER.run_testfloat_chunk(task, Path("v")), {"totalCases": 1})
        with mock.patch.object(RUNNER.subprocess, "run", return_value=completed(2, "")):
            with self.assertRaisesRegex(RuntimeError, r"interpreter failed for .* \(2\)"):
                RUNNER.run_testfloat_chunk(task, Path("v"))
        with mock.patch.object(RUNNER.subprocess, "run", return_value=completed(0, "nope")):
            with self.assertRaisesRegex(RuntimeError, "invalid JSON"):
                RUNNER.run_testfloat_chunk(task, Path("v"))


class BinaryMainExitStatusTests(unittest.TestCase):
    def run_main(self, argv):
        out, err = StringIO(), StringIO()
        with mock.patch("sys.stderr", err), redirect_stdout(out):
            return RUNNER.main(argv), out.getvalue(), err.getvalue()

    def test_each_non_positive_option_is_status_2_with_its_message(self):
        for argv, message in (
            (["--jobs", "0"], "--jobs must be positive"),
            (["--chunk-cases", "0"], "--chunk-cases must be positive"),
            (["--seed", "-1"], "--seed must be non-negative"),
        ):
            code, _, err = self.run_main(argv)
            self.assertEqual(code, 2, argv)
            self.assertEqual(err, f"binary interpreter runner failed: {message}\n")

    def test_seed_zero_is_accepted(self):
        with mock.patch.object(RUNNER, "load_json", return_value={}):
            code, out, _ = self.run_main(
                ["--plan", "--seed", "0", "--format", "f16", "--operation", "add", "--rounding", "rmin"]
            )
        self.assertEqual(code, 0)
        self.assertEqual(json.loads(out)["tasks"][0]["seed"], 0)

    def test_smoke_with_fetch_is_status_2(self):
        code, _, err = self.run_main(["--smoke", "--fetch"])
        self.assertEqual(code, 2)
        self.assertIn("--fetch cannot be combined with --smoke", err)

    def test_the_plan_prints_the_tasks_without_building_or_fetching(self):
        with mock.patch.object(RUNNER, "load_json", return_value={}):
            with mock.patch.object(RUNNER, "fetch_artifacts") as fetch:
                code, out, _ = self.run_main(
                    ["--plan", "--format", "f16", "--operation", "add", "--rounding", "rmin", "--skip-mpfr"]
                )
        self.assertEqual(code, 0)
        fetch.assert_not_called()
        self.assertEqual(
            json.loads(out),
            {
                "tasks": [{"format": "f16", "operation": "add", "function": "f16_add",
                           "rounding": "rmin", "tininess": "after", "exact": False,
                           "level": 1, "seed": 1}],
                "mpfr": False,
                "estimatedTaskCount": 1,
            },
        )

    def test_the_smoke_plan_reads_the_smoke_manifest(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "smoke.json"
            path.write_text(
                json.dumps({"testfloat": [{"function": "f16_add", "rounding": "rmin", "tininess": "after"}]}),
                encoding="utf-8",
            )
            code, out, _ = self.run_main(["--smoke", "--plan", "--smoke-manifest", str(path)])
        self.assertEqual(code, 0)
        plan = json.loads(out)
        self.assertEqual(plan["corpus"], "smoke")
        self.assertEqual(plan["estimatedTaskCount"], 1)
        self.assertTrue(plan["mpfr"])

    def test_a_smoke_run_exits_1_when_a_case_failed_and_0_otherwise(self):
        with tempfile.TemporaryDirectory() as directory:
            smoke = Path(directory) / "smoke.json"
            smoke.write_text(json.dumps({"testfloat": []}), encoding="utf-8")
            argv = ["--smoke", "--skip-mpfr", "--json", "--smoke-manifest", str(smoke),
                    "--output", str(Path(directory) / "out")]
            for failed, expected in ((1, 1), (0, 0)):
                results = [{"totalCases": 1, "passedCases": 1 - failed, "failedCases": failed, "failedIds": []}]
                with mock.patch.object(RUNNER, "build_interpreters"):
                    with mock.patch.object(RUNNER, "run_smoke", return_value=(results, [])):
                        code, _, _ = self.run_main(argv)
                self.assertEqual(code, expected)


if __name__ == "__main__":
    unittest.main()
