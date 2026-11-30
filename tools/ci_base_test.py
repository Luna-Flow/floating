import subprocess
import tempfile
import unittest
from pathlib import Path

import ci_base
import semantic_mutation as sm


def git(cwd: Path, *args: str) -> str:
    done = subprocess.run(["git", *args], cwd=cwd, capture_output=True, text=True)
    if done.returncode != 0:
        raise RuntimeError(done.stderr)
    return done.stdout.strip()


class Origin:
    """A bare 'GitHub' repository and a working clone that pushes to it; `checkout()` makes a
    fresh depth-1 clone of the tip, the way actions/checkout does."""

    def __init__(self, base: Path) -> None:
        self.base = base
        self.remote = base / "remote.git"
        subprocess.run(["git", "init", "-q", "--bare", "-b", "main", str(self.remote)], check=True)
        git(self.remote, "config", "uploadpack.allowAnySHA1InWant", "true")
        self.work = base / "work"
        subprocess.run(["git", "clone", "-q", f"file://{self.remote}", str(self.work)], check=True, capture_output=True)
        git(self.work, "config", "user.email", "t@example.com")
        git(self.work, "config", "user.name", "t")
        self.counter = 0

    def commit(self, name: str) -> str:
        (self.work / name).write_text(name)
        git(self.work, "add", "-A")
        git(self.work, "commit", "-q", "-m", name)
        return git(self.work, "rev-parse", "HEAD")

    def push(self, force: bool = False) -> None:
        git(self.work, "push", "-q", *(["--force"] if force else []), "origin", "HEAD:main")

    def checkout(self) -> Path:
        self.counter += 1
        path = self.base / f"ci{self.counter}"
        subprocess.run(["git", "clone", "-q", "--depth", "1", f"file://{self.remote}", str(path)], check=True, capture_output=True)
        return path


class DecideBaseTest(unittest.TestCase):
    """The decision alone, with a fake fetch."""

    def test_a_pull_request_uses_its_base_commit(self) -> None:
        self.assertEqual(ci_base.decide_base("pull_request", "", "abc", lambda s: True)[0], "abc")

    def test_a_pull_request_whose_base_cannot_be_fetched_is_full(self) -> None:
        self.assertEqual(ci_base.decide_base("pull_request", "", "abc", lambda s: False)[0], ci_base.FULL)
        self.assertEqual(ci_base.decide_base("pull_request", "", "", lambda s: True)[0], ci_base.FULL)

    def test_a_push_uses_the_tip_it_replaced(self) -> None:
        self.assertEqual(ci_base.decide_base("push", "def", "", lambda s: s == "def")[0], "def")

    def test_the_first_push_of_a_ref_and_an_unavailable_tip_are_full(self) -> None:
        self.assertEqual(ci_base.decide_base("push", "0" * 40, "", lambda s: True)[0], ci_base.FULL)
        self.assertEqual(ci_base.decide_base("push", "", "", lambda s: True)[0], ci_base.FULL)
        self.assertEqual(ci_base.decide_base("push", "def", "", lambda s: False)[0], ci_base.FULL)

    def test_every_other_event_is_full_never_head(self) -> None:
        for event in ("workflow_dispatch", "schedule", "release", ""):
            self.assertEqual(ci_base.decide_base(event, "def", "abc", lambda s: True)[0], ci_base.FULL, event)

    def test_every_decision_carries_a_reason(self) -> None:
        for args in (("pull_request", "", "abc"), ("push", "def", ""), ("push", "0", ""), ("workflow_dispatch", "", "")):
            self.assertTrue(ci_base.decide_base(*args, lambda s: True)[1])

    def test_full_is_the_name_the_gate_understands(self) -> None:
        self.assertEqual(ci_base.FULL, sm.FULL_CHECK)


class ModeTest(unittest.TestCase):
    """The event-to-mode decision: a push to main is always the full site check (the run of an
    earlier push may have been cancelled), a pull request is incremental, no base is full."""

    def test_a_push_is_full_whatever_its_base(self) -> None:
        self.assertEqual(ci_base.decide_mode("push", "abc123"), ci_base.MODE_FULL)
        self.assertEqual(ci_base.decide_mode("push", ci_base.FULL), ci_base.MODE_FULL)

    def test_a_pull_request_with_a_base_is_incremental(self) -> None:
        self.assertEqual(ci_base.decide_mode("pull_request", "abc123"), ci_base.MODE_INCREMENTAL)

    def test_a_missing_base_is_full_for_every_event(self) -> None:
        for event in ("pull_request", "workflow_dispatch", "schedule", "push", ""):
            self.assertEqual(ci_base.decide_mode(event, ci_base.FULL), ci_base.MODE_FULL, event)

    def test_a_manual_run_with_a_base_is_not_a_push(self) -> None:
        self.assertEqual(ci_base.decide_mode("workflow_dispatch", "abc123"), ci_base.MODE_INCREMENTAL)  # it cannot have one: decide_base says FULL

    def test_the_mode_constants_are_what_the_gate_reads(self) -> None:
        self.assertEqual((ci_base.MODE_FULL, ci_base.MODE_INCREMENTAL), ("full", "incremental"))

    def test_the_gate_scope_of_the_full_mode_is_every_mutant_even_with_a_base(self) -> None:
        with tempfile.TemporaryDirectory() as d:
            self.assertEqual(sm.gate_scope(Path(d), Path(d), "abc123", "full"), (True, None, set()))
            self.assertEqual(sm.gate_scope(Path(d), Path(d), "no-such-revision", "incremental"), (False, None, set()))


class EventScenariosTest(unittest.TestCase):
    """Real git: each scenario of the push and pull request events, ending in the set of changed
    paths the gate would use."""

    def setUp(self) -> None:
        self.dir = tempfile.TemporaryDirectory()
        self.origin = Origin(Path(self.dir.name).resolve())
        self.first = self.origin.commit("first")
        self.origin.push()

    def tearDown(self) -> None:
        self.dir.cleanup()

    def decide(self, event: str, before: str, pr_base: str, ci: Path) -> tuple[str, set[str] | None]:
        base, _ = ci_base.decide_base(event, before, pr_base, lambda sha: ci_base.git_fetch(ci, sha))
        usable, touched, _ = sm.gate_scope(ci, ci / "tools/mutants", base)
        self.assertTrue(usable)
        return base, touched

    def test_a_push_of_several_commits_sees_all_of_them(self) -> None:
        before = self.origin.commit("second")
        self.origin.push()
        self.origin.commit("third")
        self.origin.commit("fourth")
        self.origin.push()
        ci = self.origin.checkout()
        base, touched = self.decide("push", before, "", ci)
        self.assertEqual((base, touched), (before, {"third", "fourth"}))  # HEAD~1 would have seen only "fourth"

    def test_a_merge_commit_push_sees_the_merged_branch(self) -> None:
        git(self.origin.work, "checkout", "-q", "-b", "topic")
        self.origin.commit("topic1")
        self.origin.commit("topic2")
        git(self.origin.work, "checkout", "-q", "main")
        before = self.origin.commit("main2")
        self.origin.push()
        git(self.origin.work, "merge", "-q", "--no-ff", "-m", "merge", "topic")
        self.origin.push()
        base, touched = self.decide("push", before, "", self.origin.checkout())
        self.assertEqual(touched, {"topic1", "topic2"})

    def test_a_squash_merge_push_is_one_commit(self) -> None:
        before = self.first
        git(self.origin.work, "checkout", "-q", "-b", "topic")
        self.origin.commit("t1")
        self.origin.commit("t2")
        git(self.origin.work, "checkout", "-q", "main")
        git(self.origin.work, "merge", "-q", "--squash", "topic")
        git(self.origin.work, "commit", "-q", "-m", "squash")
        self.origin.push()
        self.assertEqual(self.decide("push", before, "", self.origin.checkout())[1], {"t1", "t2"})

    def test_a_force_push_whose_old_tip_is_gone_is_full_not_empty(self) -> None:
        old = self.origin.commit("doomed")
        self.origin.push()
        git(self.origin.work, "reset", "-q", "--hard", self.first)
        self.origin.commit("replacement")
        self.origin.push(force=True)
        git(self.origin.remote, "reflog", "expire", "--expire=now", "--all")
        git(self.origin.remote, "gc", "-q", "--prune=now")
        base, touched = self.decide("push", old, "", self.origin.checkout())
        self.assertEqual((base, touched), (ci_base.FULL, None))

    def test_a_force_push_whose_old_tip_is_still_there_is_a_superset(self) -> None:
        old = self.origin.commit("old")
        self.origin.push()
        git(self.origin.work, "reset", "-q", "--hard", self.first)
        self.origin.commit("new")
        self.origin.push(force=True)
        base, touched = self.decide("push", old, "", self.origin.checkout())
        self.assertEqual(base, old)
        self.assertEqual(touched, {"old", "new"})  # more than the push: over-checking is safe

    def test_the_first_push_of_a_ref_is_full(self) -> None:
        self.assertEqual(self.decide("push", "0" * 40, "", self.origin.checkout()), (ci_base.FULL, None))

    def test_a_manual_run_is_full_not_an_empty_set(self) -> None:
        self.assertEqual(self.decide("workflow_dispatch", "", "", self.origin.checkout()), (ci_base.FULL, None))

    def test_a_pull_request_sees_its_own_changes(self) -> None:
        base_sha = self.origin.commit("base2")
        self.origin.push()
        git(self.origin.work, "checkout", "-q", "-b", "pr")
        self.origin.commit("pr1")
        git(self.origin.work, "push", "-q", "origin", "pr")
        ci = self.origin.base / "prci"
        subprocess.run(["git", "clone", "-q", "--depth", "1", "-b", "pr", f"file://{self.origin.remote}", str(ci)], check=True, capture_output=True)
        base, touched = self.decide("pull_request", "", base_sha, ci)
        self.assertEqual((base, touched), (base_sha, {"pr1"}))

    def test_a_pull_request_whose_base_is_not_in_the_remote_is_full(self) -> None:
        self.assertEqual(self.decide("pull_request", "", "1" * 40, self.origin.checkout()), (ci_base.FULL, None))

    def test_an_object_that_is_not_a_commit_is_not_a_base(self) -> None:
        tree = git(self.origin.work, "rev-parse", "HEAD^{tree}")
        ci = self.origin.checkout()
        self.assertFalse(ci_base.git_fetch(ci, tree))
        self.assertTrue(ci_base.git_fetch(ci, git(ci, "rev-parse", "HEAD")))

    def test_the_main_writes_the_variables_for_the_next_steps(self) -> None:
        env = Path(self.dir.name) / "github_env"
        self.assertEqual(ci_base.main(["--event", "workflow_dispatch", "--github-env", str(env)]), 0)
        self.assertEqual(env.read_text(), "SEMANTIC_MUTATION_BASE=FULL\nSEMANTIC_MUTATION_MODE=full\n")

    def test_a_push_writes_its_real_base_and_the_full_mode(self) -> None:
        before = self.first
        self.origin.commit("second")
        self.origin.push()
        ci = self.origin.checkout()
        env = Path(self.dir.name) / "github_env2"
        real = ci_base.git_fetch
        ci_base.git_fetch = lambda repo, sha: real(ci, sha)
        try:
            self.assertEqual(ci_base.main(["--event", "push", "--before", before, "--github-env", str(env)]), 0)
        finally:
            ci_base.git_fetch = real
        self.assertEqual(env.read_text(), f"SEMANTIC_MUTATION_BASE={before}\nSEMANTIC_MUTATION_MODE=full\n")


if __name__ == "__main__":
    unittest.main()
