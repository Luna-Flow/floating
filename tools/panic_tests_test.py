from __future__ import annotations

import tempfile
import unittest
from pathlib import Path

import panic_tests as pt
import run_ci

PASS = "Total tests: 3, passed: 3, failed: 0.\nTotal tests: 2, passed: 2, failed: 0.\n"


class CountTest(unittest.TestCase):
    def test_counts_only_names_that_start_with_panic(self) -> None:
        text = 'test "panic a" {\n}\ntest "not panic" {\n}\n  test "panic b" {\n}\nasync test "panic c" {\n}\ntest {\n}\n'
        self.assertEqual(pt.count_panic_tests(text), 3)

    def test_a_commented_or_quoted_name_does_not_count(self) -> None:
        self.assertEqual(pt.count_panic_tests('// test "panic a"\nlet s = "test \\"panic\\""\n'), 0)


class DiscoveryTest(unittest.TestCase):
    def test_packages_are_found_by_name_in_both_modules(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for relative, text in {
                "library/src/a/x_wbtest.mbt": 'test "panic one" {\n}\n',
                "library/src/a/b/y_test.mbt": 'test "panic one" {\n}\ntest "panic two" {\n}\n',
                "library/src/c/z_test.mbt": 'test "plain" {\n}\n',
                "tooling/src/t/w_test.mbt": 'test "panic only" {\n}\n',
            }.items():
                path = root / relative
                path.parent.mkdir(parents=True)
                path.write_text(text)
            self.assertEqual(
                pt.panic_packages(root),
                {"Luna-Flow/floating/a": 1, "Luna-Flow/floating/a/b": 2, "Luna-Flow/floating-tools/t": 1},
            )

    def test_the_repository_has_panic_tests(self) -> None:
        self.assertGreaterEqual(sum(pt.panic_packages().values()), 42)


class JudgeTest(unittest.TestCase):
    def test_pass(self) -> None:
        self.assertEqual(pt.judge(0, PASS, 5), (0, ""))

    def test_a_panic_test_that_does_not_abort_fails_the_stage(self) -> None:
        status, why = pt.judge(1, "Total tests: 3, passed: 2, failed: 1.\n", 3)
        self.assertNotEqual(status, 0)
        self.assertIn("exited", why)

    def test_failed_count_with_exit_zero_fails(self) -> None:
        self.assertNotEqual(pt.judge(0, "Total tests: 3, passed: 2, failed: 1.\n", 3)[0], 0)

    def test_fewer_tests_than_the_sources_hold_fails(self) -> None:
        status, why = pt.judge(0, PASS, 6)
        self.assertNotEqual(status, 0)
        self.assertIn("ran 5", why)

    def test_no_total_line_fails(self) -> None:
        self.assertNotEqual(pt.judge(0, "", 1)[0], 0)

    def test_package_not_found_fails(self) -> None:
        self.assertNotEqual(pt.judge(0, "warning: package x not found\n" + PASS, 5)[0], 0)


class CommandTest(unittest.TestCase):
    def test_runs_wasm_gc_frozen_with_the_name_filter_for_the_given_packages(self) -> None:
        command = pt.command(["b", "a"], 4)
        self.assertEqual(command[command.index("--target") + 1], "wasm-gc")
        self.assertIn("--frozen", command)
        self.assertEqual(command[command.index("-p") + 1 : command.index("-f")], ("a", "b"))
        self.assertEqual(command[command.index("-f") + 1], "panic*")


class StageTest(unittest.TestCase):
    def test_the_quick_gate_runs_the_stage_in_the_checks_lane_with_its_own_target_directory(self) -> None:
        stages = run_ci.stages_for("quick", 4)
        stage = next(stage for stage in stages if stage.name == run_ci.PANIC_STAGE_NAME)
        self.assertEqual(stage.lane, "checks")
        self.assertIn(f"CODEX_MOON_TARGET_DIR={run_ci.CHECKS_TARGET_DIR}", stage.command)
        self.assertEqual(stage.after, run_ci.DOCS_EXAMPLES_STAGE_NAME)
        self.assertIn("panic_tests.py", " ".join(stage.command))


if __name__ == "__main__":
    unittest.main()
