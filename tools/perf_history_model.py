"""Performance history: the pure core (types, normalisation, aliases, ratios, comparison).

A run file (`testdata/perf_history/runs/<date>-<short sha>[-<tag>].json`) is one measurement
window at one commit. It holds, per state (`native`, `native-c`, `native-portable`), one case per
(package, operation, precision, argument class, variant): the median time of this library in
nanoseconds per operation with its 95 percent interval and the method that produced them, and,
where the run measured one, the reference libraries' results for the same case.

Nothing here reads a file, runs a process or draws: `perf_history.py` does the edges and
`perf_history_plot.py` the figures. Every function is deterministic (the bootstrap takes its seed).
"""

from __future__ import annotations

import datetime
import hashlib
import json
import math
import random
import statistics
from dataclasses import dataclass, field, replace
from typing import Any, Iterable, Optional

SCHEMA = "perf-history-v1"
METHOD_EXTERNAL = "net-ratio-v1"  # tools/external_baseline.py: paired null case, bootstrap
METHOD_SUITE = "suite-median-v1"  # package suites: pooled confirmatory observations, bootstrap
METHOD_SUITE_MIN = "suite-min-v1"  # the statistic of tools/benchmark_compare.py: the minimum observation
Z95 = 1.959964
Key = tuple[str, str, int, str, str]  # package, operation, precision, argument class, variant


@dataclass(frozen=True)
class Ref:
    """One reference library's result for a case: the net ratio floating / reference."""

    library: str  # mpfr, libmpdec, decnumber, mpfi
    ratio: float
    ratio_low: float
    ratio_high: float
    median_ns: Optional[float] = None
    status: str = ""  # met / not_met / unresolved, by the upper end against the target 3
    context: str = ""  # for example "IEEE, allcr=1" or "GDA extended"


@dataclass(frozen=True)
class Case:
    package: str
    op: str
    precision: int
    arg_class: str
    variant: str  # "" for the external baseline; the implementation name for a suite
    median_ns: float
    ci_low_ns: float
    ci_high_ns: float
    method: str
    references: tuple[Ref, ...] = ()

    @property
    def key(self) -> Key:
        return (self.package, self.op, self.precision, self.arg_class, self.variant)


@dataclass(frozen=True)
class Run:
    run_id: str
    origin: str  # "measured" or "historical import"
    date: str  # YYYY-MM-DD
    commit: str
    tag: str
    toolchain: dict[str, str]
    machine: dict[str, str]
    conditions: dict[str, str]  # power, load at start, preset, seed
    states: dict[str, tuple[Case, ...]]
    reference_contexts: dict[str, str] = field(default_factory=dict)
    note: str = ""


@dataclass(frozen=True)
class Row:
    key: Key
    base_ns: float
    head_ns: float
    ratio: float
    low: float
    high: float


@dataclass(frozen=True)
class Comparison:
    rows: tuple[Row, ...]
    only_base: tuple[Key, ...]
    only_head: tuple[Key, ...]
    warnings: tuple[str, ...]
    excluded_base: tuple[Key, ...] = ()  # cases of a variant outside the selection, per side
    excluded_head: tuple[Key, ...] = ()


# ---------------------------------------------------------------------------
# Names and aliases
# ---------------------------------------------------------------------------


def normalise_package(name: str) -> str:
    return name.replace("-", "_")


def op_of_case_id(case_id: str) -> tuple[str, str]:
    """`binary/elementary/exp` is package binary, operation exp (the last component)."""
    package, _, rest = case_id.partition("/")
    return normalise_package(package), rest.rsplit("/", 1)[-1]


def key_text(key: Key) -> str:
    return "/".join(str(part) for part in key)


@dataclass(frozen=True)
class Aliases:
    """Old name to new name. `packages` and `ops` map one component; `cases` maps a whole
    key text. A package rule may carry `applies_before` (an ISO date): the old name is
    renamed only in runs older than that date (the name `decimal` meant GDA before the
    split of 2026-11-19 and means the IEEE package since)."""

    packages: tuple[tuple[str, str, str], ...] = ()  # old, new, applies_before ("" = always)
    ops: tuple[tuple[str, str], ...] = ()
    cases: tuple[tuple[str, str], ...] = ()


def aliases_from_json(doc: dict[str, Any]) -> Aliases:
    packages = tuple(
        (str(r["from"]), str(r["to"]), str(r.get("applies_before", ""))) for r in doc.get("packages", [])
    )
    ops = tuple((str(r["from"]), str(r["to"])) for r in doc.get("ops", []))
    cases = tuple((str(r["from"]), str(r["to"])) for r in doc.get("cases", []))
    return Aliases(packages, ops, cases)


def apply_aliases(case: Case, aliases: Aliases, run_date: str) -> Case:
    package, op = case.package, case.op
    for old, new, before in aliases.packages:
        if package == old and (before == "" or run_date < before):
            package = new
    for old, new in aliases.ops:
        if op == old:
            op = new
    renamed = Case(package, op, case.precision, case.arg_class, case.variant, case.median_ns,
                   case.ci_low_ns, case.ci_high_ns, case.method, case.references)
    mapping = dict(aliases.cases)
    target = mapping.get(key_text(renamed.key))
    if target is None:
        return renamed
    p, o, n, a, v = target.split("/")
    return Case(p, o, int(n), a, v, renamed.median_ns, renamed.ci_low_ns, renamed.ci_high_ns,
                renamed.method, renamed.references)


# ---------------------------------------------------------------------------
# Statistics
# ---------------------------------------------------------------------------


def bootstrap_median_ci(values: list[float], resamples: int, seed: int) -> tuple[float, float, float]:
    """(median, low, high) of the 95 percent percentile bootstrap interval of the median."""
    if not values:
        raise ValueError("no observations")
    rng = random.Random(seed)
    n = len(values)
    medians = sorted(statistics.median(rng.choices(values, k=n)) for _ in range(resamples))
    low = medians[int(0.025 * (resamples - 1))]
    high = medians[int(math.ceil(0.975 * (resamples - 1)))]
    return statistics.median(values), low, high


def log_se(median: float, low: float, high: float) -> float:
    """Standard error of ln(median) read from a 95 percent interval (symmetric on the log scale).
    A time must be positive and the interval ordered; anything else is refused, because a zero
    error would silently shrink the combined interval to that of the other side."""
    if min(median, low, high) <= 0.0 or high < low or not (low <= median <= high):
        raise ValueError(f"invalid interval: median {median}, low {low}, high {high}")
    return (math.log(high) - math.log(low)) / (2.0 * Z95)


def combine_ratio(base: tuple[float, float, float], head: tuple[float, float, float]) -> tuple[float, float, float]:
    """Ratio head / base of two medians with the interval from adding their log standard errors
    in quadrature (the two measurements are independent). Returns (ratio, low, high)."""
    se = math.hypot(log_se(*base), log_se(*head))  # refuses invalid intervals (and so a zero median) first
    ratio = head[0] / base[0]
    return ratio, ratio * math.exp(-Z95 * se), ratio * math.exp(Z95 * se)


# ---------------------------------------------------------------------------
# Import of the two producers
# ---------------------------------------------------------------------------

EXTERNAL_REFERENCE = {"binary": "mpfr", "decimal_gda": "libmpdec", "decimal": "libmpdec", "interval": "mpfi"}
# The kind of a results.json case names the floating package and the reference: `decimal_gda_decnumber` is the
# package `decimal_gda` measured against decNumber (a second reference of the cases of `decimal_gda`).
EXTERNAL_KIND_PACKAGE = {"decimal_gda_decnumber": "decimal_gda"}
# What the context of each reference is, by library and kind: the key of `Run.reference_contexts` is `library:package`.
EXTERNAL_CONTEXTS = {"libmpdec:decimal": "IEEE context, allcr=1", "libmpdec:decimal_gda": "GDA context, allcr=1"}


def cases_from_external(doc: dict[str, Any], arg_class: str = "baseline-random") -> tuple[Case, ...]:
    """`tools/external_baseline.py` results.json (schema v2) to cases.

    A case of the same package, operation and size that the file measures against two references (`decimal_gda`
    against libmpdec and against decNumber) is one case with two references: the floating time is that of the
    first entry, the second only adds its reference.
    """
    cases: dict[Key, Case] = {}
    for c in doc["cases"]:
        net = c["floating"]["net"]
        kind = str(c["kind"])
        package = normalise_package(EXTERNAL_KIND_PACKAGE.get(kind, kind))
        ratio = c.get("ratio_net") or {}
        library = str(c.get("reference_tool", EXTERNAL_REFERENCE.get(package, "")))
        refs: tuple[Ref, ...] = ()
        if ratio:
            ref_net = c.get("reference", {}).get("net", {})
            refs = (Ref(library, float(ratio["ratio"]), float(ratio["ci_low"]), float(ratio["ci_high"]),
                        float(ref_net["net_ns"]) if "net_ns" in ref_net else None, str(c.get("status", "")),
                        EXTERNAL_CONTEXTS.get(f"{library}:{package}", "")),)
        case = Case(package, str(c["op"]), int(c["size"]), arg_class, "", float(net["net_ns"]),
                    float(net["ci_low_ns"]), float(net["ci_high_ns"]), METHOD_EXTERNAL, refs)
        known = cases.get(case.key)
        if known is None:
            cases[case.key] = case
            continue
        again = {r.library for r in known.references} & {r.library for r in refs}
        if again:
            raise ValueError(f"{key_text(case.key)} is measured twice against {', '.join(sorted(again))}")
        cases[case.key] = replace(known, references=known.references + refs)
    return tuple(cases.values())


def cases_from_suite_events(events: Iterable[dict[str, Any]], arg_class: str = "suite-exact",
                            resamples: int = 2000, seed: int = 20260715, statistic: str = "median") -> tuple[Case, ...]:
    """Maremark events of the package suites (`just bench <suite>`) to cases. The value is the
    median per-operation time of the pooled confirmatory observations of one implementation on
    one dataset; the scale of the dataset (`1digit`, `53bits`, `128`) gives the precision. With
    `statistic="min"` the value is the minimum observation with a zero-width interval, the statistic
    of `tools/benchmark_compare.py` (which also pools the implementations of a case)."""
    events = list(events)
    scale: dict[tuple[str, int], str] = {}
    for e in events:
        if e.get("type") == "validation" and "scale" in e:
            scale[(str(e["case"]), int(e["dataset_id"]))] = str(e["scale"])
        elif e.get("type") == "observation" and "scale" in e:
            scale.setdefault((str(e["case"]), int(e["dataset_id"])), str(e["scale"]))
    pooled: dict[tuple[str, int, str], list[float]] = {}
    for e in events:
        if e.get("type") != "observation" or not e.get("valid", True) or e.get("phase") != "confirmatory":
            continue
        pooled.setdefault((str(e["case"]), int(e["dataset_id"]), str(e["implementation"])), []).append(
            float(e["elapsed_us"]) * 1000.0)
    cases: list[Case] = []
    for (case_id, dataset, implementation), values in sorted(pooled.items()):
        digits = "".join(ch for ch in scale.get((case_id, dataset), "") if ch.isdigit())
        if not digits:
            continue
        package, op = op_of_case_id(case_id)
        if statistic == "min":
            cases.append(Case(package, op, int(digits), arg_class, implementation, min(values), min(values), min(values), METHOD_SUITE_MIN))
            continue
        median, low, high = bootstrap_median_ci(values, resamples, seed)
        cases.append(Case(package, op, int(digits), arg_class, implementation, median, low, high, METHOD_SUITE))
    return tuple(cases)


# ---------------------------------------------------------------------------
# Comparison
# ---------------------------------------------------------------------------


MACHINE_FIELDS = ("cpu", "cores", "os_family", "arch", "memory_bytes")
TOOLCHAIN_FIELDS = ("moon", "moonc", "cc")
CONDITION_FIELDS = ("power", "preset", "target")
LOAD_LIMIT = 4.0  # the 1 minute load average at the start of a window, above which a run is not comparable


def load_of(run: Run) -> Optional[float]:
    try:
        return float(run.conditions.get("load_start", ""))
    except ValueError:
        return None


def comparability_problems(base: Run, head: Run) -> tuple[str, ...]:
    """Reasons why two runs must not be compared without `--allow-cross-machine`: every field of the
    machine fingerprint, the toolchain and the conditions (power, preset, target) must be equal, and
    the load at the start of each run must be recorded and not above `LOAD_LIMIT`."""
    problems: list[str] = []
    for kind, names, a, b in (("machine", MACHINE_FIELDS, base.machine, head.machine),
                              ("toolchain", TOOLCHAIN_FIELDS, base.toolchain, head.toolchain),
                              ("conditions", CONDITION_FIELDS, base.conditions, head.conditions)):
        for name in names:
            if not a.get(name) or not b.get(name):
                problems.append(f"{kind} {name} not recorded: {a.get(name)!r} against {b.get(name)!r}")
            elif a.get(name) != b.get(name):
                problems.append(f"{kind} {name}: {a.get(name)!r} against {b.get(name)!r}")
    a_libs = base.toolchain.get("reference_shared_libraries")
    b_libs = head.toolchain.get("reference_shared_libraries")
    if a_libs and b_libs and a_libs != b_libs:
        problems.append("reference shared libraries differ")
    for side, r in (("base", base), ("head", head)):
        load = load_of(r)
        if load is None:
            problems.append(f"{side} load at start not recorded")
        elif load > LOAD_LIMIT:
            problems.append(f"{side} load at start {load} above {LOAD_LIMIT}")
    return tuple(problems)


DEFAULT_VARIANTS = ("", "core/")  # "" is the external baseline (exact); "core/" the public type of a suite


def variant_selected(variant: str, prefixes: tuple[str, ...]) -> bool:
    return any(variant == p if p == "" else variant.startswith(p) for p in prefixes)


def find_run(runs: Iterable[Run], spec: str) -> Run:
    """A run by id, by tag or by commit prefix; ambiguity and absence are errors."""
    found = [r for r in runs if r.run_id == spec or (r.tag != "" and r.tag == spec) or (len(spec) >= 4 and r.commit.startswith(spec))]
    if len(found) != 1:
        raise ValueError(f"{spec!r} matches {len(found)} recorded runs" + (": " + ", ".join(r.run_id for r in found) if found else ""))
    return found[0]


def compare_cases(base: Iterable[Case], head: Iterable[Case], variants: tuple[str, ...] = DEFAULT_VARIANTS) -> Comparison:
    """Per case ratio head / base with the combined interval. Cases on one side only are returned
    in `only_base` and `only_head`; cases of a variant outside `variants` are returned in
    `excluded_base` and `excluded_head`; a case with an invalid interval keeps its ratio and gets a
    NaN interval and a warning. Two cases that share a key (an alias merged them) are an error.
    Methods must agree per case."""
    ba, ha = list(base), list(head)
    b = index_cases([c for c in ba if variant_selected(c.variant, variants)], "base")
    h = index_cases([c for c in ha if variant_selected(c.variant, variants)], "head")
    excluded_base = tuple(sorted(c.key for c in ba if not variant_selected(c.variant, variants)))
    excluded_head = tuple(sorted(c.key for c in ha if not variant_selected(c.variant, variants)))
    rows: list[Row] = []
    warnings: list[str] = []
    for key in sorted(set(b) & set(h)):
        cb, ch = b[key], h[key]
        if cb.method != ch.method:
            warnings.append(f"{key_text(key)}: methods differ ({cb.method} against {ch.method})")
        try:
            ratio, low, high = combine_ratio((cb.median_ns, cb.ci_low_ns, cb.ci_high_ns),
                                             (ch.median_ns, ch.ci_low_ns, ch.ci_high_ns))
        except ValueError as error:
            warnings.append(f"{key_text(key)}: {error}; the ratio has no interval")
            ratio, low, high = (ch.median_ns / cb.median_ns if cb.median_ns > 0 else math.nan), math.nan, math.nan
        rows.append(Row(key, cb.median_ns, ch.median_ns, ratio, low, high))
    return Comparison(tuple(rows), tuple(sorted(set(b) - set(h))), tuple(sorted(set(h) - set(b))), tuple(warnings),
                      excluded_base, excluded_head)


def index_cases(cases: Iterable[Case], side: str) -> dict[Key, Case]:
    """Cases by key; two cases with one key (after an alias merged them) are refused, not merged."""
    out: dict[Key, Case] = {}
    for c in cases:
        if c.key in out:
            raise ValueError(f"{side}: two cases share the key {key_text(c.key)} (an alias or a duplicate record)")
        out[c.key] = c
    return out


def verdict_of(high: float, ratio: float, target: float = 3.0) -> str:
    if high <= target:
        return "met"
    return "not_met" if ratio > target else "unresolved"


# ---------------------------------------------------------------------------
# JSON
# ---------------------------------------------------------------------------


def case_to_json(c: Case) -> dict[str, Any]:
    out: dict[str, Any] = {
        "package": c.package, "op": c.op, "precision": c.precision, "arg_class": c.arg_class,
        "variant": c.variant, "median_ns": c.median_ns, "ci_low_ns": c.ci_low_ns,
        "ci_high_ns": c.ci_high_ns, "method": c.method,
    }
    if c.references:
        out["references"] = [
            {"library": r.library, "ratio": r.ratio, "ratio_low": r.ratio_low, "ratio_high": r.ratio_high,
             "median_ns": r.median_ns, "status": r.status, "context": r.context}
            for r in c.references
        ]
    return out


class RunFormatError(ValueError):
    """A run file that does not follow the schema; the message names the offending field."""


def _fail(where: str, what: str) -> RunFormatError:
    return RunFormatError(f"{where}: {what}")


RUN_KEYS = frozenset({"schema", "id", "origin", "date", "commit", "tag", "toolchain", "machine", "conditions",
                      "reference_contexts", "note", "states"})
CASE_KEYS = frozenset({"package", "op", "precision", "arg_class", "variant", "median_ns", "ci_low_ns", "ci_high_ns",
                       "method", "references"})
REF_KEYS = frozenset({"library", "ratio", "ratio_low", "ratio_high", "median_ns", "status", "context"})


def _closed(d: dict[str, Any], allowed: frozenset[str], where: str) -> None:
    """Schema v1 is closed: a field it does not define is refused, not ignored."""
    unknown = sorted(set(d) - allowed)
    if unknown:
        raise _fail(where, f"unknown field(s) {', '.join(unknown)} (schema {SCHEMA} is closed)")


def _text(d: dict[str, Any], key: str, where: str, empty_ok: bool = False) -> str:
    value = d.get(key)
    if not isinstance(value, str) or (not value and not empty_ok):
        raise _fail(where, f"{key} must be {'a string' if empty_ok else 'a non-empty string'}, got {value!r}")
    return value


def _number(d: dict[str, Any], key: str, where: str) -> float:
    value = d.get(key)
    if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value) or value <= 0:
        raise _fail(where, f"{key} must be a finite positive number, got {value!r}")
    return float(value)


def _interval(d: dict[str, Any], where: str, centre: str, low: str, high: str) -> tuple[float, float, float]:
    c, lo, hi = _number(d, centre, where), _number(d, low, where), _number(d, high, where)
    if not (lo <= c <= hi):
        raise _fail(where, f"need {low} <= {centre} <= {high}, got {lo}, {c}, {hi}")
    return c, lo, hi


def _object(d: dict[str, Any], key: str, where: str) -> dict[str, Any]:
    value = d.get(key)
    if not isinstance(value, dict):
        raise _fail(where, f"{key} must be an object, got {type(value).__name__}")
    return value


def _strings(d: dict[str, Any], key: str, where: str, required: tuple[str, ...]) -> dict[str, str]:
    obj = _object(d, key, where)
    for k, v in obj.items():
        if not isinstance(v, str):
            raise _fail(f"{where}.{key}", f"{k} must be a string, got {v!r}")
    for k in required:
        if not obj.get(k):
            raise _fail(f"{where}.{key}", f"{k} is required and must not be empty")
    return dict(obj)


def case_from_json(d: dict[str, Any], where: str = "case") -> Case:
    _closed(d, CASE_KEYS, where)
    package, op = _text(d, "package", where), _text(d, "op", where)
    precision = d.get("precision")
    if isinstance(precision, bool) or not isinstance(precision, int) or precision <= 0:
        raise _fail(where, f"precision must be a positive integer, got {precision!r}")
    median, low, high = _interval(d, where, "median_ns", "ci_low_ns", "ci_high_ns")
    refs: list[Ref] = []
    for i, r in enumerate(d.get("references", [])):
        w = f"{where}.references[{i}]"
        if not isinstance(r, dict):
            raise _fail(w, "must be an object")
        _closed(r, REF_KEYS, w)
        ratio, rlow, rhigh = _interval(r, w, "ratio", "ratio_low", "ratio_high")
        ref_ns = r.get("median_ns")
        if ref_ns is not None and (isinstance(ref_ns, bool) or not isinstance(ref_ns, (int, float)) or not math.isfinite(ref_ns) or ref_ns <= 0):
            raise _fail(w, f"median_ns must be null or a finite positive number, got {ref_ns!r}")
        refs.append(Ref(_text(r, "library", w), ratio, rlow, rhigh, None if ref_ns is None else float(ref_ns),
                        _text(r, "status", w, True), _text(r, "context", w, True)))
    return Case(package, op, precision, _text(d, "arg_class", where), _text(d, "variant", where, True), median, low, high,
                _text(d, "method", where), tuple(refs))


def run_to_json(run: Run) -> dict[str, Any]:
    return {
        "schema": SCHEMA, "id": run.run_id, "origin": run.origin, "date": run.date, "commit": run.commit,
        "tag": run.tag, "toolchain": run.toolchain, "machine": run.machine, "conditions": run.conditions,
        "reference_contexts": run.reference_contexts, "note": run.note,
        "states": {s: [case_to_json(c) for c in cs] for s, cs in sorted(run.states.items())},
    }


def run_from_json(d: dict[str, Any]) -> Run:
    """The run of a parsed file; anything that does not follow the schema is a RunFormatError."""
    if not isinstance(d, dict) or d.get("schema") != SCHEMA:
        raise RunFormatError(f"unsupported run schema {d.get('schema') if isinstance(d, dict) else d!r}")
    where = "run"
    _closed(d, RUN_KEYS, where)
    run_id, origin, date = _text(d, "id", where), _text(d, "origin", where), _text(d, "date", where)
    if origin not in ("measured", "historical import"):
        raise _fail(where, f"origin must be 'measured' or 'historical import', got {origin!r}")
    try:
        parsed = datetime.date.fromisoformat(date)
    except ValueError as error:
        raise _fail(where, f"date must be an ISO date YYYY-MM-DD, got {date!r}") from error
    if parsed.isoformat() != date:
        raise _fail(where, f"date must be an ISO date YYYY-MM-DD, got {date!r}")
    commit = _text(d, "commit", where)
    toolchain = _strings(d, "toolchain", where, TOOLCHAIN_FIELDS)
    machine = _strings(d, "machine", where, MACHINE_FIELDS[:4])
    conditions = _strings(d, "conditions", where, ())
    contexts = _strings(d, "reference_contexts", where, ()) if "reference_contexts" in d else {}
    raw_states = _object(d, "states", where)
    if not raw_states:
        raise _fail(where, "states must not be empty")
    states: dict[str, tuple[Case, ...]] = {}
    for state, raw in raw_states.items():
        if not isinstance(raw, list) or not raw:
            raise _fail(f"states.{state}", "must be a non-empty list of cases")
        cases = tuple(case_from_json(c, f"states.{state}[{i}]") for i, c in enumerate(raw))
        seen: dict[Key, int] = {}
        for i, c in enumerate(cases):
            if c.key in seen:
                raise _fail(f"states.{state}[{i}]", f"duplicate case key {key_text(c.key)} (first at index {seen[c.key]})")
            seen[c.key] = i
        states[state] = cases
    return Run(run_id, origin, date, commit, _text(d, "tag", where, True) if "tag" in d else "", toolchain, machine, conditions,
               states, contexts, _text(d, "note", where, True) if "note" in d else "")


def dumps(run: Run) -> str:
    return json.dumps(run_to_json(run), indent=1, sort_keys=True) + "\n"


def run_filename(date: str, commit: str, tag: str = "") -> str:
    return f"{date}-{commit[:8]}" + (f"-{tag}" if tag else "") + ".json"


def machine_from_external_meta(meta: dict[str, Any]) -> dict[str, str]:
    """The fingerprint fields of a results.json `meta` (cpu, logical cores, OS family, architecture)."""
    os_name = str(meta.get("os", ""))
    return {
        "cpu": str(meta.get("cpu", "")), "cores": str(meta.get("logical_cpus", "")),
        "os": os_name, "os_family": os_name.split(" ")[0], "arch": str(meta.get("arch", "arm64" if "Apple" in str(meta.get("cpu", "")) else "")),
        "memory_bytes": str(meta.get("memory_bytes", "")),
    }


def toolchain_from_external_meta(meta: dict[str, Any]) -> dict[str, str]:
    libs = meta.get("libraries", {})
    out = {"moon": str(meta.get("moon", "")), "moonc": str(meta.get("moonc", "")), "cc": str(meta.get("cc", ""))}
    if shared := meta.get("reference_shared_libraries"):
        out["reference_shared_libraries"] = hashlib.sha256(json.dumps(shared, sort_keys=True).encode()).hexdigest()
    for name, field_name in (("mpfr", "mpfr_version"), ("libmpdec", "mpdecimal_version"), ("gmp", "gmp_version"),
                             ("mpfi", "mpfi_version"), ("decnumber", "decnumber_version")):
        if field_name in libs:
            out[name] = str(libs[field_name])
    return out


def contexts_from_external_meta(meta: dict[str, Any]) -> dict[str, str]:
    """The reference contexts of a window, as `Run.reference_contexts` keys them (`library[:package]`), from the
    meta of `external_baseline.py`: the context rules of libmpdec and, when decNumber was built, its build option
    (DECDPUN changes its speed)."""
    libs = meta.get("libraries", {})
    out = {key: text for key, text in EXTERNAL_CONTEXTS.items()}
    if libs.get("decnumber_built"):
        out["decnumber"] = f"extended, DECDPUN {libs.get('decnumber_dpun', '?')}, {libs.get('cflags', '')}".rstrip(", ")
    return out
