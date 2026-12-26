from __future__ import annotations

import unittest
from typing import Any, Callable, cast

import perf_history_model as m


def case(op: str = "add", precision: int = 53, median: float = 100.0, spread: float = 0.1, variant: str = "",
         package: str = "binary", method: str = m.METHOD_EXTERNAL, refs: tuple[m.Ref, ...] = ()) -> m.Case:
    return m.Case(package, op, precision, "baseline-random", variant, median, median * (1 - spread), median * (1 + spread),
                  method, refs)


def run(run_id: str = "r", date: str = "2026-11-21", commit: str = "abcdef12", tag: str = "", cpu: str = "Apple M4",
        moon: str = "moon 1", cases: tuple[m.Case, ...] = ()) -> m.Run:
    return m.Run(run_id, "measured", date, commit, tag, {"moon": moon, "moonc": "c1", "cc": "clang"},
                 {"cpu": cpu, "cores": "10", "os_family": "Darwin", "arch": "arm64", "memory_bytes": "17179869184"},
                 {"power": "AC", "preset": "standard", "target": "native", "load_start": "1.0"},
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


class IntervalArithmeticTest(unittest.TestCase):
    # oracle: A
    # source: hand derivation with Z = 1.959964: for the interval (100, 90, 111) of a median 100,
    #   log_se = ln(111 / 90) / (2 Z) = 0.209721 / 3.919928 = 0.053501; two equal errors add in quadrature to
    #   0.075663, so the ratio 1 gets the interval exp(-+ Z * 0.075663) = [0.8622, 1.1599]; for a head
    #   (200, 150, 260) log_se = ln(260 / 150) / (2 Z) = 0.140321 and the combined error is
    #   hypot(0.053501, 0.140321) = 0.150170, so the ratio 2 gets 2 * exp(-+ Z * 0.150170) = [1.4901, 2.6845]
    # shares: nothing of the statistic code (the numbers are derived above)
    def test_log_se_and_two_equal_errors(self) -> None:
        self.assertAlmostEqual(m.log_se(100.0, 90.0, 111.0), 0.053501, places=6)
        ratio, low, high = m.combine_ratio((100.0, 90.0, 111.0), (100.0, 90.0, 111.0))
        self.assertEqual((round(ratio, 4), round(low, 4), round(high, 4)), (1.0, 0.8622, 1.1599))

    def test_unequal_errors_use_both_sides(self) -> None:
        ratio, low, high = m.combine_ratio((100.0, 90.0, 111.0), (200.0, 150.0, 260.0))
        self.assertEqual((round(ratio, 4), round(low, 4), round(high, 4)), (2.0, 1.4901, 2.6845))
        only_head = m.combine_ratio((100.0, 100.0, 100.0), (200.0, 150.0, 260.0))
        self.assertEqual(round(only_head[1], 4), round(2.0 * __import__("math").exp(-1.959964 * 0.140321), 4))

    def test_invalid_intervals_are_refused(self) -> None:
        for bad in ((100.0, 0.0, 200.0), (100.0, 120.0, 110.0), (0.0, 0.0, 0.0), (100.0, 110.0, 120.0), (100.0, 90.0, 95.0)):
            with self.assertRaises(ValueError):
                m.log_se(*bad)
        c = m.compare_cases([case(median=100.0, spread=1.0)], [case(median=200.0)])  # low = 0
        self.assertEqual(len(c.rows), 1)
        self.assertEqual(round(c.rows[0].ratio, 6), 2.0)
        self.assertNotEqual(c.rows[0].low, c.rows[0].low)  # NaN, not the head's error alone
        self.assertEqual(len(c.warnings), 1)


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

    # oracle: A
    # source: hand-built producer documents: the kind decimal_gda_decnumber is the package decimal_gda measured against
    #   decNumber, so the file has two entries for decimal_gda/add/16 and the case must carry both references
    # shares: cases_from_external (the code under test)
    def test_a_case_measured_against_two_libraries_has_two_references(self) -> None:
        def entry(kind: str, tool: str, floating_ns: float, ratio: float) -> dict[str, object]:
            return {"kind": kind, "op": "add", "size": 16, "status": "met", "reference_tool": tool,
                    "floating": {"net": {"net_ns": floating_ns, "ci_low_ns": floating_ns, "ci_high_ns": floating_ns}},
                    "reference": {"net": {"net_ns": 10.0}}, "ratio_net": {"ratio": ratio, "ci_low": ratio, "ci_high": ratio}}
        doc = {"cases": [entry("decimal_gda", "libmpdec", 30.0, 3.0), entry("decimal_gda_decnumber", "decnumber", 31.0, 3.1)]}
        (c,) = m.cases_from_external(doc)
        self.assertEqual((c.package, c.median_ns), ("decimal_gda", 30.0))  # the floating time of the first entry
        self.assertEqual([(r.library, r.ratio, r.context) for r in c.references],
                         [("libmpdec", 3.0, "GDA context, allcr=1"), ("decnumber", 3.1, "")])
        twice = {"cases": [entry("decimal_gda", "libmpdec", 30.0, 3.0), entry("decimal_gda", "libmpdec", 30.0, 3.0)]}
        with self.assertRaises(ValueError):
            m.cases_from_external(twice)
        (iv,) = m.cases_from_external({"cases": [{**entry("interval", "mpfi", 20.0, 2.0), "op": "sin"}]})
        self.assertEqual((iv.package, iv.op, iv.references[0].library), ("interval", "sin", "mpfi"))
        (dec,) = m.cases_from_external({"cases": [entry("decimal", "libmpdec", 20.0, 2.0)]})
        self.assertEqual(dec.references[0].context, "IEEE context, allcr=1")

    # oracle: A
    # source: hand-built meta of the producer: the library versions it records and the contexts the run file keeps
    # shares: toolchain_from_external_meta and contexts_from_external_meta (the code under test)
    def test_the_versions_and_contexts_of_all_four_references_are_recorded(self) -> None:
        meta = {"libraries": {"mpfr_version": "4.2.2", "mpdecimal_version": "4.0.1", "gmp_version": "6.3.0", "mpfi_version": "1.5.5",
                              "decnumber_version": "3.68", "decnumber_built": 1, "decnumber_dpun": 3, "cflags": "-O2"}}
        tool = m.toolchain_from_external_meta(meta)
        self.assertEqual({k: tool[k] for k in ("mpfr", "libmpdec", "mpfi", "decnumber")},
                         {"mpfr": "4.2.2", "libmpdec": "4.0.1", "mpfi": "1.5.5", "decnumber": "3.68"})
        self.assertEqual(m.contexts_from_external_meta(meta),
                         {"libmpdec:decimal": "IEEE context, allcr=1", "libmpdec:decimal_gda": "GDA context, allcr=1",
                          "decnumber": "extended, DECDPUN 3, -O2"})
        built_without = {"libraries": {"decnumber_built": 0}}
        self.assertNotIn("decnumber", m.contexts_from_external_meta(built_without))
        self.assertEqual(sorted(m.toolchain_from_external_meta(built_without)), ["cc", "moon", "moonc"])

    # oracle: A
    # source: hand derivation: 3 confirmatory valid observations of 1 us and 4 of 99 us that a filter must exclude;
    #   with the filter the median is 1000 ns, without it 99000 ns (the 99 us observations are the majority)
    # shares: nothing of the statistic code
    def test_each_filter_decides_the_median(self) -> None:
        def obs(value: float, phase: str, valid: bool) -> dict[str, object]:
            return {"type": "observation", "case": "binary/add", "dataset_id": 0, "implementation": "core/binary",
                    "elapsed_us": value, "phase": phase, "valid": valid, "scale": "53bits"}
        good = [obs(1.0, "confirmatory", True)] * 3
        for extra in ([obs(99.0, "exploratory", True)] * 4, [obs(99.0, "confirmatory", False)] * 4):
            (c,) = m.cases_from_suite_events(good + extra, resamples=20)
            self.assertEqual(c.median_ns, 1000.0)
            self.assertEqual((c.ci_low_ns, c.ci_high_ns), (1000.0, 1000.0))

    def test_suite_events_use_confirmatory_valid_observations_only(self) -> None:
        def obs(value: float, phase: str = "confirmatory", valid: bool = True) -> dict[str, object]:
            return {"type": "observation", "case": "binary/elementary/exp", "dataset_id": 0, "implementation": "core/binary",
                    "elapsed_us": value, "phase": phase, "valid": valid}
        events: list[dict[str, object]] = [
            {"type": "validation", "case": "binary/elementary/exp", "dataset_id": 0, "scale": "128bits"},
            obs(1.0), obs(1.0), obs(1.0), obs(99.0, "exploratory"), obs(99.0, valid=False)]
        (c,) = m.cases_from_suite_events(events, resamples=50)  # noqa: E501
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
        self.assertEqual(m.apply_aliases(case(package="decimal"), aliases, "2026-11-19").package, "decimal")  # the split day itself
        self.assertEqual(m.apply_aliases(case(package="decimal"), aliases, "2026-11-18").package, "decimal_gda")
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

    # oracle: A
    # source: definition of comparable: every field of the fingerprint, the toolchain and the conditions is equal
    #   and the load at the start is recorded and at most 4; one changed field gives exactly one named problem
    # shares: comparability_problems (the code under test)
    def test_every_field_is_compared(self) -> None:
        a = run()
        self.assertEqual(m.comparability_problems(a, run()), ())
        for kind, names in (("machine", m.MACHINE_FIELDS), ("toolchain", m.TOOLCHAIN_FIELDS), ("conditions", m.CONDITION_FIELDS)):
            for name in names:
                b = run()
                getattr(b, kind if kind != "conditions" else "conditions")[name] = "other"
                problems = m.comparability_problems(a, b)
                self.assertEqual(len(problems), 1, (kind, name))
                self.assertIn(f"{kind} {name}", problems[0])

    def test_library_fingerprints_when_both_runs_have_them(self) -> None:
        def fingerprint(libs):
            meta = {"reference_shared_libraries": libs}
            return m.toolchain_from_external_meta(meta)["reference_shared_libraries"]

        a, b = run(), run()
        a.toolchain["reference_shared_libraries"] = fingerprint({"libc": "1", "libm": "2"})
        self.assertEqual(m.comparability_problems(a, b), ())  # old records have no digests
        b.toolchain["reference_shared_libraries"] = fingerprint({"libm": "2", "libc": "1"})
        self.assertEqual(m.comparability_problems(a, b), ())
        b.toolchain["reference_shared_libraries"] = fingerprint({"libm": "2", "libc": "3"})
        self.assertEqual(m.comparability_problems(a, b), ("reference shared libraries differ",))

    def test_load_must_be_recorded_and_low(self) -> None:
        a, busy, unknown = run(), run(), run()
        busy.conditions["load_start"] = "4.5"
        unknown.conditions.pop("load_start")
        self.assertEqual(m.comparability_problems(a, a)[:], ())
        self.assertEqual(m.comparability_problems(a, busy), ("head load at start 4.5 above 4.0",))
        self.assertEqual(m.comparability_problems(unknown, a), ("base load at start not recorded",))
        edge = run()
        edge.conditions["load_start"] = "4.0"
        self.assertEqual(m.comparability_problems(a, edge), ())

    # oracle: A
    # source: hand-built: base (decimal 100 and decimal_gda 200) with the alias decimal -> decimal_gda is a collision,
    #   which must be refused; a variant outside the selection is counted, not hidden
    # shares: compare_cases and index_cases (the code under test)
    def test_alias_collision_is_refused(self) -> None:
        aliases = m.aliases_from_json({"packages": [{"from": "decimal", "to": "decimal_gda"}]})
        cases = [m.apply_aliases(c, aliases, "2026-01-01") for c in (case(package="decimal", median=100.0), case(package="decimal_gda", median=200.0))]
        with self.assertRaises(ValueError) as error:
            m.compare_cases(cases, [case(package="decimal_gda")])
        self.assertIn("share the key", str(error.exception))

    def test_excluded_variants_are_listed(self) -> None:
        base = [case(variant="core/binary"), case(variant="kernel/coefficient"), case(op="mul", variant="full/checked")]
        head = [case(variant="core/binary"), case(variant="kernel/coefficient")]
        c = m.compare_cases(base, head)
        self.assertEqual([k[4] for k in c.excluded_base], ["kernel/coefficient", "full/checked"])
        self.assertEqual([k[4] for k in c.excluded_head], ["kernel/coefficient"])
        self.assertEqual(m.compare_cases(base, head, ("",)).excluded_base, tuple(sorted(k.key for k in base)))

    def test_find_run(self) -> None:
        runs = [run("run-a", commit="aaaa1111", tag="v1"), run("run-b", commit="bbbb2222")]
        self.assertEqual(m.find_run(runs, "v1").run_id, "run-a")
        self.assertEqual(m.find_run(runs, "bbbb").run_id, "run-b")
        with self.assertRaises(ValueError):
            m.find_run(runs, "zzzz")
        with self.assertRaises(ValueError):
            m.find_run(runs, "a")  # a one-letter prefix of a commit is not an identifier
        with self.assertRaises(ValueError):
            m.find_run(runs, "")  # an empty spec does not match the empty tag of a run
        with self.assertRaises(ValueError):
            m.find_run(runs, "aaa")
        with self.assertRaises(ValueError):
            m.find_run([run("run-c", commit="cccc1111"), run("run-d", commit="cccc2222")], "cccc")

    def test_verdict(self) -> None:
        self.assertEqual([m.verdict_of(2.9, 2.8), m.verdict_of(3.2, 2.9), m.verdict_of(4.0, 3.5)], ["met", "unresolved", "not_met"])
        self.assertEqual([m.verdict_of(3.0, 3.0), m.verdict_of(3.01, 3.0)], ["met", "unresolved"])  # the upper end at the target is met
        self.assertEqual(m.verdict_of(3.5, 3.5), "not_met")


def good_doc() -> dict[str, Any]:
    ref = m.Ref("mpfr", 2.0, 1.9, 2.1, 5.0, "met", "RNDN")
    return m.run_to_json(run(cases=(case(refs=(ref,)), case("mul"))))


def broken(edit: Callable[[dict[str, Any]], None]) -> dict[str, Any]:
    doc = good_doc()
    edit(doc)
    return doc


class StrictLoaderTest(unittest.TestCase):
    # oracle: A
    # source: the schema rules stated in the docstring of run_from_json (types, finite positive medians, low <= median <= high,
    #   ISO date, non-empty fingerprint fields, unique keys, non-empty states); each document below breaks exactly one rule
    # shares: run_from_json and run_to_json (the code under test)
    def test_good_document_loads(self) -> None:
        self.assertEqual(len(m.run_from_json(good_doc()).states["native"]), 2)

    def test_each_broken_rule_is_refused_with_its_field(self) -> None:
        def case0(doc: dict[str, Any]) -> dict[str, Any]:
            return cast(dict[str, Any], doc["states"]["native"][0])
        edits: list[tuple[str, Callable[[dict[str, Any]], None]]] = [
            ("median_ns", lambda d: case0(d).update(median_ns=float("nan"))),
            ("median_ns", lambda d: case0(d).update(median_ns=0.0)),
            ("median_ns", lambda d: case0(d).update(median_ns="12.5")),
            ("median_ns", lambda d: case0(d).update(median_ns=True)),
            ("median_ns", lambda d: case0(d).update(median_ns=float("inf"), ci_high_ns=float("inf"))),
            ("ci_low_ns <= median_ns", lambda d: case0(d).update(ci_low_ns=case0(d)["ci_high_ns"] * 2)),
            ("ci_low_ns <= median_ns", lambda d: case0(d).update(ci_high_ns=1.0)),
            ("precision", lambda d: case0(d).update(precision="53")),
            ("precision", lambda d: case0(d).update(precision=0)),
            ("package", lambda d: case0(d).update(package="")),
            ("date", lambda d: d.update(date="yesterday")),
            ("date", lambda d: d.update(date="2026-1-5")),
            ("origin", lambda d: d.update(origin="guess")),
            ("states", lambda d: d.update(states={})),
            ("states.native", lambda d: d["states"].update(native=[])),
            ("machine", lambda d: d["machine"].update(cpu="")),
            ("machine", lambda d: d.update(machine={})),
            ("toolchain", lambda d: d["toolchain"].update(moonc="")),
            ("toolchain", lambda d: d.update(toolchain=[])),
            ("duplicate case key", lambda d: d["states"]["native"].append(dict(case0(d)))),
            ("references[0]", lambda d: case0(d)["references"][0].update(ratio_low=5.0)),
            ("references[0]", lambda d: case0(d)["references"][0].update(median_ns=-1.0)),
            ("schema", lambda d: d.update(schema="other")),
            ("id", lambda d: d.pop("id")),
        ]
        for needle, edit in edits:
            with self.assertRaises(m.RunFormatError, msg=needle) as error:
                m.run_from_json(broken(edit))
            self.assertIn(needle, str(error.exception))

    # oracle: A
    # source: the schema is closed: a field that schema v1 does not define is refused at the run, the case and the
    #   reference level; booleans are not numbers; a date must survive the ISO round trip (no 20261119, no time part)
    # shares: run_from_json (the code under test)
    def test_schema_is_closed_and_strict_about_booleans_and_dates(self) -> None:
        def case0(doc: dict[str, Any]) -> dict[str, Any]:
            return cast(dict[str, Any], doc["states"]["native"][0])
        edits: list[tuple[str, Callable[[dict[str, Any]], None]]] = [
            ("unknown field(s) extra", lambda d: d.update(extra=1)),
            ("unknown field(s) extra", lambda d: case0(d).update(extra=1)),
            ("unknown field(s) extra", lambda d: case0(d)["references"][0].update(extra=1)),
            ("ratio", lambda d: case0(d)["references"][0].update(ratio=True)),
            ("date", lambda d: d.update(date="20261119")),
            ("date", lambda d: d.update(date="2026-11-19T00:00")),
            ("date", lambda d: d.update(date="2026-11-31")),
        ]
        for needle, edit in edits:
            with self.assertRaises(m.RunFormatError, msg=needle) as error:
                m.run_from_json(broken(edit))
            self.assertIn(needle, str(error.exception))

    # oracle: A
    # source: the fingerprint fields are named here by literal, not through the constants the code uses, so a field
    #   dropped from the constant is seen; each literal field gives exactly one problem when it differs
    # shares: comparability_problems (the code under test)
    def test_the_fingerprint_fields_are_pinned(self) -> None:
        self.assertEqual(m.MACHINE_FIELDS, ("cpu", "cores", "os_family", "arch", "memory_bytes"))
        self.assertEqual(m.TOOLCHAIN_FIELDS, ("moon", "moonc", "cc"))
        self.assertEqual(m.CONDITION_FIELDS, ("power", "preset", "target"))
        for kind, name in (("machine", "memory_bytes"), ("toolchain", "cc"), ("toolchain", "moonc"), ("conditions", "power")):
            b = run()
            getattr(b, kind)[name] = "other"
            self.assertEqual(len(m.comparability_problems(run(), b)), 1)

    # oracle: A
    # source: definition: a fingerprint that is not recorded on a side cannot be equal to anything, so two empty
    #   fingerprints are not "the same machine"
    # shares: comparability_problems (the code under test)
    def test_missing_fingerprints_are_not_equal(self) -> None:
        bare = m.Run("r", "measured", "2026-11-21", "abcdef12", "", {}, {}, {}, {"native": ()})
        problems = m.comparability_problems(bare, bare)
        self.assertGreaterEqual(len(problems), len(m.MACHINE_FIELDS) + len(m.TOOLCHAIN_FIELDS) + len(m.CONDITION_FIELDS))
        self.assertTrue(all("not recorded" in p for p in problems[:3]))

    # oracle: A
    # source: hand derivation: resampling 2 values {1, 3} with replacement gives a median (the mean of the two draws)
    #   1 with probability 1/4, 2 with 1/2 and 3 with 1/4, so the 2.5 percent point is 1 and the 97.5 percent point 3
    # shares: bootstrap_median_ci (the code under test)
    def test_bootstrap_percentiles_by_hand(self) -> None:
        self.assertEqual(m.bootstrap_median_ci([1.0, 3.0], 4000, 5), (2.0, 1.0, 3.0))
        self.assertEqual(m.bootstrap_median_ci([7.0, 7.0, 7.0], 100, 1), (7.0, 7.0, 7.0))


class JsonTest(unittest.TestCase):
    # oracle: S, round trip identity
    # source: no expected value; a run written and read back is equal to the run
    # shares: run_to_json and run_from_json (the code under test)
    def test_round_trip_and_filename(self) -> None:
        ref = m.Ref("mpfr", 2.0, 1.9, 2.1, 5.0, "met", "RNDN")
        r = run(cases=(case(refs=(ref,)),))
        self.assertEqual(m.run_from_json(m.run_to_json(r)), r)
        self.assertEqual(m.run_filename("2026-11-21", "14340b91ec83", "audit"), "2026-11-21-14340b91-audit.json")
        with self.assertRaises(m.RunFormatError):
            m.run_from_json({"schema": "other"})


if __name__ == "__main__":
    unittest.main()
