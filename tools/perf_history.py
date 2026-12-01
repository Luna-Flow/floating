#!/usr/bin/env python3
"""Performance history: record, measure, compare and draw the speed of any two versions.

    perf_history.py record  --run DIR [--external STATE=PATH ...] [--tag T] [--origin ORIGIN]
    perf_history.py measure --base TAG|COMMIT --head COMMIT [--rounds 7] [--out DIR]   (inside `slot.sh run bench`)
    perf_history.py compare --base RUN --head RUN [--state native] [--allow-cross-machine]
    perf_history.py heatmap --base RUN --head RUN --out past.png [--state native] [--allow-cross-machine]
    perf_history.py heatmap --reference --reference-set external|internal --run RUN --out ref.png
    perf_history.py trend   --case binary/ln/512 [--state native]

A run is `testdata/perf_history/runs/<date>-<short sha>[-<tag>].json` (see perf_history_model.py).
`record` reads a window directory: `<DIR>/<state>/results.json` (tools/external_baseline.py, one per
state) and `<DIR>/suites/**/*.jsonl` (the package suites of `just bench <suite>`, native only).
Nothing here times anything by itself: `measure` only starts the existing runners, each process
through `probe.sh run <owner> --nice 0 --max 1`, and must itself run inside `slot.sh run bench`:
slot.sh exports no marker, so `measure` refuses unless the bench lock of the scheduler exists and the
pid it records is an ancestor of the process. `--dry-run` prints the plan and changes nothing. A run
file is never replaced without `record --force`; a malformed file is named and skipped, not fatal.
"""

from __future__ import annotations

import argparse
import datetime
import json
import os
import platform
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Optional, Sequence

import perf_history_model as model
import perf_history_plot as plot

REPO_ROOT = Path(__file__).resolve().parents[1]
HISTORY = REPO_ROOT / "testdata" / "perf_history"
RUNS = HISTORY / "runs"
STATES = ("native", "native-c", "native-portable")
SUITES = ("binary", "decimal", "decimal-gda", "interval")
STATE_ENV = {"native": (), "native-c": ("LUNA_FLOATING_LIMBS=c",), "native-portable": ("LUNA_FLOATING_PORTABLE=1",)}


# ---------------------------------------------------------------------------
# Pure: the measurement plan
# ---------------------------------------------------------------------------


@dataclass(frozen=True)
class Step:
    tree: str  # "base" or "head"
    round: int
    label: str
    cwd: Path
    argv: tuple[str, ...]
    output: Path


def probe_wrap(probe: Path, owner: str, timeout_s: int, argv: Sequence[str]) -> tuple[str, ...]:
    return ("sh", str(probe), "run", owner, "--nice", "0", "--max", "1", "--timeout", str(timeout_s), "--", *argv)


def measure_plan(trees: dict[str, Path], out: Path, suites: Sequence[str], rounds: int, probe: Path, owner: str,
                 external_states: Sequence[str] = (), seed: int = 20261121) -> tuple[Step, ...]:
    """Suites interleaved: per round and suite the two trees run back to back, the order
    alternating by round (even: base first). The external baseline, if wanted, runs on `head`
    only after all suite rounds, one process per state."""
    steps: list[Step] = []
    for r in range(rounds):
        for suite in suites:
            order = ("base", "head") if r % 2 == 0 else ("head", "base")
            for tree in order:
                output = out / tree / "suites" / f"r{r}" / f"{suite}.jsonl"
                argv = ("python3", "tools/benchmark.py", suite, "--target", "native", "--output", str(output))
                steps.append(Step(tree, r, f"suite {suite}", trees[tree], probe_wrap(probe, owner, 900, argv), output))
    for state in external_states:
        output = out / "head" / state / "results.json"
        command = ["python3", "tools/external_baseline.py", "run", "--target", "native", "--configuration", state,
                   "--out", str(out / "head" / state), "--seed", str(seed)]
        for env in STATE_ENV[state]:
            command += ["--moon-env", env]
        steps.append(Step("head", 0, f"external {state}", trees["head"], probe_wrap(probe, owner, 1800, command), output))
    return tuple(steps)


# ---------------------------------------------------------------------------
# Pure: record
# ---------------------------------------------------------------------------


def date_of_meta(meta: dict[str, Any]) -> str:
    return str(meta.get("timestamp_utc", ""))[:10]


def build_run(external: dict[str, dict[str, Any]], suite_events: Sequence[dict[str, Any]], *, tag: str, origin: str, statistic: str,
              note: str, commit: str, date: str, machine: dict[str, str], toolchain: dict[str, str],
              conditions: dict[str, str], contexts: dict[str, str]) -> model.Run:
    """Assemble a run from the parsed external results of each state and the suite events (native)."""
    states: dict[str, tuple[model.Case, ...]] = {}
    for state, doc in sorted(external.items()):
        states[state] = model.cases_from_external(doc)
    if suite_events:
        suites = model.cases_from_suite_events(suite_events, statistic=statistic)
        states["native"] = tuple(states.get("native", ())) + suites
    if not states:
        raise ValueError("nothing to record: no results.json and no suite events")
    run_id = model.run_filename(date, commit, tag)[: -len(".json")]
    return model.Run(run_id, origin, date, commit, tag, toolchain, machine, conditions, states, contexts, note)


def conditions_from_meta(meta: dict[str, Any]) -> dict[str, str]:
    power = meta.get("power") or [""]
    load = meta.get("load_average_start") or [""]
    return {"power": str(power[0]), "load_start": str(load[0]), "preset": str(meta.get("preset", "")),
            "seed": str(meta.get("order_seed", "")), "target": str(meta.get("target", "native"))}


def lock_pid(owner_text: str) -> Optional[int]:
    """The pid recorded by slot.sh in the owner file of a held slot (`<owner> <date> <time> pid=<n>`)."""
    for token in owner_text.split():
        if token.startswith("pid=") and token[4:].isdigit():
            return int(token[4:])
    return None


def is_ancestor(pid: int, start: int, parents: dict[int, int]) -> bool:
    """Whether `pid` is `start` or one of its ancestors in the parent table."""
    seen: set[int] = set()
    current = start
    while current > 0 and current not in seen:
        if current == pid:
            return True
        seen.add(current)
        current = parents.get(current, 0)
    return False


def format_comparison(c: model.Comparison, notes: Sequence[str]) -> str:
    lines = [*notes, "", "| package | op | precision | class | variant | base ns | head ns | ratio | low | high |",
             "| --- | --- | ---: | --- | --- | ---: | ---: | ---: | ---: | ---: |"]
    for r in c.rows:
        p, o, n, a, v = r.key
        lines.append(f"| {p} | {o} | {n} | {a} | {v} | {r.base_ns:.1f} | {r.head_ns:.1f} | {r.ratio:.3f} | {r.low:.3f} | {r.high:.3f} |")
    lines += ["", f"Only in base ({len(c.only_base)}): " + (", ".join(model.key_text(k) for k in c.only_base) or "none"),
              f"Only in head ({len(c.only_head)}): " + (", ".join(model.key_text(k) for k in c.only_head) or "none")]
    lines.append(f"Excluded by the variant filter: base {len(c.excluded_base)}, head {len(c.excluded_head)}"
                 + (" (variants " + ", ".join(sorted({k[4] for k in c.excluded_base + c.excluded_head})) + ")"
                    if c.excluded_base or c.excluded_head else ""))
    lines += [f"Warning: {w}" for w in c.warnings]
    return "\n".join(lines) + "\n"


# ---------------------------------------------------------------------------
# Edges
# ---------------------------------------------------------------------------


def run_text(argv: Sequence[str], cwd: Optional[Path] = None) -> str:
    try:
        done = subprocess.run(list(argv), cwd=cwd, capture_output=True, text=True, check=False)
    except OSError:
        return ""
    return (done.stdout or done.stderr).strip()


def local_machine() -> dict[str, str]:
    cpu = run_text(["sysctl", "-n", "machdep.cpu.brand_string"]) or platform.processor() or platform.machine()
    return {"cpu": cpu, "cores": str(os.cpu_count() or ""), "os": f"{platform.system()} {platform.release()}",
            "os_family": platform.system(), "arch": platform.machine()}


def local_toolchain() -> dict[str, str]:
    def first_line(argv: Sequence[str]) -> str:
        lines = run_text(argv).splitlines()
        return lines[0] if lines else ""
    return {"moon": first_line(["moon", "version"]), "moonc": first_line(["moonc", "-v"]), "cc": first_line(["cc", "--version"])}


def local_conditions() -> dict[str, str]:
    battery = run_text(["pmset", "-g", "batt"]).splitlines()
    return {"power": battery[0] if battery else "", "load_start": f"{os.getloadavg()[0]:.2f}", "preset": "suites", "target": "native"}


def process_parents() -> dict[int, int]:
    table: dict[int, int] = {}
    for line in run_text(["ps", "-axo", "pid=,ppid="]).splitlines():
        parts = line.split()
        if len(parts) == 2 and parts[0].isdigit() and parts[1].isdigit():
            table[int(parts[0])] = int(parts[1])
    return table


def bench_slot_held(common: Path) -> bool:
    """Whether this process runs inside a `slot.sh run bench` job: the bench lock exists and the
    pid it records is an ancestor of this process."""
    owner = common / ".tmp" / "sched" / "locks" / "bench" / "owner"
    if not owner.exists():
        return False
    pid = lock_pid(owner.read_text())
    return pid is not None and is_ancestor(pid, os.getpid(), process_parents())


def execute_steps(steps: Sequence[Step]) -> list[tuple[Step, int]]:
    results: list[tuple[Step, int]] = []
    for s in steps:
        s.output.parent.mkdir(parents=True, exist_ok=True)
        done = subprocess.run(list(s.argv), cwd=s.cwd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, check=False)
        (s.output.parent / (s.output.name + ".log")).write_text(done.stdout)
        print(f"{s.tree} r{s.round} {s.label}: exit {done.returncode}", flush=True)
        results.append((s, done.returncode))
    return results


def read_run(path: Path) -> model.Run:
    """One run file; a file that cannot be read or does not follow the schema is an error naming it."""
    try:
        return model.run_from_json(json.loads(path.read_text()))
    except (OSError, json.JSONDecodeError, model.RunFormatError) as error:
        raise SystemExit(f"{path}: {error}") from error


def load_runs(runs_dir: Path) -> list[model.Run]:
    """Every readable run of the directory; a bad file is reported by name on stderr and skipped, so
    one malformed file does not stop the commands that do not need it."""
    runs: list[model.Run] = []
    for path in sorted(runs_dir.glob("*.json")):
        try:
            runs.append(model.run_from_json(json.loads(path.read_text())))
        except (OSError, json.JSONDecodeError, model.RunFormatError) as error:
            print(f"warning: skipping {path.name}: {error}", file=sys.stderr)
    return runs


def load_aliases(path: Path) -> model.Aliases:
    return model.aliases_from_json(json.loads(path.read_text())) if path.exists() else model.Aliases()


def read_jsonl(paths: Sequence[Path]) -> list[dict[str, Any]]:
    events: list[dict[str, Any]] = []
    for p in paths:
        events += [json.loads(line) for line in p.read_text().splitlines() if line.strip()]
    return events


def cmd_record(args: argparse.Namespace) -> int:
    window = Path(args.run) if args.run else None
    external_paths: dict[str, Path] = {}
    if window is not None:
        for state in STATES:
            if (window / state / "results.json").exists():
                external_paths[state] = window / state / "results.json"
    for item in args.external:
        state, _, path = item.partition("=")
        external_paths[state] = Path(path)
    external = {s: json.loads(p.read_text()) for s, p in external_paths.items()}
    suite_files = sorted((window / "suites").rglob("*.jsonl")) if window is not None and (window / "suites").is_dir() else []
    events = read_jsonl(suite_files)
    metas = [d["meta"] for d in external.values()]
    meta: dict[str, Any] = metas[0] if metas else {}
    commits = {str(m.get("git_revision", "")) for m in metas}
    if len(commits) > 1:
        raise SystemExit(f"the states were measured at different commits: {sorted(commits)}")
    commit = args.commit or (commits.pop() if commits else "")
    if not commit:
        raise SystemExit("--commit is required when the window has no external results.json")
    date = args.date or date_of_meta(meta) or datetime.date.today().isoformat()
    machine = model.machine_from_external_meta(meta) if meta else local_machine()
    toolchain = model.toolchain_from_external_meta(meta) if meta else local_toolchain()
    contexts = dict(item.split("=", 1) for item in args.reference_context)
    given = getattr(args, "conditions", None)
    conditions = given if given else (conditions_from_meta(meta) if meta else local_conditions())
    run = build_run(external, events, statistic=args.suite_statistic, tag=args.tag, origin=args.origin, note=args.note, commit=commit, date=date,
                    machine=machine, toolchain=toolchain, conditions=conditions, contexts=contexts)
    out_dir = Path(args.runs_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    path = out_dir / (run.run_id + ".json")
    if path.exists() and not getattr(args, "force", False):
        raise SystemExit(f"{path} exists: the history is append-only (use --force to replace it)")
    path.write_text(model.dumps(run))
    print(f"recorded {path} ({sum(len(c) for c in run.states.values())} cases, states {', '.join(sorted(run.states))})")
    return 0


def tree_head(path: Path) -> str:
    return run_text(["git", "-C", str(path), "rev-parse", "HEAD"])


def worktree(rev: str, path: Path) -> None:
    subprocess.run(["git", "worktree", "add", "--detach", str(path), rev], cwd=REPO_ROOT, check=True)


def cmd_measure(args: argparse.Namespace) -> int:
    common = Path(run_text(["git", "rev-parse", "--git-common-dir"], REPO_ROOT)).resolve().parent
    probe = Path(args.probe) if args.probe else common / ".tmp" / "sched" / "probe.sh"
    if not probe.exists():
        raise SystemExit(f"{probe} not found: measure must run through the scheduler's probe.sh")
    today = datetime.date.today().isoformat()
    base_sha = run_text(["git", "rev-parse", args.base + "^{commit}"], REPO_ROOT)
    head_sha = run_text(["git", "rev-parse", args.head + "^{commit}"], REPO_ROOT)
    out = Path(args.out or REPO_ROOT / ".tmp" / "perf-history" / f"{today}-{base_sha[:8]}-{head_sha[:8]}")
    trees = {"base": Path(args.base_tree or out / "tree-base"), "head": Path(args.head_tree or out / "tree-head")}
    steps = measure_plan(trees, out, args.suite or SUITES, args.rounds, probe, args.owner, args.external_state)
    if args.dry_run:
        for s in steps:
            print(f"{s.tree} r{s.round} {s.label}: {' '.join(s.argv)}")
        return 0
    if not bench_slot_held(common):
        raise SystemExit("measure times things: run it as `sh .tmp/sched/slot.sh run bench <owner> -- python3 tools/perf_history.py measure ...`")
    for name, rev, sha in (("base", args.base, base_sha), ("head", args.head, head_sha)):
        if not trees[name].exists():
            worktree(rev, trees[name])
        elif tree_head(trees[name]) != sha:
            raise SystemExit(f"{trees[name]} is at {tree_head(trees[name])!r}, not at {rev} ({sha[:12]}): refusing to measure another version")
    conditions = local_conditions()
    failed = [(s, code) for s, code in execute_steps(steps) if code != 0]
    if failed:
        for s, code in failed:
            print(f"step failed: {s.tree} r{s.round} {s.label} (exit {code}); no run file is recorded", file=sys.stderr)
        return 1
    for name, sha, tag in (("base", base_sha, args.base if len(args.base) < 40 and not args.base.startswith(base_sha[:8]) else ""), ("head", head_sha, "")):
        record_args = argparse.Namespace(run=str(out / name), external=[], tag=tag, origin="measured", note=f"measure {args.base}..{args.head}",
                                         commit=sha, date=today, runs_dir=str(args.runs_dir), reference_context=[], suite_statistic="median",
                                         conditions=conditions)
        cmd_record(record_args)
    return 0


def resolve(runs_dir: Path, spec: str) -> model.Run:
    path = Path(spec)
    if path.suffix == ".json" and path.exists():
        return read_run(path)
    try:
        return model.find_run(load_runs(runs_dir), spec)
    except ValueError as error:
        raise SystemExit(str(error)) from error


def comparison_of(args: argparse.Namespace) -> tuple[model.Comparison, list[str], model.Run, model.Run]:
    base, head = resolve(Path(args.runs_dir), args.base), resolve(Path(args.runs_dir), args.head)
    notes = [f"base {base.run_id} ({base.origin}), head {head.run_id} ({head.origin}), state {args.state}"]
    if head.date < base.date:
        notes.append(f"note: head ({head.date}) is older than base ({base.date}); the ratio reads backwards in time")
    problems = model.comparability_problems(base, head)
    if problems and not args.allow_cross_machine:
        raise SystemExit("refusing to compare: " + "; ".join(problems) + " (use --allow-cross-machine)")
    if problems:
        notes.append("CROSS-MACHINE / CROSS-TOOLCHAIN comparison: " + "; ".join(problems))
    for r in (base, head):
        if args.state not in r.states:
            raise SystemExit(f"run {r.run_id} has no state {args.state!r}; it has: {', '.join(sorted(r.states))}")
    aliases = load_aliases(HISTORY / "case_aliases.json")
    base_cases = [model.apply_aliases(c, aliases, base.date) for c in base.states.get(args.state, ())]
    head_cases = [model.apply_aliases(c, aliases, head.date) for c in head.states.get(args.state, ())]
    variants = tuple(args.variant) if args.variant else model.DEFAULT_VARIANTS
    try:
        comparison = model.compare_cases(base_cases, head_cases, variants)
    except ValueError as error:
        raise SystemExit(str(error)) from error
    if not comparison.rows:
        raise SystemExit(f"nothing to compare: {base.run_id} and {head.run_id} share no case in state {args.state!r}"
                         f" (base only {len(comparison.only_base)}, head only {len(comparison.only_head)})")
    return comparison, notes, base, head


def cmd_compare(args: argparse.Namespace) -> int:
    comparison, notes, _, _ = comparison_of(args)
    sys.stdout.write(format_comparison(comparison, notes))
    return 0


def cmd_heatmap(args: argparse.Namespace) -> int:
    out = Path(args.out)
    if args.reference:
        run = resolve(Path(args.runs_dir), args.run)
        if args.state not in run.states:
            raise SystemExit(f"run {run.run_id} has no state {args.state!r}; it has: {', '.join(sorted(run.states))}")
        spec = plot.reference_set_from_json(json.loads((HISTORY / "reference_sets.json").read_text()), args.reference_set)
        panels = plot.reference_panels(run.states.get(args.state, ()), spec, run)
        title = f"time(floating) / time(reference), {args.state}, net ratio ({spec.title})"
        ref_notes = (f"run {run.run_id} ({run.origin}), commit {run.commit[:8]}, {run.machine.get('cpu', '')}, {run.conditions.get('power', '')}",)
        plot.render(panels, out, title, "reference", 9.0, ref_notes)
    else:
        comparison, notes, base, head = comparison_of(args)
        panels = plot.past_panels(comparison, base.run_id, head.run_id)
        title = f"time(head) / time(base): {head.run_id} / {base.run_id}, {args.state}"
        plot.render(panels, out, title, "past", 3.0, tuple(notes))
    plot.write_csv(panels, out.with_suffix(".csv"))
    print(f"wrote {out} and {out.with_suffix('.csv')}")
    return 0


def cmd_trend(args: argparse.Namespace) -> int:
    package, op, precision = args.case
    rows: list[tuple[str, str, str, float, float, float]] = []
    for run in sorted(load_runs(Path(args.runs_dir)), key=lambda r: (r.date, r.run_id)):
        for c in run.states.get(args.state, ()):
            if c.package == package and c.op == op and c.precision == precision and model.variant_selected(c.variant, model.DEFAULT_VARIANTS):
                rows.append((run.date, run.run_id, c.variant, c.median_ns, c.ci_low_ns, c.ci_high_ns))
    print("| date | run | variant | median ns | low | high |\n| --- | --- | --- | ---: | ---: | ---: |")
    for d, rid, v, m, lo, hi in rows:
        print(f"| {d} | {rid} | {v} | {m:.1f} | {lo:.1f} | {hi:.1f} |")
    return 0 if rows else 1


def case_spec(text: str) -> tuple[str, str, int]:
    parts = text.split("/")
    if len(parts) != 3 or not parts[2].isdigit() or not parts[0] or not parts[1]:
        raise argparse.ArgumentTypeError(f"{text!r}: a case is package/op/precision, for example binary/ln/512")
    return parts[0], parts[1], int(parts[2])


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--runs-dir", default=str(RUNS))
    sub = p.add_subparsers(dest="command", required=True)
    r = sub.add_parser("record", help="turn a window directory into one run file")
    r.add_argument("--run", default=None)
    r.add_argument("--external", action="append", default=[], metavar="STATE=PATH")
    r.add_argument("--tag", default="")
    r.add_argument("--origin", default="measured", choices=("measured", "historical import"))
    r.add_argument("--note", default="")
    r.add_argument("--suite-statistic", default="median", choices=("median", "min"),
                   help="median: pooled confirmatory observations with a bootstrap interval; min: the statistic of benchmark_compare.py")
    r.add_argument("--commit", default="")
    r.add_argument("--date", default="")
    r.add_argument("--force", action="store_true", help="replace an existing run file")
    r.add_argument("--reference-context", action="append", default=[], metavar="LIBRARY[:PACKAGE]=TEXT")
    r.set_defaults(func=cmd_record)
    m = sub.add_parser("measure", help="build two versions and run them interleaved (inside slot.sh run bench)")
    m.add_argument("--base", required=True)
    m.add_argument("--head", required=True)
    m.add_argument("--rounds", type=int, default=7)
    m.add_argument("--suite", action="append", default=[], choices=SUITES)
    m.add_argument("--external-state", action="append", default=[], choices=STATES)
    m.add_argument("--owner", default="perf-history")
    m.add_argument("--probe", default=None)
    m.add_argument("--out", default=None)
    m.add_argument("--base-tree", default=None)
    m.add_argument("--head-tree", default=None)
    m.add_argument("--dry-run", action="store_true")
    m.set_defaults(func=cmd_measure)
    for name, helptext, func in (("compare", "ratio head / base per case", cmd_compare), ("heatmap", "two-image 2x2 heatmaps", cmd_heatmap)):
        c = sub.add_parser(name, help=helptext)
        c.add_argument("--base")
        c.add_argument("--head")
        c.add_argument("--state", default="native", choices=STATES)
        c.add_argument("--variant", action="append", default=[], help="variant prefix to include (default: external and core/)")
        c.add_argument("--allow-cross-machine", action="store_true")
        if name == "heatmap":
            c.add_argument("--reference", action="store_true")
            c.add_argument("--reference-set", default="external")
            c.add_argument("--run", default=None)
            c.add_argument("--out", required=True)
        c.set_defaults(func=func)
    t = sub.add_parser("trend", help="one case over all recorded runs")
    t.add_argument("--case", required=True, type=case_spec, help="package/op/precision, for example binary/ln/512")
    t.add_argument("--state", default="native", choices=STATES)
    t.set_defaults(func=cmd_trend)
    return p


def main(argv: Optional[Sequence[str]] = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    if args.command == "heatmap" and args.reference:
        if not args.run:
            parser.error("heatmap --reference needs --run RUN")
    elif args.command in ("compare", "heatmap") and not (args.base and args.head):
        parser.error("--base and --head are required (or heatmap --reference --run)")
    return int(args.func(args))


if __name__ == "__main__":
    raise SystemExit(main())
