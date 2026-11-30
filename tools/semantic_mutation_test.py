import json
import os
import tempfile
import unittest
from pathlib import Path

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

    def test_a_registry_file_names_its_package(self) -> None:
        _, problems = sm.parse_registry_file({"package": "decimal", "mutants": []}, "binary")
        self.assertEqual(len(problems), 1)
        mutants, problems = sm.parse_registry_file({"package": "binary", "mutants": [raw(), raw(id="binary-X2", site="")]}, "binary")
        self.assertEqual([m.id for m in mutants], ["binary-X1"])
        self.assertEqual(len(problems), 1)

    def test_duplicate_ids_and_bad_accepted_entries_are_problems(self) -> None:
        a, b = mutant(), mutant()
        eq = mutant(id="binary-X3", equivalence={"scope": "proven", "argument": "same"})
        accepted = [sm.Accepted("binary-X1", "arg", "me", "when X", "2026-11-30"), sm.Accepted("binary-X9", "arg", "me", "x", "d"), sm.Accepted("binary-X3", "arg", "me", "x", "d")]
        problems = sm.registry_problems([a, b, eq], accepted)
        self.assertEqual(
            sorted(problems),
            sorted(["binary-X1: the id occurs 2 times", "accepted survivor binary-X9: no such mutant", "accepted survivor binary-X3: it is proven equivalent, not a survivor"]),
        )

    def test_an_accepted_survivor_needs_all_its_fields(self) -> None:
        accepted, problems = sm.parse_accepted({"accepted": [{"mutant": "m", "argument": "a", "owner": "", "look_again": "l", "accepted_on": "d"}]})
        self.assertEqual(accepted, [])
        self.assertIn("missing ['owner']", problems[0])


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

    def test_a_selector_that_runs_nothing_on_the_baseline_is_inconclusive_not_infrastructure(self) -> None:
        passed = sm.MoonResult("pass", 1, 1, 0)
        self.assertEqual(sm.cell_status(passed, False, "assertion", True, baseline_empty=True), "INCONCLUSIVE")

    def test_the_cell_of_a_run(self) -> None:
        passed, failed = sm.MoonResult("pass", 3, 3, 0), sm.MoonResult("fail", 3, 2, 1, (("f", "n"),))
        self.assertEqual(sm.cell_status(None, False, "assertion"), "NOT_EXECUTED")
        self.assertEqual(sm.cell_status(passed, False, "assertion"), "SURVIVED")
        self.assertEqual(sm.cell_status(failed, False, "assertion"), "KILLED")
        self.assertEqual(sm.cell_status(sm.MoonResult("build"), False, "assertion"), "BUILD_FAILURE")
        self.assertEqual(sm.cell_status(sm.MoonResult("none"), False, "assertion"), "INCONCLUSIVE")
        self.assertEqual(sm.cell_status(sm.MoonResult("unknown"), False, "assertion"), "INFRASTRUCTURE_FAILURE")
        self.assertEqual(sm.cell_status(failed, False, "assertion", baseline_ok=False), "INFRASTRUCTURE_FAILURE")

    def test_a_timeout_is_a_kill_only_for_a_termination_mutant(self) -> None:
        empty = sm.MoonResult("unknown")
        self.assertEqual(sm.cell_status(empty, True, "assertion"), "TIMEOUT")
        self.assertEqual(sm.cell_status(empty, True, "termination"), "KILLED")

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
    ACCEPTED = [sm.Accepted("decimal-4", "arg", "owner", "when x", "2026-11-30")]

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
        self.assertIn("| decimal-4 | SURVIVED | owner | 2026-11-30 | when x | arg |", table)


class SchedulingTest(unittest.TestCase):
    def test_a_scratch_inside_a_checkout_or_equal_to_one_is_refused(self) -> None:
        repo, main = Path("/w/floating-wt"), Path("/w/floating")
        self.assertIn("this checkout", sm.scratch_allowed(Path("/w/floating-wt"), repo, main) or "")
        self.assertIn("this checkout", sm.scratch_allowed(Path("/w/floating-wt/.tmp/s"), repo, main) or "")
        self.assertIn("main checkout", sm.scratch_allowed(Path("/w/floating"), repo, main) or "")
        self.assertIn("contains", sm.scratch_allowed(Path("/w"), repo, main) or "")
        self.assertIsNone(sm.scratch_allowed(Path("/private/tmp/semantic-mutation-abc"), repo, main))

    def test_the_commands(self) -> None:
        self.assertEqual(sm.slot_command(Path("/s/slot.sh"), "me"), ["sh", "/s/slot.sh", "run", "heavy", "me", "--"])
        file = sm.parse_column("library/src/binary/a_wbtest.mbt::Ziv*")
        self.assertEqual(file.module, "library")
        self.assertEqual(sm.moon_command(file), ["moon", "test", "--target", "native", "--frozen", "src/binary/a_wbtest.mbt", "-f", "Ziv*"])
        self.assertEqual(sm.moon_command(sm.parse_column("tooling/src/cli")), ["moon", "test", "--target", "native", "--frozen", "src/cli"])
        self.assertEqual(file.key, "library/src/binary/a_wbtest.mbt::Ziv*")

    def test_package_columns_are_every_test_file_of_the_directories(self) -> None:
        files = ["library/src/binary/a_wbtest.mbt", "library/src/binary/b_test.mbt", "library/src/binary/c.mbt", "library/src/decimal/d_wbtest.mbt", "library/src/binary/README.mbt.md"]
        got = sm.package_columns(files, [sm.parse_column("library/src/binary/a_wbtest.mbt")])
        self.assertEqual([c.path for c in got], ["library/src/binary/README.mbt.md", "library/src/binary/a_wbtest.mbt", "library/src/binary/b_test.mbt"])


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

    def run_with(self, outcome: sm.MoonResult, timed_out: bool = False, m: sm.Mutant | None = None) -> dict[str, object]:
        def runner(settings: sm.Settings, column: sm.Column) -> tuple[sm.MoonResult, bool, float]:
            self.seen.append(self.source.read_text(encoding="utf-8"))
            return outcome, timed_out, 0.5

        return sm.run_mutant(self.settings, m or mutant(), [sm.parse_column(ZIV)], self.base, lambda _: {"t": "S"}, runner)

    def test_a_kill_is_seen_with_the_mutated_text_and_the_file_is_restored(self) -> None:
        killed = sm.MoonResult("fail", 1, 0, 1, (("binary/elementary_ziv_driver_wbtest.mbt", "t"),))
        r = self.run_with(killed)
        self.assertEqual(self.seen, ["if x <= y {\n}\n"])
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
        def boom(settings: sm.Settings, column: sm.Column) -> tuple[sm.MoonResult, bool, float]:
            raise KeyboardInterrupt

        with self.assertRaises(KeyboardInterrupt):
            sm.run_mutant(self.settings, mutant(), [sm.parse_column(ZIV)], self.base, lambda _: {}, boom)
        self.assertEqual(self.source.read_text(encoding="utf-8"), "if x < y {\n}\n")

    def test_the_default_run_stops_at_the_first_kill_and_the_matrix_runs_every_column(self) -> None:
        killed = sm.MoonResult("fail", 1, 0, 1, (("binary/x_wbtest.mbt", "t"),))
        second = "library/src/binary/b_wbtest.mbt"
        self.base[second] = sm.MoonResult("pass", 1, 1, 0)
        columns = [sm.parse_column(ZIV), sm.parse_column(second)]
        r = sm.run_mutant(self.settings, mutant(), columns, self.base, lambda _: {}, lambda s, c: (killed, False, 0.1))
        self.assertEqual(r["cells"], {ZIV: "KILLED", second: "NOT_EXECUTED"})
        self.settings.matrix = True
        r = sm.run_mutant(self.settings, mutant(), columns, self.base, lambda _: {}, lambda s, c: (killed, False, 0.1))
        self.assertEqual(r["cells"], {ZIV: "KILLED", second: "KILLED"})

    def test_a_mutant_that_runs_out_of_time_leaves_the_rest_not_executed_and_is_unresolved(self) -> None:
        self.settings.mutant_timeout = -1.0
        r = self.run_with(sm.MoonResult("pass", 1, 1, 0))
        self.assertEqual((r["status"], r["cells"]), ("UNRESOLVED", {ZIV: "NOT_EXECUTED"}))

    def test_a_timeout_of_a_termination_mutant_kills_and_of_another_does_not(self) -> None:
        empty = sm.MoonResult("unknown")
        self.assertEqual(self.run_with(empty, True, mutant(kill_kind="termination"))["status"], "KILLED")
        self.assertEqual(self.run_with(empty, True)["status"], "TIMEOUT")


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


class ProcessTest(unittest.TestCase):
    def test_a_command_that_runs_too_long_is_killed_by_its_group(self) -> None:
        output, timed_out, seconds = sm.run_process(["sleep", "30"], Path("/"), 0.3)
        self.assertEqual((output, timed_out), ("", True))
        self.assertLess(seconds, 5)

    def test_output_of_a_command_that_finishes(self) -> None:
        output, timed_out, _ = sm.run_process(["echo", "Total tests: 1, passed: 1, failed: 0."], Path("/"), 5)
        self.assertFalse(timed_out)
        self.assertEqual(sm.parse_moon_output(output).kind, "pass")


class CommittedRegistryTest(unittest.TestCase):
    """Runs in the quick gate (read only): the committed registry is sound against the sources of
    this checkout, so a pull request that moves a mutated line updates the mutant in the same change."""

    def test_every_mutant_applies_to_the_current_sources_exactly_once(self) -> None:
        self.assertEqual(sm.check_registry(sm.REPO_ROOT, sm.REGISTRY_DIR), [])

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
