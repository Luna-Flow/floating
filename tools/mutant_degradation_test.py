import contextlib
import difflib
import io
import json
import os
import subprocess
import sys
import tempfile
import unittest
from collections.abc import Mapping, Sequence
from pathlib import Path
from typing import Any

import mutant_degradation as md
import semantic_mutation as sm

ZIV = "library/src/binary/elementary_ziv_driver_wbtest.mbt"
OBLIGATION = "ties go to even"


def mut(**changes: Any) -> dict[str, Any]:
    base: dict[str, Any] = {
        "id": "binary-X1", "family": "rounding", "file": "library/src/binary/a.mbt", "site": "if x < y {", "replacement": "if x <= y {",
        "obligation": OBLIGATION, "obligation_kind": "rounding", "expected_tests": [ZIV], "validity": "v", "source": "s",
    }
    base.update(changes)
    return base


def state(mutants: Sequence[Mapping[str, Any]], accepted: Sequence[Mapping[str, Any]] | None = None, history: Sequence[Mapping[str, Any]] | None = None) -> md.State:
    return md.State({m["id"]: m for m in mutants}, {a["mutant"]: a for a in accepted or []}, list(history or []))


def entry(mid: str, change: str, reason: str = "because", original: str = OBLIGATION, **more: Any) -> dict[str, Any]:
    return {"id": mid, "change": change, "reason": reason, "original_obligation": original, **more}


def problems(old: md.State, new: md.State, **kw: Any) -> list[str]:
    return md.degradation_problems(old, new, **kw)


class DetectTest(unittest.TestCase):
    def kinds(self, new: dict[str, Any], old: dict[str, Any] | None = None, **kw: Any) -> list[str]:
        return [c for c, _ in md.detect(old or mut(), new, **kw)]

    def test_an_unchanged_mutant_degrades_nothing(self) -> None:
        self.assertEqual(self.kinds(mut()), [])

    def test_a_changed_replacement_and_a_changed_file(self) -> None:
        self.assertEqual(self.kinds(mut(replacement="if x == y {")), ["replacement"])
        self.assertEqual(self.kinds(mut(file="library/src/binary/b.mbt")), ["file"])

    def test_a_repin_keeps_the_edit_and_moves_only_its_context(self) -> None:
        self.assertEqual(self.kinds(mut(site="  if x < y {", replacement="  if x <= y {")), [])  # whitespace moved with the edit
        self.assertEqual(self.kinds(mut(site="if x < y {\n  step()", replacement="if x <= y {\n  step()")), [])  # a neighbour line added to both
        self.assertEqual(self.kinds(mut(site="if x < yy {", replacement="if x <= yy {")), [])  # a renamed operand: the same edit, alike context

    def test_the_edit_of_a_pair_is_what_the_replacement_removes_and_inserts(self) -> None:
        self.assertEqual(md.edit_of("if x < y {", "if x <= y {"), ("", "="))
        self.assertEqual(md.edit_of("a < b", "a > b"), ("<", ">"))
        self.assertEqual(md.edit_of("abc", "abc"), ("", ""))
        self.assertEqual(md.edit_of("", "xyz"), ("", "xyz"))
        self.assertEqual(md.edit_of("xyz", ""), ("xyz", ""))
        self.assertEqual(md.edit_of("aaa", "aa"), ("a", ""))

    def test_a_site_cut_with_the_replacement_unchanged_changes_the_edit(self) -> None:
        old = mut(site="while z > 0 && q != w { step() }", replacement="while z >= 0 && q != w { step() }")
        cut = mut(site="while z > 0 && q != w", replacement=old["replacement"])  # D8's probe: a prefix of the site, ratio above 0.6
        self.assertGreaterEqual(difflib.SequenceMatcher(None, old["site"], cut["site"]).ratio(), md.SITE_ALIKE)
        self.assertEqual([c for c, _ in md.detect(old, cut)], ["site"])

    def test_a_site_that_differs_in_the_replaced_part_with_the_replacement_unchanged_is_a_site_change(self) -> None:
        self.assertEqual(self.kinds(mut(site="if x > y {")), ["site"])  # alike, but another operator is hit
        self.assertEqual(self.kinds(mut(site="if x < y")), ["site"])  # the closing brace dropped: the replacement now adds it twice
        self.assertEqual(self.kinds(mut(site="  if x < y {")), ["site"])  # leading context dropped from one side only

    def test_the_same_edit_moved_to_other_surroundings_is_a_site_change_and_a_new_edit_is_a_replacement_change(self) -> None:
        self.assertEqual(self.kinds(mut(site="while z > 0 && q != w { step() }", replacement="while z >= 0 && q != w { step() }"), mut(site="if x < y {", replacement="if x <= y {")), ["site"])  # the same "=" insertion, elsewhere
        self.assertEqual(self.kinds(mut(site="foo(a, b) < bar(c, d, e, f, g)", replacement="foo(a, b) <= bar(c, d, e, f, g)")), ["site"])  # the "=" insertion, far from the old place
        self.assertEqual(self.kinds(mut(replacement="if x == y {")), ["replacement"])
        both = self.kinds(mut(site="  if x < y {", replacement="if x == y {"))
        self.assertEqual(both, ["replacement"])

    def test_a_file_change_is_always_a_site_problem_too(self) -> None:
        self.assertEqual(self.kinds(mut(file="library/src/binary/b.mbt")), ["file"])

    def test_narrowed_expected_tests(self) -> None:
        old = mut(expected_tests=[ZIV, "library/src/binary/b_wbtest.mbt"])
        self.assertEqual(self.kinds(mut(expected_tests=[ZIV]), old), ["tests"])
        self.assertEqual(self.kinds(mut(expected_tests=[ZIV + "::Ziv*", "library/src/binary/b_wbtest.mbt"]), old), ["tests"])  # a glob narrows
        self.assertEqual(self.kinds(mut(expected_tests=["library/src/binary/c_wbtest.mbt", ZIV, "library/src/binary/b_wbtest.mbt"]), old), [])  # more is fine
        self.assertEqual(self.kinds(mut(expected_tests=["library/src/binary"]), old), [])  # the directory covers both files
        self.assertEqual(self.kinds(mut(expected_tests=[ZIV]), mut(expected_tests=["library/src/binary"])), ["tests"])  # a directory narrowed to a file
        self.assertEqual(self.kinds(mut(expected_tests=[ZIV]), mut(expected_tests=[ZIV + "::Ziv*"])), [])  # a glob dropped widens
        self.assertEqual(self.kinds(mut(expected_tests=[ZIV + "::Ziv*"]), mut(expected_tests=[ZIV + "::Ziv*"])), [])  # the same glob is covered (not narrowed)
        self.assertEqual(self.kinds(mut(expected_tests=[ZIV + "::Ziv one"]), mut(expected_tests=[ZIV + "::Ziv*"])), ["tests"])  # another glob is not
        self.assertEqual(self.kinds(mut(expected_tests=["library/src/bin"]), old), ["tests"])  # a prefix of a name is not a directory above it

    def test_a_worse_best_oracle_level(self) -> None:
        self.assertEqual(self.kinds(mut(), old_levels=["A", "S"], new_levels=["S"]), ["oracle"])
        self.assertEqual(self.kinds(mut(), old_levels=["A"], new_levels=["B"]), ["oracle"])
        self.assertEqual(self.kinds(mut(), old_levels=["S"], new_levels=["A", "S"]), [])
        self.assertEqual(self.kinds(mut(), old_levels=["A"], new_levels=["A"]), [])
        self.assertEqual(self.kinds(mut(), old_levels=["A"], new_levels=[]), ["oracle"])  # no known level is the worst

    def test_assertion_to_termination_and_the_other_way(self) -> None:
        self.assertEqual(self.kinds(mut(kill_kind="termination")), ["kill_kind"])
        self.assertEqual(self.kinds(mut(), mut(kill_kind="termination")), [])  # termination to assertion is a strengthening

    def test_equivalence_added_or_made_proven(self) -> None:
        cond = {"scope": "conditional", "argument": "below 64"}
        proven = {"scope": "proven", "argument": "always"}
        self.assertEqual(self.kinds(mut(equivalence=cond)), ["equivalence"])
        self.assertEqual(self.kinds(mut(equivalence=proven), mut(equivalence=cond)), ["equivalence"])
        self.assertEqual(self.kinds(mut(equivalence=cond), mut(equivalence=proven)), [])
        self.assertEqual(self.kinds(mut(), mut(equivalence=cond)), [])  # an argument withdrawn
        self.assertEqual(self.kinds(mut(equivalence=cond), mut(equivalence=cond)), [])

    def test_a_changed_obligation_or_kind(self) -> None:
        self.assertEqual(self.kinds(mut(obligation="other")), ["obligation"])
        self.assertEqual(self.kinds(mut(obligation_kind="flags and exceptions")), ["obligation"])

    def test_renames_are_found_by_file_and_site(self) -> None:
        old = {"a": mut(id="a"), "b": mut(id="b", site="other")}
        new = {"c": mut(id="c"), "b": mut(id="b", site="other")}
        self.assertEqual(md.find_renames(old, new), {"a": "c"})
        self.assertEqual(md.find_renames(old, {"b": old["b"]}), {})  # a plain deletion
        self.assertEqual(md.find_renames(old, {"c": mut(id="c", file="library/src/binary/z.mbt")}), {})
        self.assertEqual(md.find_renames(old, {"c": mut(id="c", site="a third site")}), {})  # the same file, another site
        twin = {"a": mut(id="a"), "a2": mut(id="a2")}
        self.assertEqual(md.find_renames(twin, {"c": mut(id="c")}), {"a": "c"})  # one new id is the successor of one old id only


class FullNameTest(unittest.TestCase):
    def test_full_is_the_name_the_ci_base_tool_and_the_gate_use(self) -> None:
        for module in ("ci_base", "semantic_mutation"):
            try:
                mod = __import__(module)
            except ImportError:
                continue
            value = getattr(mod, "FULL", None) or getattr(mod, "FULL_CHECK", None)
            if value is not None:
                self.assertEqual(value, md.FULL_CHECK, module)


class EntryTest(unittest.TestCase):
    def test_an_entry_needs_the_id_the_kind_a_reason_and_the_original_obligation(self) -> None:
        h = [entry("binary-X1", "deleted")]
        self.assertTrue(md.entry_covers(h, "binary-X1", "deleted", OBLIGATION))
        self.assertFalse(md.entry_covers(h, "binary-X1", "deleted", OBLIGATION, before=h))  # an old entry excuses nothing new
        self.assertFalse(md.entry_covers(h, "binary-X2", "deleted", OBLIGATION))
        self.assertFalse(md.entry_covers(h, "binary-X1", "replacement", OBLIGATION))
        self.assertFalse(md.entry_covers([entry("binary-X1", "deleted", reason=" ")], "binary-X1", "deleted", OBLIGATION))
        self.assertFalse(md.entry_covers([entry("binary-X1", "deleted", original="a different obligation")], "binary-X1", "deleted", OBLIGATION))
        self.assertTrue(md.entry_covers([entry("binary-X1", "deleted", original="ties  go\nto even")], "binary-X1", "deleted", OBLIGATION))  # whitespace only


class ProblemsTest(unittest.TestCase):
    def test_growth_and_no_change_are_free(self) -> None:
        old = state([mut()])
        self.assertEqual(problems(old, old), [])
        self.assertEqual(problems(old, state([mut(), mut(id="binary-X2", site="new site")])), [])

    def test_a_deleted_mutant_needs_an_entry(self) -> None:
        old = state([mut(), mut(id="binary-X2", site="s2")])
        gone = state([mut()])
        self.assertEqual(len(problems(old, gone)), 1)
        self.assertIn("binary-X2: deleted without a history entry", problems(old, gone)[0])
        self.assertEqual(problems(old, state([mut()], history=[entry("binary-X2", "deleted")])), [])

    def test_an_entry_with_a_different_obligation_does_not_excuse_a_deletion(self) -> None:
        old = state([mut()])
        self.assertEqual(len(problems(old, state([], history=[entry("binary-X1", "deleted", original="we do not need this")]))), 1)

    def test_a_rename_is_a_degradation_with_its_own_entry_and_the_new_mutant_is_compared(self) -> None:
        old = state([mut(expected_tests=[ZIV, "library/src/binary/b_wbtest.mbt"])])
        renamed = state([mut(id="binary-Y1", expected_tests=[ZIV])])
        found = problems(old, renamed)
        self.assertTrue(any("renamed to binary-Y1" in p for p in found))
        self.assertTrue(any("binary-Y1: tests" in p for p in found))  # the rename does not dodge the narrowing
        both = [entry("binary-X1", "renamed"), entry("binary-X1", "tests")]
        self.assertEqual(problems(old, state(list(renamed.mutants.values()), history=both)), [])

    def test_each_kind_needs_its_own_entry(self) -> None:
        old = state([mut()])
        new = state([mut(replacement="if x == y {", kill_kind="termination")])
        self.assertEqual(len(problems(old, new)), 2)
        self.assertEqual(len(problems(old, state(list(new.mutants.values()), history=[entry("binary-X1", "replacement")]))), 1)
        self.assertEqual(problems(old, state(list(new.mutants.values()), history=[entry("binary-X1", "replacement"), entry("binary-X1", "kill_kind")])), [])

    def test_levels_come_from_the_callbacks(self) -> None:
        old, new = state([mut()]), state([mut()])
        found = problems(old, new, old_levels=lambda m: ["A"], new_levels=lambda m: ["S"])
        self.assertEqual(len(found), 1)
        self.assertIn("oracle", found[0])

    def test_a_second_change_of_the_same_kind_needs_a_second_entry(self) -> None:
        old = state([mut(replacement="r1")], history=[entry("binary-X1", "replacement")])
        again = state([mut(replacement="r2")], history=old.history)
        self.assertEqual(len(problems(old, again)), 1)
        self.assertEqual(problems(old, state([mut(replacement="r2")], history=[*old.history, entry("binary-X1", "replacement", reason="second")])), [])

    def test_the_history_is_append_only_and_has_known_kinds(self) -> None:
        old = state([mut()], history=[entry("binary-X1", "deleted")])
        self.assertIn("append-only", problems(old, state([mut()], history=[]))[0])
        self.assertIn("append-only", problems(old, state([mut()], history=[entry("binary-X1", "deleted", reason="edited")]))[0])
        self.assertEqual(problems(old, state([mut()], history=[entry("binary-X1", "deleted"), entry("binary-X9", "deleted")])), [])
        self.assertIn("unknown change kind", problems(state([mut()]), state([mut()], history=[entry("binary-X1", "fixed")]))[0])

    def test_a_new_or_changed_accepted_survivor_needs_an_entry_but_a_withdrawn_one_does_not(self) -> None:
        acc = {"mutant": "binary-X1", "argument": "a", "owner": "o", "look_again": "l", "accepted_on": "d"}
        old = state([mut()])
        self.assertIn("accepted survivor added or changed", problems(old, state([mut()], accepted=[acc]))[0])
        self.assertEqual(problems(old, state([mut()], accepted=[acc], history=[entry("binary-X1", "accepted")])), [])
        has = state([mut()], accepted=[acc], history=[entry("binary-X1", "accepted")])
        self.assertEqual(problems(has, has), [])
        edited = dict(acc, argument="a better argument")
        self.assertEqual(len(problems(has, state([mut()], accepted=[edited], history=has.history))), 1)
        self.assertEqual(problems(has, state([mut()], accepted=[], history=has.history)), [])

    def test_only_the_exact_status_pending_approval_is_exempt(self) -> None:
        for status in ("Pending Approval", "pending", "pending approval ", "pend", "pending approval!", "", "approved", "accepted"):
            pending = {"mutant": "binary-X1", "status": status, "argument": "a", "proposed_by": "p", "look_again": "l"}
            self.assertEqual(len(problems(state([mut()]), state([mut()], accepted=[pending]))), 1, status)
        exact = {"mutant": "binary-X1", "status": md.PENDING, "argument": "a", "proposed_by": "p", "look_again": "l"}
        self.assertEqual(problems(state([mut()]), state([mut()], accepted=[exact])), [])

    def test_a_pending_approval_entry_is_not_an_acceptance(self) -> None:
        pending = {"mutant": "binary-X1", "status": "pending approval", "argument": "a", "proposed_by": "p", "look_again": "l"}
        self.assertEqual(problems(state([mut()]), state([mut()], accepted=[pending])), [])
        formal = dict(pending, status="accepted")
        self.assertEqual(len(problems(state([mut()]), state([mut()], accepted=[formal]))), 1)


class GitTest(unittest.TestCase):
    def setUp(self) -> None:
        self.dir = tempfile.TemporaryDirectory()
        self.root = Path(self.dir.name).resolve()
        for command in (["init", "-q", "-b", "main"], ["config", "user.email", "t@example.com"], ["config", "user.name", "t"]):
            subprocess.run(["git", *command], cwd=self.root, check=True, capture_output=True)
        self.registry = self.root / "tools/mutants"
        self.registry.mkdir(parents=True)
        (self.root / "library/src/binary").mkdir(parents=True)
        (self.root / ZIV).write_text('// oracle: A\ntest "Ziv one" {\n}\n\n// oracle: S\ntest "Ziv two" {\n}\n')
        self.write({"binary": [mut(), mut(id="binary-X2", site="s2")]})

    def tearDown(self) -> None:
        self.dir.cleanup()

    def write(self, by_package: dict[str, list[dict[str, Any]]], history: list[dict[str, Any]] | None = None) -> None:
        for package in sm.PACKAGES:
            (self.registry / f"{package}.json").write_text(sm.canonical_json({"package": package, "mutants": by_package.get(package, [])}))
        (self.registry / sm.HISTORY_FILE).write_text(sm.canonical_json({"entries": history or []}))

    def commit(self) -> str:
        subprocess.run(["git", "add", "-A"], cwd=self.root, check=True, capture_output=True)
        subprocess.run(["git", "commit", "-q", "-m", "x"], cwd=self.root, check=True, capture_output=True)
        return subprocess.run(["git", "rev-parse", "HEAD"], cwd=self.root, check=True, capture_output=True, text=True).stdout.strip()

    def test_a_deletion_against_a_real_base_is_found_and_an_entry_clears_it(self) -> None:
        base = self.commit()
        self.assertEqual(md.check_against(self.root, self.registry, base), [])
        self.write({"binary": [mut()]})
        found = md.check_against(self.root, self.registry, base)
        self.assertEqual(len(found), 1)
        self.assertIn("binary-X2: deleted", found[0])
        self.write({"binary": [mut()]}, [entry("binary-X2", "deleted", original=OBLIGATION)])
        self.assertEqual(md.check_against(self.root, self.registry, base), [])

    def test_the_levels_of_the_expected_files_are_read_at_the_base_and_now(self) -> None:
        base = self.commit()
        (self.root / ZIV).write_text('// oracle: S\ntest "Ziv one" {\n}\n\n// oracle: S\ntest "Ziv two" {\n}\n')  # the level A test became S
        found = md.check_against(self.root, self.registry, base)
        self.assertEqual(len(found), 2)  # both mutants name the file
        self.assertTrue(all("oracle" in p for p in found))

    def test_a_glob_selects_the_blocks_whose_levels_count(self) -> None:
        read = {ZIV: '// oracle: A\ntest "Ziv one" {\n}\n\n// oracle: S\ntest "Ziv two" {\n}\n'}.get
        of = md.levels_of(read)
        self.assertEqual(sorted(of(mut())), ["A", "S"])
        self.assertEqual(of(mut(expected_tests=[ZIV + "::Ziv two"])), ["S"])
        self.assertEqual(of(mut(expected_tests=["library/src/binary"])), [])  # a directory: unknown

    def test_an_unknown_base_or_a_registry_outside_the_repository_is_a_problem(self) -> None:
        self.commit()
        self.assertIn("is not a commit", md.check_against(self.root, self.registry, "no-such-revision")[0])
        with tempfile.TemporaryDirectory() as other:
            self.assertIn("not inside", md.check_against(self.root, Path(other), "HEAD")[0])

    def readme_only_base(self) -> str:
        (self.root / "README").write_text("no registry yet")
        subprocess.run(["git", "add", "README"], cwd=self.root, check=True, capture_output=True)
        subprocess.run(["git", "commit", "-q", "-m", "no registry"], cwd=self.root, check=True, capture_output=True)
        return subprocess.run(["git", "rev-parse", "HEAD"], cwd=self.root, check=True, capture_output=True, text=True).stdout.strip()

    def test_a_base_without_any_registry_fails_closed_unless_the_change_introduces_it(self) -> None:
        base = self.readme_only_base()
        with self.assertRaises(md.BaseHasNoRegistry):
            md.check_against(self.root, self.registry, base)
        self.assertEqual(md.check_against(self.root, self.registry, base, introduce=True), [])  # introducing needs no history for new mutants

    def test_the_command_exits_2_for_a_base_without_a_registry_and_0_with_introduce(self) -> None:
        base = self.readme_only_base()
        real = md.REPO_ROOT
        md.REPO_ROOT = self.root
        try:
            with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
                self.assertEqual(md.main(["check", "--base", base, "--registry", str(self.registry)]), 2)
                self.assertEqual(md.main(["check", "--base", base, "--registry", str(self.registry), "--introduce"]), 0)
        finally:
            md.REPO_ROOT = real

    def test_the_command_reports_and_exits(self) -> None:
        base = self.commit()
        real = md.REPO_ROOT
        md.REPO_ROOT = self.root
        try:
            with contextlib.redirect_stdout(io.StringIO()) as out:
                self.assertEqual(md.main(["check", "--base", base, "--registry", str(self.registry)]), 0)
            self.assertIn("does not degrade", out.getvalue())
            self.write({})
            with contextlib.redirect_stdout(io.StringIO()) as out:
                self.assertEqual(md.main(["check", "--base", base, "--registry", str(self.registry)]), 1)
            self.assertIn("deleted without a history entry", out.getvalue())
        finally:
            md.REPO_ROOT = real

    def test_a_changed_accepted_survivor_is_read_from_git_too(self) -> None:
        acc = {"mutant": "binary-X1", "argument": "a", "owner": "o", "look_again": "l", "accepted_on": "d"}
        (self.registry / sm.ACCEPTED_FILE).write_text(sm.canonical_json({"accepted": [acc]}))
        base = self.commit()
        self.assertEqual(md.check_against(self.root, self.registry, base), [])
        (self.registry / sm.ACCEPTED_FILE).write_text(sm.canonical_json({"accepted": [dict(acc, argument="a weaker argument")]}))
        found = md.check_against(self.root, self.registry, base)
        self.assertEqual(len(found), 1)
        self.assertIn("accepted survivor added or changed", found[0])

    def test_the_history_file_is_not_mistaken_for_a_package_file(self) -> None:
        self.assertEqual(sm.load_registry(self.registry)[2], [])


class CommittedRegistryTest(unittest.TestCase):
    """Quick gate: the registry of this change does not degrade against the base of the change
    (SEMANTIC_MUTATION_BASE, or the merge base with origin/main). FULL has no base: the check is skipped
    and says so; in CI a missing base fails."""

    def test_the_committed_registry_does_not_degrade_against_the_base(self) -> None:
        base = sm.gate_base(sm.REPO_ROOT)
        if base == md.FULL_CHECK:
            self.skipTest("no change range for this event (FULL): nothing to compare the registry with")
        if base is None or sm.changed_paths(sm.REPO_ROOT, base) is None:
            if os.environ.get("CI"):
                self.fail("CI has no base revision to compare the registry with")
            self.skipTest("no base revision (origin/main or SEMANTIC_MUTATION_BASE)")
        try:
            found = md.check_against(sm.REPO_ROOT, sm.REGISTRY_DIR, base, introduce=bool(os.environ.get("SEMANTIC_MUTATION_INTRODUCE")))
        except md.BaseHasNoRegistry as error:
            self.fail(f"{error} (set SEMANTIC_MUTATION_INTRODUCE=1 for the change that introduces it)")
        self.assertEqual("\n".join(found), "")

    def test_the_committed_history_is_well_formed(self) -> None:
        history = md.state_now(sm.REGISTRY_DIR).history
        for e in history:
            self.assertIn(e["change"], md.CHANGES)
            self.assertTrue(str(e["reason"]).strip() and str(e["original_obligation"]).strip(), e)


if __name__ == "__main__":
    unittest.main()
