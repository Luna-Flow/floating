from __future__ import annotations

import unittest

import perf_history_model as m


def case(op: str = "add", precision: int = 53, median: float = 100.0, spread: float = 0.1, variant: str = "",
         package: str = "binary", method: str = m.METHOD_EXTERNAL, refs: tuple[m.Ref, ...] = ()) -> m.Case:
    return m.Case(package, op, precision, "baseline-random", variant, median, median * (1 - spread), median * (1 + spread),
                  method, refs)


def run(run_id: str = "r", date: str = "2026-11-21", commit: str = "abcdef12", tag: str = "", cpu: str = "Apple M4",
        moon: str = "moon 1", cases: tuple[m.Case, ...] = ()) -> m.Run:
    return m.Run(run_id, "measured", date, commit, tag, {"moon": moon, "moonc": "c1", "cc": "clang"},
                 {"cpu": cpu, "cores": "10", "os_family": "Darwin", "arch": "arm64"}, {"power": "AC"},
                 {"native": cases})


class StatisticsTest(unittest.TestCase):
    # oracle: S, the properties of an interval: determinism for a seed, low <= median-ish <= high
    # source: no expected value of a measurement; the checks are the definitions of the functions
    # shares: bootstrap_median_ci and combine_ratio (the code under test)
    def test_bootstrap_is_deterministic_and_ordered(self) -> None:
        values = [10.0, 11.0, 9.5, 10.5, 12.0, 9.0, 10.2]
        first = m.bootstrap_median_ci(values, 500, 7)
        self.assertEqual(first, m.bootstrap_median_ci(values, 500, 7))
        self.assertLessEqual(first[1], first[0])
        self.assertGreaterEqual(first[2], first[0])
        with self.assertRaises(ValueError):
            m.bootstrap_median_ci([], 10, 1)

    # oracle: A
    # source: hand derivation: equal medians have ratio 1, and intervals symmetric on the log scale give
    #   low * high = ratio^2; adding a second equal error widens the interval by sqrt 2 on the log scale
    # shares: combine_ratio and log_se (the code under test)
    def test_combine_ratio_is_symmetric_on_the_log_scale(self) -> None:
        a = (100.0, 90.0, 111.0)
        ratio, low, high = m.combine_ratio(a, a)
        self.assertAlmostEqual(ratio, 1.0)
        self.assertAlmostEqual(low * high, ratio * ratio, places=9)
        wide = m.combine_ratio(a, (100.0, 50.0, 200.0))
        self.assertGreater(wide[2] / wide[1], high / low)
        self.assertEqual(m.combine_ratio((10.0, 10.0, 10.0), (20.0, 20.0, 20.0)), (2.0, 2.0, 2.0))


class ImportTest(unittest.TestCase):
    # oracle: A
    # source: hand-built producer documents with the fields of tools/external_baseline.py results.json
    # shares: cases_from_external and cases_from_suite_events (the code under test)
    def test_external_case_carries_net_time_and_reference(self) -> None:
        doc = {"cases": [{"kind": "decimal-gda", "op": "ln", "size": 34, "status": "met", "reference_tool": "libmpdec",
                          "floating": {"net": {"net_ns": 50.0, "ci_low_ns": 48.0, "ci_high_ns": 52.0}},
                          "reference": {"net": {"net_ns": 25.0}},
                          "ratio_net": {"ratio": 2.0, "ci_low": 1.9, "ci_high": 2.1}}]}
        (c,) = m.cases_from_external(doc)
        self.assertEqual((c.package, c.op, c.precision, c.median_ns, c.method), ("decimal_gda", "ln", 34, 50.0, m.METHOD_EXTERNAL))
        self.assertEqual(c.references[0].library, "libmpdec")
        self.assertEqual(c.references[0].median_ns, 25.0)

    def test_suite_events_use_confirmatory_valid_observations_only(self) -> None:
        def obs(value: float, phase: str = "confirmatory", valid: bool = True) -> dict[str, object]:
            return {"type": "observation", "case": "binary/elementary/exp", "dataset_id": 0, "implementation": "core/binary",
                    "elapsed_us": value, "phase": phase, "valid": valid}
        events: list[dict[str, object]] = [
            {"type": "validation", "case": "binary/elementary/exp", "dataset_id": 0, "scale": "128bits"},
            obs(1.0), obs(1.0), obs(1.0), obs(99.0, "exploratory"), obs(99.0, valid=False)]
        (c,) = m.cases_from_suite_events(events, resamples=50)
        self.assertEqual((c.package, c.op, c.precision, c.variant, c.median_ns), ("binary", "exp", 128, "core/binary", 1000.0))
        self.assertEqual(m.cases_from_suite_events([obs(1.0)]), ())  # no scale: no precision, no case


class NamesTest(unittest.TestCase):
    # oracle: A
    # source: the renames recorded in the repository history: bin_float to binary (7c5fbf3e), the split of
    #   decimal and decimal_gda on 2026-11-19 (bc7d415f), so `decimal` means GDA only in older runs
    # shares: apply_aliases and aliases_from_json (the code under test)
    def test_alias_rules_respect_the_date_of_the_run(self) -> None:
        aliases = m.aliases_from_json({"packages": [{"from": "bin_float", "to": "binary"},
                                                    {"from": "decimal", "to": "decimal_gda", "applies_before": "2026-11-19"}],
                                       "ops": [{"from": "multiply", "to": "mul"}],
                                       "cases": [{"from": "binary/ln/53/baseline-random/", "to": "binary/log/53/baseline-random/"}]})
        self.assertEqual(m.apply_aliases(case(package="bin_float", op="multiply"), aliases, "2026-11-01").key[:2], ("binary", "mul"))
        self.assertEqual(m.apply_aliases(case(package="decimal"), aliases, "2026-11-01").package, "decimal_gda")
        self.assertEqual(m.apply_aliases(case(package="decimal"), aliases, "2026-11-21").package, "decimal")
        self.assertEqual(m.apply_aliases(case(op="ln"), aliases, "2026-11-21").op, "log")

    def test_case_id_and_package_names(self) -> None:
        self.assertEqual(m.op_of_case_id("decimal-gda/add"), ("decimal_gda", "add"))
        self.assertEqual(m.op_of_case_id("binary/elementary/exp"), ("binary", "exp"))


class CompareTest(unittest.TestCase):
    # oracle: A
    # source: hand arithmetic: 200 ns over 100 ns is ratio 2; cases present on one side only are returned apart
    # shares: compare_cases, find_run, comparability_problems (the code under test)
    def test_ratio_and_one_sided_cases(self) -> None:
        base = [case("add", median=100.0), case("mul", median=50.0)]
        head = [case("add", median=200.0), case("div", median=10.0)]
        c = m.compare_cases(base, head)
        self.assertEqual([round(r.ratio, 6) for r in c.rows], [2.0])
        self.assertEqual([k[1] for k in c.only_base], ["mul"])
        self.assertEqual([k[1] for k in c.only_head], ["div"])

    def test_variants_and_method_warning(self) -> None:
        base = [case(variant="core/binary", method=m.METHOD_SUITE), case(variant="kernel/coefficient", method=m.METHOD_SUITE)]
        head = [case(variant="core/binary", method=m.METHOD_EXTERNAL)]
        c = m.compare_cases(base, head)
        self.assertEqual(len(c.rows), 1)
        self.assertEqual(len(c.warnings), 1)
        self.assertEqual(c.only_base, ())

    def test_cross_machine_and_toolchain_problems(self) -> None:
        a = run()
        self.assertEqual(m.comparability_problems(a, run()), ())
        self.assertEqual(len(m.comparability_problems(a, run(cpu="Intel", moon="moon 2"))), 2)

    def test_find_run(self) -> None:
        runs = [run("a", commit="aaaa1111", tag="v1"), run("b", commit="bbbb2222")]
        self.assertEqual(m.find_run(runs, "v1").run_id, "a")
        self.assertEqual(m.find_run(runs, "bbbb").run_id, "b")
        with self.assertRaises(ValueError):
            m.find_run(runs, "zzzz")
        with self.assertRaises(ValueError):
            m.find_run([run("a", commit="cccc1111"), run("b", commit="cccc2222")], "cccc")

    def test_verdict(self) -> None:
        self.assertEqual([m.verdict_of(2.9, 2.8), m.verdict_of(3.2, 2.9), m.verdict_of(4.0, 3.5)], ["met", "unresolved", "not_met"])


class JsonTest(unittest.TestCase):
    # oracle: S, round trip identity
    # source: no expected value; a run written and read back is equal to the run
    # shares: run_to_json and run_from_json (the code under test)
    def test_round_trip_and_filename(self) -> None:
        ref = m.Ref("mpfr", 2.0, 1.9, 2.1, 5.0, "met", "RNDN")
        r = run(cases=(case(refs=(ref,)),))
        self.assertEqual(m.run_from_json(m.run_to_json(r)), r)
        self.assertEqual(m.run_filename("2026-11-21", "14340b91ec83", "audit"), "2026-11-21-14340b91-audit.json")
        with self.assertRaises(ValueError):
            m.run_from_json({"schema": "other"})


if __name__ == "__main__":
    unittest.main()
