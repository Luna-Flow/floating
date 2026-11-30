#!/usr/bin/env python3
"""Mutation testing of the verification infrastructure itself (verifier hardening, section 4).

The semantic mutation audit asks whether the tests of the numeric library can see a defect. This
asks the same of the VERIFIERS: the tools that decide whether a result counts as a verification.
`tools/verifier_mutants.json` lists one-rule mutants of those tools (a result classifier that
trusts the output and ignores the exit status, an empty run counted as a success, a gate that
ignores a status, a base revision that falls back to an empty change set, a deletion of a mutant
that goes unnoticed, a pending approval counted as accepted, ...). Each names the tests of the tool
that must fail when it is applied.

    verifier_mutation.py check [--registry F]      read only: every site occurs exactly once in its
                                                    file and every named test exists (quick gate)
    verifier_mutation.py run [--id ID ...] [--concern C] [--timeout S]
                                                    apply each mutant in a COPY of tools/ in a
                                                    temporary directory, run its named tests, and
                                                    require that one of them fails

Statuses: KILLED (a named test failed), SURVIVED (all named tests passed: a hole in the verifier's
tests), BROKEN (the mutant does not import or run: not a kill), BASELINE_FAILS (the named tests fail
on the unmutated copy), TIMEOUT (not a kill), EQUIVALENT_HELD (a documented equivalent mutant that
indeed survives), EQUIVALENT_CONTRADICTED (it was killed). Exit status of `run`: 0 every mutant has
its expected status; 1 one has not; 2 nothing executed (empty selection, unusable registry).
Nothing is applied in the checkout: `run` works on a copy.
"""

from __future__ import annotations

import argparse
import dataclasses
import json
import re
import shutil
import sys
import tempfile
from collections.abc import Mapping, Sequence
from pathlib import Path
from typing import Any

import semantic_mutation as sm

TOOLS = Path(__file__).resolve().parent
REPO_ROOT = TOOLS.parent
REGISTRY = TOOLS / "verifier_mutants.json"
CONCERNS = (
    "process result", "classification", "acceptance", "exit status", "termination evidence", "ci base",
    "registry degradation", "accepted survivors", "report", "scheduling", "registry", "diff selection",
)
EXIT_HELD, EXIT_FAILED, EXIT_NOT_EXECUTED = 0, 1, 2


@dataclasses.dataclass(frozen=True)
class VMutant:
    id: str
    concern: str
    file: str  # relative to the repository, under tools/
    site: str
    replacement: str
    killers: tuple[str, ...]  # `module.Class.test_name` of the tests that must fail
    description: str
    equivalent: str = ""  # a written argument when the mutant cannot change behaviour


FIELDS = {"id", "concern", "file", "site", "replacement", "killers", "description", "equivalent"}


def parse_registry(data: Mapping[str, Any]) -> tuple[list[VMutant], list[str]]:
    mutants: list[VMutant] = []
    problems: list[str] = []
    seen: set[str] = set()
    for raw in data.get("mutants", []):
        name = str(raw.get("id", "?"))
        unknown = sorted(set(raw) - FIELDS)
        if unknown:
            problems.append(f"{name}: unknown fields {unknown}")
        required = ("id", "concern", "file", "site", "replacement", "description")
        bad = [f for f in required if not isinstance(raw.get(f), str) or (f != "replacement" and not raw.get(f))]
        killers = raw.get("killers")
        if not isinstance(killers, list) or not all(isinstance(k, str) and k.count(".") >= 2 for k in killers) or (not killers and not raw.get("equivalent")):
            bad.append("killers (a list of module.Class.test, or an `equivalent` argument)")
        if bad:
            problems.append(f"{name}: invalid fields {bad}")
            continue
        if raw["concern"] not in CONCERNS:
            problems.append(f"{name}: concern {raw['concern']!r} is not one of {CONCERNS}")
        if not (raw["file"].startswith("tools/") and ".." not in raw["file"].split("/") and raw["file"].endswith(".py")):
            problems.append(f"{name}: file {raw['file']!r} must be a tools/*.py file")
        if raw["site"] == raw["replacement"]:
            problems.append(f"{name}: the replacement equals the site")
        if raw["id"] in seen:
            problems.append(f"{name}: the id occurs twice")
        seen.add(raw["id"])
        mutants.append(VMutant(raw["id"], raw["concern"], raw["file"], raw["site"], raw["replacement"], tuple(killers), raw["description"], raw.get("equivalent", "")))
    return mutants, problems


def test_exists(source: str, killer: str) -> bool:
    """Whether `module.Class.test` names a test method of a class of that module's source."""
    _, cls, method = killer.rsplit(".", 2)
    class_match = re.search(rf"^class {re.escape(cls)}\b[^\n]*:\n(.*?)(?=^class |\Z)", source, re.S | re.M)
    return bool(class_match and re.search(rf"^    def {re.escape(method)}\(", class_match.group(1), re.M))


def check_problems(root: Path, mutants: Sequence[VMutant]) -> list[str]:
    """Read only: every site occurs once in its file; every killer test exists."""
    problems: list[str] = []
    for m in mutants:
        path = root / m.file
        if not path.is_file():
            problems.append(f"{m.id}: the file {m.file} does not exist")
        elif (count := path.read_text(encoding="utf-8").count(m.site)) != 1:
            problems.append(f"{m.id}: the site occurs {count} times in {m.file}, not once")
        for killer in m.killers:
            module, _, _ = killer.rsplit(".", 2)
            test_file = root / "tools" / f"{module}.py"
            if not test_file.is_file():
                problems.append(f"{m.id}: the test module {module} does not exist")
            elif not test_exists(test_file.read_text(encoding="utf-8"), killer):
                problems.append(f"{m.id}: the test {killer} does not exist")
    return problems


FAILED_LINE = re.compile(r"^(?:FAIL|ERROR): (\w+) \(([\w.]+)\)", re.M)
BROKEN = re.compile(r"_FailedTest|ModuleNotFoundError|SyntaxError|IndentationError|ImportError|NameError: name")


def judge(m: VMutant, exit_status: int | None, timed_out: bool, output: str) -> str:
    """The status of one run of a mutant's named tests on the mutated copy."""
    if timed_out:
        return "TIMEOUT"
    failed = {f"{match.group(2)}" for match in FAILED_LINE.finditer(output)}
    named = set(m.killers)
    killed = bool(failed & named) and exit_status != 0
    if m.equivalent:
        return "EQUIVALENT_CONTRADICTED" if exit_status != 0 else "EQUIVALENT_HELD"
    if exit_status == 0:
        return "SURVIVED"
    if killed:
        return "KILLED"
    return "BROKEN" if (BROKEN.search(output) or not failed) else "SURVIVED"


def acceptable(status: str) -> bool:
    return status in ("KILLED", "EQUIVALENT_HELD")


def tools_copy(destination: Path, source: Path = TOOLS) -> Path:
    target = destination / "tools"
    shutil.copytree(source, target, ignore=shutil.ignore_patterns("__pycache__", "*.pyc"))
    return target


def run_mutants(mutants: Sequence[VMutant], timeout: float, source: Path = TOOLS) -> list[dict[str, Any]]:
    """Apply each mutant in turn to one temporary copy of tools/ (restored after each)."""
    results: list[dict[str, Any]] = []
    with tempfile.TemporaryDirectory(prefix="verifier-mutation-") as tmp:
        root = Path(tmp)
        tools = tools_copy(root, source)
        (root / "library").mkdir()  # modules that look for the repository layout need not find it
        for m in mutants:
            path = root / m.file
            original = path.read_text(encoding="utf-8")
            # an equivalent mutant has no named tests: it must survive the module's own
            command = [sys.executable, "-m", "unittest", *(m.killers or (Path(m.file).stem + "_test",))]
            baseline = sm.run_process(command, tools, timeout)
            if baseline.timed_out or baseline.exit_status != 0:
                results.append({"id": m.id, "status": "BASELINE_FAILS", "concern": m.concern, "detail": baseline.output[-400:]})
                continue
            try:
                path.write_text(sm.apply_site(original, m.site, m.replacement), encoding="utf-8")
            except ValueError as error:
                results.append({"id": m.id, "status": "BROKEN", "concern": m.concern, "detail": str(error)})
                continue
            try:
                proc = sm.run_process(command, tools, timeout)
            finally:
                path.write_text(original, encoding="utf-8")
            status = judge(m, proc.exit_status, proc.timed_out, proc.output)
            failed = sorted({match.group(2) for match in FAILED_LINE.finditer(proc.output)})
            results.append({"id": m.id, "status": status, "concern": m.concern, "failed": failed, "seconds": round(proc.seconds, 2)})
    return results


def summary(results: Sequence[Mapping[str, Any]]) -> str:
    counts: dict[str, int] = {}
    for r in results:
        counts[r["status"]] = counts.get(r["status"], 0) + 1
    lines = ["| verifier mutant | concern | status |", "| --- | --- | --- |"]
    lines += [f"| {r['id']} | {r['concern']} | {r['status']} |" for r in results]
    lines.append("")
    lines.append(", ".join(f"{k}: {v}" for k, v in sorted(counts.items())))
    return "\n".join(lines)


def exit_status(results: Sequence[Mapping[str, Any]]) -> int:
    if not results:
        return EXIT_NOT_EXECUTED
    return EXIT_HELD if all(acceptable(r["status"]) for r in results) else EXIT_FAILED


def select(mutants: Sequence[VMutant], ids: Sequence[str], concern: str | None) -> list[VMutant]:
    return [m for m in mutants if (not ids or m.id in ids) and (concern is None or m.concern == concern)]


def load(path: Path) -> tuple[list[VMutant], list[str]]:
    try:
        return parse_registry(json.loads(path.read_text(encoding="utf-8")))
    except (OSError, json.JSONDecodeError) as error:
        return [], [f"{path}: {error}"]


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)
    check = sub.add_parser("check")
    check.add_argument("--registry", type=Path, default=REGISTRY)
    run = sub.add_parser("run")
    run.add_argument("--registry", type=Path, default=REGISTRY)
    run.add_argument("--id", action="append", default=[])
    run.add_argument("--concern", choices=CONCERNS)
    run.add_argument("--timeout", type=float, default=300.0)
    run.add_argument("--out", type=Path)
    args = parser.parse_args(argv)
    mutants, problems = load(args.registry)
    if args.command == "check":
        problems += check_problems(REPO_ROOT, mutants)
        print("\n".join(problems))
        print(f"{len(mutants)} verifier mutants, {len(problems)} problems")
        return EXIT_FAILED if problems else EXIT_HELD
    if problems:
        print("\n".join(problems), file=sys.stderr)
        return EXIT_NOT_EXECUTED
    chosen = select(mutants, args.id, args.concern)
    results = run_mutants(chosen, args.timeout)
    if args.out:
        args.out.write_text(json.dumps({"results": results}, indent=1) + "\n", encoding="utf-8")
    print(summary(results))
    return exit_status(results)


if __name__ == "__main__":
    sys.exit(main())
