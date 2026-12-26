from __future__ import annotations

import argparse
import io
import json
import os
import stat
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
from unittest import mock

import perf_history as ph
import perf_history_model as m
from perf_history_model_test import case, run


def external_doc(commit: str, ns: float, cpu: str = "Apple M4") -> dict[str, object]:
    return {"meta": {"git_revision": commit, "timestamp_utc": "2026-11-21T06:00:00Z", "cpu": cpu, "logical_cpus": 10,
                     "arch": "arm64" if cpu.startswith("Apple") else "x86_64", "memory_bytes": "17179869184",
                     "os": "Darwin 27", "moon": "moon 1", "moonc": "c1", "cc": "clang", "power": ["AC Power"],
                     "load_average_start": [1.0], "preset": "standard", "order_seed": 1,
                     "libraries": {"mpfr_version": "4.2.2"}},
            "cases": [{"kind": "binary", "op": "add", "size": 53, "status": "met", "reference_tool": "mpfr",
                       "floating": {"net": {"net_ns": ns, "ci_low_ns": ns * 0.9, "ci_high_ns": ns * 1.1}},
                       "reference": {"net": {"net_ns": 5.0}}, "ratio_net": {"ratio": ns / 5.0, "ci_low": ns / 5.5, "ci_high": ns / 4.5}}]}


class PlanTest(unittest.TestCase):
    # oracle: A
    # source: the plan is defined by the docstring of measure_plan: suites interleaved per round with alternating
    #   order, probe wrapper with nice 0 and max 1, external runs only on head with the state's environment
    # shares: measure_plan (the code under test)
    def test_plan_alternates_and_wraps(self) -> None:
        trees = {"base": Path("/b"), "head": Path("/h")}
        steps = ph.measure_plan(trees, Path("/out"), ("binary", "interval"), 2, Path("/p/probe.sh"), "me", ("native-c",))
        self.assertEqual([(s.tree, s.round, s.label) for s in steps[:4]],
                         [("base", 0, "suite binary"), ("head", 0, "suite binary"), ("base", 0, "suite interval"), ("head", 0, "suite interval")])
        self.assertEqual([s.tree for s in steps[4:6]], ["head", "base"])
        first = steps[0].argv
        self.assertEqual(first[:10], ("sh", "/p/probe.sh", "run", "me", "--nice", "0", "--max", "1", "--timeout", "900"))
        self.assertEqual(steps[0].cwd, Path("/b"))
        self.assertEqual([s.tree for s in steps if s.label.startswith("external")], ["head"])  # the baseline runs on head only
        external = steps[-1]
        self.assertEqual((external.tree, external.label), ("head", "external native-c"))
        self.assertIn("LUNA_FLOATING_LIMBS=c", external.argv)
        self.assertEqual(len(steps), 2 * 2 * 2 + 1)


class CliCase(unittest.TestCase):
    def window(self, root: Path, name: str, commit: str, ns: float, cpu: str = "Apple M4") -> Path:
        (root / name / "native").mkdir(parents=True)
        (root / name / "native" / "results.json").write_text(json.dumps(external_doc(commit, ns, cpu)))
        return root / name

    def invoke(self, runs: Path, *argv: str) -> str:
        buffer = io.StringIO()
        with redirect_stdout(buffer):
            ph.main(["--runs-dir", str(runs), *argv])
        return buffer.getvalue()

class RecordCompareTest(CliCase):
    # oracle: A
    # source: the producer document is hand-built, so the expected ratio is 20 / 10 = 2 by arithmetic
    # shares: cmd_record, comparison_of and the model functions (the code under test)
    def test_record_then_compare(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            runs = root / "runs"
            self.invoke(runs, "record", "--run", str(self.window(root, "w1", "aaaa1111bbbb", 10.0)), "--tag", "old")
            self.invoke(runs, "record", "--run", str(self.window(root, "w2", "cccc2222dddd", 20.0)))
            self.assertEqual(sorted(p.name for p in runs.glob("*.json")),
                             ["2026-11-21-aaaa1111-old.json", "2026-11-21-cccc2222.json"])
            out = self.invoke(runs, "compare", "--base", "old", "--head", "cccc")
            self.assertIn("| binary | add | 53 | baseline-random |  | 10.0 | 20.0 | 2.000 |", out)
            self.assertIn("Only in base (0): none", out)

    def test_cross_machine_is_refused_unless_allowed(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            runs = root / "runs"
            self.invoke(runs, "record", "--run", str(self.window(root, "w1", "aaaa1111bbbb", 10.0)))
            self.invoke(runs, "record", "--run", str(self.window(root, "w2", "cccc2222dddd", 20.0, cpu="Intel")))
            with self.assertRaises(SystemExit) as refused:
                self.invoke(runs, "compare", "--base", "aaaa", "--head", "cccc")
            self.assertIn("--allow-cross-machine", str(refused.exception))
            allowed = self.invoke(runs, "compare", "--base", "aaaa", "--head", "cccc", "--allow-cross-machine")
            self.assertIn("CROSS-MACHINE", allowed)

    def test_record_refuses_mixed_commits_and_empty_windows(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            w = self.window(root, "w", "aaaa1111bbbb", 10.0)
            (w / "native-c").mkdir()
            (w / "native-c" / "results.json").write_text(json.dumps(external_doc("zzzz9999", 11.0)))
            with self.assertRaises(SystemExit):
                self.invoke(root / "runs", "record", "--run", str(w))
            (root / "empty").mkdir()
            with self.assertRaises(SystemExit):
                self.invoke(root / "runs", "record", "--run", str(root / "empty"))

    # oracle: A
    # source: the history schema requires a machine architecture. An old Linux
    #   summary without it cannot be reconstructed from the plotting host.
    # shares: cmd_record and the history reader (the code under test)
    def test_record_does_not_leave_an_unreadable_run(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            window = self.window(root, "old", "aaaa1111bbbb", 10.0, cpu="QEMU Virtual CPU")
            path = window / "native" / "results.json"
            doc = json.loads(path.read_text())
            doc["meta"]["os"] = "Linux 6"
            del doc["meta"]["arch"]
            path.write_text(json.dumps(doc))
            with self.assertRaisesRegex(SystemExit, "arch"):
                self.invoke(root / "runs", "record", "--run", str(window))
            self.assertFalse(list((root / "runs").glob("*.json")))

    # oracle: A
    # source: hand-built: two runs and a case present only in the older one
    # shares: format_comparison (the code under test)
    def test_format_lists_one_sided_cases(self) -> None:
        text = ph.format_comparison(m.compare_cases([case("add"), case("mul")], [case("add")]), ["n"])
        self.assertIn("Only in base (1): binary/mul/53/baseline-random/", text)
        self.assertIn("Only in head (0): none", text)

    def test_trend_lists_the_case_over_runs(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            runs = root / "runs"
            self.invoke(runs, "record", "--run", str(self.window(root, "w1", "aaaa1111bbbb", 10.0)))
            out = self.invoke(runs, "trend", "--case", "binary/add/53")
            self.assertIn("| 2026-11-21 |", out)


class GuardsTest(CliCase):
    # oracle: A
    # source: hand-built run files and arguments; the expected exit statuses and messages follow from the rules in the
    #   perf_history docstring (append-only history, named bad files, no empty comparison, usage errors, dry run)
    # shares: the CLI functions (the code under test)
    def two_runs(self, root: Path) -> Path:
        runs = root / "runs"
        self.invoke(runs, "record", "--run", str(self.window(root, "w1", "aaaa1111bbbb", 10.0)), "--tag", "old")
        self.invoke(runs, "record", "--run", str(self.window(root, "w2", "cccc2222dddd", 20.0)))
        return runs

    def failing(self, runs: Path, *argv: str) -> tuple[int, str]:
        err = io.StringIO()
        with redirect_stdout(io.StringIO()), redirect_stderr(err):
            try:
                status = ph.main(["--runs-dir", str(runs), *argv])
            except SystemExit as exit_:
                return (exit_.code if isinstance(exit_.code, int) else 1), f"{exit_}{err.getvalue()}"
        return status, err.getvalue()

    def test_compare_exits_zero_and_one_bad_file_is_named_not_fatal(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            runs = self.two_runs(Path(tmp))
            (runs / "bad.json").write_text(json.dumps({"schema": m.SCHEMA, "id": "bad"}))
            self.assertEqual(self.failing(runs, "compare", "--base", "old", "--head", "cccc")[0], 0)
            self.assertEqual(self.failing(runs, "trend", "--case", "binary/add/53")[0], 0)
            _, text = self.failing(runs, "compare", "--base", "old", "--head", "cccc")
            self.assertIn("skipping bad.json", text)
            code, message = self.failing(runs, "compare", "--base", str(runs / "bad.json"), "--head", "cccc")
            self.assertEqual(code, 1)
            self.assertIn("bad.json", message)

    def test_unknown_reference_set_and_missing_state_of_a_reference_heatmap(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            runs = self.two_runs(Path(tmp))
            code, message = self.failing(runs, "heatmap", "--reference", "--reference-set", "bogus", "--run", "old", "--out", "x.png")
            self.assertEqual(code, 2)
            self.assertIn("invalid choice", message)
            code, message = self.failing(runs, "heatmap", "--reference", "--run", "old", "--state", "native-c", "--out", "x.png")
            self.assertEqual(code, 1)
            self.assertIn("has no state 'native-c'; it has: native", message)

    def test_case_spec_needs_a_numeric_precision(self) -> None:
        self.assertEqual(ph.case_spec("binary/ln/512"), ("binary", "ln", 512))
        for bad in ("binary/ln/5x", "binary/ln/-3", "binary/ln/", "binary//5", "/ln/5", "binary/ln", "a/b/c/5"):
            with self.assertRaises(argparse.ArgumentTypeError, msg=bad):
                ph.case_spec(bad)

    def test_missing_state_and_empty_comparison_are_errors(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            runs = self.two_runs(Path(tmp))
            code, message = self.failing(runs, "compare", "--base", "old", "--head", "cccc", "--state", "native-c")
            self.assertEqual(code, 1)
            self.assertIn("has no state 'native-c'; it has: native", message)
            other = json.loads((runs / "2026-11-21-cccc2222.json").read_text())
            other["id"], other["commit"] = "other", "eeee5555ffff"
            for c in other["states"]["native"]:
                c["op"] = "sqrt"
            (runs / "other.json").write_text(json.dumps(other))
            code, message = self.failing(runs, "compare", "--base", "old", "--head", "other")
            self.assertEqual(code, 1)
            self.assertIn("nothing to compare", message)

    def test_record_is_append_only(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            runs = self.two_runs(root)
            code, message = self.failing(runs, "record", "--run", str(root / "w1"), "--tag", "old")
            self.assertEqual(code, 1)
            self.assertIn("append-only", message)
            self.assertEqual(self.failing(runs, "record", "--run", str(root / "w1"), "--tag", "old", "--force")[0], 0)

    def test_usage_errors_are_not_tracebacks(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            runs = self.two_runs(Path(tmp))
            for argv in (("heatmap", "--reference", "--out", "x.png"), ("trend", "--case", "bad"), ("trend", "--case", "binary/add/x"),
                         ("compare", "--base", "old")):
                code, message = self.failing(runs, *argv)
                self.assertEqual(code, 2, argv)
                self.assertIn("usage", message.lower())
            self.assertEqual(self.failing(runs, "trend", "--case", "binary/ln/53")[0], 1)  # nothing recorded for the case

    def test_head_older_than_base_is_noted(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            runs = self.two_runs(Path(tmp))
            doc = json.loads((runs / "2026-11-21-cccc2222.json").read_text())
            doc["id"], doc["commit"], doc["date"] = "older", "9999aaaabbbb", "2026-11-01"
            (runs / "older.json").write_text(json.dumps(doc))
            out = self.invoke(runs, "compare", "--base", "old", "--head", "older")
            self.assertIn("head (2026-11-01) is older than base (2026-11-21)", out)

    def test_dry_run_changes_nothing_and_a_wrong_tree_is_refused(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            probe = root / "probe.sh"
            probe.write_text(FAKE_PROBE)
            args = ["measure", "--base", "HEAD", "--head", "HEAD", "--probe", str(probe), "--out", str(root / "out"), "--base-tree", str(root / "b"),
                    "--head-tree", str(root / "h"), "--external-state", "native-c", "--rounds", "1", "--suite", "binary"]
            with mock.patch.object(ph, "worktree") as made:
                code, _ = self.failing(root / "runs", *args, "--dry-run")
            self.assertEqual(code, 0)
            made.assert_not_called()
            self.assertFalse((root / "out").exists() or (root / "b").exists())
            (root / "b").mkdir()
            (root / "h").mkdir()
            with mock.patch.object(ph, "bench_slot_held", return_value=True), mock.patch.object(ph, "tree_head", return_value="0" * 40):
                code, message = self.failing(root / "runs", *args)
            self.assertEqual(code, 1)
            self.assertIn("refusing to measure another version", message)


FIXTURES = Path(__file__).resolve().parent / "fixtures"


class BenchmarkCompareTest(unittest.TestCase):
    # oracle: E, the older tool: an equivalent implementation of the same statistic
    # source: tools/benchmark_compare.py (minimum of the confirmatory observations per case and scale, ratio head / base)
    #   on two small hand-made fixture event files, tools/fixtures/perf_history_suite_{base,head}.jsonl (head times 1.5
    #   times the base times, one implementation per case: the numbers are equal), and on
    #   tools/fixtures/perf_history_pool_{base,head}.jsonl, where one case has two implementations: benchmark_compare
    #   takes the minimum over the implementations, so it reports ratio 1.0 where the core implementation is 1.5 times
    #   slower; perf_history keeps the implementations apart and reports 1.5 and 1.0. The default median statistic
    #   differs from the minimum, which the third test shows
    # shares: the fixture files and json reading (data), and nothing of the statistic code
    def cases(self, name: str, statistic: str) -> tuple[m.Case, ...]:
        events = ph.read_jsonl([FIXTURES / name])
        return m.cases_from_suite_events(events, statistic=statistic)

    def test_min_statistic_reproduces_benchmark_compare(self) -> None:
        import benchmark_compare as old
        expected = old.compare(old.minima([FIXTURES / "perf_history_suite_base.jsonl"]),
                               old.minima([FIXTURES / "perf_history_suite_head.jsonl"]))
        got = m.compare_cases(self.cases("perf_history_suite_base.jsonl", "min"),
                              self.cases("perf_history_suite_head.jsonl", "min"))
        by_cell = {(r.key[1], f"{r.key[2]}bits"): (r.base_ns, r.head_ns, r.ratio) for r in got.rows}
        self.assertEqual(len(expected), len(got.rows))
        for case_id, scale, base_ns, head_ns, ratio in expected:
            mine = by_cell[(case_id.split("/")[1], scale)]
            for a, b in zip((base_ns, head_ns, ratio), mine):
                self.assertAlmostEqual(a, b, places=9)
            self.assertAlmostEqual(ratio, 1.5, places=9)

    def test_pooling_of_implementations_is_the_difference(self) -> None:
        import benchmark_compare as old
        expected = old.compare(old.minima([FIXTURES / "perf_history_pool_base.jsonl"]), old.minima([FIXTURES / "perf_history_pool_head.jsonl"]))
        self.assertEqual([round(r[4], 6) for r in expected], [1.0])  # the kernel implementation masks the core one
        got = m.compare_cases(self.cases("perf_history_pool_base.jsonl", "min"), self.cases("perf_history_pool_head.jsonl", "min"),
                              ("core/", "kernel/"))
        self.assertEqual({r.key[4]: round(r.ratio, 6) for r in got.rows}, {"core/binary": 1.5, "kernel/coefficient": 1.0})

    def test_median_statistic_differs_from_the_minimum(self) -> None:
        low = {c.key: c for c in self.cases("perf_history_suite_base.jsonl", "min")}
        mid = {c.key: c for c in self.cases("perf_history_suite_base.jsonl", "median")}
        self.assertEqual(low.keys(), mid.keys())
        self.assertTrue(all(mid[k].median_ns >= low[k].median_ns for k in low))
        self.assertTrue(any(mid[k].median_ns > low[k].median_ns for k in low))
        self.assertEqual({c.method for c in low.values()}, {m.METHOD_SUITE_MIN})


FAKE_PROBE = """#!/bin/sh
# fake probe.sh: skip the options up to `--`, then run the command (what the real one does without the group handling)
while [ "$1" != "--" ]; do shift; done
shift
exec "$@"
"""

FAKE_BENCHMARK = """import json, pathlib, sys
tree = pathlib.Path.cwd()
if (tree / "fail").exists():
    sys.exit(3)
value = float((tree / "value.txt").read_text())
out = pathlib.Path(sys.argv[sys.argv.index("--output") + 1])
out.parent.mkdir(parents=True, exist_ok=True)
rows = [{"type": "validation", "case": "binary/add", "dataset_id": 0, "scale": "53bits"}]
rows += [{"type": "observation", "case": "binary/add", "dataset_id": 0, "implementation": "core/binary",
          "elapsed_us": value, "phase": "confirmatory", "valid": True}] * 5
out.write_text("".join(json.dumps(r) + "\\n" for r in rows))
"""


class MeasureTest(unittest.TestCase):
    # oracle: A
    # source: hand-built trees whose fake benchmark writes constant observations (1 us in base, 2 us in head), so
    #   the recorded ratio is 2 by arithmetic; a failing step (exit 3) must record nothing; a run outside a bench slot
    #   must be refused; the fake probe.sh stands for the scheduler's
    # shares: the fake probe.sh and benchmark.py (test doubles), cmd_measure and execute_steps (the code under test)
    def setup_trees(self, root: Path, fail_head: bool = False) -> tuple[Path, Path, Path]:
        probe = root / "probe.sh"
        probe.write_bytes(FAKE_PROBE.encode())
        probe.chmod(probe.stat().st_mode | stat.S_IXUSR)
        trees = []
        for name, value in (("base", "1.0"), ("head", "2.0")):
            tree = root / name
            (tree / "tools").mkdir(parents=True)
            (tree / "tools" / "benchmark.py").write_text(FAKE_BENCHMARK)
            (tree / "value.txt").write_text(value)
            trees.append(tree)
        if fail_head:
            (trees[1] / "fail").write_text("")
        return probe, trees[0], trees[1]

    def measure(self, root: Path, probe: Path, base: Path, head: Path, held: bool) -> tuple[int, str]:
        err = io.StringIO()
        argv = ["--runs-dir", str(root / "runs"), "measure", "--base", "HEAD", "--head", "HEAD", "--rounds", "2", "--suite", "binary",
                "--probe", str(probe), "--out", str(root / "out"), "--base-tree", str(base), "--head-tree", str(head), "--owner", "t"]
        machine = {"cpu": "T", "cores": "1", "os": "Darwin 1", "os_family": "Darwin", "arch": "arm64", "memory_bytes": "1"}
        chain = {"moon": "moon 1", "moonc": "c1", "cc": "clang"}
        with mock.patch.object(ph, "bench_slot_held", return_value=held), mock.patch.object(ph, "local_machine", return_value=machine), \
                mock.patch.object(ph, "local_toolchain", return_value=chain), mock.patch.object(ph, "tree_head", return_value=ph.run_text(["git", "rev-parse", "HEAD"], ph.REPO_ROOT)), \
                redirect_stdout(io.StringIO()), redirect_stderr(err):
            try:
                code = ph.main(argv)
            except SystemExit as exit_:
                return 2, str(exit_)
        return code, err.getvalue()

    # oracle: A
    # source: two runs recorded by measure on one machine have equal fingerprints by construction, so comparing them must
    #   not need --allow-cross-machine; local_machine must record every field the comparison requires
    # shares: cmd_measure, local_machine and the comparison (the code under test)
    def test_local_machine_records_what_the_comparison_needs(self) -> None:
        machine = ph.local_machine()
        for name in m.MACHINE_FIELDS:
            self.assertTrue(machine.get(name), name)

    def test_two_measure_runs_compare_without_the_cross_machine_flag(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            probe, base, head = self.setup_trees(root)
            quiet = {"power": "AC", "load_start": "1.0", "preset": "suites", "target": "native"}
            with mock.patch.object(ph, "local_conditions", return_value=quiet):
                self.assertEqual(self.measure(root, probe, base, head, True)[0], 0)
            files = sorted((root / "runs").glob("*.json"))
            out = io.StringIO()
            with redirect_stdout(out):
                self.assertEqual(ph.main(["--runs-dir", str(root / "runs"), "compare", "--base", str(files[0]), "--head", str(files[1])]), 0)
            text = out.getvalue()
            self.assertNotIn("CROSS-MACHINE", text)
            self.assertTrue("| 2.000 |" in text or "| 0.500 |" in text, text)  # 1 us against 2 us, whichever file is the base

    def test_bad_refs_are_exit_two_also_in_a_dry_run(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            probe, base, head = self.setup_trees(root)
            for extra in ((), ("--dry-run",)):
                err = io.StringIO()
                argv = ["--runs-dir", str(root / "runs"), "measure", "--base", "nosuchref", "--head", "HEAD", "--probe", str(probe),
                        "--out", str(root / "out"), "--base-tree", str(base), "--head-tree", str(head), *extra]
                with mock.patch.object(ph, "bench_slot_held", return_value=True), redirect_stdout(io.StringIO()), redirect_stderr(err):
                    self.assertEqual(ph.main(argv), 2)
                self.assertIn("'nosuchref' is not a commit", err.getvalue())
        self.assertIsNone(ph.git_commit("nosuchref"))
        self.assertIsNone(ph.git_commit("--help"))
        self.assertEqual(len(str(ph.git_commit("HEAD"))), 40)

    def test_the_load_is_read_before_the_steps(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            probe, base, head = self.setup_trees(root)
            order: list[str] = []
            real = ph.execute_steps
            quiet = {"power": "AC", "load_start": "1.0", "preset": "suites", "target": "native"}
            def conditions() -> dict[str, str]:
                order.append("conditions")
                return quiet
            def steps(items: "list[ph.Step]") -> "list[tuple[ph.Step, int]]":
                order.append("steps")
                return real(items)
            with mock.patch.object(ph, "local_conditions", side_effect=conditions), mock.patch.object(ph, "execute_steps", side_effect=steps):
                self.measure(root, probe, base, head, True)
            self.assertEqual(order[:2], ["conditions", "steps"])

    def test_success_records_two_runs(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            probe, base, head = self.setup_trees(root)
            code, _ = self.measure(root, probe, base, head, True)
            self.assertEqual(code, 0)
            runs = [m.run_from_json(json.loads(p.read_text())) for p in sorted((root / "runs").glob("*.json"))]
            self.assertEqual(len(runs), 2)
            self.assertEqual({r.origin for r in runs}, {"measured"})
            medians = sorted(c.median_ns for r in runs for c in r.states["native"])
            self.assertEqual(medians, [1000.0, 2000.0])

    def test_a_failed_step_records_nothing(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            probe, base, head = self.setup_trees(root, fail_head=True)
            code, err = self.measure(root, probe, base, head, True)
            self.assertEqual(code, 1)
            self.assertIn("exit 3", err)
            self.assertFalse((root / "runs").exists() and list((root / "runs").glob("*.json")))

    def test_refused_outside_a_bench_slot(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            probe, base, head = self.setup_trees(root)
            code, message = self.measure(root, probe, base, head, False)
            self.assertEqual(code, 2)
            self.assertIn("slot.sh run bench", message)
            self.assertFalse((root / "out").exists())

    def test_slot_detection_reads_the_environment(self) -> None:
        for kind, expected in (("bench", True), ("heavy", False), ("", False)):
            with mock.patch.object(os, "environ", {"SLOT_KIND": kind}):
                self.assertEqual(ph.bench_slot_held(), expected)
        with mock.patch.object(os, "environ", {}):
            self.assertFalse(ph.bench_slot_held())

    def test_format_prints_the_excluded_variants(self) -> None:
        c = m.compare_cases([case(variant="core/x"), case(op="mul", variant="kernel/y")], [case(variant="core/x")])
        self.assertIn("Excluded by the variant filter: base 1, head 0 (variants kernel/y)", ph.format_comparison(c, []))


if __name__ == "__main__":
    unittest.main()
