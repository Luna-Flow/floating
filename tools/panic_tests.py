#!/usr/bin/env python3
"""The `TEST: panic (wasm-gc)` stage of the quick gate.

A test whose name starts with `panic` must abort. With moon 0.1.20261126 the native runner passes
such a test even when it does not abort (moonbitlang/core#5043, Luna-Flow/floating#975), while
wasm-gc fails it with "panic is expected". The quick gate tests native only, so this stage runs
every panic-named test on wasm-gc: the tests are found by their name in the sources (a new panic
test needs no list), their packages go to one `moon test --target wasm-gc -p ... -f 'panic*'`, and
the stage fails unless moon ran exactly as many tests as the sources hold.

REMOVE THIS STAGE when the native runner of core#5043 is fixed (and the wasm-gc column of
`tools/semantic_mutation.py`, which uses `panic_packages` as well).

A name written with an escape (`"pan\\u{69}c"`) is not discovered: the discovery reads the source text.

Usage: python3 tools/panic_tests.py [--jobs N] [--list]
The functions are pure unless their name says they touch files or processes.
"""
from __future__ import annotations

import argparse
import re
import subprocess
import sys
from collections.abc import Callable, Iterable, Mapping, Sequence
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
WRAPPER = "tools/run_moon_clean_exec.sh"
# (module name, source directory relative to the repository root)
MODULES: tuple[tuple[str, str], ...] = (
    ("Luna-Flow/floating", "library/src"),
    ("Luna-Flow/floating-tools", "tooling/src"),
)
PANIC_TEST = re.compile(r'^\s*(?:async\s+)?test\s+"panic', re.MULTILINE)
TOTAL_TESTS = re.compile(r"Total tests: (\d+), passed: (\d+), failed: (\d+)")
NOT_FOUND = re.compile(r"package .*not found", re.IGNORECASE)
FROZEN_FAILURE = re.compile(r"`frozen` is set|new modules need to be installed")
INSTALL_HINT = (
    "the dependencies are not installed: run `moon check --target native --deny-warn` "
    "(the DEPENDENCIES stage of the gate) once, then this stage again"
)


def count_panic_tests(text: str) -> int:
    """The number of test blocks of a source text whose name starts with `panic`."""
    return len(PANIC_TEST.findall(text))


def panic_packages(root: Path = ROOT) -> dict[str, int]:
    """(touches files) package name -> number of panic-named tests, for the packages that have
    any, found by reading every `.mbt` file under the source directories of the modules."""
    found: dict[str, int] = {}
    for module, source in MODULES:
        base = root / source
        for path in sorted(base.rglob("*.mbt")):
            count = count_panic_tests(path.read_text(encoding="utf-8"))
            if count:
                relative = path.parent.relative_to(base).as_posix()
                package = module if relative == "." else f"{module}/{relative}"
                found[package] = found.get(package, 0) + count
    return found


def command(packages: Iterable[str], jobs: int) -> tuple[str, ...]:
    return (
        "sh", WRAPPER, "test", "--target", "wasm-gc", "--deny-warn", "--frozen",
        "--jobs", str(jobs), "-p", *sorted(packages), "-f", "panic*",
    )


def judge(status: int, output: str, expected: int) -> tuple[int, str]:
    """(exit status, why) of the run: a pass needs exit 0, no `not found` warning, no failed test and
    exactly `expected` tests in the `Total tests` lines (moon exits 0 when nothing is selected)."""
    if status != 0:
        hint = f": {INSTALL_HINT}" if FROZEN_FAILURE.search(output) else ""
        return status, f"moon exited {status}{hint}"
    if NOT_FOUND.search(output):
        return 1, f"moon warned: {NOT_FOUND.search(output).group(0)}"  # type: ignore[union-attr]
    totals = [tuple(int(part) for part in line) for line in TOTAL_TESTS.findall(output)]
    if not totals:
        return 1, "moon printed no `Total tests` line"
    if any(failed or passed != total for total, passed, failed in totals):
        return 1, "moon reports failed panic tests"
    ran = sum(total for total, _, _ in totals)
    if ran != expected:
        return 1, f"moon ran {ran} panic tests, the sources hold {expected}"
    return 0, ""


def run_moon(packages: Iterable[str], jobs: int) -> tuple[int, str]:
    """(touches processes) the exit status and the combined output of the moon command."""
    done = subprocess.run(command(packages, jobs), cwd=ROOT, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    return done.returncode, done.stdout


def main(
    argv: Sequence[str] | None = None,
    discover: Callable[[], Mapping[str, int]] = panic_packages,
    run: Callable[[Iterable[str], int], tuple[int, str]] = run_moon,
) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--jobs", type=int, default=4)
    parser.add_argument("--list", action="store_true", help="print the packages and counts and stop")
    args = parser.parse_args(argv)
    packages = discover()
    expected = sum(packages.values())
    for package, count in sorted(packages.items()):
        print(f"panic tests: {package}: {count}")
    if args.list:
        return 0
    if not expected:
        print("no panic-named test found: the discovery is broken", file=sys.stderr)
        return 1
    returncode, output = run(packages, args.jobs)
    sys.stdout.write(output)
    status, why = judge(returncode, output, expected)
    if status:
        print(f"FAIL: {why}", file=sys.stderr)
        return status
    print(f"PASS: {expected} panic tests abort on wasm-gc")
    return 0


if __name__ == "__main__":
    sys.exit(main())
