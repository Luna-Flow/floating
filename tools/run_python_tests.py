#!/usr/bin/env python3
"""Run the Python tooling tests and fail if one of them writes into the real repository.

A test that writes into `library/`, `tooling/`, `doc/` or `testdata/` of the checkout
it runs in races with the other stages of the quick gate: its `python` lane runs
concurrently with the `moon` lane, and a `moon` command that scans a source tree
while a test creates and deletes a file there fails with "input ... missing"
(#417). Tests must use a temporary directory (every tool function that writes takes
its root as a parameter).

This runner executes every `tools/*_test.py` module (the set `unittest discover -s tools -p
"*_test.py"` finds) in its own process, four modules at a time (`--workers`), and records every
write that goes through `pathlib`, `open`, `os` or `shutil` to a path below a
protected directory, however briefly the file exists; it also compares
`git status --porcelain --ignored` of `library/src` and `tooling/src` before and after
the suite, which catches writes made by a subprocess.

The tree cannot say which process wrote a file, and another stage of the quick gate
writes throwaway sources into the same trees concurrently (the manual examples, the
IEEE smoke; #431). The paths of `tools/generated_paths.py`, the one list of those
files, are therefore left out of the comparison; the in-process recorder does not
leave them out, so a test that writes one itself is still reported. A subprocess of a
test that writes a file with one of those names is the one case that goes unseen.
The cost is a patched write call (microseconds) and two `git status` runs of about
0.05 s.

    run_python_tests.py [directory] [--workers N]

The report of a module that failed is printed after the run, in module order, so it does not
depend on which process finished first.
"""

from __future__ import annotations

import argparse
import builtins
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
from pathlib import Path
from typing import Iterator

from generated_paths import is_generated_path

REPO_ROOT = Path(__file__).resolve().parent.parent
PROTECTED = ("library", "tooling", "doc", "testdata")
GIT_STATUS_PATHS = ("library/src", "tooling/src")


def protected_relative(path: object, root: Path = REPO_ROOT) -> str | None:
    """The path relative to `root` when it lies below a protected directory, else None."""
    try:
        resolved = Path(os.fspath(path)).resolve()  # type: ignore[arg-type]
        relative = resolved.relative_to(root.resolve())
    except (TypeError, ValueError, OSError):
        return None
    return relative.as_posix() if relative.parts and relative.parts[0] in PROTECTED else None


def write_mode(mode: str) -> bool:
    return any(flag in mode for flag in "wax+")


@contextmanager
def record_protected_writes(
    root: Path = REPO_ROOT, protected: tuple[str, ...] = PROTECTED
) -> Iterator[list[str]]:
    """Record the writes below `root/<protected>` made while the context is active."""
    hits: list[str] = []

    def note(path: object, kind: str) -> None:
        relative = protected_relative(path, root)
        if relative is not None and relative.partition("/")[0] in protected:
            hits.append(f"{kind} {relative}")

    originals: list[tuple[object, str, object]] = []

    def patch(owner: object, name: str, make) -> None:
        original = getattr(owner, name)
        originals.append((owner, name, original))
        setattr(owner, name, make(original))

    def path_method(kind: str, index: int = 0):
        def make(original):
            def wrapper(self, *args, **kwargs):
                note(self, kind)
                return original(self, *args, **kwargs)

            return wrapper

        return make

    def function(kind: str, positions: tuple[int, ...] = (0,)):
        def make(original):
            def wrapper(*args, **kwargs):
                # A name relative to a directory descriptor (what `shutil.rmtree`
                # does internally) is not a path of the checkout.
                if kwargs.get("dir_fd") is not None:
                    return original(*args, **kwargs)
                for position in positions:
                    if position < len(args):
                        note(args[position], kind)
                return original(*args, **kwargs)

            return wrapper

        return make

    for name in ("write_text", "write_bytes", "touch", "mkdir", "unlink", "rmdir", "rename", "replace"):
        patch(Path, name, path_method(f"Path.{name}"))
    for name, positions in (
        ("mkdir", (0,)),
        ("makedirs", (0,)),
        ("remove", (0,)),
        ("unlink", (0,)),
        ("rename", (0, 1)),
        ("replace", (0, 1)),
        ("rmdir", (0,)),
    ):
        patch(os, name, function(f"os.{name}", positions))
    for name, positions in (
        ("copy", (1,)),
        ("copy2", (1,)),
        ("copyfile", (1,)),
        ("copytree", (1,)),
        ("move", (0, 1)),
        ("rmtree", (0,)),
    ):
        patch(shutil, name, function(f"shutil.{name}", positions))

    real_open = builtins.open

    def recording_open(file, mode="r", *args, **kwargs):  # noqa: ANN001
        if isinstance(file, (str, os.PathLike)) and write_mode(mode):
            note(file, "open")
        return real_open(file, mode, *args, **kwargs)

    originals.append((builtins, "open", real_open))
    builtins.open = recording_open  # type: ignore[assignment]
    try:
        yield hits
    finally:
        for owner, name, original in reversed(originals):
            setattr(owner, name, original)


def status_difference(before: str, after: str) -> list[str]:
    """Entries of `git status --porcelain` that differ, without the generated sources."""

    def entries(status: str) -> set[str]:
        return {
            line
            for line in status.splitlines()
            if line.strip() and not is_generated_path(line[3:])
        }

    first, second = entries(before), entries(after)
    return sorted(f"- {line}" for line in first - second) + sorted(f"+ {line}" for line in second - first)


def git_status(root: Path = REPO_ROOT, paths: tuple[str, ...] = GIT_STATUS_PATHS) -> str:
    result = subprocess.run(
        ["git", "status", "--porcelain", "--untracked-files=all", "--ignored", "--", *paths],
        cwd=root,
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        check=False,
    )
    return result.stdout if result.returncode == 0 else ""


def skip_summary(skipped: list[tuple[object, str]]) -> list[str]:
    """One line per skip reason with the count, so that a skipped check is visible in the output."""
    reasons: dict[str, int] = {}
    for _, reason in skipped:
        reasons[reason] = reasons.get(reason, 0) + 1
    lines = [f"run_python_tests: {len(skipped)} tests skipped" + (":" if skipped else "")]
    lines += [f"  {count} x {reason}" for reason, count in sorted(reasons.items())]
    return lines


# The modules that dominate the suite (kernel and interval oracle digests, 6 to 10 s each) start
# first, so the shortest queue tail is made of small modules.
SLOW_FIRST = ("kernel_oracle_test", "interval_literal_oracle_test")
DEFAULT_WORKERS = max(1, min(4, os.cpu_count() or 1))


def test_modules(start: Path) -> list[str]:
    """The test modules of a directory (`*_test.py`), the slow ones first, then by name."""
    names = sorted(path.stem for path in start.glob("*_test.py"))
    return sorted(names, key=lambda name: (name not in SLOW_FIRST, name))


def run_module(start: Path, module: str, root: Path, result_file: Path) -> int:
    """Worker: run one test module in this process with the write recorder; the counts, skip
    reasons and recorded writes go to `result_file` as JSON, the unittest report to stderr."""
    sys.path.insert(0, str(start))
    with record_protected_writes(root) as hits:
        suite = unittest.defaultTestLoader.loadTestsFromName(module)
        result = unittest.TextTestRunner(stream=sys.stderr, verbosity=0).run(suite)
    result_file.write_text(
        json.dumps(
            {
                "tests": result.testsRun,
                "ok": result.wasSuccessful(),
                "skipped": [reason for _, reason in result.skipped],
                "hits": sorted(set(hits)),
            }
        ),
        encoding="utf-8",
    )
    return 0


def run_sharded(start: Path, root: Path, workers: int) -> tuple[int, list[str], dict[str, list[str]]]:
    """Run every test module of `start` in its own process, `workers` at a time. Returns the
    number of tests, the skip reasons, and the report text of each module that failed."""
    modules = test_modules(start)
    results: dict[str, dict] = {}
    reports: dict[str, str] = {}
    with tempfile.TemporaryDirectory() as scratch:

        def one(module: str) -> None:
            result_file = Path(scratch) / f"{module}.json"
            process = subprocess.run(
                [sys.executable, str(Path(__file__).resolve()), "--worker", module,
                 "--start", str(start), "--root", str(root), "--result", str(result_file)],
                cwd=root,
                text=True,
                errors="replace",
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                check=False,
            )
            try:
                results[module] = json.loads(result_file.read_text(encoding="utf-8"))
            except (OSError, ValueError):
                results[module] = {"tests": 0, "ok": False, "skipped": [], "hits": []}
                reports[module] = f"the worker for {module} gave no result (exit {process.returncode})\n{process.stdout}"
                return
            if process.returncode != 0 or not results[module]["ok"]:
                results[module]["ok"] = False
                reports[module] = process.stdout

        with ThreadPoolExecutor(max_workers=max(1, workers)) as pool:
            list(pool.map(one, modules))
    tests = sum(item["tests"] for item in results.values())
    skipped = [reason for item in results.values() for reason in item["skipped"]]
    hits: dict[str, list[str]] = {name: item["hits"] for name, item in results.items() if item["hits"]}
    return tests, skipped, {"reports": reports, "hits": hits}  # type: ignore[return-value]


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("start", nargs="?", help="directory of the *_test.py files (default: tools)")
    parser.add_argument("--workers", type=int, default=DEFAULT_WORKERS, help="test processes at a time")
    parser.add_argument("--root", type=Path, default=REPO_ROOT, help="the repository to guard (tests of the runner)")
    parser.add_argument("--worker", help="internal: run one test module")
    parser.add_argument("--start", dest="start_option", help="internal")
    parser.add_argument("--result", type=Path, help="internal")
    args = parser.parse_args(sys.argv[1:] if argv is None else argv)
    root: Path = args.root
    if args.worker:
        return run_module(Path(args.start_option), args.worker, root, args.result)
    start = Path(args.start) if args.start else root / "tools"
    started = time.monotonic()
    before = git_status(root)
    tests, skipped, extra = run_sharded(start, root, args.workers)
    after = git_status(root)
    reports: dict[str, str] = extra["reports"]  # type: ignore[assignment]
    hits: dict[str, list[str]] = extra["hits"]  # type: ignore[assignment]
    for module in sorted(reports):  # a stable order, whatever finished first
        print(f"=== {module}\n{reports[module].rstrip()}", file=sys.stderr)
    print(
        f"Ran {tests} tests in {time.monotonic() - started:.1f}s "
        f"({len(test_modules(start))} modules, {args.workers} workers)",
        file=sys.stderr,
    )
    print("\n".join(skip_summary([(None, reason) for reason in skipped])), file=sys.stderr)
    status = 1 if reports else 0
    if hits:
        print("run_python_tests: tests wrote into the real repository (use a temporary directory):", file=sys.stderr)
        for module in sorted(hits):
            for line in hits[module]:
                print(f"  {line}  ({module})", file=sys.stderr)
        status = 1
    difference = status_difference(before, after)
    if difference:
        print("run_python_tests: the content of library/src or tooling/src changed during the tests:", file=sys.stderr)
        for line in difference:
            print(f"  {line}", file=sys.stderr)
        status = 1
    return status


if __name__ == "__main__":
    raise SystemExit(main())
