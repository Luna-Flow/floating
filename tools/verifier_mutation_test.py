import contextlib
import io
import json
import sys
import tempfile
import unittest
from pathlib import Path
from typing import Any

import verifier_mutation as vm

TOY = '''def classify(exit_status, passed):
    if exit_status != 0:
        return "bad"
    return "pass" if passed else "none"
'''
TOY_TEST = '''import unittest

import toy


class ToyTest(unittest.TestCase):
    def test_a_bad_exit_is_bad(self) -> None:
        self.assertEqual(toy.classify(3, True), "bad")

    def test_a_pass_needs_tests(self) -> None:
        self.assertEqual(toy.classify(0, False), "none")

    def test_a_good_run_passes(self) -> None:
        self.assertEqual(toy.classify(0, True), "pass")

    def test_unrelated(self) -> None:
        self.assertTrue(True)
'''


def raw(**more: Any) -> dict[str, Any]:
    base: dict[str, Any] = {
        "id": "v-1", "concern": "classification", "file": "tools/toy.py", "site": 'if exit_status != 0:', "replacement": "if False:",
        "killers": ["toy_test.ToyTest.test_a_bad_exit_is_bad"], "description": "ignore the exit status",
    }
    base.update(more)
    return base


def mutants(*entries: dict[str, Any]) -> list[vm.VMutant]:
    found, problems = vm.parse_registry({"mutants": list(entries)})
    assert not problems, problems
    return found


class ToyTools:
    """A tools/ directory with one toy verifier and its test, standing in for the real ones."""

    def __init__(self) -> None:
        self.dir = tempfile.TemporaryDirectory()
        self.tools = Path(self.dir.name) / "tools"
        self.tools.mkdir()
        (self.tools / "toy.py").write_text(TOY)
        (self.tools / "toy_test.py").write_text(TOY_TEST)

    def close(self) -> None:
        self.dir.cleanup()


class RegistryTest(unittest.TestCase):
    def test_a_complete_entry_parses(self) -> None:
        (m,) = mutants(raw())
        self.assertEqual((m.id, m.concern, m.killers, m.equivalent), ("v-1", "classification", ("toy_test.ToyTest.test_a_bad_exit_is_bad",), ""))

    def test_every_problem_is_named_with_its_id(self) -> None:
        for change, text in (
            ({"concern": "vibes"}, "concern"), ({"file": "library/src/x.mbt"}, "tools/*.py"), ({"file": "library/src/x.py"}, "tools/*.py"), ({"file": "tools/x.txt"}, "tools/*.py"), ({"file": "tools/../x.py"}, "tools/*.py"),
            ({"replacement": 'if exit_status != 0:'}, "equals the site"), ({"killers": []}, "killers"), ({"killers": ["nodots"]}, "killers"),
            ({"description": ""}, "invalid fields"), ({"extra": 1}, "unknown fields"),
        ):
            _, problems = vm.parse_registry({"mutants": [raw(**change)]})
            self.assertTrue(problems and "v-1" in problems[0] and any(text in p for p in problems), (change, problems))

    def test_a_duplicate_id_is_a_problem_and_an_equivalent_mutant_needs_no_killer(self) -> None:
        _, problems = vm.parse_registry({"mutants": [raw(), raw()]})
        self.assertIn("the id occurs twice", problems[0])
        found, problems = vm.parse_registry({"mutants": [raw(killers=[], equivalent="the result is the same")]})
        self.assertEqual(problems, [])
        self.assertEqual(found[0].equivalent, "the result is the same")


class CheckTest(unittest.TestCase):
    def setUp(self) -> None:
        self.toy = ToyTools()
        self.root = self.toy.tools.parent

    def tearDown(self) -> None:
        self.toy.close()

    def test_a_sound_registry_has_no_problem(self) -> None:
        self.assertEqual(vm.check_problems(self.root, mutants(raw())), [])

    def test_a_site_that_moved_or_repeats_is_found(self) -> None:
        self.assertIn("occurs 0 times", vm.check_problems(self.root, mutants(raw(site="nowhere")))[0])
        (self.toy.tools / "toy.py").write_text(TOY + TOY)
        self.assertIn("occurs 2 times", vm.check_problems(self.root, mutants(raw()))[0])

    def test_a_missing_file_module_or_test_is_found(self) -> None:
        self.assertIn("does not exist", vm.check_problems(self.root, mutants(raw(file="tools/none.py")))[0])
        self.assertIn("module nothing does not exist", vm.check_problems(self.root, mutants(raw(killers=["nothing.C.t"])))[0])
        self.assertIn("toy_test.ToyTest.test_nope does not exist", vm.check_problems(self.root, mutants(raw(killers=["toy_test.ToyTest.test_nope"])))[0])
        self.assertIn("does not exist", vm.check_problems(self.root, mutants(raw(killers=["toy_test.Other.test_a_bad_exit_is_bad"])))[0])

    def test_test_exists_looks_inside_the_class_only(self) -> None:
        source = "class A(object):\n    def test_x(self):\n        pass\n\nclass B(object):\n    def test_y(self):\n        pass\n"
        self.assertTrue(vm.test_exists(source, "m.A.test_x"))
        self.assertFalse(vm.test_exists(source, "m.A.test_y"))
        self.assertTrue(vm.test_exists(source, "m.B.test_y"))


class JudgeTest(unittest.TestCase):
    (M,) = mutants(raw())
    FAIL = "FAIL: test_a_bad_exit_is_bad (toy_test.ToyTest.test_a_bad_exit_is_bad)\n"

    def test_a_named_test_that_fails_is_a_kill(self) -> None:
        self.assertEqual(vm.judge(self.M, 1, False, self.FAIL), "KILLED")

    def test_all_passing_is_a_survivor(self) -> None:
        self.assertEqual(vm.judge(self.M, 0, False, "OK"), "SURVIVED")

    def test_a_timeout_is_not_a_kill(self) -> None:
        self.assertEqual(vm.judge(self.M, None, True, ""), "TIMEOUT")

    def test_a_mutant_that_does_not_import_is_broken_not_killed(self) -> None:
        out = "ERROR: toy_test (unittest.loader._FailedTest.toy_test)\nImportError: cannot import name\n"
        self.assertEqual(vm.judge(self.M, 1, False, out), "BROKEN")
        self.assertEqual(vm.judge(self.M, 1, False, "SyntaxError: invalid syntax"), "BROKEN")
        self.assertEqual(vm.judge(self.M, 1, False, ""), "BROKEN")  # a failure that names no test

    def test_an_error_in_a_named_test_is_a_kill_but_another_test_failing_is_not(self) -> None:
        self.assertEqual(vm.judge(self.M, 1, False, "ERROR: test_a_bad_exit_is_bad (toy_test.ToyTest.test_a_bad_exit_is_bad)\n"), "KILLED")
        self.assertEqual(vm.judge(self.M, 1, False, "FAIL: test_other (toy_test.ToyTest.test_other)\n"), "SURVIVED")

    def test_an_equivalent_mutant_must_survive(self) -> None:
        (eq,) = mutants(raw(killers=[], equivalent="same value"))
        self.assertEqual(vm.judge(eq, 0, False, "OK"), "EQUIVALENT_HELD")
        self.assertEqual(vm.judge(eq, 1, False, "FAIL: t (m.C.t)\n"), "EQUIVALENT_CONTRADICTED")

    def test_only_a_kill_or_a_held_equivalent_is_acceptable(self) -> None:
        self.assertEqual([vm.acceptable(s) for s in ("KILLED", "EQUIVALENT_HELD", "SURVIVED", "BROKEN", "TIMEOUT", "BASELINE_FAILS", "EQUIVALENT_CONTRADICTED")], [True, True, False, False, False, False, False])


class RunTest(unittest.TestCase):
    def setUp(self) -> None:
        self.toy = ToyTools()

    def tearDown(self) -> None:
        self.toy.close()

    def run_one(self, *entries: dict[str, Any]) -> list[dict[str, Any]]:
        return vm.run_mutants(mutants(*entries), 60.0, self.toy.tools)

    def test_a_mutant_killed_by_its_named_test(self) -> None:
        (r,) = self.run_one(raw())
        self.assertEqual((r["status"], r["failed"]), ("KILLED", ["toy_test.ToyTest.test_a_bad_exit_is_bad"]))

    def test_a_mutant_the_named_test_cannot_see_survives(self) -> None:
        (r,) = self.run_one(raw(killers=["toy_test.ToyTest.test_unrelated"]))
        self.assertEqual(r["status"], "SURVIVED")

    def test_a_named_test_that_fails_on_the_unmutated_copy_is_a_baseline_failure(self) -> None:
        (self.toy.tools / "toy_test.py").write_text(TOY_TEST.replace('"bad")\n\n    def test_a_pass', '"worse")\n\n    def test_a_pass'))
        self.assertEqual(self.run_one(raw())[0]["status"], "BASELINE_FAILS")

    def test_a_mutant_that_breaks_the_import_is_broken(self) -> None:
        (r,) = self.run_one(raw(replacement="if exit_status != 0 ("))
        self.assertEqual(r["status"], "BROKEN")

    def test_a_site_that_is_gone_is_broken_and_nothing_is_applied(self) -> None:
        (r,) = self.run_one(raw(site="nowhere"))
        self.assertEqual(r["status"], "BROKEN")
        self.assertEqual((self.toy.tools / "toy.py").read_text(), TOY)

    def test_the_file_of_the_copy_is_restored_between_mutants_and_the_source_is_untouched(self) -> None:
        first, second = self.run_one(raw(), raw(id="v-2", site='return "pass" if passed else "none"', replacement='return "pass"', killers=["toy_test.ToyTest.test_a_pass_needs_tests"]))
        self.assertEqual((first["status"], second["status"]), ("KILLED", "KILLED"))
        self.assertEqual((self.toy.tools / "toy.py").read_text(), TOY)

    def test_two_mutants_of_the_same_site_both_find_the_original_text(self) -> None:
        first, second = self.run_one(raw(), raw(id="v-2", replacement="if exit_status == 0:"))
        self.assertEqual((first["status"], second["status"]), ("KILLED", "KILLED"))  # the site would be gone if the first had not been undone

    def test_an_equivalent_mutant_that_is_killed_is_a_contradiction(self) -> None:
        held, contradicted = self.run_one(
            raw(id="v-eq", killers=[], equivalent="the unused branch", site="def classify(exit_status, passed):", replacement="def classify(exit_status, passed, extra=None):"),
            raw(id="v-bad", killers=[], equivalent="not really", site='"bad"', replacement='"worse"'),
        )
        self.assertEqual((held["status"], contradicted["status"]), ("EQUIVALENT_HELD", "EQUIVALENT_CONTRADICTED"))

    def test_a_timeout_is_not_a_kill(self) -> None:
        (self.toy.tools / "toy.py").write_text("import time\n" + TOY)
        results = vm.run_mutants(mutants(raw(site="if exit_status != 0:", replacement="time.sleep(30)\n    if exit_status != 0:")), 3.0, self.toy.tools)
        self.assertEqual(results[0]["status"], "TIMEOUT")


class OutcomeTest(unittest.TestCase):
    def test_exit_statuses(self) -> None:
        self.assertEqual(vm.exit_status([]), vm.EXIT_NOT_EXECUTED)
        self.assertEqual(vm.exit_status([{"status": "KILLED"}, {"status": "EQUIVALENT_HELD"}]), vm.EXIT_HELD)
        for bad in ("SURVIVED", "BROKEN", "TIMEOUT", "BASELINE_FAILS", "EQUIVALENT_CONTRADICTED"):
            self.assertEqual(vm.exit_status([{"status": "KILLED"}, {"status": bad}]), vm.EXIT_FAILED, bad)
        self.assertEqual(len({vm.EXIT_HELD, vm.EXIT_FAILED, vm.EXIT_NOT_EXECUTED}), 3)

    def test_selection(self) -> None:
        a, b = mutants(raw(), raw(id="v-2", concern="ci base"))
        self.assertEqual([m.id for m in vm.select([a, b], ["v-2"], None)], ["v-2"])
        self.assertEqual([m.id for m in vm.select([a, b], [], "classification")], ["v-1"])
        self.assertEqual(len(vm.select([a, b], [], None)), 2)
        self.assertEqual(vm.select([a, b], ["v-9"], None), [])

    def test_the_summary_counts_by_status(self) -> None:
        text = vm.summary([{"id": "v-1", "concern": "c", "status": "KILLED"}, {"id": "v-2", "concern": "c", "status": "SURVIVED"}, {"id": "v-3", "concern": "c", "status": "KILLED"}])
        self.assertIn("KILLED: 2, SURVIVED: 1", text)
        self.assertIn("| v-2 | c | SURVIVED |", text)

    def test_main_check_and_run_on_a_temporary_registry(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            reg = Path(d) / "r.json"
            reg.write_text(json.dumps({"mutants": [raw(site="nowhere")]}))
            real = vm.REPO_ROOT
            toy = ToyTools()
            vm.REPO_ROOT = toy.tools.parent
            try:
                with contextlib.redirect_stdout(io.StringIO()) as out:
                    self.assertEqual(vm.main(["check", "--registry", str(reg)]), vm.EXIT_FAILED)
                self.assertIn("occurs 0 times", out.getvalue())
                reg.write_text(json.dumps({"mutants": [raw()]}))
                with contextlib.redirect_stdout(io.StringIO()):
                    self.assertEqual(vm.main(["check", "--registry", str(reg)]), vm.EXIT_HELD)
                    self.assertEqual(vm.main(["run", "--registry", str(reg), "--id", "none"]), vm.EXIT_NOT_EXECUTED)
                reg.write_text("{")
                with contextlib.redirect_stderr(io.StringIO()):
                    self.assertEqual(vm.main(["run", "--registry", str(reg)]), vm.EXIT_NOT_EXECUTED)
            finally:
                vm.REPO_ROOT = real
                toy.close()


class CommittedRegistryTest(unittest.TestCase):
    """Quick gate, read only: the committed verifier mutants still apply exactly once and every
    named test exists (so a rename of a test or a moved site is repaired in the same change)."""

    def test_the_committed_registry_is_sound_against_the_sources(self) -> None:
        found, problems = vm.load(vm.REGISTRY)
        self.assertEqual("\n".join(problems + vm.check_problems(vm.REPO_ROOT, found)), "")

    def test_the_registry_covers_every_concern_and_is_not_small(self) -> None:
        found, _ = vm.load(vm.REGISTRY)
        self.assertGreaterEqual(len(found), 100)
        self.assertEqual({m.concern for m in found} - set(vm.CONCERNS), set())
        for concern in ("process result", "classification", "acceptance", "exit status", "termination evidence", "ci base", "registry degradation", "accepted survivors"):
            self.assertTrue([m for m in found if m.concern == concern], concern)

    def test_the_registry_file_is_canonical(self) -> None:
        text = vm.REGISTRY.read_text(encoding="utf-8")
        self.assertEqual(text, json.dumps(json.loads(text), indent=1, ensure_ascii=False) + "\n")


if __name__ == "__main__":
    unittest.main()
