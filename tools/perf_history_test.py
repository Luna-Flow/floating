from __future__ import annotations

import io
import json
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path

import perf_history as ph
import perf_history_model as m
from perf_history_model_test import case, run


def external_doc(commit: str, ns: float, cpu: str = "Apple M4") -> dict[str, object]:
    return {"meta": {"git_revision": commit, "timestamp_utc": "2026-11-21T06:00:00Z", "cpu": cpu, "logical_cpus": 10,
                     "os": "Darwin 27", "moon": "moon 1", "moonc": "c1", "cc": "clang", "power": ["AC Power"],
                     "load_average_start": [1.0], "preset": "standard", "order_seed": 1,
                     "libraries": {"mpfr_version": "4.2.2"}},
            "cases": [{"kind": "binary", "op": "add", "size": 53, "status": "met", "reference_tool": "mpfr",
                       "floating": {"net": {"net_ns": ns, "ci_low_ns": ns * 0.9, "ci_high_ns": ns * 1.1}},
                       "reference": {"net": {"net_ns": 5.0}}, "ratio_net": {"ratio": ns / 5.0, "ci_low": 1.0, "ci_high": 3.0}}]}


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
        external = steps[-1]
        self.assertEqual((external.tree, external.label), ("head", "external native-c"))
        self.assertIn("LUNA_FLOATING_LIMBS=c", external.argv)
        self.assertEqual(len(steps), 2 * 2 * 2 + 1)


class RecordCompareTest(unittest.TestCase):
    def window(self, root: Path, name: str, commit: str, ns: float, cpu: str = "Apple M4") -> Path:
        (root / name / "native").mkdir(parents=True)
        (root / name / "native" / "results.json").write_text(json.dumps(external_doc(commit, ns, cpu)))
        return root / name

    def invoke(self, runs: Path, *argv: str) -> str:
        buffer = io.StringIO()
        with redirect_stdout(buffer):
            ph.main(["--runs-dir", str(runs), *argv])
        return buffer.getvalue()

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


FIXTURES = Path(__file__).resolve().parent / "fixtures"


class BenchmarkCompareTest(unittest.TestCase):
    # oracle: C, the older tool on the same stored suite events
    # source: tools/benchmark_compare.py (minimum of the confirmatory observations per case and scale, ratio head / base)
    #   on the stored events tools/fixtures/perf_history_suite_{base,head}.jsonl, whose head times are 1.5 times the base
    #   times; `perf_history` with `--suite-statistic min` is the same statistic. The two differ in what they pool:
    #   benchmark_compare takes the minimum over the implementations of a case, perf_history keeps each implementation
    #   (one per case in the fixtures, so the numbers are equal); the default median statistic differs from the
    #   minimum, which the second test shows
    # shares: the stored events and json reading (the events are data), and nothing of the statistic code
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

    def test_median_statistic_differs_from_the_minimum(self) -> None:
        low = {c.key: c for c in self.cases("perf_history_suite_base.jsonl", "min")}
        mid = {c.key: c for c in self.cases("perf_history_suite_base.jsonl", "median")}
        self.assertEqual(low.keys(), mid.keys())
        self.assertTrue(all(mid[k].median_ns >= low[k].median_ns for k in low))
        self.assertTrue(any(mid[k].median_ns > low[k].median_ns for k in low))
        self.assertEqual({c.method for c in low.values()}, {m.METHOD_SUITE_MIN})


if __name__ == "__main__":
    unittest.main()
