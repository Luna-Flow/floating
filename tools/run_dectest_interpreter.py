#!/usr/bin/env python3

import argparse
import fnmatch
import json
import os
import subprocess
import sys
import time
from pathlib import Path

import fetch_decimal_corpora
from conformance_cli import build_backend, executable_path
from conformance_runtime import ensure_available, ordered_parallel_map
from conformance_ui import Console, Progress, SummaryRow, print_summary


REPO_ROOT = Path(__file__).resolve().parent.parent
DEFAULT_CONFIG = REPO_ROOT / "testdata/decimal_gda/interpreter_stages.json"
DEFAULT_MANIFEST = REPO_ROOT / "testdata/decimal_gda/corpora.json"
# The recorded differences between the corpus and the library (see its header).
DEVIATIONS_PATH = REPO_ROOT / "testdata/decimal_gda/deviations.tsv"
DEFAULT_OUTPUT = REPO_ROOT / ".tmp/dectest-interpreter"
DEFAULT_EXECUTABLE = executable_path("gda")


def load_json(path: Path) -> dict:
    return json.loads(path.read_text(encoding="utf-8"))


def repo_path(value: str) -> Path:
    path = (REPO_ROOT / value).resolve()
    if path != REPO_ROOT and REPO_ROOT not in path.parents:
        raise ValueError(f"path escapes repository: {value}")
    return path


def resolve_corpus(config: dict, manifest: dict, override: str) -> tuple[str, Path]:
    name = override or config.get("corpus", "official")
    try:
        return name, repo_path(manifest["corpora"][name]["destination"])
    except KeyError as error:
        raise ValueError(f"unknown configured corpus: {name}") from error


def installed_corpus_ready(corpus: Path, spec: dict) -> bool:
    stamp_path = corpus / ".corpus.json"
    if not corpus.is_dir() or not stamp_path.is_file():
        return False
    try:
        stamp = load_json(stamp_path)
    except (OSError, ValueError):  # JSONDecodeError is a ValueError
        return False
    files = list(corpus.glob("*.decTest"))
    return (
        stamp.get("url") == spec["url"]
        and stamp.get("sha256") == spec["sha256"]
        and stamp.get("decTestFiles") == spec["expectedDecTestFiles"]
        and len(files) == spec["expectedDecTestFiles"]
    )


def plan_phases(config: dict, corpus: Path, selected: set[str]) -> list[dict]:
    files = sorted(corpus.glob("*.decTest"), key=lambda path: path.name.lower())
    remaining = set(files)
    planned = []
    configured_names = {phase["name"] for phase in config.get("phases", [])}
    unknown = selected - configured_names
    if unknown:
        raise ValueError("unknown phase: " + ", ".join(sorted(unknown)))
    for phase in config.get("phases", []):
        name = phase["name"]
        patterns = phase.get("include", ["*.decTest"])
        matched = [
            path
            for path in files
            if path in remaining
            and any(fnmatch.fnmatch(path.name.lower(), pattern.lower()) for pattern in patterns)
        ]
        for path in matched:
            remaining.remove(path)
        if not selected or name in selected:
            planned.append({"name": name, "files": matched})
    if remaining:
        names = ", ".join(path.name for path in sorted(remaining))
        raise ValueError(f"stage configuration leaves files unassigned: {names}")
    return planned


def build_interpreter(executable: Path) -> None:
    if executable == DEFAULT_EXECUTABLE:
        build_backend("gda")
    if not executable.is_file():
        raise RuntimeError(f"interpreter executable was not produced: {executable}")


def worker_command(
    executable: Path,
    files: list[Path],
    shard_count: int,
    shard_index: int,
    cases: str,
    strict_supported: bool,
) -> list[str]:
    command = [
        str(executable),
        "--backend",
        "gda",
        "--json",
        "--shard-count",
        str(shard_count),
        "--shard-index",
        str(shard_index),
    ]
    if cases:
        command.extend(["--cases", cases])
    if strict_supported:
        command.append("--strict-supported")
    if DEVIATIONS_PATH.is_file():
        command.extend(["--deviations", str(DEVIATIONS_PATH)])
    command.extend(str(path) for path in files)
    return command


def run_worker(
    phase: str,
    executable: Path,
    files: list[Path],
    shard_count: int,
    shard_index: int,
    cases: str,
    strict_supported: bool,
    output_dir: Path,
) -> dict:
    command = worker_command(
        executable, files, shard_count, shard_index, cases, strict_supported
    )
    started = time.monotonic()
    result = subprocess.run(command, cwd=REPO_ROOT, text=True, capture_output=True)
    elapsed = time.monotonic() - started
    shard_path = output_dir / phase / f"shard-{shard_index:03d}.json"
    shard_path.parent.mkdir(parents=True, exist_ok=True)
    if result.returncode not in (0, 1):
        raise RuntimeError(
            f"{phase} shard {shard_index} failed to run ({result.returncode}):\n{result.stderr}{result.stdout}"
        )
    try:
        payload = json.loads(result.stdout)
    except json.JSONDecodeError as error:
        raise RuntimeError(
            f"{phase} shard {shard_index} returned invalid JSON:\n{result.stdout}\n{result.stderr}"
        ) from error
    payload["worker"] = {
        "phase": phase,
        "shardIndex": shard_index,
        "elapsedSeconds": round(elapsed, 3),
        "exitCode": result.returncode,
    }
    shard_path.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
    return payload


def read_deviations() -> list[dict[str, str]]:
    """The rows of `deviations.tsv`: corpus, file, id, corpus value, held value,
    decNumber value, what the held value rests on."""
    if not DEVIATIONS_PATH.is_file():
        return []
    rows = []
    for line in DEVIATIONS_PATH.read_text(encoding="utf-8").splitlines():
        if not line or line.startswith("#"):
            continue
        fields = line.split("\t")
        rows.append(
            {
                "corpus": fields[0],
                "file": fields[1],
                "id": fields[2],
                "corpus_value": fields[3],
                "held_value": fields[4],
                "decnumber_value": fields[5] if len(fields) > 5 else "",
                "rests_on": fields[6] if len(fields) > 6 else "",
            }
        )
    return rows


def sum_verdict_kinds(kinds) -> dict:
    """Add the kinds of verdict of passing rows (text, hex, format-prefixed,
    value-not-checked) over shards and phases."""
    total: dict[str, int] = {}
    for kind in kinds:
        for name, count in kind.items():
            total[name] = total.get(name, 0) + count
    return total


def aggregate_phase(name: str, files: list[Path], shards: list[dict]) -> dict:
    executions = [payload["execution"] for payload in shards]
    failed_ids = []
    for execution in executions:
        failed_ids.extend(execution.get("failedIds", []))
    return {
        "name": name,
        "files": len(files),
        "shards": len(shards),
        "totalCases": max((payload.get("totalCases", 0) for payload in shards), default=0),
        "selectedCases": sum(execution.get("executableCases", 0) + execution.get("skippedCases", 0) for execution in executions),
        "executableCases": sum(execution.get("executableCases", 0) for execution in executions),
        "passedCases": sum(execution.get("passedCases", 0) for execution in executions),
        "failedCases": sum(execution.get("failedCases", 0) for execution in executions),
        "skippedCases": sum(execution.get("skippedCases", 0) for execution in executions),
        "diagnosticCases": sum(payload.get("diagnosticCases", 0) for payload in shards),
        "legacyConditionCases": sum(payload.get("legacyConditionCases", 0) for payload in shards),
        "unsupportedCases": sum(payload.get("unsupportedCases", 0) for payload in shards),
        "failedIds": failed_ids,
        "verdictKinds": sum_verdict_kinds(execution.get("verdictKinds", {}) for execution in executions),
        "elapsedSeconds": round(max((payload["worker"]["elapsedSeconds"] for payload in shards), default=0), 3),
    }


def aggregate_run(
    phases: list[dict],
    elapsed: float,
    corpus_name: str,
    corpus_spec: dict,
    jobs: int,
) -> dict:
    failed_ids = []
    for phase in phases:
        failed_ids.extend(phase["failedIds"])
    return {
        "schemaVersion": 1,
        "runner": "gda-expression-interpreter",
        "corpus": {
            "name": corpus_name,
            "sha256": corpus_spec["sha256"],
            "expectedDecTestFiles": corpus_spec["expectedDecTestFiles"],
        },
        "jobs": jobs,
        "phases": phases,
        "summary": {
            "files": sum(phase["files"] for phase in phases),
            "selectedCases": sum(phase["selectedCases"] for phase in phases),
            "executableCases": sum(phase["executableCases"] for phase in phases),
            "passedCases": sum(phase["passedCases"] for phase in phases),
            "failedCases": sum(phase["failedCases"] for phase in phases),
            "skippedCases": sum(phase["skippedCases"] for phase in phases),
            "diagnosticCases": sum(phase["diagnosticCases"] for phase in phases),
            "legacyConditionCases": sum(phase["legacyConditionCases"] for phase in phases),
            "unsupportedCases": sum(phase["unsupportedCases"] for phase in phases),
            "failedIds": failed_ids,
            "verdictKinds": sum_verdict_kinds(phase["verdictKinds"] for phase in phases),
            "elapsedSeconds": round(elapsed, 3),
        },
    }


def print_text(report: dict) -> None:
    strict = report.get("strictSupported", False)
    rows = [
        SummaryRow(
            phase["name"],
            phase["passedCases"],
            phase["executableCases"],
            phase["failedCases"]
            + (phase["unsupportedCases"] + phase["legacyConditionCases"] if strict else 0),
            f"{phase['files']} files, {phase['skippedCases']} skipped",
        )
        for phase in report["phases"]
    ]
    summary = report["summary"]
    print_summary(
        "DECIMAL_GDA: official decTest",
        f"official corpus={report['corpus']['name']}",
        rows,
        summary["passedCases"],
        summary["executableCases"],
        summary["failedCases"]
        + (summary["unsupportedCases"] + summary["legacyConditionCases"] if strict else 0),
        summary["elapsedSeconds"],
        summary["failedIds"],
    )
    # how the value of each passing row was judged (the stage's report of the kinds)
    kinds = summary.get("verdictKinds", {})
    for deviation in read_deviations():
        print(
            "deviation: "
            f"{deviation['corpus']} {deviation['file']} {deviation['id']}: corpus value "
            f"{deviation['corpus_value']}, held value {deviation['held_value']}, "
            f"decNumber {deviation['decnumber_value']}"
        )
    print(
        "verdicts: "
        + ", ".join(f"{name} {count}" for name, count in kinds.items())
        + " (text = to-scientific-string against the result token; hex = encoding against"
        " hexadecimal text; format-prefixed = read by the library; value-not-checked = '?' rows)"
    )


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Run GDA .decTest files through staged interpreter processes"
    )
    parser.add_argument("--config", type=Path, default=DEFAULT_CONFIG)
    parser.add_argument("--manifest", type=Path, default=DEFAULT_MANIFEST)
    parser.add_argument("--corpus", default="")
    parser.add_argument("--jobs", type=int, default=max(1, min(8, os.cpu_count() or 1)))
    parser.add_argument("--phase", action="append", default=[])
    parser.add_argument("--cases", default="")
    parser.add_argument("--strict-supported", action="store_true")
    parser.add_argument("--fetch", action="store_true")
    parser.add_argument("--smoke", action="store_true")
    parser.add_argument("--plan", action="store_true")
    parser.add_argument("--json", action="store_true")
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT)
    parser.add_argument("--interpreter", type=Path, default=DEFAULT_EXECUTABLE)
    parser.add_argument("--no-build", action="store_true")
    args = parser.parse_args(argv)
    try:
        if args.jobs <= 0:
            raise ValueError("--jobs must be positive")
        if args.smoke:
            if args.fetch:
                raise ValueError("--fetch cannot be combined with --smoke")
            executable = args.interpreter.resolve()
            if not args.no_build:
                build_interpreter(executable)
            elif not executable.is_file():
                raise FileNotFoundError(
                    f"interpreter executable is missing: {executable}"
                )
            command = [str(executable), "--backend", "gda"]
            if args.json:
                command.append("--json")
            if args.strict_supported:
                command.append("--strict-supported")
            if args.cases:
                command.extend(("--cases", args.cases))
            command.append(str(REPO_ROOT / "testdata/decimal_gda/smoke.decTest"))
            return subprocess.run(command, cwd=REPO_ROOT).returncode
        config = load_json(args.config.resolve())
        manifest = load_json(args.manifest.resolve())
        corpus_name, corpus = resolve_corpus(config, manifest, args.corpus)
        corpus_spec = manifest["corpora"][corpus_name]
        fetch_result = ensure_available(
            is_ready=lambda: installed_corpus_ready(corpus, corpus_spec),
            fetcher=fetch_decimal_corpora.main,
            fetch_args=[corpus_name],
            force=args.fetch,
            missing_message=f"corpus installation is incomplete: {corpus}",
        )
        if fetch_result != 0:
            return fetch_result
        phases = plan_phases(config, corpus, set(args.phase))
        if args.plan:
            payload = {
                "corpus": str(corpus.relative_to(REPO_ROOT)),
                "jobs": args.jobs,
                "phases": [
                    {"name": phase["name"], "files": [path.name for path in phase["files"]]}
                    for phase in phases
                ],
            }
            print(json.dumps(payload, indent=2))
            return 0
        executable = args.interpreter.resolve()
        if not args.no_build:
            build_interpreter(executable)
        elif not executable.is_file():
            raise FileNotFoundError(f"interpreter executable is missing: {executable}")
        output_dir = args.output.resolve()
        output_dir.mkdir(parents=True, exist_ok=True)
        started = time.monotonic()
        phase_reports = []
        for phase in phases:
            files = phase["files"]
            if not files:
                continue
            shard_count = args.jobs
            phase_progress = Progress(
                f"decimal_gda/{phase['name']}", shard_count, Console()
            )
            shard_indices = list(range(shard_count))
            shards = ordered_parallel_map(
                shard_indices,
                shard_count,
                lambda shard_index: run_worker(
                    phase["name"],
                    executable,
                    files,
                    shard_count,
                    shard_index,
                    args.cases,
                    args.strict_supported,
                    output_dir,
                ),
                phase_progress,
                lambda shard_index: f"shard {shard_index + 1}",
            )
            phase_report = aggregate_phase(phase["name"], files, shards)
            phase_failed = phase_report["failedCases"] != 0
            if args.strict_supported:
                phase_failed = phase_failed or (
                    phase_report["unsupportedCases"] != 0
                    or phase_report["legacyConditionCases"] != 0
                )
            phase_progress.finish(not phase_failed)
            phase_reports.append(phase_report)
        report = aggregate_run(
            phase_reports,
            time.monotonic() - started,
            corpus_name,
            corpus_spec,
            args.jobs,
        )
        report["strictSupported"] = args.strict_supported
        report_path = output_dir / "summary.json"
        report_path.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
        if args.json:
            print(json.dumps(report, indent=2))
        else:
            print_text(report)
            print(f"summary: {report_path.relative_to(REPO_ROOT)}")
        summary = report["summary"]
        if summary["failedCases"] > 0:
            return 1
        if args.strict_supported and (
            summary["legacyConditionCases"] > 0 or summary["unsupportedCases"] > 0
        ):
            return 1
        return 0
    except (OSError, ValueError, RuntimeError, KeyError) as error:
        print(f"dectest interpreter runner failed: {error}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
