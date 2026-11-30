#!/usr/bin/env python3
"""Run the `--check` of every oracle table generator, one after the other.

A level A table (`// oracle-file: A`) is a file that a program of `tools/` wrote from values
that do not come from this library. The table is only worth its level while the program still
writes the same bytes, so the nightly runs every generator with `--check`
(`just oracle-tables`). The pull-request gate does not: the slowest generator takes minutes.

Which tools run:

- every `tools/<name>.py` that a test declaration of `library/` or `tooling/` names (the
  `// producer:` of an `// oracle-file:` block, or a `// source:` line) and that has a `--check`: it registers
  itself through `table_io` (`table_registry.MODULES`), or, for the oracle programs and the tools not yet
  migrated, has the option in its text;
- the tools of `FILE_ARGUMENTS`, which take the table file after `--check`.

A tool with a `--check` that is in neither set, and not in `EXEMPT` (with the reason), fails the run:
a new generator cannot be forgotten. A name in `FILE_ARGUMENTS` that is not such a tool,
or in `EXEMPT` that is not a file of `tools/`, fails too, so the tables cannot go stale.

Each tool prints one line: name, status, seconds. `ok` is exit code 0; `FAIL` any other; `SKIP`
is exit code 0 with a "skipped" line in its output (an oracle that needs MPFR and a C compiler
says so when it finds none): `--strict` counts a skip as a failure, as the nightly does.

    check_oracle_tables.py [--strict] [--only NAME ...] [--list]
"""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
import time
from collections.abc import Callable
from dataclasses import dataclass
from pathlib import Path

import table_registry

REPO = Path(__file__).resolve().parent.parent
TOOLS = Path("tools")
DECLARATION_ROOTS = (Path("library"), Path("tooling"))
TIMEOUT_SECONDS = 2400

# Tools that take the table file after `--check`.
FILE_ARGUMENTS: dict[str, str] = {
    "generate_decimal_div_range_rows.py": "library/src/decimal/div_range_issue676_wbtest.mbt",
    "generate_decimal_quantum_rows.py": "library/src/decimal/quantum_ctx_wbtest.mbt",
}

# Tools with a `--check` option that this run does not call, and why.
EXEMPT: dict[str, str] = {
    "run_ci.py": "the gate runner itself",
    "verify_mutation.py": "the mutation harness of the incremental verification",
    "verify_replay.py": "the replay harness of the incremental verification",
    "decimal_kernel_oracle.py": "a stage of the gate (tools/run_ci.py)",
    "kernel_oracle.py": "a stage of the gate (tools/run_ci.py)",
    "itl_oracle_checks.py": "the stage `INTERVAL: oracle checks` of the gate",
    "itl_trig_reverse_oracle.py": "the stage `INTERVAL: oracle checks` of the gate (needs the ITF1788 corpus)",
    "check_manual_signatures.py": "a stage of the gate (`DOCS: manual quality`), not a table generator",
    "decimal_row_table.py": "a module of the row generators, not a generator",
}

CHECK_OPTION = re.compile(r"""add_argument\(\s*["']--check["']""")
TOOL_NAME = re.compile(r"tools/([A-Za-z0-9_]+\.py)")
SKIPPED = re.compile(r"\bskipped\b", re.IGNORECASE)


@dataclass(frozen=True)
class Plan:
    """What to run, and what is wrong with the list."""

    run: tuple[str, ...]
    forgotten: tuple[str, ...]  # tools with a `--check` that are in no list
    stale: tuple[str, ...]  # names of the explicit tables that name no tool (or no tool with a `--check`)


def has_check_option(text: str) -> bool:
    return CHECK_OPTION.search(text) is not None


def named_tools(declaration_texts: list[str]) -> set[str]:
    """The tool names that comment lines (`//`) of test files name."""
    names: set[str] = set()
    for text in declaration_texts:
        for line in text.splitlines():
            stripped = line.lstrip()
            if stripped.startswith("//"):
                names.update(TOOL_NAME.findall(stripped))
    return names


def make_plan(
    registered: set[str],
    existing: set[str],
    named: set[str],
    file_arguments: dict[str, str],
    exempt: dict[str, str],
) -> Plan:
    run = {name for name in registered if name in named or name in file_arguments}
    run -= set(exempt)
    forgotten = registered - run - set(exempt)
    stale = {name for name in file_arguments if name not in registered}
    stale |= {name for name in exempt if name not in existing}
    return Plan(tuple(sorted(run)), tuple(sorted(forgotten)), tuple(sorted(stale)))


def command(name: str, file_arguments: dict[str, str], python: str = sys.executable) -> list[str]:
    argv = [python, str(TOOLS / name), "--check"]
    if name in file_arguments:
        argv.append(file_arguments[name])
    return argv


def status_of(returncode: int, output: str) -> str:
    if returncode != 0:
        return "FAIL"
    return "SKIP" if SKIPPED.search(output) else "ok"


def format_line(name: str, status: str, seconds: float) -> str:
    return f"{status:<5}{name:<48}{seconds:7.1f} s"


def failed(statuses: list[str], strict: bool) -> bool:
    return any(s == "FAIL" or (strict and s == "SKIP") for s in statuses)


def scan(
    repo: Path, load: Callable[[], tuple[str, ...]] = table_registry.load
) -> tuple[set[str], set[str], set[str]]:
    sources = {
        path.name: path.read_text(encoding="utf-8")
        for path in sorted((repo / TOOLS).glob("*.py"))
        if not path.name.endswith("_test.py")
    }
    existing = set(sources)
    # Migrated generators register through `table_io`; the oracle programs (and any tool not yet
    # migrated) are found by the text of their `--check` option.
    registered = set(load()) | {name for name, text in sources.items() if has_check_option(text)}
    texts = [
        path.read_text(encoding="utf-8", errors="replace")
        for root in DECLARATION_ROOTS
        for path in (repo / root).rglob("*.mbt")
    ]
    return registered, existing, named_tools(texts)


def run_one(name: str, repo: Path) -> tuple[str, float, str]:
    started = time.monotonic()
    try:
        done = subprocess.run(
            command(name, FILE_ARGUMENTS),
            cwd=repo,
            capture_output=True,
            text=True,
            timeout=TIMEOUT_SECONDS,
        )
        output = done.stdout + done.stderr
        status = status_of(done.returncode, output)
    except subprocess.TimeoutExpired as error:
        output = f"timeout after {TIMEOUT_SECONDS} s\n{error.stdout or ''}"
        status = "FAIL"
    return status, time.monotonic() - started, output


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--strict", action="store_true", help="a skipped check fails")
    parser.add_argument("--only", nargs="*", default=[], help="run only these tools (by file name)")
    parser.add_argument("--list", action="store_true", help="print the plan and run nothing")
    args = parser.parse_args(argv)
    registered, existing, named = scan(REPO)
    plan = make_plan(registered, existing, named, FILE_ARGUMENTS, EXEMPT)
    problems = 0
    for name in plan.forgotten:
        print(f"FAIL  {name}: has a --check, is named by no declaration and not exempt (add it to EXEMPT or declare it)")
        problems += 1
    for name in plan.stale:
        print(f"FAIL  {name}: listed in FILE_ARGUMENTS (needs a tool with a --check) or EXEMPT (needs a file of tools/) and is not")
        problems += 1
    selected = [n for n in plan.run if not args.only or n in args.only]
    if args.list:
        for name in selected:
            print(" ".join(command(name, FILE_ARGUMENTS, python="python3")))
        return 1 if problems else 0
    statuses: list[str] = []
    total = 0.0
    for name in selected:
        status, seconds, output = run_one(name, REPO)
        statuses.append(status)
        total += seconds
        print(format_line(name, status, seconds), flush=True)
        if status != "ok":
            for line in output.strip().splitlines()[-12:]:
                print(f"      {line}")
    print(f"{len(selected)} generators, {total:.1f} s, {sum(s == 'FAIL' for s in statuses)} failed, "
          f"{sum(s == 'SKIP' for s in statuses)} skipped")
    return 1 if problems or failed(statuses, args.strict) else 0


if __name__ == "__main__":
    sys.exit(main())
