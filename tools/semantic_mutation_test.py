import argparse
import contextlib
import dataclasses
from collections.abc import Callable, Sequence
import io
from unittest import mock
import json
import os
import signal
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path
from typing import Any, cast

import semantic_mutation as sm

ZIV = "library/src/binary/elementary_ziv_driver_wbtest.mbt"


def raw(**changes: object) -> dict[str, object]:
    base: dict[str, object] = {
        "id": "binary-X1", "family": "rounding: tie rule", "file": "library/src/binary/a.mbt",
        "site": "x < y", "replacement": "x <= y", "obligation": "ties go to even",
        "obligation_kind": "rounding", "expected_tests": [ZIV], "validity": "differs at a tie",
        "source": "test",
    }
    base.update(changes)
    return base


def formal(mid: str, **more: str) -> sm.Accepted:
    """A formally accepted survivor: a named person and the place of the approval."""
    fields = {"status": "accepted", "approved_by": "Alex Example", "approval_reference": "https://example.org/pr/1#issuecomment-1", "approved_on": "2026-12-01"}
    return sm.Accepted(mid, "arg", "when x", **{**fields, **more})


def pending(mid: str) -> sm.Accepted:
    return sm.Accepted(mid, "arg", "when x", status="pending approval", proposed_by="a worker", proposed_on="2026-12-01")


def mutant(**changes: object) -> sm.Mutant:
    found, problems = sm.parse_mutant(raw(**changes), "binary")
    assert found is not None, problems
    return found


class RegistryTest(unittest.TestCase):
    def test_a_complete_object_is_a_mutant(self) -> None:
        m = mutant()
        self.assertEqual((m.id, m.package, m.kill_kind, m.prior), ("binary-X1", "binary", "assertion", "unknown"))
        self.assertEqual(m.family_group, "rounding")

    def test_every_problem_of_an_object_is_named_with_its_id(self) -> None:
        found, problems = sm.parse_mutant(raw(family="speed", obligation_kind="vibes", replacement="x < y", kill_kind="x", extra=1), "binary")
        self.assertIsNone(found)
        joined = "\n".join(problems)
        for needle in ("unknown fields ['extra']", "family 'speed'", "obligation_kind 'vibes'", "replacement equals the site", "kill_kind"):
            self.assertIn(needle, joined)
        self.assertTrue(all(p.startswith("binary-X1:") for p in problems))

    def test_the_id_carries_its_package(self) -> None:
        _, problems = sm.parse_mutant(raw(id="decimal-X1"), "binary")
        self.assertEqual(len(problems), 1)
        self.assertIn("starts with 'binary-'", problems[0])

    def test_an_empty_site_and_a_missing_test_list_are_refused(self) -> None:
        self.assertIsNone(sm.parse_mutant(raw(site=""), "binary")[0])
        self.assertIsNone(sm.parse_mutant(raw(expected_tests=[]), "binary")[0])
        self.assertIsNone(sm.parse_mutant(raw(expected_tests=["src/binary/a.mbt"]), "binary")[0])

    def test_a_proven_equivalence_needs_an_argument_and_a_prior_of_it_needs_the_proof(self) -> None:
        self.assertIsNone(sm.parse_mutant(raw(equivalence={"scope": "proven", "argument": " "}), "binary")[0])
        self.assertIsNone(sm.parse_mutant(raw(prior="PROVEN_EQUIVALENT"), "binary")[0])
        self.assertIsNone(sm.parse_mutant(raw(prior="PROVEN_EQUIVALENT", equivalence={"scope": "conditional", "argument": "only below 64"}), "binary")[0])
        ok = mutant(prior="PROVEN_EQUIVALENT", equivalence={"scope": "proven", "argument": "both caps are 8000000"})
        self.assertEqual(ok.equivalence, sm.Equivalence("proven", "both caps are 8000000"))

    def test_a_file_outside_the_sources_of_a_module_is_refused(self) -> None:
        for bad in ("/etc/hosts", "../../outside.txt", "library/src/../../outside.txt", "library/src/binary/../../../x.mbt", "doc/manual/x.md", "library/moon.mod", "tools/x.py", "library/src", "src/binary/a.mbt", "doc/manual/floating-tools/verification.md", "library/moon/x/y.mbt", "/library/src/binary/a.mbt"):
            found, problems = sm.parse_mutant(raw(file=bad), "binary")
            self.assertIsNone(found, bad)
            self.assertIn("must be relative", problems[0])
        for good in ("library/src/binary/a.mbt", "tooling/src/cli/main.mbt", "library/src/internal/binary_kernel/x.mbt"):
            self.assertIsNotNone(sm.parse_mutant(raw(file=good), "binary")[0], good)

    def test_a_registry_file_names_its_package(self) -> None:
        _, problems = sm.parse_registry_file({"package": "decimal", "mutants": []}, "binary")
        self.assertEqual(len(problems), 1)
        mutants, problems = sm.parse_registry_file({"package": "binary", "mutants": [raw(), raw(id="binary-X2", site="")]}, "binary")
        self.assertEqual([m.id for m in mutants], ["binary-X1"])
        self.assertEqual(len(problems), 1)

    def test_duplicate_ids_and_bad_accepted_entries_are_problems(self) -> None:
        a, b = mutant(), mutant()
        eq = mutant(id="binary-X3", equivalence={"scope": "proven", "argument": "same"})
        accepted = [formal("binary-X1"), formal("binary-X9"), formal("binary-X3")]
        problems = sm.registry_problems([a, b, eq], accepted)
        self.assertEqual(
            sorted(problems),
            sorted(["binary-X1: the id occurs 2 times", "accepted survivor binary-X9: no such mutant", "accepted survivor binary-X3: it is proven equivalent, not a survivor"]),
        )

    def test_an_accepted_survivor_needs_all_its_fields(self) -> None:
        accepted, problems = sm.parse_accepted({"accepted": [{"mutant": "m", "status": "accepted", "argument": "a", "look_again": "l", "approved_by": "", "approval_reference": "x/y", "approved_on": "d"}]})
        self.assertEqual(accepted, [])
        self.assertIn("missing ['approved_by']", problems[0])


class SiteTest(unittest.TestCase):
    TEXT = "a\nb\nif x < y {\n  1\n}\nc\n"

    def test_a_site_is_replaced_exactly_once(self) -> None:
        self.assertEqual(sm.apply_site(self.TEXT, "x < y", "x <= y"), "a\nb\nif x <= y {\n  1\n}\nc\n")

    def test_a_site_that_is_absent_or_repeated_is_refused(self) -> None:
        with self.assertRaisesRegex(ValueError, "0 times"):
            sm.apply_site(self.TEXT, "x > y", "z")
        with self.assertRaisesRegex(ValueError, "2 times"):
            sm.apply_site("ab ab", "ab", "c")

    def test_the_lines_of_a_site(self) -> None:
        self.assertEqual(sm.site_lines(self.TEXT, "x < y"), (3, 3))
        self.assertEqual(sm.site_lines(self.TEXT, "x < y {\n  1\n}"), (3, 5))
        self.assertIsNone(sm.site_lines("q q", "q"))

    def test_the_problem_text_names_the_file(self) -> None:
        self.assertIn("2 times in library/src/binary/a.mbt", sm.site_problem("x < y x < y", mutant()) or "")
        self.assertIsNone(sm.site_problem("x < y", mutant()))


DIFF = """diff --git a/library/src/binary/a.mbt b/library/src/binary/a.mbt
index 1..2 100644
--- a/library/src/binary/a.mbt
+++ b/library/src/binary/a.mbt
@@ -3 +3 @@ fn f
-old
+if x < y {
@@ -10,0 +11,2 @@
+new1
+new2
@@ -20,2 +22,0 @@
-gone1
-gone2
diff --git a/library/src/binary/gone.mbt b/library/src/binary/gone.mbt
deleted file mode 100644
--- a/library/src/binary/gone.mbt
+++ /dev/null
@@ -1,3 +0,0 @@
-x
"""


class TouchedTest(unittest.TestCase):
    def test_the_new_side_ranges_of_a_zero_context_diff(self) -> None:
        self.assertEqual(sm.parse_diff_hunks(DIFF), {"library/src/binary/a.mbt": [(3, 3), (11, 12), (22, 23)]})

    def test_a_mutant_is_touched_when_a_hunk_overlaps_its_site_lines(self) -> None:
        texts = {"library/src/binary/a.mbt": "a\nb\nif x < y {\n  1\n}\n"}
        hunks = sm.parse_diff_hunks(DIFF)
        m = mutant()
        other = mutant(id="binary-X2", site="1\n}")  # lines 4 and 5: no hunk
        chosen = sm.select_touched([m, other], texts.get, hunks)
        self.assertEqual([c.id for c in chosen], ["binary-X1"])

    def test_file_level_takes_every_mutant_of_a_touched_file_and_test_changes_take_the_tests(self) -> None:
        texts = {"library/src/binary/a.mbt": "a\nb\nif x < y {\n  1\n}\n"}
        other = mutant(id="binary-X2", site="1\n}")
        self.assertEqual([c.id for c in sm.select_touched([other], texts.get, sm.parse_diff_hunks(DIFF), "file")], ["binary-X2"])
        by_test = sm.select_touched([other], texts.get, {ZIV: [(1, 1)]}, "site", also_test_changes=True)
        self.assertEqual([c.id for c in by_test], ["binary-X2"])
        self.assertEqual(sm.select_touched([other], texts.get, {ZIV: [(1, 1)]}, "site"), [])

    def test_a_hunk_on_the_second_line_of_a_three_line_site_selects_the_mutant(self) -> None:
        site = "if x < y {\n  1\n}"
        texts = {"library/src/binary/a.mbt": "a\nb\nif x < y {\n  1\n}\nc\n"}  # the site is lines 3 to 5
        m = mutant(site=site)
        for line, expected in ((3, True), (4, True), (5, True), (2, False), (6, False)):
            got = sm.select_touched([m], texts.get, {"library/src/binary/a.mbt": [(line, line)]})
            self.assertEqual(bool(got), expected, line)

    def test_also_test_changes_takes_a_mutant_whose_directory_column_a_changed_path_lies_under(self) -> None:
        texts = {"library/src/binary/a.mbt": "x < y\n"}
        m = mutant(expected_tests=["library/src/decimal"])
        self.assertEqual([c.id for c in sm.select_touched([m], texts.get, {"library/src/decimal/z_wbtest.mbt": [(1, 1)]}, "site", True)], ["binary-X1"])
        self.assertEqual(sm.select_touched([m], texts.get, {"library/src/decimal2/z_wbtest.mbt": [(1, 1)]}, "site", True), [])
        self.assertEqual(sm.select_touched([m], texts.get, {"library/src/decimal/z_wbtest.mbt": [(1, 1)]}, "site", False), [])

    def test_a_missing_file_selects_nothing(self) -> None:
        self.assertEqual(sm.select_touched([mutant()], lambda _: None, {"library/src/binary/a.mbt": [(1, 9)]}), [])

    def test_selection_by_package_family_id_source_and_limit(self) -> None:
        a = mutant()
        b = mutant(id="binary-X2", family="interval", source="bug #5")
        self.assertEqual([m.id for m in sm.select([a, b], family="INTERVAL")], ["binary-X2"])
        self.assertEqual([m.id for m in sm.select([a, b], ids=["binary-X1"])], ["binary-X1"])
        self.assertEqual([m.id for m in sm.select([a, b], source="bug")], ["binary-X2"])
        self.assertEqual([m.id for m in sm.select([a, b], limit=1)], ["binary-X1"])
        self.assertEqual(sm.select([a, b], package="decimal"), [])


KILLED_OUTPUT = """[Luna-Flow/floating] test binary/elementary_ziv_driver_wbtest.mbt:152 ("Ziv driver: no enclosure at any attempt, with and without range_if_never") failed: src/binary/x.mbt:201:3 FAILED: `4 != 3`
diff:
-4 +3
[Luna-Flow/floating] test binary/elementary_ziv_driver_wbtest.mbt:220 ("Ziv driver: initial precision and work limit") failed: oops
Total tests: 7, passed: 5, failed: 2.
"""
BUILD_OUTPUT = """Warning: [0002]
 98 │     Some(count) => self.refinements_ <= zzz
Error: [4021]
    ╭─[ /x/certified.mbt:98:41 ]
"""


class ResultTest(unittest.TestCase):
    def test_execution_count_excludes_only_explicit_consistent_skips(self) -> None:
        def run(code: int, text: str) -> sm.MoonResult:
            return sm.classify_run(sm.ProcessResult(code, None, False, 1.0, text, ""))

        text = "Total tests: 3, passed: 2, failed: 0, skipped: 1.\n"
        result = run(0, text)
        self.assertEqual((result.kind, result.total), ("pass", 2))
        self.assertEqual(sm.cell_status(result, "assertion", sm.MoonResult("pass", 3, 3, 0)), "INCONCLUSIVE")
        self.assertEqual(run(0, text + "Total tests: 2, passed: 0, failed: 0, skipped: 2.").kind, "none")
        self.assertEqual(run(0, text + "Total tests: 3, passed: 3, failed: 0, skipped: 1.").kind, "inconsistent")
        self.assertEqual(run(1, text + "Total tests: 3, passed: 1, failed: 1, skipped: 1.").kind, "fail")
        self.assertEqual(run(0, text + "Total tests: 3, passed: 1, failed: 1, skipped: 1.").kind, "inconsistent")

    def test_a_failing_run_names_its_failing_tests(self) -> None:
        r = sm.parse_moon_output(KILLED_OUTPUT)
        self.assertEqual((r.kind, r.total, r.passed, r.failed), ("fail", 7, 5, 2))
        self.assertEqual(
            r.failed_tests,
            (
                ("binary/elementary_ziv_driver_wbtest.mbt", "Ziv driver: initial precision and work limit"),
                ("binary/elementary_ziv_driver_wbtest.mbt", "Ziv driver: no enclosure at any attempt, with and without range_if_never"),
            ),
        )

    def test_passing_empty_build_and_unrecognised_outputs(self) -> None:
        self.assertEqual(sm.parse_moon_output("Total tests: 7, passed: 7, failed: 0.").kind, "pass")
        self.assertEqual(sm.parse_moon_output("Total tests: 0, passed: 0, failed: 0.").kind, "none")
        self.assertEqual(sm.parse_moon_output(BUILD_OUTPUT).kind, "build")
        self.assertEqual(sm.parse_moon_output("").kind, "unknown")
        self.assertEqual(sm.parse_moon_output("Finished. moon: ran 3 tasks", checking=True).kind, "pass")
        self.assertEqual(sm.parse_moon_output(BUILD_OUTPUT, checking=True).kind, "build")
        self.assertEqual(sm.parse_moon_output("", checking=True).kind, "unknown")

    def test_an_aborting_test_is_a_failing_test_named_by_the_active_test(self) -> None:
        output = (
            "Error: failed to run test for target Native\n\nCaused by:\n    Failed to run the test: /x/b.whitebox_test.exe\n"
            "    The test executable exited with signal: 6 (SIGABRT)\n    Active test at executable exit:\n"
            '      - /private/tmp/s/library/src/binary/tanh_wbtest.mbt:15 "tanh saturates (#185)"\n'
        )
        r = sm.parse_moon_output(output)
        self.assertEqual((r.kind, r.failed, r.failed_tests), ("fail", 1, (("binary/tanh_wbtest.mbt", "tanh saturates (#185)"),)))

    def test_only_a_named_native_panic_can_explain_an_exit_status_one(self) -> None:
        output = (
            "interval lower bound must not exceed upper bound\nPanicError\n"
            "    at @Luna-Flow/floating/interval.validate_interval (/x/library/src/interval/interval.mbt:114)\n"
            "    at main (/x/library/src/interval/__generated_driver_for_whitebox_test.mbt:1002)\n"
            "Error: failed to run test for target Native\n\nCaused by:\n"
            "    Failed to run the test: /x/interval.whitebox_test.exe\n"
            "    The test executable exited with exit status: 1\n    Active test at executable exit:\n"
            '      - /x/library/src/interval/atan2_classes_wbtest.mbt:30 "atan2 edge"\n'
        )

        def verdict(text: str, status: int = 255, timeout: bool = False) -> sm.MoonResult:
            return sm.classify_run(sm.ProcessResult(status, None, timeout, 1.0, "", text))

        for text in (output, output.replace("\n", "\r\n"), output.replace("    at main", "    ...\n    at main")):
            result = verdict(text)
            self.assertEqual((result.kind, result.failed, result.failed_tests),
                             ("fail", 1, (("interval/atan2_classes_wbtest.mbt", "atan2 edge"),)))
        self.assertEqual(verdict(output, 0).kind, "inconsistent")
        self.assertEqual(verdict(output, timeout=True).kind, "timeout")
        self.assertEqual(verdict(output + "Total tests: 1, passed: 1, failed: 0.\n").kind, "abnormal")
        for text in (
            output[output.index("Error: failed"):],
            output.replace("PanicError", "other error"),
            output.replace("    at ", "    ... "),
            output.replace("exit status: 1", "exit status: 127"),
            output.replace("target Native", "target JS"),
            output.replace('"atan2 edge"', '""'),
            output.split("Active test")[0],
            output + '      - /x/library/src/interval/b.mbt:42 "other"\n',
            output + output,
        ):
            self.assertEqual(verdict(text).kind, "unknown", text)

    def test_a_selector_that_runs_nothing_on_the_baseline_is_inconclusive_not_infrastructure(self) -> None:
        passed = sm.MoonResult("pass", 1, 1, 0)
        self.assertEqual(sm.cell_status(passed, "assertion", sm.MoonResult("none")), "INCONCLUSIVE")

    def test_the_cell_of_a_run(self) -> None:
        base = sm.MoonResult("pass", 3, 3, 0)
        passed, failed = sm.MoonResult("pass", 3, 3, 0), sm.MoonResult("fail", 3, 2, 1, (("f", "n"),))
        self.assertEqual(sm.cell_status(None, "assertion"), "NOT_EXECUTED")
        self.assertEqual(sm.cell_status(passed, "assertion", base), "SURVIVED")
        self.assertEqual(sm.cell_status(failed, "assertion", base), "KILLED")
        self.assertEqual(sm.cell_status(sm.MoonResult("build"), "assertion", base), "BUILD_FAILURE")
        self.assertEqual(sm.cell_status(sm.MoonResult("none"), "assertion", base), "INCONCLUSIVE")
        for kind in ("unknown", "abnormal", "inconsistent"):
            self.assertEqual(sm.cell_status(sm.MoonResult(kind), "assertion", base), "INFRASTRUCTURE_FAILURE", kind)
        self.assertEqual(sm.cell_status(failed, "assertion", sm.MoonResult("fail", 3, 2, 1)), "INFRASTRUCTURE_FAILURE")

    def test_fewer_tests_than_the_baseline_is_never_a_survivor(self) -> None:
        base = sm.MoonResult("pass", 7, 7, 0)
        self.assertEqual(sm.cell_status(sm.MoonResult("pass", 6, 6, 0), "assertion", base), "INCONCLUSIVE")
        self.assertEqual(sm.cell_status(sm.MoonResult("pass", 7, 7, 0), "assertion", base), "SURVIVED")
        self.assertEqual(sm.cell_status(sm.MoonResult("pass", 8, 8, 0), "assertion", base), "SURVIVED")

    def test_a_timeout_is_a_kill_only_for_a_termination_mutant_with_confirmed_evidence(self) -> None:
        late = sm.MoonResult("timeout", timed_out=True)
        base = sm.MoonResult("pass", 1, 1, 0)
        self.assertEqual(sm.cell_status(late, "assertion", base, True), "TIMEOUT")
        self.assertEqual(sm.cell_status(late, "termination", base, False), "TIMEOUT")
        self.assertEqual(sm.cell_status(late, "termination", base, True), "KILLED")

    def test_termination_evidence_needs_two_timeouts_a_fast_baseline_and_an_idle_machine(self) -> None:
        late = sm.MoonResult("timeout", timed_out=True)
        ok = sm.MoonResult("pass", 1, 1, 0)
        self.assertTrue(sm.termination_confirmed(late, late, 2.0, 60.0, 1.0, 8))
        self.assertFalse(sm.termination_confirmed(late, None, 2.0, 60.0, 1.0, 8))  # one timeout
        self.assertFalse(sm.termination_confirmed(late, ok, 2.0, 60.0, 1.0, 8))  # the rerun finished
        self.assertFalse(sm.termination_confirmed(ok, late, 2.0, 60.0, 1.0, 8))
        self.assertFalse(sm.termination_confirmed(late, late, 30.0, 60.0, 1.0, 8))  # the baseline is slow itself
        self.assertFalse(sm.termination_confirmed(late, late, 0.0, 60.0, 1.0, 8))  # no baseline time
        self.assertFalse(sm.termination_confirmed(late, late, 2.0, 60.0, 16.0, 8))  # oversubscribed
        self.assertTrue(sm.termination_confirmed(late, late, 2.0, 60.0, 15.9, 8))

    def test_the_exit_status_and_the_statistics_must_agree(self) -> None:
        def run(code: int | None, out: str, sig: int | None = None, err: str = "") -> sm.MoonResult:
            return sm.classify_run(sm.ProcessResult(code, sig, False, 1.5, out, err))

        passing = "Total tests: 3, passed: 3, failed: 0."
        failing = '[x] test a/b.mbt:1 ("t") failed: no\nTotal tests: 3, passed: 2, failed: 1.'
        self.assertEqual(run(0, passing).kind, "pass")
        self.assertEqual(run(7, passing).kind, "abnormal")  # a pass count but a bad exit
        self.assertEqual(run(None, passing, sig=11).kind, "abnormal")
        self.assertEqual(run(0, "Total tests: 3, passed: 2, failed: 0.").kind, "inconsistent")
        self.assertEqual(run(1, failing).kind, "fail")
        self.assertEqual(run(0, failing).kind, "inconsistent")  # failures but exit 0
        self.assertEqual(run(1, "Total tests: 3, passed: 1, failed: 1.").kind, "inconsistent")
        self.assertEqual(run(0, "Total tests: 0, passed: 0, failed: 0.").kind, "none")
        self.assertEqual(run(2, "Total tests: 0, passed: 0, failed: 0.").kind, "abnormal")
        self.assertEqual(run(1, BUILD_OUTPUT).kind, "build")
        self.assertEqual(run(0, BUILD_OUTPUT).kind, "inconsistent")
        self.assertEqual(run(3, "slot.sh: no bench grant").kind, "unknown")  # a scheduler failure
        self.assertEqual(run(None, "", sig=9).kind, "abnormal")
        self.assertEqual(run(0, "").kind, "unknown")
        r = run(0, passing)
        self.assertEqual((r.exit_status, r.term_signal, r.timed_out, r.seconds), (0, None, False, 1.5))

    def test_a_crash_with_a_bad_exit_is_a_failing_test_but_with_exit_0_it_is_not(self) -> None:
        crash = 'The test executable exited with signal: 6 (SIGABRT)\n    Active test at executable exit:\n      - /x/library/src/binary/t_wbtest.mbt:15 "named"\n'
        self.assertEqual(sm.classify_run(sm.ProcessResult(1, None, False, 1.0, crash, "")).kind, "fail")
        self.assertEqual(sm.classify_run(sm.ProcessResult(0, None, False, 1.0, crash, "")).kind, "inconsistent")

    def test_a_check_needs_finished_and_exit_0(self) -> None:
        self.assertEqual(sm.classify_run(sm.ProcessResult(0, None, False, 1.0, "Finished. moon: ran 3 tasks", ""), True).kind, "pass")
        self.assertEqual(sm.classify_run(sm.ProcessResult(1, None, False, 1.0, "Finished. moon: ran 3 tasks", ""), True).kind, "abnormal")
        self.assertEqual(sm.classify_run(sm.ProcessResult(0, None, False, 1.0, "", ""), True).kind, "unknown")

    def test_a_timed_out_run_is_a_timeout_whatever_it_printed(self) -> None:
        r = sm.classify_run(sm.ProcessResult(None, 9, True, 60.0, "Total tests: 3, passed: 3, failed: 0.", ""))
        self.assertEqual((r.kind, r.timed_out), ("timeout", True))

    def test_the_status_of_a_mutant_by_precedence(self) -> None:
        m = mutant()
        self.assertEqual(sm.mutant_status(m, False, []), "INVALID")
        self.assertEqual(sm.mutant_status(m, True, ["SURVIVED", "KILLED", "NOT_EXECUTED"]), "KILLED")
        self.assertEqual(sm.mutant_status(m, True, ["SURVIVED", "BUILD_FAILURE"]), "BUILD_FAILURE")
        self.assertEqual(sm.mutant_status(m, True, ["SURVIVED", "INFRASTRUCTURE_FAILURE"]), "INFRASTRUCTURE_FAILURE")
        self.assertEqual(sm.mutant_status(m, True, ["SURVIVED", "TIMEOUT"]), "TIMEOUT")
        self.assertEqual(sm.mutant_status(m, True, ["SURVIVED", "SURVIVED"]), "SURVIVED")

    def test_not_executed_and_inconclusive_are_never_survived(self) -> None:
        m = mutant()
        self.assertEqual(sm.mutant_status(m, True, ["SURVIVED", "NOT_EXECUTED"]), "UNRESOLVED")
        self.assertEqual(sm.mutant_status(m, True, ["SURVIVED", "INCONCLUSIVE"]), "UNRESOLVED")
        self.assertEqual(sm.mutant_status(m, True, []), "UNRESOLVED")

    def test_equivalence_is_only_from_a_proven_argument(self) -> None:
        proven = mutant(equivalence={"scope": "proven", "argument": "same value"})
        conditional = mutant(equivalence={"scope": "conditional", "argument": "same below 64"})
        self.assertEqual(sm.mutant_status(proven, True, ["SURVIVED"]), "PROVEN_EQUIVALENT")
        self.assertEqual(sm.mutant_status(conditional, True, ["SURVIVED"]), "SURVIVED")
        self.assertEqual(sm.mutant_status(proven, True, ["KILLED"]), "KILLED")
        self.assertEqual(sm.mutant_status(mutant(), True, ["SURVIVED"]), "SURVIVED")


LEVELS = '''// head
///|
// oracle: A
// source: hand
test "first" {
}

///|
// oracle: S, A
test "second" {
}

///|
// oracle: as the file
test "third" {
}

///|
test "none above" {
}

///|
// oracle: B
fn helper() -> Int { 1 }
test "after code" {
}
'''


class LevelTest(unittest.TestCase):
    def test_the_level_is_the_first_letter_of_the_declaration_directly_above(self) -> None:
        self.assertEqual(
            sm.parse_test_levels(LEVELS),
            {"first": "A", "second": "S", "third": "unknown", "none above": "unknown", "after code": "unknown"},
        )

    def test_as_the_file_takes_the_level_of_the_oracle_file_header(self) -> None:
        text = "// oracle-file: A\n// producer: x\n\n///|\n// oracle: as the file\ntest \"row\" {\n}\n"
        self.assertEqual(sm.parse_test_levels(text), {"row": "A"})


def result(mid: str, status: str, killers: list[str], package: str = "binary", family: str = "rounding", kind: str = "rounding", s_only: bool = False, **more: object) -> dict[str, object]:
    return {"id": mid, "status": status, "package": package, "family": family, "obligation_kind": kind, "killers": killers, "s_only": s_only, "cells": {}, **more}


class ReportTest(unittest.TestCase):
    RESULTS = [
        result("binary-1", "KILLED", ["t1::a"]),
        result("binary-2", "KILLED", ["t1::a", "t2::b"], s_only=False),
        result("binary-3", "KILLED", ["t2::b"], s_only=True),
        result("decimal-4", "SURVIVED", [], package="decimal", family="interval: edge", kind="flags and exceptions"),
        result("decimal-5", "SURVIVED", [], package="decimal"),
        result("decimal-6", "PROVEN_EQUIVALENT", [], package="decimal"),
        result("binary-7", "BUILD_FAILURE", []),
        result("binary-8", "KILLED", ["t3::c", "t1::a"], equivalence_claimed=True, prior="SURVIVED"),
    ]
    ACCEPTED = [formal("decimal-4")]

    def test_counts_by_package_family_and_obligation(self) -> None:
        cuts = sm.report_cuts(self.RESULTS, self.ACCEPTED)
        self.assertEqual(cuts["by_package"]["binary"]["KILLED"], 4)
        self.assertEqual(cuts["by_package"]["binary"]["BUILD_FAILURE"], 1)
        self.assertEqual(cuts["by_package"]["decimal"]["SURVIVED"], 2)
        self.assertEqual(sorted(cuts["by_family"]), ["interval", "rounding"])
        self.assertEqual(cuts["by_obligation"]["flags and exceptions"]["SURVIVED"], 1)

    def test_mutants_killed_by_none_by_one_and_tests_with_unique_kills(self) -> None:
        cuts = sm.report_cuts(self.RESULTS, self.ACCEPTED)
        self.assertEqual(cuts["killed_by_none"], ["binary-7", "decimal-4", "decimal-5"])
        self.assertEqual(cuts["killed_by_one_test_only"], {"binary-1": "t1::a", "binary-3": "t2::b"})
        self.assertEqual(cuts["tests_with_unique_kills"], {"t1::a": ["binary-1"], "t2::b": ["binary-3"]})
        self.assertEqual(cuts["tests_with_kills_but_none_unique"], ["t3::c"])

    def test_survivors_are_split_into_accepted_and_not_and_equivalents_are_neither(self) -> None:
        cuts = sm.report_cuts(self.RESULTS, self.ACCEPTED)
        self.assertEqual(cuts["survivors_accepted"], ["decimal-4"])
        self.assertEqual(cuts["survivors_unaccepted"], ["decimal-5"])

    def test_s_only_kills_contradicted_equivalence_and_changed_priors_are_listed_apart(self) -> None:
        cuts = sm.report_cuts(self.RESULTS, self.ACCEPTED)
        self.assertEqual(cuts["s_only_kills"], ["binary-3"])
        self.assertEqual(cuts["contradicted_equivalence"], ["binary-8"])
        self.assertEqual(cuts["prior_changed"], ["binary-8"])

    def test_the_matrix_keeps_not_executed_apart_from_survived(self) -> None:
        rows = [result("m1", "KILLED", [], cells={"a": "KILLED"}), result("m2", "SURVIVED", [], cells={"a": "SURVIVED", "b": "SURVIVED"})]
        m = sm.matrix(rows)
        self.assertEqual(m["columns"], ["a", "b"])
        self.assertEqual(m["rows"], {"m1": {"a": "KILLED", "b": "NOT_EXECUTED"}, "m2": {"a": "SURVIVED", "b": "SURVIVED"}})

    def test_the_text_report_has_every_cut(self) -> None:
        text = sm.format_report(self.RESULTS, self.ACCEPTED, {"revision": "abc"})
        for needle in ("revision: abc", "| binary-1 | binary | KILLED |", "### by package", "### Killed by none", "### Tests with unique kills", "S tests", "Equivalence claim contradicted"):
            self.assertIn(needle, text)
        table = sm.accepted_table(self.ACCEPTED, self.RESULTS)
        self.assertIn("| decimal-4 | SURVIVED | accepted | Alex Example | https://example.org/pr/1#issuecomment-1 | when x | arg |", table)
        pend = sm.accepted_table([pending("decimal-5")], self.RESULTS)
        self.assertIn("| decimal-5 | SURVIVED | pending approval | proposed by a worker |  | when x | arg |", pend)


class SchedulingTest(unittest.TestCase):
    def test_a_scratch_inside_a_checkout_or_equal_to_one_is_refused(self) -> None:
        repo, main = Path("/w/floating-wt"), Path("/w/floating")
        self.assertIn("this checkout", sm.scratch_allowed(Path("/w/floating-wt"), repo, main) or "")
        self.assertIn("this checkout", sm.scratch_allowed(Path("/w/floating-wt/.tmp/s"), repo, main) or "")
        self.assertIn("main checkout", sm.scratch_allowed(Path("/w/floating"), repo, main) or "")
        self.assertIn("contains", sm.scratch_allowed(Path("/w"), repo, main) or "")
        self.assertIsNone(sm.scratch_allowed(Path("/private/tmp/semantic-mutation-abc"), repo, main))

    def test_a_case_variant_of_a_checkout_path_is_the_same_place(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            repo = Path(d).resolve() / "Floating-Wt"
            (repo / "inner").mkdir(parents=True)
            variant = Path(d).resolve() / "floating-wt"
            if not variant.exists():
                self.skipTest("a case-sensitive file system: a case variant is another directory")
            main = Path(d).resolve() / "main"
            self.assertIn("this checkout", sm.scratch_allowed(variant, repo, main) or "")
            self.assertIn("this checkout", sm.scratch_allowed(variant / "inner", repo, main) or "")
            self.assertIn("main checkout", sm.scratch_allowed(Path(d).resolve() / "FLOATING-WT", main, repo) or "")
            self.assertIn("contains", sm.scratch_allowed(Path(d).resolve(), repo, main) or "")

    def test_the_commands(self) -> None:
        script = Path("/s/slot.sh")
        self.assertEqual(sm.slot_command(script, "me"), ["sh", str(script), "run", "heavy", "me", "--"])
        file = sm.parse_column("library/src/binary/a_wbtest.mbt::Ziv*")
        self.assertEqual(file.module, "library")
        self.assertEqual(sm.moon_command(file), ["moon", "test", "--target", "native", "--frozen", "src/binary/a_wbtest.mbt", "-f", "Ziv*"])
        self.assertEqual(sm.moon_command(sm.parse_column("tooling/src/cli")), ["moon", "test", "--target", "native", "--frozen", "src/cli"])
        self.assertEqual(file.key, "library/src/binary/a_wbtest.mbt::Ziv*")

    def test_package_columns_are_every_test_file_of_the_directories(self) -> None:
        files = ["library/src/binary/a_wbtest.mbt", "library/src/binary/b_test.mbt", "library/src/binary/c.mbt", "library/src/decimal/d_wbtest.mbt", "library/src/binary/README.mbt.md"]
        got = sm.package_columns(files, [sm.parse_column("library/src/binary/a_wbtest.mbt")])
        self.assertEqual([c.path for c in got], ["library/src/binary/README.mbt.md", "library/src/binary/a_wbtest.mbt", "library/src/binary/b_test.mbt"])


class PackageColumnsTest(unittest.TestCase):
    """Package mode: a column that selects no test is left out, so a mutant that no running column kills is SURVIVED, not UNRESOLVED."""

    def setUp(self) -> None:
        self.dir = tempfile.TemporaryDirectory()
        self.root = Path(self.dir.name)
        package = self.root / "library/src/binary"
        package.mkdir(parents=True)
        (package / "a_wbtest.mbt").write_text('test "a" {\n}\n', encoding="utf-8")
        (package / "b_wbtest.mbt").write_text('test "b" {\n}\n', encoding="utf-8")
        (package / "data_wbtest.mbt").write_text("let table : Array[Int] = []\n", encoding="utf-8")
        (package / "README.mbt.md").write_text("no tests here\n", encoding="utf-8")
        self.mutant = mutant(expected_tests=["library/src/binary/a_wbtest.mbt"])

    def tearDown(self) -> None:
        self.dir.cleanup()

    def test_has_tests_reads_test_blocks(self) -> None:
        self.assertTrue(sm.has_tests('x\ntest "a" {\n}\n'))
        self.assertTrue(sm.has_tests('async test "a" {\n}\n'))
        self.assertFalse(sm.has_tests("let t = 1\n// test \"not a block\"\n"))

    def test_has_tests_needs_the_word_test_at_the_start_of_a_line(self) -> None:
        for text in ("tests = 1\n", "testing()\n", "test_x(1)\n", "let test = 1\n", "x test \"a\" {\n"):
            self.assertFalse(sm.has_tests(text), text)
        for text in ('  test "a" {\n}\n', '\ttest "a" {\n}\n', 'let x = 1\n    async test "a" {\n}\n'):
            self.assertTrue(sm.has_tests(text), text)

    def test_a_file_that_vanished_is_not_a_test_column(self) -> None:
        columns = [sm.Column("library/src/binary/gone_wbtest.mbt"), sm.Column("library/src/binary/a_wbtest.mbt")]
        texts = {"library/src/binary/a_wbtest.mbt": 'test "a" {\n}\n'}
        kept, dropped = sm.drop_testless(columns, texts.get)
        self.assertEqual(([c.path for c in kept], dropped), (["library/src/binary/a_wbtest.mbt"], ["library/src/binary/gone_wbtest.mbt"]))
        with mock.patch("semantic_mutation.test_files_in", return_value=["library/src/binary/gone_wbtest.mbt", "library/src/binary/b_wbtest.mbt"]):
            columns2, left_out = sm.mutant_columns(self.root, self.mutant, [], "package")
        self.assertEqual(left_out, ["library/src/binary/gone_wbtest.mbt"])
        self.assertNotIn("library/src/binary/gone_wbtest.mbt", [c.path for c in columns2])

    def test_baseline_only_runs_the_explicit_columns(self) -> None:
        ran: list[str] = []

        def fake(settings: sm.Settings, column: sm.Column) -> sm.MoonResult:
            ran.append(column.path)
            return sm.MoonResult("pass", 1, 1, 0)

        settings = sm.Settings(self.root, "none", [], 10.0, 100.0, False)
        with mock.patch("semantic_mutation.run_column", fake):
            sm.baseline_report(settings, [self.mutant], [sm.parse_column("library/src/binary/b_wbtest.mbt")], "package")
        self.assertEqual(ran, ["library/src/binary/b_wbtest.mbt"])

    def test_run_all_records_and_prints_the_left_out_columns(self) -> None:
        settings = sm.Settings(self.root, "none", [], 10.0, 100.0, False)
        stats: dict = {}
        out = io.StringIO()
        with mock.patch("semantic_mutation.baseline", return_value={}), mock.patch("semantic_mutation.warm_columns", return_value=set()), mock.patch(
            "semantic_mutation.run_mutant", return_value={"id": self.mutant.id, "status": "SURVIVED", "seconds": 0.0}
        ), contextlib.redirect_stdout(out):
            sm.run_all(settings, [self.mutant], [], "package", False, stats)
        expected = ["library/src/binary/README.mbt.md", "library/src/binary/data_wbtest.mbt"]
        self.assertEqual(stats["columns_without_tests"], expected)
        self.assertIn("2 package columns select no test and are left out: " + ", ".join(expected), out.getvalue())

    def test_the_report_meta_lists_the_left_out_columns_in_every_mode(self) -> None:
        stats = {"columns_without_tests": ["a.mbt"], "schema_guarded": 3}
        plain = sm.report_meta("rev", "none", stats, False)
        self.assertEqual(plain["columns_without_tests"], ["a.mbt"])
        self.assertNotIn("schema", plain)
        self.assertEqual(sm.report_meta("rev", "none", stats, True)["schema"], stats)
        self.assertEqual(sm.report_meta("rev", "none", {}, False)["columns_without_tests"], [])

    def test_package_mode_leaves_out_columns_without_a_test_and_names_them(self) -> None:
        columns, left_out = sm.mutant_columns(self.root, self.mutant, [], "package")
        self.assertEqual([c.path for c in columns], ["library/src/binary/a_wbtest.mbt", "library/src/binary/b_wbtest.mbt"])
        self.assertEqual(sorted(left_out), ["library/src/binary/README.mbt.md", "library/src/binary/data_wbtest.mbt"])

    def test_an_expected_column_stays_even_without_a_test(self) -> None:
        kept = mutant(expected_tests=["library/src/binary/data_wbtest.mbt"])
        columns, _ = sm.mutant_columns(self.root, kept, [], "package")
        self.assertIn("library/src/binary/data_wbtest.mbt", [c.path for c in columns])

    def test_expected_and_explicit_modes_are_unchanged(self) -> None:
        self.assertEqual(sm.mutant_columns(self.root, self.mutant, [], "expected"), (self.mutant.columns(), []))
        explicit = [sm.parse_column("library/src/binary/b_wbtest.mbt")]
        self.assertEqual(sm.mutant_columns(self.root, self.mutant, explicit, "package"), (explicit, []))

    def test_baseline_only_honours_the_package_columns(self) -> None:
        ran: list[str] = []

        def fake(settings: sm.Settings, column: sm.Column) -> sm.MoonResult:
            ran.append(column.path)
            return sm.MoonResult("pass", 1, 1, 0)

        settings = sm.Settings(self.root, "none", [], 10.0, 100.0, False)
        with mock.patch("semantic_mutation.run_column", fake):
            self.assertEqual(sm.baseline_report(settings, [self.mutant], [], "package"), 0)
            self.assertEqual(sorted(ran), ["library/src/binary/a_wbtest.mbt", "library/src/binary/b_wbtest.mbt"])
            ran.clear()
            sm.baseline_report(settings, [self.mutant], [], "expected")
        self.assertEqual(ran, ["library/src/binary/a_wbtest.mbt"])


class PanicColumnsTest(unittest.TestCase):
    """A panic-named test passes on native whether or not it aborts (core#5043): its kills must come from wasm-gc."""

    PANIC = 'test "panic a" {\n}\ntest "other" {\n}\n'

    def setUp(self) -> None:
        self.dir = tempfile.TemporaryDirectory()
        self.root = Path(self.dir.name)
        package = self.root / "library/src/binary"
        package.mkdir(parents=True)
        (package / "a_wbtest.mbt").write_text(self.PANIC, encoding="utf-8")
        (package / "b_wbtest.mbt").write_text('test "b" {\n}\n', encoding="utf-8")

    def tearDown(self) -> None:
        self.dir.cleanup()

    def test_a_native_column_never_runs_a_panic_test_as_a_kill_source(self) -> None:
        panic = sm.Column("library/src/binary/a_wbtest.mbt", "panic*", "wasm-gc")
        self.assertEqual(sm.moon_command(panic), ["moon", "test", "--target", "wasm-gc", "--frozen", "src/binary/a_wbtest.mbt", "-f", "panic*"])
        self.assertEqual(panic.key, "library/src/binary/a_wbtest.mbt::panic*@wasm-gc")
        self.assertEqual(sm.moon_command(sm.Column("library/src/binary/a_wbtest.mbt"))[3], "native")

    def test_a_file_column_with_a_panic_test_gets_a_wasm_gc_column(self) -> None:
        columns, _ = sm.mutant_columns(self.root, mutant(expected_tests=["library/src/binary/a_wbtest.mbt"]), [], "expected")
        self.assertEqual([(c.key, c.target) for c in columns], [
            ("library/src/binary/a_wbtest.mbt", "native"), ("library/src/binary/a_wbtest.mbt::panic*@wasm-gc", "wasm-gc"),
        ])

    def test_a_package_column_with_a_panic_test_in_any_file_gets_one(self) -> None:
        columns, _ = sm.mutant_columns(self.root, mutant(expected_tests=["library/src/binary"]), [], "expected")
        self.assertEqual([c.target for c in columns], ["native", "wasm-gc"])
        self.assertEqual(columns[1].path, "library/src/binary")

    def test_package_mode_adds_the_wasm_gc_column_for_the_files_it_found(self) -> None:
        columns, _ = sm.mutant_columns(self.root, mutant(expected_tests=["library/src/binary/b_wbtest.mbt"]), [], "package")
        self.assertEqual([c.key for c in columns], [
            "library/src/binary/b_wbtest.mbt", "library/src/binary/a_wbtest.mbt",
            "library/src/binary/a_wbtest.mbt::panic*@wasm-gc",
        ])

    def test_a_column_without_a_panic_test_stays_native_only(self) -> None:
        columns, _ = sm.mutant_columns(self.root, mutant(expected_tests=["library/src/binary/b_wbtest.mbt"]), [], "expected")
        self.assertEqual([c.target for c in columns], ["native"])

    def test_a_glob_that_cannot_match_a_panic_test_adds_nothing(self) -> None:
        columns, _ = sm.mutant_columns(self.root, mutant(expected_tests=["library/src/binary/a_wbtest.mbt::other"]), [], "expected")
        self.assertEqual([c.target for c in columns], ["native"])
        columns, _ = sm.mutant_columns(self.root, mutant(expected_tests=["library/src/binary/a_wbtest.mbt::pan*"]), [], "expected")
        self.assertEqual([c.target for c in columns], ["native", "wasm-gc"])

    def test_explicit_columns_are_not_changed(self) -> None:
        explicit = [sm.parse_column("library/src/binary/a_wbtest.mbt")]
        self.assertEqual(sm.mutant_columns(self.root, mutant(), explicit, "expected"), (explicit, []))

    def test_a_mutant_that_only_a_panic_test_kills_is_killed_on_wasm_gc_not_on_native(self) -> None:
        (self.root / "library/src/binary/a.mbt").write_text("if x < y {\n}\n", encoding="utf-8")
        m = mutant(expected_tests=["library/src/binary/a_wbtest.mbt"])
        columns, _ = sm.mutant_columns(self.root, m, [], "expected")
        base = {c.key: sm.MoonResult("pass", 2, 2, 0) for c in columns}
        settings = sm.Settings(self.root, "none", [], 10.0, 100.0, True)  # matrix: every column runs

        def runner(_: sm.Settings, column: sm.Column) -> sm.MoonResult:
            if column.target == "wasm-gc":  # the panic test does not abort: only wasm-gc says so
                return sm.MoonResult("fail", 1, 0, 1, (("binary/a_wbtest.mbt", "panic a"),))
            return sm.MoonResult("pass", 2, 2, 0)

        record = sm.run_mutant(settings, m, columns, base, lambda _: {"panic a": "S"}, runner)
        self.assertEqual(record["status"], "KILLED")
        self.assertEqual(record["cells"], {"library/src/binary/a_wbtest.mbt": "SURVIVED", "library/src/binary/a_wbtest.mbt::panic*@wasm-gc": "KILLED"})

    def test_async_panic_tests_are_discovered_and_other_names_are_not(self) -> None:
        text = 'async test "panic async" {\n}\n  test "panic b" {\n}\ntest "not panic" {\n}\n// test "panic c"\n'
        self.assertEqual(sm.panic_test_names(text), ["panic async", "panic b"])
        files = {"a.mbt": text}
        got = sm.panic_columns([sm.Column("a.mbt")], lambda path: [path], files.get)
        self.assertEqual([c.key for c in got], ["a.mbt::panic*@wasm-gc"])

    def test_the_extra_column_is_added_once_per_key(self) -> None:
        files = {"a.mbt": self.PANIC, "p/b.mbt": self.PANIC}
        columns = [sm.Column("a.mbt"), sm.Column("a.mbt", "panic*"), sm.Column("a.mbt", "*"), sm.Column("p/b.mbt")]
        got = sm.panic_columns(columns, lambda path: [path], files.get)
        self.assertEqual([c.key for c in got], ["a.mbt::panic*@wasm-gc", "p/b.mbt::panic*@wasm-gc"])
        again = sm.panic_columns([*columns, *got], lambda path: [path], files.get)
        self.assertEqual(again, [])

    def test_the_schema_run_redoes_a_mutant_that_native_did_not_kill_and_says_why(self) -> None:
        killed, survived = mutant(id="binary-K1"), mutant(id="binary-S1")
        chosen = [killed, survived]
        panic = [sm.Column("p/src/a_wbtest.mbt"), sm.Column("p/src/a_wbtest.mbt", "panic*", "wasm-gc")]
        settings = sm.Settings(self.root, "none", [], 10.0, 100.0, False)
        ran: list[tuple[str, int | None, tuple[str, ...]]] = []

        def fake_run(settings: sm.Settings, m: sm.Mutant, columns: Sequence[sm.Column], base: object, levels: object, runner: object = None, switch: int | None = None) -> dict[str, object]:
            ran.append((m.id, switch, tuple(c.target for c in columns)))
            return {"id": m.id, "status": "KILLED" if m.id == "binary-K1" else "SURVIVED", "seconds": 0.0}

        class FakeTree:
            def __init__(self, scratch: Path) -> None:
                pass

            def __enter__(self) -> "FakeTree":
                return self

            def __exit__(self, *_: object) -> None:
                pass

        plan = sm.SchemaPlan({}, {"binary-K1": 1, "binary-S1": 2}, {}, {})
        stats: dict[str, Any] = {}
        out = io.StringIO()
        with mock.patch("semantic_mutation.mutant_columns", return_value=(panic, [])), mock.patch("semantic_mutation.SchemaTree", FakeTree), mock.patch(
            "semantic_mutation.build_schema", return_value=(plan, {})
        ), mock.patch("semantic_mutation.canary_ok", return_value=True), mock.patch("semantic_mutation.baseline", return_value={}), mock.patch(
            "semantic_mutation.run_mutant", fake_run
        ), contextlib.redirect_stdout(out):
            results = sm.run_all(settings, chosen, [], "expected", True, stats)
        self.assertEqual(ran, [("binary-K1", 1, ("native",)), ("binary-S1", 2, ("native",)), ("binary-S1", None, ("native", "wasm-gc"))])
        self.assertEqual([r["id"] for r in results], ["binary-K1", "binary-S1"])
        self.assertEqual(stats["schema_guarded"], 1)
        self.assertEqual(stats["schema_fallback"], {"binary-S1": sm.PANIC_RERUN_REASON})
        self.assertIn(f"binary-S1\tfalls back to one build: {sm.PANIC_RERUN_REASON}", out.getvalue())
        self.assertNotIn("the batch was not usable", out.getvalue())

    def test_the_schema_run_is_native_only_and_a_not_killed_mutant_is_redone(self) -> None:
        cols = [sm.Column("p/src/a_wbtest.mbt"), sm.Column("p/src/a_wbtest.mbt", "panic*", "wasm-gc")]
        self.assertEqual(sm.native_columns(cols), cols[:1])
        self.assertTrue(sm.needs_panic_run(cols, {"status": "SURVIVED"}))
        self.assertFalse(sm.needs_panic_run(cols, {"status": "KILLED"}))
        self.assertFalse(sm.needs_panic_run(cols[:1], {"status": "SURVIVED"}))


class RunMutantTest(unittest.TestCase):
    """The application of a mutant, with a fake `moon test`: the file is mutated while it runs and
    restored after it, whatever happens."""

    def setUp(self) -> None:
        self.dir = tempfile.TemporaryDirectory()
        self.root = Path(self.dir.name)
        (self.root / "library/src/binary").mkdir(parents=True)
        self.source = self.root / "library/src/binary/a.mbt"
        self.source.write_text("if x < y {\n}\n", encoding="utf-8")
        self.settings = sm.Settings(self.root, "none", [], 10.0, 100.0, False)
        self.base = {ZIV: sm.MoonResult("pass", 1, 1, 0)}
        self.seen: list[str] = []

    def tearDown(self) -> None:
        self.dir.cleanup()

    def run_with(self, outcome: sm.MoonResult, m: sm.Mutant | None = None, again: sm.MoonResult | None = None) -> dict[str, object]:
        calls = []

        def runner(settings: sm.Settings, column: sm.Column) -> sm.MoonResult:
            self.seen.append(self.source.read_text(encoding="utf-8"))
            calls.append(1)
            return outcome if len(calls) == 1 or again is None else again

        return sm.run_mutant(self.settings, m or mutant(), [sm.parse_column(ZIV)], self.base, lambda _: {"t": "S"}, runner)

    def test_a_kill_is_seen_with_the_mutated_text_and_the_file_is_restored(self) -> None:
        killed = sm.MoonResult("fail", 1, 0, 1, (("binary/elementary_ziv_driver_wbtest.mbt", "t"),))
        r = self.run_with(killed)
        self.assertEqual(self.seen, ["if x <= y {\n}\n"] * 2)  # the kill and its repetition, both on the mutated text
        self.assertEqual(self.source.read_text(encoding="utf-8"), "if x < y {\n}\n")
        self.assertEqual((r["status"], r["killers"], r["s_only"]), ("KILLED", ["library/src/binary/elementary_ziv_driver_wbtest.mbt::t"], True))
        self.assertEqual(r["cells"], {ZIV: "KILLED"})

    def test_a_survivor(self) -> None:
        self.assertEqual(self.run_with(sm.MoonResult("pass", 1, 1, 0))["status"], "SURVIVED")

    def test_a_site_that_moved_is_invalid_and_nothing_is_run(self) -> None:
        r = self.run_with(sm.MoonResult("pass", 1, 1, 0), m=mutant(site="x << y"))
        self.assertEqual((r["status"], self.seen), ("INVALID", []))
        self.assertIn("0 times", r["details"]["invalid"])  # type: ignore[index]

    def test_a_missing_file_is_invalid(self) -> None:
        self.assertEqual(self.run_with(sm.MoonResult("pass", 1, 1, 0), m=mutant(file="library/src/binary/none.mbt"))["status"], "INVALID")

    def test_a_build_failure_is_not_a_kill(self) -> None:
        self.assertEqual(self.run_with(sm.MoonResult("build"))["status"], "BUILD_FAILURE")

    def test_a_failing_baseline_is_an_infrastructure_failure_never_a_kill(self) -> None:
        self.base = {ZIV: sm.MoonResult("fail", 1, 0, 1)}
        self.assertEqual(self.run_with(sm.MoonResult("fail", 1, 0, 1))["status"], "INFRASTRUCTURE_FAILURE")

    def test_the_file_is_restored_when_the_run_raises(self) -> None:
        def boom(settings: sm.Settings, column: sm.Column) -> sm.MoonResult:
            raise KeyboardInterrupt

        with self.assertRaises(KeyboardInterrupt):
            sm.run_mutant(self.settings, mutant(), [sm.parse_column(ZIV)], self.base, lambda _: {}, boom)
        self.assertEqual(self.source.read_text(encoding="utf-8"), "if x < y {\n}\n")

    def test_the_default_run_stops_at_the_first_kill_and_the_matrix_runs_every_column(self) -> None:
        killed = sm.MoonResult("fail", 1, 0, 1, (("binary/x_wbtest.mbt", "t"),))
        second = "library/src/binary/b_wbtest.mbt"
        self.base[second] = sm.MoonResult("pass", 1, 1, 0)
        columns = [sm.parse_column(ZIV), sm.parse_column(second)]
        r = sm.run_mutant(self.settings, mutant(), columns, self.base, lambda _: {}, lambda s, c: killed)
        self.assertEqual(r["cells"], {ZIV: "KILLED", second: "NOT_EXECUTED"})
        self.settings.matrix = True
        r = sm.run_mutant(self.settings, mutant(), columns, self.base, lambda _: {}, lambda s, c: killed)
        self.assertEqual(r["cells"], {ZIV: "KILLED", second: "KILLED"})

    def test_a_mutant_that_runs_out_of_time_leaves_the_rest_not_executed_and_is_unresolved(self) -> None:
        self.settings.mutant_timeout = -1.0
        r = self.run_with(sm.MoonResult("pass", 1, 1, 0))
        self.assertEqual((r["status"], r["cells"]), ("UNRESOLVED", {ZIV: "NOT_EXECUTED"}))

    def test_a_timeout_of_a_termination_mutant_needs_a_confirming_rerun_and_a_fast_baseline(self) -> None:
        late = sm.MoonResult("timeout", timed_out=True, seconds=60.0)
        self.base = {ZIV: sm.MoonResult("pass", 1, 1, 0, seconds=1.0)}
        self.settings.test_timeout = 60.0
        term = mutant(kill_kind="termination")
        with mock.patch.object(sm.host, "load_average", return_value=(0.5, 0.5, 0.5)):
            self.assertEqual(self.run_with(late, term, late)["status"], "KILLED")  # twice
            self.assertEqual(self.run_with(late, term, sm.MoonResult("pass", 1, 1, 0))["status"], "TIMEOUT")  # the rerun finished
            self.assertEqual(self.run_with(late, mutant(), late)["status"], "TIMEOUT")  # not a termination mutant
            self.base = {ZIV: sm.MoonResult("pass", 1, 1, 0, seconds=30.0)}
            self.assertEqual(self.run_with(late, term, late)["status"], "TIMEOUT")  # the baseline is itself slow

    def test_a_kill_must_repeat_a_flaky_failure_is_not_a_kill(self) -> None:
        killed = sm.MoonResult("fail", 1, 0, 1, (("binary/t_wbtest.mbt", "t"),), exit_status=1)
        passed = sm.MoonResult("pass", 1, 1, 0, exit_status=0)
        self.assertEqual(self.run_with(killed, again=killed)["status"], "KILLED")
        flaky = self.run_with(killed, again=passed)
        self.assertEqual(flaky["status"], "UNRESOLVED")
        self.assertEqual(flaky["cells"], {ZIV: "INCONCLUSIVE"})
        other = sm.MoonResult("fail", 1, 0, 1, (("binary/t_wbtest.mbt", "another"),), exit_status=1)
        self.assertEqual(self.run_with(killed, again=other)["status"], "UNRESOLVED")  # a different test failed the second time

    def test_kill_repeated_needs_a_failing_rerun_naming_one_of_the_same_tests(self) -> None:
        a = sm.MoonResult("fail", 2, 0, 2, (("f", "x"), ("f", "y")))
        self.assertTrue(sm.kill_repeated(a, sm.MoonResult("fail", 2, 1, 1, (("f", "y"),))))
        self.assertFalse(sm.kill_repeated(a, sm.MoonResult("fail", 2, 1, 1, (("f", "z"),))))
        self.assertFalse(sm.kill_repeated(a, sm.MoonResult("pass", 2, 2, 0)))
        self.assertFalse(sm.kill_repeated(a, sm.MoonResult("timeout", timed_out=True)))
        self.assertFalse(sm.kill_repeated(a, sm.MoonResult("inconsistent", 2, 1, 1, (("f", "x"),))))  # the same names, but an unreliable run

    def test_the_load_at_both_the_first_and_the_second_timeout_counts(self) -> None:
        late = sm.MoonResult("timeout", timed_out=True, seconds=60.0)
        self.base = {ZIV: sm.MoonResult("pass", 1, 1, 0, seconds=1.0)}
        self.settings.test_timeout = 60.0
        with mock.patch.object(os, "cpu_count", return_value=4):
            for loads, expected in (((0.5, 0.5), "KILLED"), ((100.0, 0.5), "TIMEOUT"), ((0.5, 100.0), "TIMEOUT")):
                with mock.patch.object(sm.host, "load_average", side_effect=[(v, 0.0, 0.0) for v in loads]):
                    self.assertEqual(self.run_with(late, mutant(kill_kind="termination"), late)["status"], expected, loads)
        for loads in (((), (0.5,)), ((0.5,), ()), ((), ())):
            with mock.patch.object(sm.host, "load_average", side_effect=loads):
                self.assertEqual(self.run_with(late, mutant(kill_kind="termination"), late)["status"], "TIMEOUT", loads)

    def test_the_process_evidence_is_kept_in_the_record(self) -> None:
        r = self.run_with(sm.MoonResult("pass", 3, 3, 0, exit_status=0, seconds=2.0), m=mutant())
        self.base = {ZIV: sm.MoonResult("pass", 3, 3, 0)}
        r = self.run_with(sm.MoonResult("pass", 3, 3, 0, exit_status=5, term_signal=11, seconds=2.0))
        detail = cast(dict[str, Any], cast(dict[str, Any], r["details"])[ZIV])
        self.assertEqual((detail["exit_status"], detail["signal"], detail["kind"], detail["baseline_total"]), (5, 11, "pass", 3))

    def test_an_incomplete_run_is_unresolved_not_survived(self) -> None:
        self.base = {ZIV: sm.MoonResult("pass", 7, 7, 0)}
        self.assertEqual(self.run_with(sm.MoonResult("pass", 6, 6, 0))["status"], "UNRESOLVED")


def done(mid: str, status: str, killers: list[str] | None = None, cells: dict[str, str] | None = None) -> dict[str, object]:
    return result(mid, status, killers if killers is not None else (["t::a"] if status == "KILLED" else []), cells=cells or {})


class WarmBaselineTest(unittest.TestCase):
    """The time a termination kill is compared with must be the test's own, not the first run with the build."""

    def run_baseline(self, results: list[sm.MoonResult], warm: set[str]) -> tuple[dict[str, sm.MoonResult], int]:
        calls: list[str] = []

        def fake(settings: sm.Settings, column: sm.Column) -> sm.MoonResult:
            calls.append(column.key)
            return results[min(len(calls), len(results)) - 1]

        real = sm.run_column
        sm.run_column = fake
        try:
            out = sm.baseline(sm.Settings(Path("/"), "none", [], 10.0, 10.0, False), [sm.parse_column(ZIV)], warm)
        finally:
            sm.run_column = real
        return out, len(calls)

    def test_a_termination_column_is_run_twice_and_the_faster_time_kept(self) -> None:
        cold, warm = sm.MoonResult("pass", 3, 3, 0, seconds=90.0), sm.MoonResult("pass", 3, 3, 0, seconds=2.0)
        out, calls = self.run_baseline([cold, warm], {ZIV})
        self.assertEqual((calls, out[ZIV].seconds, out[ZIV].total), (2, 2.0, 3))

    def test_other_columns_are_run_once(self) -> None:
        out, calls = self.run_baseline([sm.MoonResult("pass", 3, 3, 0, seconds=90.0), sm.MoonResult("pass", 3, 3, 0, seconds=2.0)], set())
        self.assertEqual((calls, out[ZIV].seconds), (1, 90.0))

    def test_a_failing_first_run_is_not_repeated_and_a_slower_second_run_does_not_win(self) -> None:
        out, calls = self.run_baseline([sm.MoonResult("fail", 3, 2, 1, seconds=1.0)], {ZIV})
        self.assertEqual((calls, out[ZIV].kind), (1, "fail"))
        out, calls = self.run_baseline([sm.MoonResult("pass", 3, 3, 0, seconds=2.0), sm.MoonResult("pass", 3, 3, 0, seconds=50.0)], {ZIV})
        self.assertEqual(out[ZIV].seconds, 2.0)
        out, calls = self.run_baseline([sm.MoonResult("pass", 3, 3, 0, seconds=20.0), sm.MoonResult("build", seconds=1.0)], {ZIV})
        self.assertEqual(out[ZIV].seconds, 20.0)  # a faster failing second run is not a time to trust

    def test_the_warm_columns_are_those_of_termination_mutants(self) -> None:
        a, b = mutant(kill_kind="termination"), mutant(id="binary-X2")
        plans = {a.id: [sm.parse_column(ZIV)], b.id: [sm.parse_column("library/src/binary/other_wbtest.mbt")]}
        self.assertEqual(sm.warm_columns([a, b], plans), {ZIV})
        self.assertEqual(sm.warm_columns([b], plans), set())


class AcceptedEntryTest(unittest.TestCase):
    BASE = {"mutant": "binary-S", "argument": "a", "look_again": "l"}
    PEOPLE = ("Alex Example", "alex-example")
    FILES = {"docs/decisions/2026-12-01.md"}
    GOOD = {"status": "accepted", "approved_by": "Alex Example", "approval_reference": "https://github.com/Luna-Flow/floating/pull/903#issuecomment-1", "approved_on": "2026-12-01"}

    def parse_people(self, people: tuple[str, ...], fields: dict[str, str]) -> tuple[list[sm.Accepted], list[str]]:
        return sm.parse_accepted({"accepted": [{**self.BASE, **fields}]}, people, lambda path: path in self.FILES)

    def parse(self, **fields: str) -> tuple[list[sm.Accepted], list[str]]:
        return self.parse_people(self.PEOPLE, fields)

    def test_a_pending_entry_names_who_proposed_it_and_has_no_approval(self) -> None:
        ok, problems = self.parse(status="pending approval", proposed_by="a worker", proposed_on="2026-12-01")
        self.assertEqual((problems, [(a.status, a.formal) for a in ok]), ([], [("pending approval", False)]))
        _, problems = self.parse(status="pending approval", proposed_by="a worker")
        self.assertIn("missing ['proposed_on']", problems[0])
        _, problems = self.parse(status="pending approval", proposed_by="w", proposed_on="d", approved_by="Alex")
        self.assertIn("carries approval fields", problems[0])

    def test_an_accepted_entry_needs_a_listed_person_a_place_and_a_date(self) -> None:
        ok, problems = self.parse(**self.GOOD)
        self.assertEqual((problems, [a.formal for a in ok]), ([], [True]))
        for missing in ("approved_by", "approval_reference", "approved_on"):
            _, problems = self.parse(**{**self.GOOD, missing: ""})
            self.assertIn(f"missing ['{missing}']", problems[0], missing)

    def test_only_a_person_on_the_allow_list_can_approve(self) -> None:
        for who in ("dependabot[bot]", "github-actions", "automation script", "Somebody Else", "alex example", "Alex", "the maintainer", "KCN"):
            ok, problems = self.parse(**{**self.GOOD, "approved_by": who})
            self.assertEqual(ok, [], who)
            self.assertTrue("allow list" in problems[0] or "automated role" in problems[0], (who, problems))
        self.assertEqual(self.parse(**{**self.GOOD, "approved_by": "alex-example"})[1], [])  # the login counts as well
        ok, problems = self.parse_people((), self.GOOD)  # an empty list: nobody can approve
        self.assertEqual(ok, [])
        self.assertIn("is not on the allow list approvers.json", problems[0])

    def test_an_automated_role_cannot_approve_even_when_listed(self) -> None:
        for word in ("manager", "session", "claude", "Claude", "agent", "assistant", "worker", "reviewer", "bot", "llm", "gpt", "D7", "D12", "model", "AI"):
            ok, problems = self.parse_people((f"Pat {word}",), {**self.GOOD, "approved_by": f"Pat {word}"})
            self.assertEqual(ok, [], word)
            self.assertIn("names an automated role", problems[0], word)
        ok, problems = self.parse_people(("Alexandra Marie-Ai Example",), {**self.GOOD, "approved_by": "Alexandra Marie-Ai Example"})
        self.assertEqual((problems, len(ok)), ([], 1))

    def test_the_approvers_file_is_an_allow_list_of_persons(self) -> None:
        names, problems = sm.parse_approvers({"approvers": [{"name": "Alex Example", "github": "alex-example"}, {"name": "Sam Person"}]})
        self.assertEqual((names, problems), (["Alex Example", "alex-example", "Sam Person"], []))
        self.assertEqual(sm.parse_approvers({"approvers": []}), ([], []))
        for bad in ({"name": ""}, {"github": "x"}, {"name": "a", "extra": 1}, "text"):
            self.assertEqual(len(sm.parse_approvers({"approvers": [bad]})[1]), 1, bad)
        for role in ({"name": "release manager"}, {"name": "Pat", "github": "github-actions-bot"}, {"name": "Claude"}):
            names, problems = sm.parse_approvers({"approvers": [role]})
            self.assertEqual((names, len(problems)), ([], 1), role)

    def test_the_place_of_the_approval_is_a_repository_file_or_a_pull_request_or_issue_of_this_repository(self) -> None:
        for ref in ("https://github.com/Luna-Flow/floating/pull/903", "https://github.com/Luna-Flow/floating/issues/12#issuecomment-99", "docs/decisions/2026-12-01.md", "docs/decisions/2026-12-01.md#section"):
            self.assertEqual(self.parse(**{**self.GOOD, "approval_reference": ref})[1], [], ref)
        for ref in ("yes", "https://x", "a#b", "https://github.com/other/repo/pull/1", "https://github.com/Luna-Flow/floating/pull/x", "https://evil.example/Luna-Flow/floating/pull/1",
                    "http://github.com/Luna-Flow/floating/pull/1", "docs/decisions/missing.md", "../etc/passwd", "/etc/hosts", "docs/../docs/decisions/2026-12-01.md", "https://github.com/Luna-Flow/floating/pull/1/files",
                    "https://github.com/other/floating/pull/1", "https://github.com/Luna-Flow/floating/pull/1\n", "https://github.com/Luna-Flow/floating/pull/1#a\n"):
            self.assertIn("approval_reference must be", self.parse(**{**self.GOOD, "approval_reference": ref})[1][0], ref)

    def test_a_path_that_climbs_out_or_is_absolute_is_refused_even_if_the_file_exists(self) -> None:
        for ref in ("../etc/passwd", "/etc/hosts", "docs/../../x.md", "a/../b.md"):
            _, problems = sm.parse_accepted({"accepted": [{**self.BASE, **self.GOOD, "approval_reference": ref}]}, self.PEOPLE, lambda path: True)
            self.assertIn("approval_reference must be", problems[0], ref)
        ok, problems = sm.parse_accepted({"accepted": [{**self.BASE, **self.GOOD, "approval_reference": "docs/x.md#a"}]}, self.PEOPLE, lambda path: path == "docs/x.md")
        self.assertEqual((problems, len(ok)), ([], 1))  # the anchor is not part of the path

    def test_the_registry_loader_reads_the_allow_list_and_checks_files_against_its_root(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            registry, root = Path(d) / "reg", Path(d) / "tree"
            registry.mkdir()
            (root / "docs").mkdir(parents=True)
            (root / "docs/decision.md").write_text("approved")
            for package in sm.PACKAGES:
                (registry / f"{package}.json").write_text(sm.canonical_json({"package": package, "mutants": [raw(site="s")] if package == "binary" else []}))
            entry = {**self.BASE, "mutant": "binary-X1", **self.GOOD, "approval_reference": "docs/decision.md"}
            (registry / sm.ACCEPTED_FILE).write_text(sm.canonical_json({"accepted": [entry]}))
            (registry / sm.APPROVERS_FILE).write_text(sm.canonical_json({"approvers": [{"name": "Alex Example"}]}))
            accepted, problems = sm.load_registry(registry, root)[1:]
            self.assertEqual((problems, [a.formal for a in accepted]), ([], [True]))
            (root / "docs/decision.md").unlink()
            self.assertIn("approval_reference must be", sm.load_registry(registry, root)[2][0])
            (root / "docs/decision.md").write_text("again")
            (registry / sm.APPROVERS_FILE).write_text(sm.canonical_json({"approvers": []}))
            self.assertIn("is not on the allow list", sm.load_registry(registry, root)[2][0])
            (registry / sm.APPROVERS_FILE).unlink()  # no list: nobody
            self.assertIn("is not on the allow list", sm.load_registry(registry, root)[2][0])
            (registry / sm.APPROVERS_FILE).write_text(sm.canonical_json({"approvers": [{"name": "Release Manager"}]}))
            self.assertIn("approvers.json: approver 'Release Manager': names an automated role", sm.load_registry(registry, root)[2])

    def test_a_status_must_be_one_of_the_two_and_unknown_fields_are_refused(self) -> None:
        self.assertIn("status must be", self.parse(status="approved")[1][0])
        self.assertIn("status must be", self.parse()[1][0])
        self.assertIn("unknown fields ['owner']", self.parse(status="pending approval", proposed_by="w", proposed_on="d", owner="manager")[1][0])

    def test_the_committed_allow_list_is_the_maintainer_alone(self) -> None:
        data = json.loads((sm.REGISTRY_DIR / sm.APPROVERS_FILE).read_text(encoding="utf-8"))
        self.assertEqual(data, {"approvers": [{"name": "KCN-judu", "github": "KCN-judu"}]})  # a session does not choose who may approve; the maintainer's review of a change here is the control

    def test_the_committed_entries_follow_the_maintainers_decision(self) -> None:
        accepted = {a.mutant: a for a in sm.load_registry(sm.REGISTRY_DIR)[1]}
        # C02 and C04 left the list when tests killed their mutants (elementary_ziv_driver_wbtest.mbt)
        formal_names = sorted(name for name, a in accepted.items() if a.formal)
        self.assertEqual(formal_names, ["certified-C01", "certified-C03", "interval-M20", "interval-N05", "interval-N08", "interval-R19", "interval-R21", "interval-T19", "interval-V13"])
        for name, a in accepted.items():  # decided 2026-12-01
            if a.formal:
                self.assertEqual((a.approved_by, a.approved_on), ("KCN-judu", "2026-12-01"), name)
            else:  # a proposal of a worker: pending, never counted as accepted (loop round 2a, interval)
                self.assertEqual(a.status, "pending approval", name)
                self.assertTrue(name.startswith("interval-"), name)
                self.assertEqual((a.approved_by, a.approval_reference, a.approved_on), ("", "", ""), name)


class AcceptanceTest(unittest.TestCase):
    ACCEPTED = [formal("binary-S")]

    def test_killed_equivalent_and_accepted_survivors_are_acceptable(self) -> None:
        rs = [done("binary-K", "KILLED"), done("binary-E", "PROVEN_EQUIVALENT"), done("binary-S", "SURVIVED")]
        self.assertEqual(sm.acceptance(rs, ["binary-K", "binary-E", "binary-S"], self.ACCEPTED), [])

    def test_a_pending_proposal_is_not_an_acceptance(self) -> None:
        reasons = sm.acceptance([done("binary-S", "SURVIVED")], ["binary-S"], [pending("binary-S")])
        self.assertEqual(reasons, ["binary-S: survivor pending approval (a proposal is not an acceptance)"])
        self.assertEqual(sm.acceptance([done("binary-S", "SURVIVED")], ["binary-S"], [formal("binary-S")]), [])
        cuts = sm.report_cuts([done("binary-S", "SURVIVED"), done("binary-T", "SURVIVED")], [pending("binary-S"), formal("binary-T")])
        self.assertEqual((cuts["survivors_accepted"], cuts["survivors_pending"], cuts["survivors_unaccepted"]), (["binary-T"], ["binary-S"], ["binary-S"]))

    def test_no_other_status_is_acceptable(self) -> None:
        for status in ("INVALID", "BUILD_FAILURE", "TIMEOUT", "INFRASTRUCTURE_FAILURE", "UNRESOLVED"):
            self.assertEqual(sm.acceptance([done("binary-X", status)], ["binary-X"]), [f"binary-X: {status}"], status)
        self.assertEqual(sm.acceptance([done("binary-U", "SURVIVED")], ["binary-U"], self.ACCEPTED), ["binary-U: unaccepted survivor"])

    def test_the_statuses_are_a_whitelist_an_unknown_one_is_never_success(self) -> None:
        for status in ("WHATEVER", "NOT_RUN", "", "killed", "PASSED"):
            got = sm.acceptance([done("binary-X", status, cells={"c": "KILLED"})], ["binary-X"])
            self.assertEqual(got, [f"binary-X: unknown status {status!r}"], status)
        self.assertEqual(sm.ACCEPTABLE_STATUSES, ("KILLED", "PROVEN_EQUIVALENT", "SURVIVED"))

    def test_an_empty_selection_and_a_missing_result_are_not_success(self) -> None:
        self.assertEqual(sm.acceptance([], []), ["empty selection: nothing was audited"])
        self.assertEqual(sm.acceptance([done("binary-K", "KILLED")], ["binary-K", "binary-M"]), ["binary-M: not executed (incomplete execution)"])

    def test_a_kill_needs_a_failing_test_and_no_column_may_be_a_selector_or_infrastructure_problem(self) -> None:
        self.assertEqual(sm.acceptance([done("binary-K", "KILLED", [])], ["binary-K"]), ["binary-K: KILLED without a failing test"])
        for cell in ("INCONCLUSIVE", "INFRASTRUCTURE_FAILURE", "BUILD_FAILURE"):
            got = sm.acceptance([done("binary-K", "KILLED", cells={"c": "KILLED", "z": cell})], ["binary-K"])
            self.assertEqual(got, [f"binary-K: column z is {cell}"], cell)
        self.assertEqual(sm.acceptance([done("binary-K", "KILLED", cells={"c": "KILLED", "z": "NOT_EXECUTED"})], ["binary-K"]), [])  # stopped at the first kill

    def test_a_blocking_status_is_reported_once_not_again_for_its_cells(self) -> None:
        self.assertEqual(sm.acceptance([done("binary-B", "BUILD_FAILURE", cells={"c": "BUILD_FAILURE"})], ["binary-B"]), ["binary-B: BUILD_FAILURE"])

    def test_the_verdict_text_says_whether_the_run_gates(self) -> None:
        self.assertIn("exploratory run reports and does not gate", sm.format_acceptance({"mode": "exploratory", "accepted": False, "reasons": ["x"]}))
        self.assertIn("NOT ACCEPTED\n- x", sm.format_acceptance({"mode": "strict", "accepted": False, "reasons": ["x"]}))
        self.assertIn("PASSED", sm.format_acceptance({"mode": "strict", "accepted": True, "reasons": []}))


class ExitStatusTest(unittest.TestCase):
    def main(self, *argv: str) -> int:
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            return sm.main(list(argv))

    def test_an_empty_selection_did_not_execute_the_audit_strict_or_not(self) -> None:
        self.assertEqual(self.main("run", "--id", "nosuch-mutant"), sm.EXIT_NOT_EXECUTED)
        self.assertEqual(self.main("run", "--strict", "--id", "nosuch-mutant"), sm.EXIT_NOT_EXECUTED)

    def test_an_empty_selection_is_a_success_only_when_allowed(self) -> None:
        self.assertEqual(self.main("run", "--strict", "--allow-empty", "--id", "nosuch-mutant"), sm.EXIT_ACCEPTED)

    def test_a_malformed_registry_did_not_execute_the_audit(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            self.assertEqual(self.main("run", "--registry", d, "--id", "x"), sm.EXIT_NOT_EXECUTED)

    def test_strict_with_a_mode_that_audits_nothing_is_not_executed(self) -> None:
        for flag in ("--dry-run", "--baseline-only", "--build-only"):
            with mock.patch("semantic_mutation.subprocess.run") as ran, mock.patch("semantic_mutation.prepare_scratch") as prepared:
                self.assertEqual(self.main("run", "--strict", flag, "--limit", "2"), sm.EXIT_NOT_EXECUTED, flag)
            self.assertEqual((ran.call_count, prepared.call_count), (0, 0), f"{flag} started something")
        self.assertEqual(self.main("run", "--dry-run", "--limit", "2"), sm.EXIT_ACCEPTED)  # a listing, not a gate

    def test_only_a_strict_run_with_reasons_is_rejected(self) -> None:
        self.assertEqual(sm.run_exit_status(True, ["x"]), sm.EXIT_REJECTED)
        self.assertEqual(sm.run_exit_status(True, []), sm.EXIT_ACCEPTED)
        self.assertEqual(sm.run_exit_status(False, ["x"]), sm.EXIT_ACCEPTED)  # exploratory: executed, reported, not gated
        self.assertEqual(sm.run_exit_status(False, []), sm.EXIT_ACCEPTED)

    def test_the_three_exit_statuses_are_distinct(self) -> None:
        self.assertEqual(len({sm.EXIT_ACCEPTED, sm.EXIT_REJECTED, sm.EXIT_NOT_EXECUTED}), 3)
        self.assertEqual((sm.EXIT_ACCEPTED, sm.EXIT_REJECTED, sm.EXIT_NOT_EXECUTED), (0, 1, 2))

    def test_a_saved_report_is_judged_strictly(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            report = Path(d) / "r.json"
            report.write_text(json.dumps({"results": [done("binary-X", "BUILD_FAILURE"), done("binary-K", "KILLED")]}))
            self.assertEqual(self.main("report", str(report), "--strict"), sm.EXIT_REJECTED)
            self.assertEqual(self.main("report", str(report)), sm.EXIT_ACCEPTED)
            report.write_text(json.dumps({"results": [done("binary-K", "KILLED")]}))
            self.assertEqual(self.main("report", str(report), "--strict"), sm.EXIT_ACCEPTED)


class LockTest(unittest.TestCase):
    def test_one_writer_per_worktree_and_a_dead_pid_is_taken_over(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            scratch = Path(d)
            with sm.Lock(scratch):
                with self.assertRaisesRegex(RuntimeError, "one writer"):
                    sm.Lock(scratch).__enter__()
            self.assertFalse((scratch / ".semantic_mutation.lock").exists())
            (scratch / ".semantic_mutation.lock").write_text("999999999 old\n")
            with sm.Lock(scratch):
                self.assertTrue((scratch / ".semantic_mutation.lock").exists())

    def test_a_live_pid_of_another_process_blocks(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            (Path(d) / ".semantic_mutation.lock").write_text(f"{os.getppid()} parent\n")
            with self.assertRaises(RuntimeError):
                sm.Lock(Path(d)).__enter__()


def init_repo(path: Path) -> None:
    for command in (["init", "-q", "-b", "main"], ["config", "user.email", "t@example.com"], ["config", "user.name", "t"]):
        subprocess.run(["git", *command], cwd=path, check=True, capture_output=True)


def commit(path: Path, message: str) -> str:
    subprocess.run(["git", "add", "-A"], cwd=path, check=True, capture_output=True)
    subprocess.run(["git", "commit", "-q", "-m", message], cwd=path, check=True, capture_output=True)
    return subprocess.run(["git", "rev-parse", "HEAD"], cwd=path, check=True, capture_output=True, text=True).stdout.strip()


class ScratchWorktreeTest(unittest.TestCase):
    """`prepare_scratch` on a temporary git repository: it creates a clean worktree on the revision
    and refuses a dirty one, one on another revision, and a place inside a checkout."""

    def setUp(self) -> None:
        self.dir = tempfile.TemporaryDirectory()
        self.base = Path(self.dir.name).resolve()
        self.repo = self.base / "repo"
        self.repo.mkdir()
        init_repo(self.repo)
        (self.repo / "a.txt").write_text("one\n")
        self.first = commit(self.repo, "first")
        (self.repo / "a.txt").write_text("two\n")
        self.second = commit(self.repo, "second")

    def tearDown(self) -> None:
        self.dir.cleanup()

    def test_a_new_worktree_is_created_on_the_revision_and_reused_while_clean(self) -> None:
        scratch = self.base / "scratch"
        self.assertIsNone(sm.prepare_scratch(scratch, self.second, self.repo))
        self.assertEqual((scratch / "a.txt").read_text(), "two\n")
        self.assertIsNone(sm.prepare_scratch(scratch, self.second, self.repo))

    def test_a_worktree_with_a_changed_tracked_file_is_refused(self) -> None:
        scratch = self.base / "scratch"
        sm.prepare_scratch(scratch, self.second, self.repo)
        (scratch / "a.txt").write_text("someone's work\n")
        problem = sm.prepare_scratch(scratch, self.second, self.repo)
        self.assertIn("uncommitted changes", problem or "")
        self.assertEqual((scratch / "a.txt").read_text(), "someone's work\n")

    def test_a_worktree_on_another_revision_is_refused(self) -> None:
        scratch = self.base / "scratch"
        sm.prepare_scratch(scratch, self.first, self.repo)
        problem = sm.prepare_scratch(scratch, self.second, self.repo)
        self.assertIn("not on", problem or "")
        self.assertIn(self.first[:10], problem or "")

    def test_a_place_inside_the_checkout_is_refused_before_anything_is_made(self) -> None:
        inside = self.repo / "scratch"
        self.assertIn("this checkout", sm.prepare_scratch(inside, self.second, self.repo) or "")
        self.assertFalse(inside.exists())


class ChangedPathsTest(unittest.TestCase):
    """The gate's two modes on a temporary repository: a diff that moves a mutated line fails, a diff
    that touches no mutated file passes although another site has moved."""

    def setUp(self) -> None:
        self.dir = tempfile.TemporaryDirectory()
        self.root = Path(self.dir.name)
        init_repo(self.root)
        for name, text in (("a", "if x < y {\n}\n"), ("b", "if p < q {\n}\n")):
            (self.root / f"library/src/binary").mkdir(parents=True, exist_ok=True)
            (self.root / f"library/src/binary/{name}.mbt").write_text(text)
        (self.root / ZIV).write_text("test\n")
        self.base = commit(self.root, "base")
        self.mutants = [mutant(id="binary-X1", file="library/src/binary/a.mbt"), mutant(id="binary-X2", file="library/src/binary/b.mbt", site="p < q", replacement="p <= q")]

    def tearDown(self) -> None:
        self.dir.cleanup()

    def test_the_paths_that_differ_from_the_base(self) -> None:
        (self.root / "library/src/binary/a.mbt").write_text("if x > y {\n}\n")
        self.assertEqual(sm.changed_paths(self.root, self.base), {"library/src/binary/a.mbt"})
        self.assertIsNone(sm.changed_paths(self.root, "no-such-revision"))

    def test_a_diff_that_moves_a_mutated_line_fails_the_gate(self) -> None:
        (self.root / "library/src/binary/a.mbt").write_text("if x > y {\n}\n")
        touched = sm.changed_paths(self.root, self.base)
        self.assertEqual(sm.site_problems(self.root, self.mutants, touched), ["binary-X1: the site occurs 0 times in library/src/binary/a.mbt, not once"])

    def test_a_diff_that_touches_no_site_passes_even_if_another_site_has_moved(self) -> None:
        (self.root / "library/src/binary/b.mbt").write_text("if p > q {\n}\n")  # moved, and committed in an earlier change
        self.base = commit(self.root, "moved earlier")
        (self.root / "library/src/binary/unrelated.mbt").write_text("let z = 1\n")
        touched = sm.changed_paths(self.root, self.base)
        self.assertEqual(sm.site_problems(self.root, self.mutants, touched), [])
        self.assertEqual(len(sm.site_problems(self.root, self.mutants)), 1)  # the full check (the nightly report) still sees it

    def test_a_diff_that_adds_a_second_copy_of_a_site_in_the_file_fails(self) -> None:
        (self.root / "library/src/binary/a.mbt").write_text("if x < y {\n}\nif x < y {\n}\n")
        touched = sm.changed_paths(self.root, self.base)
        self.assertIn("2 times", sm.site_problems(self.root, self.mutants, touched)[0])

    def test_a_removed_expected_test_fails_the_gate_of_its_mutants(self) -> None:
        (self.root / ZIV).unlink()
        touched = sm.changed_paths(self.root, self.base)
        self.assertEqual(len(sm.site_problems(self.root, self.mutants, touched)), 2)
        self.assertTrue(all("does not exist" in p for p in sm.site_problems(self.root, self.mutants, touched)))

    def test_the_gate_base_is_the_variable_or_the_merge_base_with_origin_main(self) -> None:
        self.assertEqual(sm.gate_base(self.root, {"SEMANTIC_MUTATION_BASE": "abc"}), "abc")
        self.assertIsNone(sm.gate_base(self.root, {}))  # no origin/main in this repository

    def test_the_gate_base_is_the_merge_base_with_origin_main_when_there_is_one(self) -> None:
        subprocess.run(["git", "update-ref", "refs/remotes/origin/main", self.base], cwd=self.root, check=True)
        (self.root / "library/src/binary/c.mbt").write_text("let c = 1\n")
        commit(self.root, "later")
        self.assertEqual(sm.gate_base(self.root, {}), self.base)

    def test_check_touched_exits_2_when_git_cannot_diff(self) -> None:
        real = sm.REPO_ROOT
        sm.REPO_ROOT = self.root
        args = argparse.Namespace(registry=self.root / "tools/mutants", moved_report=False, touched="no-such-revision")
        try:
            with contextlib.redirect_stderr(io.StringIO()), contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(sm.command_check(args), 2)
        finally:
            sm.REPO_ROOT = real

    def test_a_new_or_edited_registry_entry_is_checked_though_its_file_is_untouched(self) -> None:
        directory = self.root / "tools/mutants"
        directory.mkdir(parents=True)
        (directory / "binary.json").write_text(sm.canonical_json({"package": "binary", "mutants": [raw(file="library/src/binary/a.mbt")]}))
        base = commit(self.root, "registry")
        bad = raw(id="binary-ZZ1", file="library/src/binary/b.mbt", site="occurs nowhere", replacement="x")
        edited = raw(file="library/src/binary/a.mbt", replacement="x <= z")
        (directory / "binary.json").write_text(sm.canonical_json({"package": "binary", "mutants": [edited, bad]}))
        self.assertEqual(sm.changed_ids_since(self.root, directory, base), {"binary-X1", "binary-ZZ1"})
        touched = sm.changed_paths(self.root, base)
        self.assertEqual(touched, {"tools/mutants/binary.json"})
        mutants = [mutant(file="library/src/binary/a.mbt", replacement="x <= z"), mutant(id="binary-ZZ1", file="library/src/binary/b.mbt", site="occurs nowhere", replacement="x")]
        self.assertEqual(sm.site_problems(self.root, mutants, touched), [])  # a file-based gate alone misses it
        found = sm.site_problems(self.root, mutants, touched, {"binary-ZZ1"})
        self.assertEqual(found, ["binary-ZZ1: the site occurs 0 times in library/src/binary/b.mbt, not once"])

    def test_check_with_a_base_finds_a_bad_new_entry_of_an_untouched_file_end_to_end(self) -> None:
        directory = self.root / "tools/mutants"
        directory.mkdir(parents=True)
        for package in sm.PACKAGES:
            (directory / f"{package}.json").write_text(sm.canonical_json({"package": package, "mutants": []}))
        base = commit(self.root, "empty registry")
        bad = raw(file="library/src/binary/b.mbt", site="occurs nowhere", replacement="x")
        (directory / "binary.json").write_text(sm.canonical_json({"package": "binary", "mutants": [bad]}))
        self.assertEqual(sm.check_registry(self.root, directory, {"tools/mutants/binary.json"}, {"binary-X1"}), ["binary-X1: the site occurs 0 times in library/src/binary/b.mbt, not once"])
        self.assertEqual(sm.check_registry(self.root, directory, {"tools/mutants/binary.json"}), [])
        real = sm.REPO_ROOT
        sm.REPO_ROOT = self.root
        try:
            with contextlib.redirect_stdout(io.StringIO()) as out:
                status = sm.command_check(argparse.Namespace(registry=directory, moved_report=False, touched=base))
        finally:
            sm.REPO_ROOT = real
        self.assertEqual(status, 1)
        self.assertIn("binary-X1: the site occurs 0 times", out.getvalue())

    def test_full_means_every_mutant_is_checked_never_an_empty_set(self) -> None:
        self.assertEqual(sm.gate_scope(self.root, self.root / "tools/mutants", sm.FULL_CHECK), (True, None, set()))
        (self.root / "library/src/binary/b.mbt").write_text("if p > q {\n}\n")  # a site moved in an untouched file
        base = commit(self.root, "moved")
        usable, touched, changed = sm.gate_scope(self.root, self.root / "tools/mutants", base)
        self.assertEqual((usable, touched, changed), (True, set(), set()))  # a real, empty range: nothing to check
        self.assertEqual(sm.site_problems(self.root, self.mutants, touched, changed), [])
        usable, touched, changed = sm.gate_scope(self.root, self.root / "tools/mutants", sm.FULL_CHECK)
        self.assertEqual(len(sm.site_problems(self.root, self.mutants, touched, changed)), 1)  # FULL sees it

    def test_a_base_that_git_cannot_diff_is_not_usable(self) -> None:
        self.assertEqual(sm.gate_scope(self.root, self.root / "tools/mutants", "no-such-revision"), (False, None, set()))

    def test_check_touched_full_checks_everything_and_exits_1_for_any_moved_site(self) -> None:
        directory = self.root / "tools/mutants"
        directory.mkdir(parents=True)
        for package in sm.PACKAGES:
            data = {"package": package, "mutants": [raw(file="library/src/binary/b.mbt", site="gone")] if package == "binary" else []}
            (directory / f"{package}.json").write_text(sm.canonical_json(data))
        real = sm.REPO_ROOT
        sm.REPO_ROOT = self.root
        try:
            with contextlib.redirect_stdout(io.StringIO()) as out:
                status = sm.command_check(argparse.Namespace(registry=directory, moved_report=False, touched=sm.FULL_CHECK))
        finally:
            sm.REPO_ROOT = real
        self.assertEqual(status, 1)
        self.assertIn("all (no change range)", out.getvalue())

    def test_the_entries_that_differ_between_two_registry_states(self) -> None:
        old = [raw(), raw(id="binary-X2")]
        new = [raw(), raw(id="binary-X2", replacement="y"), raw(id="binary-X3")]
        self.assertEqual(sm.changed_registry_ids(old, new), {"binary-X2", "binary-X3"})
        self.assertEqual(sm.registry_entries_at(self.root, self.base, "no/such/file.json"), [])

    def test_a_directory_column_is_touched_by_a_path_below_it(self) -> None:
        self.assertTrue(sm.path_touched("library/src/binary", {"library/src/binary/x.mbt"}))
        self.assertFalse(sm.path_touched("library/src/binary", {"library/src/binary2/x.mbt"}))
        self.assertTrue(sm.path_touched(ZIV, {ZIV}))


class QuietCommands(unittest.TestCase):
    def quiet(self, command: Any, args: argparse.Namespace) -> int:
        with contextlib.redirect_stdout(io.StringIO()):
            return int(command(args))


class MovedReportTest(QuietCommands):
    def test_the_nightly_report_lists_moved_sites_and_exits_zero_but_a_malformed_registry_fails(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            registry = Path(d) / "reg"
            registry.mkdir()
            root = Path(d) / "tree"
            (root / "library/src/binary").mkdir(parents=True)
            (root / "library/src/binary/a.mbt").write_text("let a = 1\n")
            (root / ZIV).write_text("")
            for package in sm.PACKAGES:
                data = {"package": package, "mutants": [raw(site="gone")] if package == "binary" else []}
                (registry / f"{package}.json").write_text(sm.canonical_json(data))
            args = argparse.Namespace(registry=registry, moved_report=True, touched=None)
            real = sm.REPO_ROOT
            sm.REPO_ROOT = root
            try:
                self.assertEqual(sm.moved_report(root, registry), ([], ["binary-X1: the site occurs 0 times in library/src/binary/a.mbt, not once"]))
                self.assertEqual(self.quiet(sm.command_check, args), 0)
                args.moved_report = False
                self.assertEqual(self.quiet(sm.command_check, args), 1)  # the full check, and the gate for a touched file, fail
                (registry / "binary.json").write_text("{}")
                args.moved_report = True
                self.assertEqual(self.quiet(sm.command_check, args), 1)
            finally:
                sm.REPO_ROOT = real


class RepinTest(QuietCommands):
    def test_the_closest_places_name_the_line_a_site_moved_to(self) -> None:
        text = "a\nb\nif x <= y {\n}\nc\n"
        best = sm.closest_windows(text, "if x < y {\n}", 1)
        self.assertEqual(best[0][0], 3)

    def test_repin_replaces_one_mutant_and_leaves_the_rest(self) -> None:
        data: dict[str, Any] = {"package": "binary", "mutants": [raw(), raw(id="binary-X2")]}
        new = sm.repin(data, "binary-X2", "s", "r")
        self.assertEqual([(m["site"], m["replacement"]) for m in new["mutants"]], [("x < y", "x <= y"), ("s", "r")])
        self.assertEqual(data["mutants"][1]["site"], "x < y")
        with self.assertRaises(ValueError):
            sm.repin(data, "binary-X9", "s", "r")

    def test_repin_fails_when_the_new_site_does_not_occur_once(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            registry, root = Path(d) / "reg", Path(d) / "tree"
            registry.mkdir()
            (root / "library/src/binary").mkdir(parents=True)
            (root / "library/src/binary/a.mbt").write_text("let a = 1\n")
            (root / ZIV).write_text("")
            for package in sm.PACKAGES:
                (registry / f"{package}.json").write_text(sm.canonical_json({"package": package, "mutants": [raw(site="let a = 1")] if package == "binary" else []}))
            (Path(d) / "s.txt").write_text("not there")
            (Path(d) / "r.txt").write_text("x")
            args = argparse.Namespace(id="binary-X1", registry=registry, site_file=Path(d) / "s.txt", replacement_file=Path(d) / "r.txt")
            real = sm.REPO_ROOT
            sm.REPO_ROOT = root
            try:
                self.assertEqual(self.quiet(sm.command_repin, args), 1)
            finally:
                sm.REPO_ROOT = real

    def test_the_repin_command_rewrites_the_registry_file_canonically(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            registry = Path(d)
            for package in sm.PACKAGES:
                (registry / f"{package}.json").write_text(sm.canonical_json({"package": package, "mutants": []}))
            root = registry / "tree"
            (root / "library/src/binary").mkdir(parents=True)
            (root / "library/src/binary/a.mbt").write_text("let a = 1\nlet b = 2\n")
            (root / ZIV).parent.mkdir(parents=True, exist_ok=True)
            (root / ZIV).write_text("")
            m = raw(site="zzz-not-there")
            (registry / "binary.json").write_text(sm.canonical_json({"package": "binary", "mutants": [m]}))
            (registry / "site.txt").write_text("let b = 2")
            (registry / "rep.txt").write_text("let b = 3")
            args = argparse.Namespace(id="binary-X1", registry=registry, site_file=registry / "site.txt", replacement_file=registry / "rep.txt")
            real = sm.REPO_ROOT
            sm.REPO_ROOT = root
            try:
                self.assertEqual(self.quiet(sm.command_repin, args), 0)
            finally:
                sm.REPO_ROOT = real
            data = json.loads((registry / "binary.json").read_text())
            self.assertEqual((data["mutants"][0]["site"], data["mutants"][0]["replacement"]), ("let b = 2", "let b = 3"))


SOURCE = """///|
pub fn pick(x : Int) -> Int {
  let text = "a { b } \\{x}"
  let close = "}"
  let open = "{ \\" {"
  let brace = '{'
  let quote = '}'
  // a comment with }
  if x > 1 {
    x + 1
  } else {
    x - 1
  }
}

///|
pub fn other(
  a : Int,
  b : Int,
) -> Int {
  a * b
}

///|
extern "c" fn external() -> Int = "c_name"

///|
let constant : Int = 3

///|
struct S {
  a : Int
}

///|
impl Show for S with output(self, logger) {
  logger.write_string("S\\{self.a}")
}
"""


def schema_mutant(mid: str, site: str, replacement: str, file: str = "library/src/binary/a.mbt") -> sm.Mutant:
    return mutant(id=mid, file=file, site=site, replacement=replacement)


def schema_plan(*mutants: sm.Mutant, text: str = SOURCE, excluded: dict[str, str] | None = None) -> sm.SchemaPlan:
    return sm.plan_schema(lambda path: text if path == "library/src/binary/a.mbt" else None, mutants, excluded or {})


class SchemataTest(unittest.TestCase):
    """Site rewriting, fallback detection and switch naming; none of it runs a build."""

    def test_switch_numbers_start_at_one_and_follow_the_order(self) -> None:
        self.assertEqual(sm.switch_numbers(["b-2", "a-1", "c-3"]), {"b-2": 1, "a-1": 2, "c-3": 3})
        self.assertEqual(sm.switch_numbers([]), {})

    def test_braces_in_strings_chars_and_comments_do_not_count(self) -> None:
        start = SOURCE.index("pub fn pick")
        opening = SOURCE.index("{", SOURCE.index("-> Int", start))
        closing = sm.matching_brace(SOURCE, opening)
        self.assertEqual(SOURCE[closing - 3 : closing + 1], "  }\n}"[-4:])
        self.assertTrue(SOURCE[closing:].startswith("}\n\n///|\npub fn other"))

    def test_the_enclosing_function_is_found_for_fn_multiline_header_and_impl(self) -> None:
        for site in ("x + 1", "a * b", 'logger.write_string("S'):
            i = SOURCE.index(site)
            span = sm.enclosing_function(SOURCE, i, i + len(site))
            self.assertIsNotNone(span, site)
            assert span is not None
            self.assertTrue(span.open < i < span.close)
            self.assertEqual(SOURCE[span.close], "}")

    def test_sites_outside_a_function_body_have_no_function(self) -> None:
        for site in ("c_name", "let constant : Int = 3", "a : Int\n}", "pub fn other", "-> Int {\n  a * b"):
            i = SOURCE.index(site)
            self.assertIsNone(sm.enclosing_function(SOURCE, i, i + len(site)), site)

    def test_plan_guards_a_function_and_keeps_the_original_as_the_else_branch(self) -> None:
        plan = schema_plan(schema_mutant("binary-X1", "x + 1", "x + 2"))
        self.assertEqual(plan.numbers, {"binary-X1": 1})
        self.assertEqual(plan.fallback, {})
        text = plan.texts["library/src/binary/a.mbt"]
        self.assertIn("if @mutant_switch.active(1) {", text)
        self.assertEqual(text.count("x + 2"), 1)
        self.assertEqual(text.count("x + 1"), 1)  # the original, in the else branch
        self.assertIn("} else {", text)
        self.assertEqual(text.count("pub fn other"), 1)  # the rest is untouched

    def test_two_mutants_of_one_function_become_one_chain(self) -> None:
        plan = schema_plan(schema_mutant("binary-X1", "x + 1", "x + 2"), schema_mutant("binary-X2", "x - 1", "x - 2"))
        text = plan.texts["library/src/binary/a.mbt"]
        self.assertEqual(plan.numbers, {"binary-X1": 1, "binary-X2": 2})
        self.assertEqual(text.count("@mutant_switch.active("), 2)
        self.assertIn("} else if @mutant_switch.active(2) {", text)
        # each variant carries only its own mutation
        first = text[text.index("active(1)") : text.index("active(2)")]
        self.assertIn("x + 2", first)
        self.assertNotIn("x - 2", first)

    def test_variant_lines_point_at_the_variant_text(self) -> None:
        plan = schema_plan(schema_mutant("binary-X1", "x + 1", "x + 2"), schema_mutant("binary-X2", "a * b", "a + b"))
        lines = plan.texts["library/src/binary/a.mbt"].split("\n")
        for first, last, mid in plan.variants["library/src/binary/a.mbt"]:
            body = "\n".join(lines[first - 1 : last])
            self.assertIn({"binary-X1": "x + 2", "binary-X2": "a + b"}[mid], body)

    def test_unguardable_mutants_fall_back_with_a_reason(self) -> None:
        plan = schema_plan(
            schema_mutant("binary-X1", "c_name", "d_name"),
            schema_mutant("binary-X2", "= 3", "= 4"),
            schema_mutant("binary-X3", "nowhere", "somewhere"),
            schema_mutant("binary-X4", "x + 1", "x + 2", file="library/src/binary/gone.mbt"),
            schema_mutant("binary-X5", "x + 1", "x + 2", file="library/src/binary/a_wbtest.mbt"),
            schema_mutant("binary-X6", "x + 1", "x + 3"),
        )
        self.assertEqual(plan.numbers, {"binary-X6": 1})
        self.assertEqual(sorted(plan.fallback), ["binary-X1", "binary-X2", "binary-X3", "binary-X4", "binary-X5"])
        self.assertIn("test file", plan.fallback["binary-X5"])
        self.assertIn("not inside the body", plan.fallback["binary-X1"])

    def test_an_excluded_mutant_stays_out_and_the_rest_is_numbered_again(self) -> None:
        a, b = schema_mutant("binary-X1", "x + 1", "x + 2"), schema_mutant("binary-X2", "a * b", "a + b")
        plan = schema_plan(a, b, excluded={"binary-X1": "its variant does not compile"})
        self.assertEqual(plan.numbers, {"binary-X2": 1})
        self.assertEqual(plan.fallback, {"binary-X1": "its variant does not compile"})
        self.assertNotIn("x + 2", plan.texts["library/src/binary/a.mbt"])

    def test_nothing_guarded_writes_no_file(self) -> None:
        plan = schema_plan(schema_mutant("binary-X1", "c_name", "d_name"))
        self.assertEqual((plan.texts, plan.numbers), ({}, {}))

    def test_import_is_added_once(self) -> None:
        once = sm.add_switch_import('import {\n  "a/b",\n}\n')
        self.assertIn(sm.SWITCH_IMPORT, once)
        self.assertEqual(sm.add_switch_import(once), once)

    def test_errors_are_attributed_to_the_variant_that_holds_the_line(self) -> None:
        variants = {"library/src/binary/a.mbt": [(10, 20, "binary-X1"), (30, 40, "binary-X2")]}
        output = "Error: [4014]\n   ╭─[ /private/tmp/s/library/src/binary/a.mbt:35:5 ]\n   │\n"
        self.assertEqual(sm.attribute_errors(output, variants), ({"binary-X2"}, 0))
        outside = "Error: [4014]\n   ╭─[ /private/tmp/s/library/src/binary/a.mbt:25:5 ]\n"
        self.assertEqual(sm.attribute_errors(outside, variants), (set(), 1))
        self.assertEqual(sm.attribute_errors("Error: [1]\n no location\n", variants), (set(), 1))
        self.assertEqual(sm.attribute_errors("Finished.\n", variants), (set(), 0))

    @unittest.skipUnless(hasattr(os, "killpg"), "mutation runs require POSIX process groups")
    def test_run_process_hands_only_the_chosen_switch_to_the_child(self) -> None:
        code = "import os; print(os.environ.get('FLOATING_MUTANT', 'none'))"
        with mock.patch.dict(os.environ, {sm.SWITCH_ENV: "7"}):
            self.assertEqual(sm.run_process([sys.executable, "-c", code], Path("."), 30).stdout.strip(), "none")
            self.assertEqual(sm.run_process([sys.executable, "-c", code], Path("."), 30, {sm.SWITCH_ENV: "3"}).stdout.strip(), "3")

    def test_a_dirty_scratch_is_refused_with_the_cleaning_command(self) -> None:
        with mock.patch.object(sm, "scratch_allowed", return_value=None), mock.patch.object(sm.Path, "exists", return_value=True), mock.patch.object(
            sm, "git", side_effect=lambda repo, *a: " M x" if "status" in a else "abc"
        ):
            problem = sm.prepare_scratch(Path("/tmp/s dir"), "HEAD", Path("."))
        assert problem is not None
        self.assertIn(f"git -C '{Path('/tmp/s dir')}' checkout -- .", problem)
        self.assertIn(sm.SWITCH_DIR, problem)

    def test_a_site_that_occurs_twice_or_changes_nothing_is_not_guarded(self) -> None:
        twice = SOURCE.replace("a * b", "x + 1", 1)  # "x + 1" now occurs twice
        plan = schema_plan(schema_mutant("binary-X1", "x + 1", "x + 2"), text=twice)
        self.assertEqual(plan.numbers, {})
        self.assertIn("2 times", plan.fallback["binary-X1"])
        unchanged = dataclasses.replace(schema_mutant("binary-X2", "x + 1", "x + 2"), replacement="x + 1")  # the old path: INVALID
        plan = schema_plan(unchanged)
        self.assertEqual(plan.numbers, {})
        self.assertIn("changes nothing", plan.fallback["binary-X2"])

    def test_error_lines_at_the_edges_of_a_variant_belong_to_it(self) -> None:
        variants = {"library/src/binary/a.mbt": [(10, 20, "binary-X1")]}
        for line, expected in ((9, 1), (10, 0), (20, 0), (21, 1)):
            output = f"   ╭─[ library/src/binary/a.mbt:{line}:1 ]\n"
            self.assertEqual(sm.attribute_errors(output, variants)[1], expected, line)

    def test_the_batch_build_drops_the_mutant_whose_variant_fails_and_builds_again(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "library/src/binary").mkdir(parents=True)
            (root / "library/src/binary/a.mbt").write_text(SOURCE, encoding="utf-8")
            (root / "library/src/binary/moon.pkg").write_text("import {}\n", encoding="utf-8")
            settings = sm.Settings(root, "none", [], 10, 100, False)
            chosen = [schema_mutant("binary-X1", "x + 1", "x + 2"), schema_mutant("binary-X2", "a * b", "a + b")]
            answers = []

            def fake_check(_: sm.Settings, module: str = "library") -> sm.ProcessResult:
                text = (root / "library/src/binary/a.mbt").read_text(encoding="utf-8")
                answers.append(text.count("@mutant_switch.active("))
                if "x + 2" in text:  # the variant of X1 does not compile
                    line = text.split("\n").index(next(x for x in text.split("\n") if "x + 2" in x)) + 1
                    return sm.ProcessResult(1, None, False, 0.1, f"Error: [4014]\n   ╭─[ library/src/binary/a.mbt:{line}:3 ]\n", "")
                return sm.ProcessResult(0, None, False, 0.1, "Finished.\n", "")

            with sm.SchemaTree(root) as tree, mock.patch.object(sm, "run_check", fake_check):
                plan, left = sm.build_schema(settings, tree, chosen, log=lambda _: None)
                self.assertEqual(answers, [2, 1])  # a second round without X1
                self.assertEqual(plan.numbers, {"binary-X2": 1})
                self.assertIn("rerun alone", left["binary-X1"])
                self.assertNotIn("x + 2", (root / "library/src/binary/a.mbt").read_text(encoding="utf-8"))
            self.assertEqual((root / "library/src/binary/a.mbt").read_text(encoding="utf-8"), SOURCE)  # restored
            self.assertFalse((root / sm.SWITCH_DIR).exists())

    def test_errors_outside_every_variant_guard_nothing_and_restore_the_tree(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "library/src/binary").mkdir(parents=True)
            (root / "library/src/binary/a.mbt").write_text(SOURCE, encoding="utf-8")
            (root / "library/src/binary/moon.pkg").write_text("import {}\n", encoding="utf-8")
            settings = sm.Settings(root, "none", [], 10, 100, False)
            chosen = [schema_mutant("binary-X1", "x + 1", "x + 2"), schema_mutant("binary-X2", "a * b", "a + b")]
            outside = sm.ProcessResult(1, None, False, 0.1, "Error: [3001]\n   ╭─[ library/src/binary/a.mbt:1:1 ]\n", "")
            with sm.SchemaTree(root) as tree, mock.patch.object(sm, "run_check", lambda *_: outside):
                plan, left = sm.build_schema(settings, tree, chosen, log=lambda _: None)
            self.assertEqual(plan.numbers, {})
            self.assertEqual(sorted(left), ["binary-X1", "binary-X2"])
            self.assertEqual((root / "library/src/binary/a.mbt").read_text(encoding="utf-8"), SOURCE)

    def test_the_canary_needs_the_switch_on_to_pass_and_off_to_fail(self) -> None:
        def reader(on: str, off: str) -> Callable[[sm.Settings, sm.Column], sm.MoonResult]:
            def run(settings: sm.Settings, column: sm.Column) -> sm.MoonResult:
                kind = on if settings.env.get(sm.SWITCH_ENV) == str(sm.SWITCH_CANARY) else off
                return sm.MoonResult(kind, 1, 1 if kind == "pass" else 0, 0 if kind == "pass" else 1)
            return run

        settings = sm.Settings(Path("."), "none", [], 10, 100, False)
        for on, off, expected in (("pass", "fail", True), ("pass", "pass", False), ("fail", "fail", False), ("build", "fail", False)):
            with mock.patch.object(sm, "run_column", reader(on, off)):
                self.assertEqual(sm.canary_ok(settings, log=lambda _: None), expected, (on, off))

    def test_the_switch_package_texts_use_the_environment_name(self) -> None:
        self.assertIn(sm.SWITCH_ENV, sm.SWITCH_STUB)
        self.assertIn(str(sm.SWITCH_CANARY), sm.SWITCH_SOURCE)

    def test_a_schema_mutant_is_run_with_its_switch_and_no_file_is_written(self) -> None:
        seen: list[dict[str, str]] = []

        def runner(settings: sm.Settings, column: sm.Column) -> sm.MoonResult:
            seen.append(dict(settings.env))
            return sm.MoonResult("fail", 2, 1, 1, (("binary/a_test.mbt", "t"),))

        with tempfile.TemporaryDirectory() as tmp:
            settings = sm.Settings(Path(tmp), "none", [], 10, 100, False)
            column = sm.Column(ZIV)
            base = {column.key: sm.MoonResult("pass", 2, 2, 0)}
            with mock.patch.object(sm, "kill_repeated", return_value=True):
                record = sm.run_mutant(settings, schema_mutant("binary-X1", "x + 1", "x + 2"), [column], base, lambda p: {}, runner, switch=5)
            self.assertEqual(record["status"], "KILLED")
            self.assertEqual(seen[0], {sm.SWITCH_ENV: "5"})
            self.assertEqual(list(Path(tmp).iterdir()), [])


class ProcessPlatformTest(unittest.TestCase):
    # oracle: A
    # source: a platform without group termination must reject the run before creating children.
    # shares: run_process (the code under test)
    def test_no_process_is_started_without_group_termination(self) -> None:
        with mock.patch.object(sm, "os", spec=[]), mock.patch.object(sm.subprocess, "Popen") as spawn:
            with self.assertRaisesRegex(RuntimeError, "POSIX process groups"):
                sm.run_process(["unreachable"], Path("."), 1)
            spawn.assert_not_called()


# The shell, signal numbers and process probes below are POSIX-specific.
# On Windows even os.kill(pid, 0) requests termination.
@unittest.skipUnless(hasattr(os, "killpg"), "mutation runs require POSIX process groups")
class ProcessTest(unittest.TestCase):
    def test_a_command_that_runs_too_long_is_killed_by_its_group(self) -> None:
        r = sm.run_process(["sleep", "30"], Path("/"), 0.3)
        self.assertEqual((r.stdout, r.timed_out, r.exit_status, r.term_signal), ("", True, None, signal.SIGKILL))
        self.assertLess(r.seconds, 5)

    def test_the_exit_status_signal_and_both_streams_are_kept(self) -> None:
        r = sm.run_process(["sh", "-c", "echo out; echo err >&2; exit 7"], Path("/"), 5)
        self.assertEqual((r.exit_status, r.term_signal, r.timed_out, r.stdout, r.stderr), (7, None, False, "out\n", "err\n"))
        self.assertEqual(r.output, "out\nerr\n")
        r = sm.run_process(["sh", "-c", "kill -SEGV $$"], Path("/"), 5)
        self.assertEqual((r.exit_status, r.term_signal), (None, signal.SIGSEGV))

    def test_a_background_child_of_a_finished_run_is_killed_with_its_group(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            pidfile = Path(d) / "pid"
            r = sm.run_process(["sh", "-c", f"sleep 20 >/dev/null 2>&1 & echo $! > {pidfile}"], Path("/"), 5)
            self.assertEqual(r.exit_status, 0)
            pid = int(pidfile.read_text())
            with self.assertRaises(ProcessLookupError):
                for _ in range(50):
                    os.kill(pid, 0)
                    time.sleep(0.1)

    def test_a_sigterm_during_a_run_stops_the_childs_process_group(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            pidfile = Path(d) / "pid"
            old = signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
            timer = threading.Timer(1.0, lambda: os.kill(os.getpid(), signal.SIGTERM))
            timer.start()
            started = time.time()
            try:
                with self.assertRaises(SystemExit):
                    sm.run_process(["sh", "-c", f"sleep 20 & echo $$ $! > {pidfile}; wait"], Path("/"), 30)
            finally:
                timer.cancel()
                signal.signal(signal.SIGTERM, old)
            self.assertLess(time.time() - started, 10)  # not held until the grandchild ends
            for pid in (int(x) for x in pidfile.read_text().split()):  # the shell and its background child
                with self.assertRaises(ProcessLookupError):
                    for _ in range(50):
                        os.kill(pid, 0)
                        time.sleep(0.1)

    def test_output_of_a_command_that_finishes(self) -> None:
        r = sm.run_process(["echo", "Total tests: 1, passed: 1, failed: 0."], Path("/"), 5)
        self.assertFalse(r.timed_out)
        self.assertEqual(sm.classify_run(r).kind, "pass")

class CommittedRegistryTest(unittest.TestCase):
    """Runs in the quick gate (read only). The registry is well formed always; the sites must still
    occur exactly once for the mutants of the files this change touches (against the merge base with
    origin/main, or SEMANTIC_MUTATION_BASE): the author of a change that edits a mutated line repairs
    the mutant in the same change. Moved sites elsewhere are the nightly report, not a failure here."""

    def test_the_mutants_of_the_files_this_change_touches_still_apply_exactly_once(self) -> None:
        base = sm.gate_base(sm.REPO_ROOT)
        usable, touched, changed = sm.gate_scope(sm.REPO_ROOT, sm.REGISTRY_DIR, base) if base else (False, None, set())
        if not usable:
            if os.environ.get("CI"):
                self.fail("CI has no base revision to compare with: the workflow must fetch the base and set SEMANTIC_MUTATION_BASE (tools/ci_base.py)")
            self.skipTest("no base revision to compare with (origin/main or SEMANTIC_MUTATION_BASE)")
        self.assertEqual("\n".join(sm.check_registry(sm.REPO_ROOT, sm.REGISTRY_DIR, touched, changed)), "")

    def test_the_gate_test_fails_in_ci_without_a_base_and_skips_elsewhere(self) -> None:
        name = "semantic_mutation_test.CommittedRegistryTest.test_the_mutants_of_the_files_this_change_touches_still_apply_exactly_once"
        here = Path(__file__).resolve().parent
        env = {k: v for k, v in os.environ.items() if k != "CI"} | {"SEMANTIC_MUTATION_BASE": "no-such-revision"}
        without_ci = subprocess.run([sys.executable, "-m", "unittest", name], cwd=here, env=env, capture_output=True, text=True)
        self.assertEqual(without_ci.returncode, 0)
        self.assertIn("skipped", without_ci.stderr)
        in_ci = subprocess.run([sys.executable, "-m", "unittest", name], cwd=here, env=env | {"CI": "true"}, capture_output=True, text=True)
        self.assertNotEqual(in_ci.returncode, 0)
        self.assertIn("no base revision", in_ci.stderr)

    def test_the_registry_is_well_formed(self) -> None:
        self.assertEqual("\n".join(sm.load_registry(sm.REGISTRY_DIR)[2]), "")

    def test_the_registry_covers_every_package_with_enough_mutants(self) -> None:
        mutants, accepted, problems = sm.load_registry(sm.REGISTRY_DIR)
        self.assertEqual(problems, [])
        self.assertGreaterEqual(len(mutants), 100)
        for package in sm.PACKAGES:
            self.assertTrue([m for m in mutants if m.package == package], package)
        self.assertTrue(all(m.expected_tests for m in mutants))

    def test_the_registry_files_are_written_in_the_canonical_layout(self) -> None:
        for package in sm.PACKAGES:
            path = sm.REGISTRY_DIR / f"{package}.json"
            data = json.loads(path.read_text(encoding="utf-8"))
            self.assertEqual(path.read_text(encoding="utf-8"), json.dumps(data, indent=1, ensure_ascii=False) + "\n", f"{path.name} is not canonical")


if __name__ == "__main__":
    unittest.main()
