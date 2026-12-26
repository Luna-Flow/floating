#!/usr/bin/env python3
"""Semantic mutation audit: which test fails when a rule of the library is broken?

A mutant is a named site (a text that occurs exactly once in a source file) and its
replacement, applied the way `verify_mutation.py` applies its mutations, but the question is
different: does a test fail? The mutants are committed data, one JSON file per package in
`tools/mutants/` (`binary`, `decimal`, `decimal_gda`, `interval`, `certified`), each with the
obligation it threatens, the tests expected to kill it and a note on why it is valid. The
accepted survivors (a mutant no test kills; an argument and the condition to look again, and
either a proposal `pending approval`, which the strict gate does NOT count as accepted, or an
acceptance by a named person with the place of the approval) are in
`tools/mutants/accepted_survivors.json`.

A mutant is applied ONLY in a scratch git worktree (by default under `/private/tmp`, never
inside this checkout or the main checkout), run through `moon test` on the chosen test files
and restored in a `finally`. `check` reads the committed sources and changes nothing.

Statuses of a mutant: KILLED, SURVIVED, PROVEN_EQUIVALENT (only from a registry argument),
INVALID (the site does not occur exactly once, or nothing changes), BUILD_FAILURE (never a
kill), TIMEOUT (a kill only for a mutant whose declared kill is a termination or resource
test), INFRASTRUCTURE_FAILURE, UNRESOLVED (some column not executed or inconclusive).
Cells of the matrix: KILLED, SURVIVED, NOT_EXECUTED (never SURVIVED), TIMEOUT, INCONCLUSIVE,
BUILD_FAILURE, INFRASTRUCTURE_FAILURE.

    semantic_mutation.py check [--touched BASE]      registry sound; with BASE (the gate) only the mutants
                                                     of files that differ from BASE must still match
    semantic_mutation.py check --moved-report        the nightly: every moved site listed, not a failure
    semantic_mutation.py repin ID [--site-file F --replacement-file G]  where a moved site went; rewrite it
    semantic_mutation.py list [selection]            the selected mutants
    semantic_mutation.py run  [selection] [--out F]  run them (heavy; see below)
    semantic_mutation.py report F.json [--cuts]      table and cuts of a JSON report

Schema mode (`run --schema`): instead of one build per mutant, the sites of a batch of mutants are
rewritten once, in the scratch worktree, into the function that holds them: the body becomes
`if @mutant_switch.active(N) { <body with mutant N> } else { <original body> }`, a small package
`library/src/internal/mutant_switch` reads the environment variable FLOATING_MUTANT once, the batch
is built once and each mutant runs its columns with only its own switch on. A mutant whose site is
not inside a plain function body (a type, a constant, a test file, an extern), whose file or site
is not usable, or whose variant does not compile in the batch falls back, automatically and listed,
to the one-build-per-mutant path above, which then decides its status as before. Statuses,
acceptance and every rerun are the same in both paths.

Selection: `--package P`, `--family TEXT`, `--id ID`, `--source TEXT`, `--limit N`, and
`--touched RANGE`: only the mutants whose site lines a `git diff -U0 RANGE` touches (for the
PR gates; `--touched-level file` takes the mutants of every touched file, `--also-test-changes`
adds the mutants whose expected test files the diff touches). Columns of a run: `expected` (the
tests the registry names, the default), `package` (every test file of those packages), or
`--column PATH[::NAME-GLOB]` (repeatable); `--matrix` runs every column (the default stops at
the first kill and marks the rest NOT_EXECUTED).

`run` creates (or reuses, when clean and on the revision) a scratch worktree, takes one heavy
slot of the scheduler for the whole run (`--scheduler hold`; `per-run` wraps every `moon test`,
so the time limit counts the wait for a slot; `none` is for the tool's own tests) and takes a
lock in the worktree: one writer per worktree. Time limits: `--test-timeout` per test run,
`--mutant-timeout` per mutant. Never run the whole registry from a gate: the matrix is a
campaign (night, `--matrix`).

Exit status of `run`: 0 the audit executed (and, with `--strict`, acceptance passed); 1 it executed
and `--strict` acceptance failed; 2 it did not execute (an empty selection without `--allow-empty`,
a malformed registry, an unusable scratch worktree). `--strict` is the acceptance gate: every
mutant must be KILLED (with a failing test; a timeout only for a termination mutant, twice, on an
idle machine, against a baseline that is fast), PROVEN_EQUIVALENT or an accepted survivor, and no
column may be INCONCLUSIVE, INFRASTRUCTURE_FAILURE or BUILD_FAILURE; INVALID, BUILD_FAILURE, TIMEOUT,
INFRASTRUCTURE_FAILURE, UNRESOLVED and a missing result are never success. Without `--strict` a run
is exploratory: it reports and does not gate. Other commands: 0 held, 1 a problem, 2 unusable.
"""

from __future__ import annotations

import argparse
import contextlib
import dataclasses
import difflib
import fnmatch
import json
import os
import re
import shlex
import signal
import subprocess
import sys
import time
from collections import defaultdict
from collections.abc import Callable, Collection, Iterable, Mapping, Sequence
from pathlib import Path, PurePosixPath
from typing import Any

import benchmark_host as host
from gate_lock import pid_alive
from moon_test_summary import summaries

REPO_ROOT = Path(__file__).resolve().parent.parent
REGISTRY_DIR = REPO_ROOT / "tools" / "mutants"
ACCEPTED_FILE = "accepted_survivors.json"
APPROVERS_FILE = "approvers.json"  # an ALLOW list of the persons who may approve an accepted survivor
HISTORY_FILE = "history.json"  # the append-only record of degradations (tools/mutant_degradation.py)
PACKAGES = ("binary", "decimal", "decimal_gda", "interval", "certified")

KINDS = (  # DESIGN section 5
    "mathematical correctness", "standard conformance", "project-defined contract",
    "representation invariant", "rounding", "flags and exceptions", "error reporting",
    "resource and termination", "backend consistency", "metamorphic property",
    "implementation equivalence", "regression of a named issue",
)
FAMILIES = (  # DESIGN section 6; a family may continue after a colon with a detail
    "rounding", "representation", "exponent and precision", "flags and errors", "interval",
    "certified", "integer kernels", "regression",
)
STATUSES = (
    "KILLED", "SURVIVED", "PROVEN_EQUIVALENT", "INVALID", "BUILD_FAILURE", "TIMEOUT",
    "INFRASTRUCTURE_FAILURE", "UNRESOLVED",
)
CELLS = ("KILLED", "SURVIVED", "NOT_EXECUTED", "TIMEOUT", "INCONCLUSIVE", "BUILD_FAILURE", "INFRASTRUCTURE_FAILURE")
KILL_KINDS = ("assertion", "termination")
PRIORS = ("KILLED", "SURVIVED", "PROVEN_EQUIVALENT", "TIMEOUT", "BUILD_FAILURE", "unknown")
TEST_ARGUMENTS = ("--target", "native", "--frozen")  # the native quick gate minus --deny-warn
TEST_FILE = re.compile(r"(_wbtest\.mbt|_test\.mbt|\.mbt\.md)$")

# ---------------------------------------------------------------------------------------
# Pure part: the registry
# ---------------------------------------------------------------------------------------


@dataclasses.dataclass(frozen=True)
class Column:
    """One test run: a package directory, optionally one file, optionally a name glob."""

    path: str  # repository relative: a directory or a test file
    glob: str | None = None
    target: str = "native"  # "wasm-gc" for the panic columns (see `panic_columns`)

    @property
    def key(self) -> str:
        base = self.path if self.glob is None else f"{self.path}::{self.glob}"
        return base if self.target == "native" else f"{base}@{self.target}"

    @property
    def module(self) -> str:
        return self.path.split("/", 1)[0]

    def moon_arguments(self) -> list[str]:
        """The arguments of `moon test` for this column, run in the module directory."""
        relative = self.path.split("/", 1)[1] if "/" in self.path else "."
        arguments = [relative]
        if self.glob is not None:
            arguments += ["-f", self.glob]
        return arguments


def parse_column(text: str) -> Column:
    path, sep, glob = text.partition("::")
    return Column(path, glob if sep else None)


@dataclasses.dataclass(frozen=True)
class Equivalence:
    scope: str  # "proven": equal on every input; "conditional": equal under the stated condition
    argument: str


@dataclasses.dataclass(frozen=True)
class Mutant:
    id: str
    package: str
    family: str
    file: str
    site: str
    replacement: str
    obligation: str
    obligation_kind: str
    expected_tests: tuple[str, ...]
    validity: str
    source: str
    kill_kind: str = "assertion"
    prior: str = "unknown"
    equivalence: Equivalence | None = None

    def columns(self) -> list[Column]:
        return [parse_column(t) for t in self.expected_tests]

    @property
    def family_group(self) -> str:
        return self.family.split(":", 1)[0].strip()


MUTANT_FIELDS = {
    "id", "family", "file", "site", "replacement", "obligation", "obligation_kind",
    "expected_tests", "validity", "source", "kill_kind", "prior", "equivalence",
}


def source_path_ok(path: str) -> bool:
    """A mutant edits a source of a module, never a path outside the scratch worktree (an absolute
    path starts with "/" as its first part and so is not under library/src or tooling/src)."""
    p = PurePosixPath(path)
    return ".." not in p.parts and len(p.parts) > 3 and p.parts[:2] in (("library", "src"), ("tooling", "src"))


def parse_mutant(raw: Mapping[str, Any], package: str) -> tuple[Mutant | None, list[str]]:
    """A mutant from its JSON object, with every problem of the object (the id names it)."""
    name = str(raw.get("id", "?"))
    problems: list[str] = []
    unknown = sorted(set(raw) - MUTANT_FIELDS)
    if unknown:
        problems.append(f"{name}: unknown fields {unknown}")
    for field in ("id", "family", "file", "site", "replacement", "obligation", "obligation_kind", "validity", "source"):
        if not isinstance(raw.get(field), str) or (field != "replacement" and not raw.get(field)):
            problems.append(f"{name}: field '{field}' must be a non-empty string")
    tests = raw.get("expected_tests")
    if not isinstance(tests, list) or not tests or not all(isinstance(t, str) and t for t in tests):
        problems.append(f"{name}: 'expected_tests' must be a non-empty list of strings")
    if len(problems) > (1 if unknown else 0):  # a structural problem: nothing below can be read
        return None, problems
    if raw["family"].split(":", 1)[0].strip() not in FAMILIES:
        problems.append(f"{name}: family '{raw['family']}' does not start with one of {FAMILIES}")
    if raw["obligation_kind"] not in KINDS:
        problems.append(f"{name}: obligation_kind '{raw['obligation_kind']}' is not one of {KINDS}")
    kill_kind = raw.get("kill_kind", "assertion")
    if kill_kind not in KILL_KINDS:
        problems.append(f"{name}: kill_kind must be one of {KILL_KINDS}")
    prior = raw.get("prior", "unknown")
    if prior not in PRIORS:
        problems.append(f"{name}: prior must be one of {PRIORS}")
    if not source_path_ok(raw["file"]):
        problems.append(f"{name}: file '{raw['file']}' must be relative, without '..', under library/src or tooling/src")
    if raw["site"] == raw["replacement"]:
        problems.append(f"{name}: the replacement equals the site")
    if raw["site"] == "":
        problems.append(f"{name}: an empty site is not allowed (a mutant replaces text)")
    if not raw["id"].startswith(package + "-"):
        problems.append(f"{name}: the id of a mutant of '{package}' starts with '{package}-'")
    equivalence = None
    eq = raw.get("equivalence")
    if eq is not None:
        if not isinstance(eq, dict) or set(eq) != {"scope", "argument"} or eq["scope"] not in ("proven", "conditional") or not str(eq["argument"]).strip():
            problems.append(f"{name}: equivalence must be {{scope: proven|conditional, argument: non-empty text}}")
        else:
            equivalence = Equivalence(eq["scope"], eq["argument"])
    if prior == "PROVEN_EQUIVALENT" and (equivalence is None or equivalence.scope != "proven"):
        problems.append(f"{name}: prior PROVEN_EQUIVALENT needs a 'proven' equivalence argument")
    tests = list(raw["expected_tests"])
    for text in tests:
        column = parse_column(text)
        if column.module not in ("library", "tooling") or "/" not in column.path:
            problems.append(f"{name}: expected test '{text}' must start with library/ or tooling/")
    if problems:
        return None, problems
    return Mutant(
        raw["id"], package, raw["family"], raw["file"], raw["site"], raw["replacement"], raw["obligation"],
        raw["obligation_kind"], tuple(tests), raw["validity"], raw["source"], kill_kind, prior, equivalence,
    ), []


def parse_registry_file(data: Mapping[str, Any], expected_package: str) -> tuple[list[Mutant], list[str]]:
    if data.get("package") != expected_package:
        return [], [f"'package' is {data.get('package')!r}, the file is for {expected_package!r}"]
    raws = data.get("mutants")
    if not isinstance(raws, list):
        return [], ["'mutants' must be a list"]
    mutants: list[Mutant] = []
    problems: list[str] = []
    for raw in raws:
        mutant, found = parse_mutant(raw, expected_package)
        problems += found
        if mutant is not None:
            mutants.append(mutant)
    return mutants, problems


ACCEPTED_STATUS = "accepted"
PENDING_STATUS = "pending approval"
# Words that name an automated role: such an author or reviewer can propose an acceptance, never
# give one. The approver of an accepted survivor is a person, and the entry points at where the
# person wrote the approval.
# The real control of an acceptance is the maintainer's review of the pull request that edits
# `accepted_survivors.json` or `approvers.json`: this code cannot know who a person is. It makes the
# edit deliberate: an approver must be an entry of `approvers.json` (an allow list, empty until the
# maintainer adds a person), and the reference must be an existing repository file or a pull request
# or issue of this repository. The deny list below is a second guard for a list entry that names a role.
APPROVAL_LINK = re.compile(r"^https://github\.com/Luna-Flow/floating/(pull|issues)/[0-9]+(#[A-Za-z0-9_-]+)?\Z")
AUTOMATED_ROLE = re.compile(r"(?i:\b(manager|session|claude|agent|assistant|worker|reviewer|bot|llm|gpt|d[0-9]+|model)\b)|\bAI\b")


@dataclasses.dataclass(frozen=True)
class Accepted:
    """A survivor that no test kills. `pending approval` is a proposal (an argument somebody wrote):
    the strict gate counts it as NOT accepted. `accepted` needs a person (`approved_by`), the place
    of the approval (`approval_reference`, a link or a repository path) and its date."""

    mutant: str
    argument: str
    look_again: str
    status: str = PENDING_STATUS
    proposed_by: str = ""
    proposed_on: str = ""
    approved_by: str = ""
    approval_reference: str = ""
    approved_on: str = ""
    note: str = ""

    @property
    def formal(self) -> bool:
        return self.status == ACCEPTED_STATUS


def accepted_ids(accepted: Sequence[Accepted]) -> set[str]:
    """The mutants whose survival is formally accepted (pending proposals are not)."""
    return {a.mutant for a in accepted if a.formal}


def parse_approvers(data: Mapping[str, Any]) -> tuple[list[str], list[str]]:
    """The allowed approver identities (names and logins) of `approvers.json`, and its problems."""
    names: list[str] = []
    problems: list[str] = []
    for entry in data.get("approvers", []):
        if not isinstance(entry, dict) or set(entry) - {"name", "github"} or not str(entry.get("name", "")).strip():
            problems.append(f"approver {entry!r}: must be {{name, github?}} with a name")
            continue
        if AUTOMATED_ROLE.search(f"{entry['name']} {entry.get('github', '')}"):
            problems.append(f"approver {entry['name']!r}: names an automated role")
            continue
        names += [str(entry["name"]), *([str(entry["github"])] if entry.get("github") else [])]
    return names, problems


def parse_accepted(
    data: Mapping[str, Any], approvers: Sequence[str] = (), exists: Callable[[str], bool] = lambda path: False
) -> tuple[list[Accepted], list[str]]:
    """The entries of the accepted-survivor file. `approvers` is the allow list (an `accepted` entry
    whose approved_by is not on it is refused); `exists` says whether a repository path exists."""
    problems: list[str] = []
    out: list[Accepted] = []
    known = {"mutant", "argument", "look_again", "status", "proposed_by", "proposed_on", "approved_by", "approval_reference", "approved_on", "note"}
    for raw in data.get("accepted", []):
        name = raw.get("mutant", "?")
        status = raw.get("status")
        if status not in (ACCEPTED_STATUS, PENDING_STATUS):
            problems.append(f"accepted survivor {name}: status must be '{ACCEPTED_STATUS}' or '{PENDING_STATUS}', not {status!r}")
            continue
        required = ["mutant", "argument", "look_again"] + (["approved_by", "approval_reference", "approved_on"] if status == ACCEPTED_STATUS else ["proposed_by", "proposed_on"])
        missing = [f for f in required if not str(raw.get(f, "")).strip()]
        unknown = sorted(set(raw) - known)
        if unknown:
            problems.append(f"accepted survivor {name}: unknown fields {unknown}")
        if missing:
            problems.append(f"accepted survivor {name}: missing {missing}")
            continue
        if status == PENDING_STATUS and any(str(raw.get(f, "")).strip() for f in ("approved_by", "approval_reference", "approved_on")):
            problems.append(f"accepted survivor {name}: a pending entry carries approval fields; approve it by changing its status")
            continue
        if status == ACCEPTED_STATUS:
            if AUTOMATED_ROLE.search(str(raw["approved_by"])):
                problems.append(f"accepted survivor {name}: approved_by {raw['approved_by']!r} names an automated role; an approval is a person's")
                continue
            if str(raw["approved_by"]) not in approvers:
                problems.append(f"accepted survivor {name}: approved_by {raw['approved_by']!r} is not on the allow list {APPROVERS_FILE} (a person the maintainer has listed)")
                continue
            reference = str(raw["approval_reference"])
            local = reference.split("#", 1)[0]
            if not (APPROVAL_LINK.match(reference) or (".." not in local.split("/") and not local.startswith("/") and exists(local))):
                problems.append(f"accepted survivor {name}: approval_reference must be an existing file of this repository or a github.com/Luna-Flow/floating pull request or issue URL, not {reference!r}")
                continue
        out.append(Accepted(**{f: str(raw.get(f, "")) for f in known}))
    return out, problems


def registry_problems(mutants: Sequence[Mutant], accepted: Sequence[Accepted]) -> list[str]:
    """Cross-file rules: unique ids; accepted survivors name a mutant and are not equivalent."""
    problems: list[str] = []
    seen: dict[str, int] = defaultdict(int)
    for m in mutants:
        seen[m.id] += 1
    problems += [f"{i}: the id occurs {n} times" for i, n in sorted(seen.items()) if n > 1]
    by_id = {m.id: m for m in mutants}
    accepted_seen: set[str] = set()
    for a in accepted:
        if a.mutant not in by_id:
            problems.append(f"accepted survivor {a.mutant}: no such mutant")
        elif by_id[a.mutant].equivalence is not None and by_id[a.mutant].equivalence.scope == "proven":  # type: ignore[union-attr]
            problems.append(f"accepted survivor {a.mutant}: it is proven equivalent, not a survivor")
        if a.mutant in accepted_seen:
            problems.append(f"accepted survivor {a.mutant}: listed twice")
        accepted_seen.add(a.mutant)
    return problems


# ---------------------------------------------------------------------------------------
# Pure part: sites
# ---------------------------------------------------------------------------------------


def apply_site(text: str, site: str, replacement: str) -> str:
    """The text with the site replaced; the site must occur exactly once (as `verify_mutation`)."""
    count = text.count(site)
    if count != 1:
        raise ValueError(f"the site occurs {count} times, not once")
    return text.replace(site, replacement, 1)


def site_lines(text: str, site: str) -> tuple[int, int] | None:
    """First and last line (1-based, inclusive) of the only occurrence of the site, or None."""
    if text.count(site) != 1:
        return None
    start = text.index(site)
    first = text.count("\n", 0, start) + 1
    return first, first + site.count("\n")


def site_problem(text: str, mutant: Mutant) -> str | None:
    count = text.count(mutant.site)
    if count != 1:
        return f"{mutant.id}: the site occurs {count} times in {mutant.file}, not once"
    return None


HUNK = re.compile(r"^@@ -\d+(?:,\d+)? \+(\d+)(?:,(\d+))? @@")


def parse_diff_hunks(diff: str) -> dict[str, list[tuple[int, int]]]:
    """The lines of the new side that a `git diff -U0` changes, per path, as inclusive ranges.
    A pure deletion touches the two lines around the cut."""
    out: dict[str, list[tuple[int, int]]] = defaultdict(list)
    path: str | None = None
    for line in diff.splitlines():
        if line.startswith("+++ "):
            target = line[4:].split("\t")[0]
            path = None if target == "/dev/null" else (target[2:] if target.startswith("b/") else target)
            if path is not None:
                out.setdefault(path, [])
        elif line.startswith("--- "):
            continue
        else:
            m = HUNK.match(line)
            if m and path is not None:
                start = int(m.group(1))
                count = 1 if m.group(2) is None else int(m.group(2))
                out[path].append((start, start + count - 1) if count > 0 else (start, start + 1))
    return dict(out)


def select_touched(
    mutants: Sequence[Mutant],
    read: Callable[[str], str | None],
    hunks: Mapping[str, Sequence[tuple[int, int]]],
    level: str = "site",
    also_test_changes: bool = False,
) -> list[Mutant]:
    """The mutants whose sites a diff touches. `read` returns a file's text (None if absent)."""
    chosen: list[Mutant] = []
    for m in mutants:
        picked = False
        if m.file in hunks:
            if level == "file":
                picked = True
            else:
                text = read(m.file)
                span = site_lines(text, m.site) if text is not None else None
                if span is not None:
                    picked = any(a <= span[1] and span[0] <= b for a, b in hunks[m.file])
        if not picked and also_test_changes:
            picked = any(c.path in hunks or any(p.startswith(c.path + "/") for p in hunks) for c in m.columns())
        if picked:
            chosen.append(m)
    return chosen


def select(
    mutants: Sequence[Mutant], *, package: str | None = None, family: str | None = None,
    ids: Sequence[str] = (), source: str | None = None, limit: int | None = None,
) -> list[Mutant]:
    out = [
        m for m in mutants
        if (package is None or m.package == package)
        and (family is None or family.lower() in m.family.lower())
        and (not ids or m.id in ids)
        and (source is None or source.lower() in m.source.lower())
    ]
    return out if limit is None else out[:limit]


# ---------------------------------------------------------------------------------------
# Pure part: results
# ---------------------------------------------------------------------------------------


@dataclasses.dataclass(frozen=True)
class MoonResult:
    """What one test run established, from the process and its output together.

    kind: "pass", "fail", "build" (compile error), "none" (no test ran), "timeout", "abnormal" (the
    exit status or a signal contradicts the output), "inconsistent" (the statistics contradict
    themselves or the exit status), "unknown" (no recognisable output, e.g. a scheduler failure)."""

    kind: str
    total: int = 0
    passed: int = 0
    failed: int = 0
    failed_tests: tuple[tuple[str, str], ...] = ()  # (file relative to src/, test name)
    reason: str = ""  # why a run is abnormal, inconsistent or unknown
    exit_status: int | None = None
    term_signal: int | None = None
    timed_out: bool = False
    seconds: float = 0.0


FAILED_TEST = re.compile(r'^\[[^\]]*\] test (\S+?):(\d+) \("(.*)"\) failed', re.M)
COMPILE_ERROR = re.compile(r"^Error: \[\d+\]", re.M)
# A test that aborts (panic, SIGABRT) leaves no totals line, but names the active test.
CRASH = re.compile(r'The test executable exited with signal.*?Active test at executable exit:\s*- (\S+?)/src/(\S+?):(\d+) "(.*)"', re.S)
# Some native runtimes print a panic stack and exit 1 instead of raising
# SIGABRT. The exit code by itself also covers runner failures.
NATIVE_PANIC = re.compile(
    r"^PanicError\n[ \t]+at [^\n]+\n(?:[ \t]+(?:at [^\n]+|\.\.\.)\n)*"
    r"Error: failed to run test for target Native\n\nCaused by:\n"
    r"[ \t]+Failed to run the test: [^\n]+\n"
    r"[ \t]+The test executable exited with exit status: 1\n"
    r"[ \t]+Active test at executable exit:\n"
    r'[ \t]+- [^\n]+/src/(\S+\.mbt):\d+ "([^\n]+)"\s*\Z',
    re.M,
)


def parse_moon_output(output: str, checking: bool = False) -> MoonResult:
    """Classify the text of one `moon test` (or, with `checking`, of `moon check`) alone. Used for
    the text part of `classify_run`; a verdict needs the exit status too."""
    if checking:
        return MoonResult("build" if COMPILE_ERROR.search(output) else ("pass" if "Finished." in output else "unknown"))
    names = tuple(sorted({(m.group(1), m.group(3)) for m in FAILED_TEST.finditer(output)}))
    try:
        totals = summaries(output)
    except ValueError as error:
        return MoonResult("inconsistent", reason=str(error))
    if not totals:
        crash = CRASH.search(output)
        if crash:
            return MoonResult("fail", 1, 0, 1, ((crash.group(2), crash.group(4)),))  # an abort is a failing test
        if output.count("The test executable exited with") == 1 and not COMPILE_ERROR.search(output):
            panic = NATIVE_PANIC.search(output.replace("\r\n", "\n"))
            if panic:
                return MoonResult("fail", 1, 0, 1, ((panic.group(1), panic.group(2)),))
        return MoonResult("build" if COMPILE_ERROR.search(output) else "unknown", reason="no totals line")
    if any(row.executed == 0 for row in totals):
        return MoonResult("none", 0, 0, 0)
    passed = sum(row.passed for row in totals)
    failed = sum(row.failed for row in totals)
    return MoonResult("fail" if failed else "pass", passed + failed, passed, failed, names)


@dataclasses.dataclass(frozen=True)
class ProcessResult:
    """One finished child process: how it ended and what it wrote."""

    exit_status: int | None  # None when a signal ended it or it was killed on timeout
    term_signal: int | None
    timed_out: bool
    seconds: float
    stdout: str
    stderr: str

    @property
    def output(self) -> str:
        return self.stdout + self.stderr


def classify_run(proc: ProcessResult, checking: bool = False) -> MoonResult:
    """The verdict of one run from ALL the evidence: exit status, signal, timeout, and the
    statistics of the output. A pass needs exit status 0 and consistent statistics; anything the
    evidence contradicts is `abnormal` or `inconsistent`, never a pass or a kill."""

    def made(kind: str, parsed: MoonResult, reason: str = "") -> MoonResult:
        return MoonResult(
            kind, parsed.total, parsed.passed, parsed.failed, parsed.failed_tests, reason or parsed.reason,
            proc.exit_status, proc.term_signal, proc.timed_out, proc.seconds,
        )

    parsed = parse_moon_output(proc.output, checking)
    if proc.timed_out:
        return made("timeout", MoonResult("timeout"), "the run exceeded its time limit")
    clean = proc.exit_status == 0
    how = f"exit status {proc.exit_status}, signal {proc.term_signal}"
    if parsed.kind == "inconsistent":
        return made("inconsistent", parsed)
    if parsed.kind == "pass":
        if not clean:
            return made("abnormal", parsed, f"the output reports a pass but the process ended with {how}")
        return made("pass", parsed)
    if parsed.kind == "fail":
        if clean:
            return made("inconsistent", parsed, "failed tests but exit status 0")
        return made("fail", parsed)
    if parsed.kind == "none":
        return made("none", parsed) if clean else made("abnormal", parsed, f"no test ran and the process ended with {how}")
    if parsed.kind == "build":
        return made("inconsistent", parsed, "compile error text but exit status 0") if clean else made("build", parsed)
    return made("abnormal" if proc.term_signal is not None else "unknown", parsed, parsed.reason or f"no recognisable result, {how}")


def termination_confirmed(
    first: MoonResult, second: MoonResult | None, baseline_seconds: float, timeout: float, load: float, cpus: int, ratio: float = 10.0
) -> bool:
    """Whether timeouts are kill evidence for a termination mutant: the run timed out twice, the
    unmutated column took at most `timeout / ratio` (it is not simply slow), and the machine was
    not oversubscribed (load below twice the cpu count). One timeout is never enough."""
    if not first.timed_out or second is None or not second.timed_out:
        return False
    if baseline_seconds <= 0 or baseline_seconds * ratio > timeout:
        return False
    return load < 2 * max(1, cpus)


def kill_repeated(first: MoonResult, again: MoonResult) -> bool:
    """A kill repeats: the rerun fails too and at least one of the same tests fails again."""
    return again.kind == "fail" and bool(set(first.failed_tests) & set(again.failed_tests))


def cell_status(result: MoonResult | None, kill_kind: str, base: MoonResult | None = None, timeout_confirmed: bool = False) -> str:
    """The cell of the matrix for one run of one column, against the unmutated run `base`."""
    if result is None:
        return "NOT_EXECUTED"
    if base is not None:
        if base.kind == "none":  # the selector runs no test even on the unmutated sources
            return "INCONCLUSIVE"
        if base.kind != "pass":
            return "INFRASTRUCTURE_FAILURE"
    if result.kind == "timeout":
        return "KILLED" if kill_kind == "termination" and timeout_confirmed else "TIMEOUT"
    if result.kind == "pass" and base is not None and result.total < base.total:
        return "INCONCLUSIVE"  # fewer tests ran than on the baseline: an incomplete execution is not a survivor
    return {
        "fail": "KILLED", "pass": "SURVIVED", "build": "BUILD_FAILURE", "none": "INCONCLUSIVE",
        "abnormal": "INFRASTRUCTURE_FAILURE", "inconsistent": "INFRASTRUCTURE_FAILURE", "unknown": "INFRASTRUCTURE_FAILURE",
    }[result.kind]


def mutant_status(mutant: Mutant, applied: bool, cells: Sequence[str]) -> str:
    """The status of a mutant from its cells. SURVIVED needs every column executed and passed."""
    if not applied:
        return "INVALID"
    if "KILLED" in cells:
        return "KILLED"
    for cell, status in (("BUILD_FAILURE", "BUILD_FAILURE"), ("INFRASTRUCTURE_FAILURE", "INFRASTRUCTURE_FAILURE"), ("TIMEOUT", "TIMEOUT")):
        if cell in cells:
            return status
    if not cells or any(c in ("NOT_EXECUTED", "INCONCLUSIVE") for c in cells):
        return "UNRESOLVED"
    if mutant.equivalence is not None and mutant.equivalence.scope == "proven":
        return "PROVEN_EQUIVALENT"
    return "SURVIVED"


ORACLE_LINE = re.compile(r"^\s*//\s*oracle:\s*([ABCES])\b")
TEST_LINE = re.compile(r'^\s*test\s+"(.*)"\s*\{')
FILE_ORACLE = re.compile(r"^\s*//\s*oracle-file:\s*([ABCES])\b", re.M)


def parse_test_levels(text: str) -> dict[str, str]:
    """The level (first letter of the first listed level) of every test block of a file by name;
    `unknown` when no declaration stands directly above (prose and `as the file` use the file's)."""
    file_level = None
    m = FILE_ORACLE.search("\n".join(text.splitlines()[:60]))
    if m:
        file_level = m.group(1)[0].upper()
    levels: dict[str, str] = {}
    pending: str | None = None
    for line in text.splitlines():
        o = ORACLE_LINE.match(line)
        if o:
            pending = o.group(1)[0].upper()
            continue
        if re.match(r"^\s*//\s*oracle:\s*as the file", line):
            pending = file_level
            continue
        t = TEST_LINE.match(line)
        if t:
            levels[t.group(1)] = pending or file_level or "unknown"
            pending = None
        elif line.strip() and not line.lstrip().startswith("//") and not line.lstrip().startswith("///"):
            pending = None
    return levels


@dataclasses.dataclass(frozen=True)
class Killers:
    """The tests that killed a mutant, as `file::test name` (block precision when moon named it)."""

    tests: tuple[str, ...]
    levels: tuple[str, ...]  # parallel to tests

    @property
    def s_only(self) -> bool:
        return bool(self.levels) and all(level == "S" for level in self.levels)


# ---------------------------------------------------------------------------------------
# Pure part: reports
# ---------------------------------------------------------------------------------------


def killer_sets(results: Sequence[Mapping[str, Any]]) -> dict[str, set[str]]:
    """Mutant id -> the set of killing tests."""
    return {r["id"]: set(r.get("killers", [])) for r in results if r["status"] == "KILLED"}


def status_counts(results: Sequence[Mapping[str, Any]], key: Callable[[Mapping[str, Any]], str]) -> dict[str, dict[str, int]]:
    table: dict[str, dict[str, int]] = {}
    for r in results:
        row = table.setdefault(key(r), {s: 0 for s in STATUSES})
        row[r["status"]] += 1
    return dict(sorted(table.items()))


def report_cuts(results: Sequence[Mapping[str, Any]], accepted: Sequence[Accepted] = ()) -> dict[str, Any]:
    """The cuts of DESIGN section 7 from the per-mutant results of a run."""
    kills = killer_sets(results)
    per_test: dict[str, set[str]] = defaultdict(set)
    for mid, tests in kills.items():
        for t in tests:
            per_test[t].add(mid)
    formal = accepted_ids(accepted)
    pending = {a.mutant for a in accepted if not a.formal}
    only_one = {mid: sorted(t)[0] for mid, t in sorted(kills.items()) if len(t) == 1}
    unique = {t: sorted(m for m in mids if len(kills[m]) == 1) for t, mids in sorted(per_test.items())}
    return {
        "by_package": status_counts(results, lambda r: r["package"]),
        "by_family": status_counts(results, lambda r: r["family"].split(":", 1)[0].strip()),
        "by_obligation": status_counts(results, lambda r: r["obligation_kind"]),
        "killed_by_none": sorted(r["id"] for r in results if r["status"] not in ("KILLED", "PROVEN_EQUIVALENT", "INVALID")),
        "survivors_accepted": sorted(r["id"] for r in results if r["status"] == "SURVIVED" and r["id"] in formal),
        "survivors_pending": sorted(r["id"] for r in results if r["status"] == "SURVIVED" and r["id"] in pending),
        "survivors_unaccepted": sorted(r["id"] for r in results if r["status"] == "SURVIVED" and r["id"] not in formal),
        "killed_by_one_test_only": only_one,
        "tests_with_unique_kills": {t: m for t, m in unique.items() if m},
        "tests_with_kills_but_none_unique": sorted(t for t, m in unique.items() if not m),
        "s_only_kills": sorted(r["id"] for r in results if r["status"] == "KILLED" and r.get("s_only")),
        "contradicted_equivalence": sorted(r["id"] for r in results if r["status"] == "KILLED" and r.get("equivalence_claimed")),
        "prior_changed": sorted(r["id"] for r in results if r.get("prior") not in (None, "unknown") and r["status"] != r["prior"]),
    }


def matrix(results: Sequence[Mapping[str, Any]]) -> dict[str, Any]:
    """Mutant by column, with NOT_EXECUTED kept distinct from SURVIVED."""
    columns = sorted({c for r in results for c in r.get("cells", {})})
    return {"columns": columns, "rows": {r["id"]: {c: r.get("cells", {}).get(c, "NOT_EXECUTED") for c in columns} for r in results}}


def format_counts(title: str, table: Mapping[str, Mapping[str, int]]) -> list[str]:
    used = [s for s in STATUSES if any(row[s] for row in table.values())]
    lines = [f"### {title}", "", "| " + " | ".join([title.split(' ')[-1]] + used + ["total"]) + " |", "| --- | " + " | ".join(["---:"] * (len(used) + 1)) + " |"]
    for name, row in table.items():
        lines.append("| " + " | ".join([name] + [str(row[s]) for s in used] + [str(sum(row.values()))]) + " |")
    return lines + [""]


def format_report(results: Sequence[Mapping[str, Any]], accepted: Sequence[Accepted] = (), meta: Mapping[str, Any] | None = None) -> str:
    cuts = report_cuts(results, accepted)
    lines: list[str] = ["## Semantic mutation report", ""]
    if meta:
        lines += [f"- {k}: {v}" for k, v in meta.items()] + [""]
    lines += ["| mutant | package | status | killers | s_only | seconds |", "| --- | --- | --- | --- | --- | ---: |"]
    for r in results:
        lines.append(
            f"| {r['id']} | {r['package']} | {r['status']} | {'; '.join(r.get('killers', []))[:90]} | {'S' if r.get('s_only') else ''} | {r.get('seconds', 0):.1f} |"
        )
    lines.append("")
    lines += format_counts("by package", cuts["by_package"]) + format_counts("by family", cuts["by_family"]) + format_counts("by obligation kind", cuts["by_obligation"])
    lines += ["### Killed by none", ""] + [f"- {i}" for i in cuts["killed_by_none"]] + [""]
    lines += ["### Survivors: accepted / pending approval / not accepted", "", f"- accepted: {cuts['survivors_accepted']}", f"- pending approval (a proposal, not accepted): {cuts['survivors_pending']}", f"- not accepted: {cuts['survivors_unaccepted']}", ""]
    lines += ["### Killed by one test only", ""] + [f"- {m}: {t}" for m, t in cuts["killed_by_one_test_only"].items()] + [""]
    lines += ["### Tests with unique kills", ""] + [f"- {t}: {m}" for t, m in cuts["tests_with_unique_kills"].items()] + [""]
    lines += ["### Killed only by level S tests (counted as killed, listed apart)", ""] + [f"- {i}" for i in cuts["s_only_kills"]] + [""]
    if cuts["contradicted_equivalence"]:
        lines += ["### Equivalence claim contradicted (killed)", ""] + [f"- {i}" for i in cuts["contradicted_equivalence"]] + [""]
    if cuts["prior_changed"]:
        lines += ["### Status differs from the recorded prior", ""] + [f"- {i}" for i in cuts["prior_changed"]] + [""]
    return "\n".join(lines)


# Exit statuses of `run`: the audit executed and (with --strict) its acceptance passed; the audit
# executed but acceptance failed; the audit did not execute (nothing selected, a registry or a
# scratch worktree problem). A gate needs 0; only 0 and 1 mean that the evidence exists.
EXIT_ACCEPTED = 0
EXIT_REJECTED = 1
EXIT_NOT_EXECUTED = 2
# The WHITELIST: a status that is not here is not acceptable, however it got into a result (a
# new status, a typo, a report of another version).
ACCEPTABLE_STATUSES = ("KILLED", "PROVEN_EQUIVALENT", "SURVIVED")
BLOCKING_STATUSES = ("INVALID", "BUILD_FAILURE", "TIMEOUT", "INFRASTRUCTURE_FAILURE", "UNRESOLVED")  # the statuses `mutant_status` produces besides those
BLOCKING_CELLS = ("INCONCLUSIVE", "INFRASTRUCTURE_FAILURE", "BUILD_FAILURE")


def run_exit_status(strict: bool, reasons: Sequence[str]) -> int:
    """0 for an executed audit, or an accepted strict one; 1 for a strict one with reasons."""
    return EXIT_REJECTED if strict and reasons else EXIT_ACCEPTED


def acceptance(results: Sequence[Mapping[str, Any]], selected_ids: Sequence[str], accepted: Sequence[Accepted] = ()) -> list[str]:
    """Why a run is NOT acceptable (empty list: acceptable). KILLED and PROVEN_EQUIVALENT are
    acceptable, an accepted SURVIVED too; every other status, an empty or incomplete execution, a
    column that ran no test or failed to run (a wrong selector, a broken baseline, a count below
    the baseline) and a kill without a failing test are not. No status turns into another
    non-blocking one: the only ways in are a kill with evidence or a written acceptance."""
    reasons: list[str] = []
    if not selected_ids:
        reasons.append("empty selection: nothing was audited")
    seen = {r["id"] for r in results}
    reasons += [f"{i}: not executed (incomplete execution)" for i in selected_ids if i not in seen]
    formal = accepted_ids(accepted)
    pending = {a.mutant for a in accepted if not a.formal}
    for r in results:
        status = r["status"]
        if status not in ACCEPTABLE_STATUSES:
            reasons.append(f"{r['id']}: " + (status if status in BLOCKING_STATUSES else f"unknown status {status!r}"))
        elif status == "SURVIVED" and r["id"] not in formal:
            reasons.append(f"{r['id']}: " + ("survivor pending approval (a proposal is not an acceptance)" if r["id"] in pending else "unaccepted survivor"))
        elif status == "KILLED" and not r.get("killers"):
            reasons.append(f"{r['id']}: KILLED without a failing test")
        bad = sorted(c for c, s in r.get("cells", {}).items() if s in BLOCKING_CELLS)
        if bad and status in ACCEPTABLE_STATUSES:
            reasons.append(f"{r['id']}: column {bad[0]} is {r['cells'][bad[0]]}")
    return reasons


def format_acceptance(verdict: Mapping[str, Any]) -> str:
    head = f"acceptance ({verdict['mode']}): " + ("PASSED" if verdict["accepted"] else "NOT ACCEPTED")
    if verdict["mode"] == "exploratory":
        head += " (an exploratory run reports and does not gate)"
    return "\n".join([head] + [f"- {r}" for r in verdict["reasons"]])


def accepted_table(accepted: Sequence[Accepted], results: Sequence[Mapping[str, Any]]) -> str:
    status = {r["id"]: r["status"] for r in results}
    lines = ["| mutant | status now | approval | by | reference | condition to look again | argument |", "| --- | --- | --- | --- | --- | --- | --- |"]
    for a in accepted:
        by = a.approved_by if a.formal else f"proposed by {a.proposed_by}"
        lines.append(f"| {a.mutant} | {status.get(a.mutant, 'not run')} | {a.status} | {by} | {a.approval_reference} | {a.look_again} | {a.argument} |")
    return "\n".join(lines)


# ---------------------------------------------------------------------------------------
# Pure part: the scratch worktree and the scheduler command
# ---------------------------------------------------------------------------------------


def same_place(a: Path, b: Path) -> bool:
    """Whether two paths are one directory (`samefile`: a case variant on a case-insensitive file
    system, a link, a bind; paths that do not exist yet compare by their resolved text)."""
    try:
        return os.path.samefile(a, b)
    except OSError:
        return a.resolve() == b.resolve()


def scratch_allowed(scratch: Path, repo_root: Path, main_checkout: Path) -> str | None:
    """Why `scratch` may not be used for mutation, or None. Never the checkout this tool runs
    from, the main checkout, or a place inside either (compared as the same directory, not as
    text)."""
    s = scratch.resolve()
    for name, root in (("this checkout", repo_root.resolve()), ("the main checkout", main_checkout.resolve())):
        if any(same_place(p, root) for p in (s, *s.parents)):
            return f"{scratch} is {name} or inside it: a mutant is applied only in a separate scratch worktree"
        if any(same_place(p, s) for p in root.parents):
            return f"{scratch} contains {name}"
    return None


def slot_command(slot_script: Path, owner: str) -> list[str]:
    return ["sh", str(slot_script), "run", "heavy", owner, "--"]


def with_target(arguments: Sequence[str], target: str) -> list[str]:
    """The arguments with the value of `--target` replaced."""
    out = list(arguments)
    if "--target" in out:
        out[out.index("--target") + 1] = target
    else:
        out += ["--target", target]
    return out


def moon_command(column: Column, arguments: Sequence[str] = TEST_ARGUMENTS) -> list[str]:
    return ["moon", "test", *with_target(arguments, column.target), *column.moon_arguments()]


# A test named `panic ...` passes on the native runner of moon 0.1.20261126 even when it does not
# abort (moonbitlang/core#5043, Luna-Flow/floating#975), so a native run can never be killed by one.
# A column that holds such a test gets one more column that runs only the panic tests on wasm-gc,
# where they are checked. Remove `panic_columns` when core#5043 is fixed.
PANIC_TEST_NAME = re.compile(r'^\s*(?:async\s+)?test\s+"(panic[^"]*)"', re.M)
PANIC_GLOB = "panic*"
PANIC_TARGET = "wasm-gc"
PANIC_RERUN_REASON = f"not killed on native, its panic columns run on {PANIC_TARGET} in one rewritten build"


def panic_test_names(text: str) -> list[str]:
    return PANIC_TEST_NAME.findall(text)


def panic_columns(columns: Sequence[Column], files_of: Callable[[str], Sequence[str]], read: Callable[[str], str | None]) -> list[Column]:
    """The wasm-gc panic columns of the native columns that hold a panic-named test: `files_of(path)`
    lists the `.mbt` files a column path selects (itself for a file, the package files for a
    directory), `read` returns a file text or None. A column with a name glob counts only when the
    glob matches the name of one of its panic tests."""
    out: list[Column] = []
    seen: set[str] = {c.key for c in columns}
    for column in columns:
        if column.target != "native":
            continue
        names = [n for f in files_of(column.path) for n in panic_test_names(read(f) or "")]
        if column.glob is not None:
            names = [n for n in names if fnmatch.fnmatchcase(n, column.glob)]
        extra = Column(column.path, PANIC_GLOB, PANIC_TARGET)
        if names and extra.key not in seen:
            seen.add(extra.key)
            out.append(extra)
    return out


HAS_TEST = re.compile(r"^\s*(async\s+)?test\b", re.M)


def has_tests(text: str) -> bool:
    """Whether a test file declares at least one `test` block (a support or data file, or a README without one, selects no test)."""
    return HAS_TEST.search(text) is not None


def drop_testless(columns: Sequence[Column], read: Callable[[str], str | None]) -> tuple[list[Column], list[str]]:
    """Columns that select no test leave a package run (every mutant would only get INCONCLUSIVE cells and no SURVIVED status).
    A file that cannot be read (it vanished after the selection) is not a test column either. Returns the kept columns and the dropped paths."""
    kept: list[Column] = []
    dropped: list[str] = []
    for column in columns:
        text = read(column.path)
        if text is not None and has_tests(text):
            kept.append(column)
        else:
            dropped.append(column.path)
    return kept, dropped


def package_columns(test_files: Iterable[str], expected: Sequence[Column]) -> list[Column]:
    """Every test file of the package directories of the expected columns (sorted, no repeats)."""
    directories = {c.path if not TEST_FILE.search(c.path) else c.path.rsplit("/", 1)[0] for c in expected}
    names = sorted(f for f in test_files if f.rsplit("/", 1)[0] in directories and TEST_FILE.search(f))
    return [Column(n) for n in names]


# ---------------------------------------------------------------------------------------
# Files and processes
# ---------------------------------------------------------------------------------------


def git(repo: Path, *args: str) -> str:
    done = subprocess.run(["git", *args], cwd=repo, capture_output=True, text=True)
    return done.stdout.strip() if done.returncode == 0 else ""


def main_checkout(repo_root: Path) -> Path:
    common = git(repo_root, "rev-parse", "--path-format=absolute", "--git-common-dir")
    return Path(common).parent if common else repo_root


def load_registry(directory: Path, root: Path | None = None) -> tuple[list[Mutant], list[Accepted], list[str]]:
    root = REPO_ROOT if root is None else root
    mutants: list[Mutant] = []
    problems: list[str] = []
    for package in PACKAGES:
        path = directory / f"{package}.json"
        if not path.exists():
            problems.append(f"{path.name}: missing")
            continue
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
        except json.JSONDecodeError as error:
            problems.append(f"{path.name}: not JSON: {error}")
            continue
        found, errors = parse_registry_file(data, package)
        mutants += found
        problems += [f"{path.name}: {e}" for e in errors]
    extra = sorted(p.name for p in directory.glob("*.json") if p.stem not in PACKAGES and p.name not in (ACCEPTED_FILE, APPROVERS_FILE, HISTORY_FILE))
    problems += [f"{n}: not a registry file of a package {PACKAGES}" for n in extra]
    approvers: list[str] = []
    approvers_path = directory / APPROVERS_FILE
    if approvers_path.exists():
        approvers, errors = parse_approvers(json.loads(approvers_path.read_text(encoding="utf-8")))
        problems += [f"{APPROVERS_FILE}: {e}" for e in errors]
    accepted: list[Accepted] = []
    path = directory / ACCEPTED_FILE
    if path.exists():
        accepted, errors = parse_accepted(json.loads(path.read_text(encoding="utf-8")), approvers, lambda rel: (root / rel).is_file())
        problems += [f"{ACCEPTED_FILE}: {e}" for e in errors]
    problems += registry_problems(mutants, accepted)
    return mutants, accepted, problems


def site_problems(
    root: Path, mutants: Sequence[Mutant], touched: Collection[str] | None = None, changed_ids: Collection[str] = ()
) -> list[str]:
    """Read-only: the sites that no longer occur once and the tests that no longer exist. With
    `touched` (the paths a diff changes) only the mutants of a touched file, naming a touched test
    path, or added or changed in the registry itself (`changed_ids`) are looked at: the author of the diff repairs those in the same change."""
    problems: list[str] = []
    for m in mutants:
        if touched is not None and m.id not in changed_ids and not (m.file in touched or any(path_touched(c.path, touched) for c in m.columns())):
            continue
        path = root / m.file
        if not path.is_file():
            problems.append(f"{m.id}: the file {m.file} does not exist")
        else:
            found = site_problem(path.read_text(encoding="utf-8"), m)
            if found:
                problems.append(found)
        for column in m.columns():
            if not (root / column.path).exists():
                problems.append(f"{m.id}: the expected test {column.path} does not exist")
    return problems


def path_touched(path: str, touched: Collection[str]) -> bool:
    """Whether a changed path is `path` or lies below it (a package directory column)."""
    return path in touched or any(t.startswith(path + "/") for t in touched)


def changed_registry_ids(old: Iterable[Mapping[str, Any]], new: Iterable[Mapping[str, Any]]) -> set[str]:
    """The ids of the mutants that are new or differ (in any field) between two registry states."""
    before = {m.get("id"): m for m in old}
    return {str(m["id"]) for m in new if "id" in m and before.get(m["id"]) != m}


def registry_entries_at(repo: Path, base: str, relative: str) -> list[dict[str, Any]]:
    """The mutants of a registry file as of `base` (empty when the file did not exist there)."""
    done = subprocess.run(["git", "show", f"{base}:{relative}"], cwd=repo, capture_output=True, text=True)
    if done.returncode != 0:
        return []
    return list(json.loads(done.stdout).get("mutants", []))


def changed_ids_since(repo: Path, directory: Path, base: str) -> set[str]:
    """The mutants of the registry in `directory` that this change adds or edits."""
    try:
        relative = directory.resolve().relative_to(repo.resolve()).as_posix()
    except ValueError:
        return set()
    ids: set[str] = set()
    for package in PACKAGES:
        path = directory / f"{package}.json"
        if path.is_file():
            ids |= changed_registry_ids(registry_entries_at(repo, base, f"{relative}/{package}.json"), json.loads(path.read_text(encoding="utf-8")).get("mutants", []))
    return ids


def check_registry(root: Path, directory: Path, touched: Collection[str] | None = None, changed_ids: Collection[str] = ()) -> list[str]:
    """Read-only: the registry is well formed (always, all of it); every site occurs once in
    `root` and the tests exist (for the mutants a diff touches when `touched` is given, else all)."""
    mutants, _, problems = load_registry(directory)
    return problems + site_problems(root, mutants, touched, changed_ids)


def moved_report(root: Path, directory: Path) -> tuple[list[str], list[str]]:
    """(structural problems, moved sites): the nightly report. A moved site is a task, not a failure."""
    mutants, _, structural = load_registry(directory)
    return structural, site_problems(root, mutants)


def changed_paths(repo: Path, base: str) -> set[str] | None:
    """The paths that differ between `base` and the working tree (None if git cannot say)."""
    done = subprocess.run(["git", "diff", "--name-only", base], cwd=repo, capture_output=True, text=True)
    return set(done.stdout.split()) if done.returncode == 0 else None


FULL_CHECK = "FULL"  # the base `tools/ci_base.py` names when the event has no reliable change range


def gate_scope(repo: Path, directory: Path, base: str) -> tuple[bool, set[str] | None, set[str]]:
    """(usable, touched paths, changed registry ids) for a base. FULL means every mutant is
    checked (touched is None); a base that git cannot diff is not usable. Never an empty set by
    fallback."""
    if base == FULL_CHECK:
        return True, None, set()
    touched = changed_paths(repo, base)
    if touched is None:
        return False, None, set()
    return True, touched, changed_ids_since(repo, directory, base)


def gate_base(repo: Path, environ: Mapping[str, str] | None = None) -> str | None:
    """The revision a pull request is compared with: `SEMANTIC_MUTATION_BASE`, else the merge
    base with `origin/main`, else None."""
    environ = os.environ if environ is None else environ
    if environ.get("SEMANTIC_MUTATION_BASE"):
        return environ["SEMANTIC_MUTATION_BASE"]
    return git(repo, "merge-base", "HEAD", "origin/main") or None


def closest_windows(text: str, site: str, count: int = 3) -> list[tuple[int, float, str]]:
    """The places of `text` most like `site` (line number, similarity, the lines): where a moved
    site went."""
    lines = text.splitlines()
    height = max(1, len(site.splitlines()))
    found = []
    for start in range(max(1, len(lines) - height + 1)):
        window = "\n".join(lines[start : start + height])
        found.append((start + 1, difflib.SequenceMatcher(None, site, window).quick_ratio(), window))
    best = sorted(found, key=lambda f: -f[1])[: count * 4]
    best = sorted(best, key=lambda f: -difflib.SequenceMatcher(None, site, f[2]).ratio())[:count]
    return [(n, round(difflib.SequenceMatcher(None, site, w).ratio(), 3), w) for n, _, w in best]


def repin(data: Mapping[str, Any], mutant_id: str, site: str, replacement: str) -> dict[str, Any]:
    """The registry file data with the site and replacement of one mutant replaced."""
    out: dict[str, Any] = json.loads(json.dumps(data))
    hits = [m for m in out["mutants"] if m["id"] == mutant_id]
    if len(hits) != 1:
        raise ValueError(f"{mutant_id}: not in this file")
    hits[0]["site"], hits[0]["replacement"] = site, replacement
    return out


def canonical_json(data: Mapping[str, Any]) -> str:
    return json.dumps(data, indent=1, ensure_ascii=False) + "\n"

# ---------------------------------------------------------------------------------------
# Pure part: mutant schemata (the rewrite of many sites into one program)
# ---------------------------------------------------------------------------------------

SWITCH_ENV = "FLOATING_MUTANT"
SWITCH_DIR = "library/src/internal/mutant_switch"
SWITCH_IMPORT = "Luna-Flow/floating/internal/mutant_switch"
SWITCH_CANARY = 2_000_000_000  # a switch number no mutant has: the self test of the reader
SWITCH_MOON_PKG = 'options(\n  "native-stub": [ "mutant_switch_stub.c" ],\n)\n'
SWITCH_STUB = (
    "#include <stdlib.h>\n\n"
    "/* The selected mutant of this run (FLOATING_MUTANT=<n>, n >= 1), else -1. */\n"
    "int moonbit_floating_mutant_selected(void) {\n"
    f'  const char *text = getenv("{SWITCH_ENV}");\n'
    "  char *end = NULL;\n"
    "  if (text == NULL || *text == '\\0') return -1;\n"
    "  long value = strtol(text, &end, 10);\n"
    "  return (*end == '\\0' && value >= 1 && value <= 2147483647L) ? (int)value : -1;\n"
    "}\n"
)
SWITCH_SOURCE = (
    "///|\n"
    'extern "c" fn selected_ffi() -> Int = "moonbit_floating_mutant_selected"\n\n'
    "///|\n"
    "/// The mutant this run has switched on (read once), or -1.\n"
    "let selected : Int = selected_ffi()\n\n"
    "///|\n"
    "pub fn active(id : Int) -> Bool {\n  selected == id\n}\n\n"
    "///|\n"
    f'test "canary: the reader sees {SWITCH_ENV}" {{\n  inspect(active({SWITCH_CANARY}), content="true")\n}}\n'
)
DECLARATION = re.compile(r"^(?:(?:pub(?:\([a-z]+\))?|priv|async)\s+)*(?:fn|impl)\b")


def switch_numbers(ids: Sequence[str]) -> dict[str, int]:
    """The switch number of each mutant: 1, 2, ... in the given order (0 and -1 mean no mutant)."""
    return {mutant_id: n for n, mutant_id in enumerate(ids, start=1)}


def skip_token(text: str, i: int) -> int | None:
    """The index after the comment, string or character literal that starts at `i`, else None.
    Braces inside them are not code."""
    c = text[i]
    if text.startswith("//", i):
        end = text.find("\n", i)
        return len(text) if end < 0 else end
    if c in "#$" and text.startswith("|", i + 1) and text[text.rfind("\n", 0, i) + 1 : i].strip() == "":
        end = text.find("\n", i)  # a multi-line string line
        return len(text) if end < 0 else end
    if c == '"':
        j = i + 1
        while j < len(text):
            if text[j] == "\\":
                if text.startswith("{", j + 1):
                    j = matching_brace(text, j + 1) + 1  # an interpolation \{...}
                    continue
                j += 2
            elif text[j] == '"':
                return j + 1
            else:
                j += 1
        return len(text)
    if c == "'":
        j = i + 1
        if text.startswith("\\", j):
            j += 2
        end = text.find("'", j)
        return end + 1 if 0 <= end <= j + 12 else None
    return None


def matching_brace(text: str, open_index: int) -> int:
    """The index of the `}` that closes the `{` at `open_index` (the end of the text if none)."""
    depth = 0
    i = open_index
    while i < len(text):
        skipped = skip_token(text, i)
        if skipped is not None:
            i = skipped
            continue
        if text[i] == "{":
            depth += 1
        elif text[i] == "}":
            depth -= 1
            if depth == 0:
                return i
        i += 1
    return len(text)


@dataclasses.dataclass(frozen=True)
class FunctionSpan:
    """A top-level function or impl: where its declaration starts and where its body braces are."""

    start: int  # first character of the declaration line
    open: int  # the `{` of the body
    close: int  # the matching `}`


def enclosing_function(text: str, site_start: int, site_end: int) -> FunctionSpan | None:
    """The top-level `fn` or `impl` whose body contains [site_start, site_end), or None when the site
    is in anything else (a type, a constant, a test, a header, an extern function)."""
    line_start = text.rfind("\n", 0, site_start) + 1
    while True:  # up to the nearest declaration line: a line that starts in column 0
        line_end = text.find("\n", line_start)
        line = text[line_start : len(text) if line_end < 0 else line_end]
        if line and not line[0].isspace() and not line.startswith(("}", ")", "]", "//", "#")):
            break
        if line_start == 0:
            return None
        line_start = text.rfind("\n", 0, line_start - 1) + 1
    if not DECLARATION.match(line):
        return None
    depth = 0
    i = line_start
    while i < site_start:
        skipped = skip_token(text, i)
        if skipped is not None:
            i = skipped
            continue
        c = text[i]
        if c in "([":
            depth += 1
        elif c in ")]":
            depth -= 1
        elif c == "{" and depth == 0:
            close = matching_brace(text, i)
            return FunctionSpan(line_start, i, close) if i < site_start and site_end <= close else None
        elif c == "=" and depth == 0 and text[i + 1 : i + 2] not in ("=", ">") and text[i - 1 : i] not in ("=", "!", "<", ">", "-"):
            return None  # `= "c_name"` or an alias: no body
        i += 1
    return None


@dataclasses.dataclass
class SchemaPlan:
    """The rewrite of a batch: new text per file, the switch number of each mutant that is guarded,
    the mutants that fall back (with the reason) and, per file, the lines of each variant."""

    texts: dict[str, str]
    numbers: dict[str, int]
    fallback: dict[str, str]
    variants: dict[str, list[tuple[int, int, str]]]  # file -> (first line, last line, mutant id) in the new text


def schema_eligibility(text: str | None, mutant: Mutant) -> tuple[FunctionSpan | None, str]:
    """(the function that holds the site, "") when the mutant can be guarded, else (None, reason)."""
    if TEST_FILE.search(mutant.file):
        return None, "a test file"
    if text is None:
        return None, "the file does not exist"
    if text.count(mutant.site) != 1:
        return None, f"the site occurs {text.count(mutant.site)} times"
    start = text.index(mutant.site)
    span = enclosing_function(text, start, start + len(mutant.site))
    if span is None:
        return None, "the site is not inside the body of a function"
    body = text[span.open + 1 : span.close]
    if apply_site(text, mutant.site, mutant.replacement) == text:
        return None, "the replacement changes nothing"
    if mutant.site not in body:
        return None, "the site is not inside the body of a function"
    return span, ""


def plan_schema(read: Callable[[str], str | None], mutants: Sequence[Mutant], excluded: Mapping[str, str] = {}) -> SchemaPlan:
    """Rewrite every guardable mutant into its function. `excluded` maps ids to a reason (a mutant
    whose variant did not compile alone in an earlier round). The numbers follow the order of `mutants`."""
    fallback: dict[str, str] = {}
    groups: dict[tuple[str, int], tuple[FunctionSpan, list[Mutant]]] = {}
    for m in mutants:
        if m.id in excluded:
            fallback[m.id] = excluded[m.id]
            continue
        text = read(m.file)
        span, reason = schema_eligibility(text, m)
        if span is None:
            fallback[m.id] = reason
            continue
        groups.setdefault((m.file, span.start), (span, []))[1].append(m)
    guarded = [m for m in mutants if m.id not in fallback]
    numbers = switch_numbers([m.id for m in guarded])
    texts: dict[str, str] = {}
    variants: dict[str, list[tuple[int, int, str]]] = defaultdict(list)
    for file in sorted({f for f, _ in groups}):
        text = read(file)
        assert text is not None
        pieces: list[str] = []
        cursor = 0
        line = 1  # the line of the end of the text emitted so far

        def emit(piece: str) -> None:
            nonlocal line
            pieces.append(piece)
            line += piece.count("\n")

        for (_, _), (span, members) in sorted((k, v) for k, v in groups.items() if k[0] == file):
            emit(text[cursor : span.open + 1])
            inner = text[span.open + 1 : span.close]
            keyword = "if"
            for m in sorted(members, key=lambda g: numbers[g.id]):
                emit(f"\n  if @mutant_switch.active({numbers[m.id]}) {{" if keyword == "if" else f" else if @mutant_switch.active({numbers[m.id]}) {{")
                body = apply_site(inner, m.site, m.replacement)
                variants[file].append((line, line + body.count("\n"), m.id))
                emit(body + "}")
                keyword = "else if"
            emit(f" else {{{inner}}}\n")
            cursor = span.close
        pieces.append(text[cursor:])
        texts[file] = "".join(pieces)
    return SchemaPlan(texts, numbers, fallback, dict(variants))


def add_switch_import(moon_pkg: str) -> str:
    """The text of a `moon.pkg` with the import of the switch package (once)."""
    if SWITCH_IMPORT in moon_pkg:
        return moon_pkg
    return moon_pkg.rstrip("\n") + f'\n\nimport {{\n  "{SWITCH_IMPORT}",\n}}\n'


ERROR_LOCATION = re.compile(r"(?m)^\s*[╭┌]─\[\s*(?P<path>[^\s\]:]+\.mbt):(?P<line>\d+):(?P<col>\d+)\s*\]")


def attribute_errors(output: str, variants: Mapping[str, Sequence[tuple[int, int, str]]]) -> tuple[set[str], int]:
    """(the mutants whose variant holds a compile error, the number of errors that no variant holds).
    `variants` is keyed by the path relative to the repository root; an error path may be longer."""
    blamed: set[str] = set()
    other = 0
    for m in ERROR_LOCATION.finditer(output):
        path, line = m.group("path"), int(m.group("line"))
        hits = [mid for file, spans in variants.items() if path.endswith(file) or path.endswith(file.split("/", 1)[-1]) for a, b, mid in spans if a <= line <= b]
        if hits:
            blamed.update(hits)
        else:
            other += 1
    if not blamed and not other and COMPILE_ERROR.search(output):
        other = 1  # an error without a location
    return blamed, other



class Lock:
    """One writer per scratch worktree: an exclusive file holding the pid; a dead pid is taken over."""

    def __init__(self, scratch: Path) -> None:
        self.path = scratch / ".semantic_mutation.lock"

    def __enter__(self) -> "Lock":
        for _ in range(2):
            try:
                fd = os.open(self.path, os.O_CREAT | os.O_EXCL | os.O_WRONLY)
            except FileExistsError:
                try:
                    pid = int(self.path.read_text().split()[0])
                except (ValueError, IndexError, FileNotFoundError):
                    pid = 0
                if not pid_alive(pid):
                    self.path.unlink(missing_ok=True)
                    continue
                raise RuntimeError(f"{self.path} is held by a running process: one writer per scratch worktree")
            with os.fdopen(fd, "w") as handle:
                handle.write(f"{os.getpid()} {time.strftime('%Y-%m-%d %H:%M:%S')}\n")
            return self
        raise RuntimeError(f"cannot take {self.path}")

    def __exit__(self, *_: object) -> None:
        self.path.unlink(missing_ok=True)


def run_process(command: Sequence[str], cwd: Path, timeout: float, extra_env: Mapping[str, str] = {}) -> ProcessResult:
    """Run a command in its own process group and report how it ended. The group is killed on
    timeout, on an exception (SIGTERM, Ctrl-C) and after a normal exit (stragglers), by the
    recorded child pid only."""
    # A mutant may leave descendants running even after a normal exit.
    # Refuse it before launch on systems without POSIX group termination.
    if not hasattr(os, "killpg"):
        raise RuntimeError("semantic mutation execution requires POSIX process groups")
    started = time.time()
    env = {k: v for k, v in os.environ.items() if k != SWITCH_ENV}  # a switch is on only when this run says so
    env.update(extra_env)
    proc = subprocess.Popen(command, cwd=cwd, env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, start_new_session=True)

    def kill_group() -> None:
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except (ProcessLookupError, PermissionError):
            pass

    try:
        out, err = proc.communicate(timeout=timeout)
    except subprocess.TimeoutExpired:
        kill_group()
        out, err = proc.communicate()
        return ProcessResult(None, signal.SIGKILL, True, time.time() - started, out or "", err or "")
    except BaseException:  # SIGTERM (SystemExit from the handler), Ctrl-C: stop the child's group, then leave
        kill_group()
        proc.communicate()
        raise
    kill_group()  # background children of a finished run
    code = proc.returncode
    return ProcessResult(None if code < 0 else code, -code if code < 0 else None, False, time.time() - started, out or "", err or "")


@dataclasses.dataclass
class Settings:
    scratch: Path
    scheduler: str  # "hold", "per-run", "none"
    slot_prefix: list[str]
    test_timeout: float
    mutant_timeout: float
    matrix: bool
    build_only: bool = False
    test_arguments: tuple[str, ...] = TEST_ARGUMENTS
    env: Mapping[str, str] = dataclasses.field(default_factory=dict)  # schema mode: {FLOATING_MUTANT: n} of the mutant being run


def run_column(settings: Settings, column: Column) -> MoonResult:
    command = moon_command(column, settings.test_arguments)
    if settings.build_only:  # type check of the whole module, no test run
        command = ["moon", "check", "--target", "native", "--frozen", "--no-mbti"]
    if settings.scheduler == "per-run":
        command = settings.slot_prefix + command
    return classify_run(run_process(command, settings.scratch / column.module, settings.test_timeout, settings.env), settings.build_only)


def native_columns(columns: Sequence[Column]) -> list[Column]:
    return [c for c in columns if c.target == "native"]


def needs_panic_run(columns: Sequence[Column], record: Mapping[str, Any]) -> bool:
    """Whether a schema (native only) record of a mutant must be redone with its panic columns: it has
    some and no test killed it on native (a panic test never kills on native, see `panic_columns`)."""
    return len(native_columns(columns)) != len(columns) and record["status"] != "KILLED"


def warm_columns(chosen: Sequence[Mutant], plans: Mapping[str, Sequence[Column]]) -> set[str]:
    """The columns of termination mutants: their baseline time is measured warm."""
    return {c.key for m in chosen if m.kill_kind == "termination" for c in plans[m.id]}


def baseline(settings: Settings, columns: Iterable[Column], warm: Collection[str] = ()) -> dict[str, MoonResult]:
    """The unmutated run of each column. For the columns in `warm` (those of termination mutants)
    the run is repeated and the faster time kept: the first run includes the build, and the time a
    termination kill is compared with must be the test's own."""
    out: dict[str, MoonResult] = {}
    if settings.build_only:
        return {c.key: MoonResult("pass") for c in columns}  # the baseline type-checked in command_run
    for column in columns:
        if column.key not in out:
            first = run_column(settings, column)
            if column.key in warm and first.kind == "pass":
                second = run_column(settings, column)
                if second.kind == "pass" and second.seconds < first.seconds:
                    first = dataclasses.replace(first, seconds=second.seconds)
            out[column.key] = first
    return out


def run_mutant(settings: Settings, mutant: Mutant, columns: Sequence[Column], base: Mapping[str, MoonResult], levels: Callable[[str], Mapping[str, str]], runner: Callable[[Settings, Column], MoonResult] = run_column, switch: int | None = None) -> dict[str, Any]:
    """Run the columns of one mutant. With `switch` (schema mode) the scratch tree already holds every
    variant and only the switch number selects this mutant; no file is written."""
    started = time.time()
    if switch is not None:
        settings = dataclasses.replace(settings, env={SWITCH_ENV: str(switch)})
    path = settings.scratch / mutant.file
    record: dict[str, Any] = {
        "id": mutant.id, "package": mutant.package, "family": mutant.family, "obligation": mutant.obligation,
        "obligation_kind": mutant.obligation_kind, "prior": mutant.prior, "kill_kind": mutant.kill_kind,
        "equivalence_claimed": mutant.equivalence is not None, "cells": {}, "killers": [], "details": {},
    }
    original = path.read_text(encoding="utf-8") if path.is_file() else None
    applied = False
    mutated: str | None = None
    if switch is not None:
        applied, mutated, original = True, "", ""  # the site was checked when the variant was written
    elif original is not None:
        try:
            mutated = apply_site(original, mutant.site, mutant.replacement)
            applied = mutated != original
        except ValueError as error:
            record["details"]["invalid"] = str(error)
    cells: dict[str, str] = {}
    killers: list[tuple[str, str]] = []
    if applied and mutated is not None and original is not None:
        try:
            if switch is None:
                path.write_text(mutated, encoding="utf-8")
            for column in columns:
                if (not settings.matrix and "KILLED" in cells.values() or settings.build_only and "BUILD_FAILURE" in cells.values()) or time.time() - started > settings.mutant_timeout:
                    cells[column.key] = "NOT_EXECUTED"
                    continue
                result = runner(settings, column)
                confirmed = False
                if result.timed_out and mutant.kill_kind == "termination":  # one timeout is not evidence: rerun once
                    load_before = host.load_average()
                    again = runner(settings, column)
                    load_after = host.load_average()
                    # Without both load readings the timeout cannot prove nontermination.
                    confirmed = bool(load_before and load_after) and termination_confirmed(
                        result, again, base[column.key].seconds, settings.test_timeout, max(load_before[0], load_after[0]), os.cpu_count() or 1,
                    )
                    record["details"][column.key + "#rerun"] = {"timed_out": again.timed_out, "confirmed": confirmed}
                if settings.build_only:  # built: nothing was run, so nothing is SURVIVED
                    status = {"build": "BUILD_FAILURE", "timeout": "TIMEOUT"}.get(result.kind, "NOT_EXECUTED" if result.kind == "pass" else "INFRASTRUCTURE_FAILURE")
                else:
                    status = cell_status(result, mutant.kill_kind, base[column.key], confirmed)
                    if status == "KILLED" and result.kind == "fail":  # one failing run of a flaky test is not a kill: the same test must fail again
                        again = runner(settings, column)
                        if not kill_repeated(result, again):
                            status = "INCONCLUSIVE"
                            record["details"][column.key + "#rerun"] = {"kind": again.kind, "repeated": False}
                cells[column.key] = status
                record["details"][column.key] = {
                    "seconds": round(result.seconds, 2), "total": result.total, "failed": result.failed, "kind": result.kind,
                    "exit_status": result.exit_status, "signal": result.term_signal, "timed_out": result.timed_out, "reason": result.reason,
                    "baseline_total": base[column.key].total,
                }
                if status == "KILLED":
                    if result.failed_tests:
                        killers += [(f"{column.module}/src/{f}", n) for f, n in result.failed_tests]
                    else:
                        killers.append((column.path, "(timeout)"))
        finally:
            if switch is None:
                path.write_text(original, encoding="utf-8")
    record["cells"] = cells
    record["status"] = mutant_status(mutant, applied, list(cells.values()))
    texts = {p: levels(p) for p in {p for p, _ in killers}}
    record["killers"] = sorted(f"{p}::{n}" for p, n in killers)
    record["killer_levels"] = [texts[p].get(n, "unknown") for p, n in sorted(killers)]
    record["s_only"] = record["status"] == "KILLED" and bool(killers) and all(level == "S" for level in record["killer_levels"])
    record["seconds"] = round(time.time() - started, 2)
    return record


class SchemaTree:
    """The scratch worktree with the variants written into it. Every file it touches is saved first
    and put back by `restore` (also on an exception); the switch package it adds is removed."""

    def __init__(self, scratch: Path) -> None:
        self.scratch = scratch
        self.saved: dict[Path, str | None] = {}

    def write(self, relative: str, text: str) -> None:
        path = self.scratch / relative
        if path not in self.saved:
            self.saved[path] = path.read_text(encoding="utf-8") if path.is_file() else None
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")

    def install(self, plan: SchemaPlan) -> None:
        for file, text in plan.texts.items():
            self.write(file, text)
        for directory in sorted({file.rsplit("/", 1)[0] for file in plan.texts}):
            manifest = self.scratch / directory / "moon.pkg"
            if not manifest.is_file():
                raise RuntimeError(f"{directory} has no moon.pkg to import the switch package into")
            self.write(f"{directory}/moon.pkg", add_switch_import(manifest.read_text(encoding="utf-8")))
        self.write(f"{SWITCH_DIR}/moon.pkg", SWITCH_MOON_PKG)
        self.write(f"{SWITCH_DIR}/mutant_switch_stub.c", SWITCH_STUB)
        self.write(f"{SWITCH_DIR}/mutant_switch.mbt", SWITCH_SOURCE)

    def restore(self) -> None:
        for path, old in self.saved.items():
            if old is None:
                path.unlink(missing_ok=True)
            else:
                path.write_text(old, encoding="utf-8")
        self.saved.clear()
        with contextlib.suppress(OSError):
            (self.scratch / SWITCH_DIR).rmdir()

    def __enter__(self) -> "SchemaTree":
        return self

    def __exit__(self, *_: object) -> None:
        self.restore()


def run_check(settings: Settings, module: str = "library") -> ProcessResult:
    command = ["moon", "check", "--target", "native", "--frozen", "--no-mbti"]
    if settings.scheduler == "per-run":
        command = settings.slot_prefix + command
    return run_process(command, settings.scratch / module, settings.mutant_timeout)


MAX_BUILD_ROUNDS = 12


def build_schema(settings: Settings, tree: SchemaTree, chosen: Sequence[Mutant], log: Callable[[str], None] = print) -> tuple[SchemaPlan, dict[str, str]]:
    """Write the variants of `chosen` and type-check the batch. A mutant whose variant does not
    compile leaves the batch (it will run alone, and BUILD_FAILURE there is its own status); the
    others are written again until the batch compiles. When errors outside every variant remain, or
    the rounds run out, nothing is guarded. Returns the plan that is installed in `tree` (empty
    numbers: nothing installed) and the mutants that left, with reasons."""
    read = read_in(settings.scratch)
    left: dict[str, str] = {}
    for n in range(1, MAX_BUILD_ROUNDS + 1):
        tree.restore()
        plan = plan_schema(read, chosen, left)
        if not plan.numbers:
            return plan, {**plan.fallback}
        tree.install(plan)
        done = run_check(settings)
        verdict = classify_run(done, checking=True)
        log(f"schema build round {n}: {len(plan.numbers)} guarded, {len(plan.fallback)} fall back: {verdict.kind} ({done.seconds:.0f}s)")
        if verdict.kind == "pass":
            return plan, {**plan.fallback}
        blamed, other = attribute_errors(done.output, plan.variants)
        if other or not blamed:
            log(f"schema: compile errors outside every variant ({other}); no mutant is guarded:\n{done.output[-1200:]}")
            tree.restore()
            return SchemaPlan({}, {}, {m.id: "the batch does not compile outside the variants" for m in chosen}, {}), {m.id: "the batch does not compile outside the variants" for m in chosen}
        left.update({mid: "its variant does not compile (rerun alone)" for mid in blamed})
    tree.restore()
    reasons = {m.id: "the batch did not compile in the allowed rounds" for m in chosen}
    return SchemaPlan({}, {}, reasons, {}), reasons


def canary_ok(settings: Settings, log: Callable[[str], None] = print) -> bool:
    """The self test of the switch reader: its test passes with FLOATING_MUTANT set to the canary
    number and fails without it. A mutant that survives only because the switch is dead is the one
    thing the equivalence of the two paths could not show for a single mutant."""
    column = Column(SWITCH_DIR)
    on = run_column(dataclasses.replace(settings, env={SWITCH_ENV: str(SWITCH_CANARY)}), column)
    off = run_column(dataclasses.replace(settings, env={}), column)
    log(f"schema canary: switch on {on.kind} ({on.total} tests), switch off {off.kind}")
    return on.kind == "pass" and on.total >= 1 and off.kind == "fail"


def prepare_scratch(scratch: Path, rev: str, repo_root: Path) -> str | None:
    """Create or check the scratch worktree; the problem as text, or None."""
    problem = scratch_allowed(scratch, repo_root, main_checkout(repo_root))
    if problem:
        return problem
    if not scratch.exists():
        done = subprocess.run(["git", "worktree", "add", "--detach", str(scratch), rev], cwd=repo_root, capture_output=True, text=True)
        if done.returncode != 0:
            return f"git worktree add failed: {done.stderr.strip()}"
    want = git(repo_root, "rev-parse", rev)
    have = git(scratch, "rev-parse", "HEAD")
    if want != have:
        return f"{scratch} is on {have[:10] or 'no commit'}, not on {rev} ({want[:10]})"
    if git(scratch, "status", "--porcelain", "--untracked-files=no"):
        q = shlex.quote(str(scratch))
        return (f"{scratch} has uncommitted changes (this tool restores its own edits, so they are not its own; a killed run may have left them). "
                f"Clean it with: git -C {q} checkout -- . && git -C {q} clean -fd -- {SWITCH_DIR}")
    return None


def default_scratch(rev_sha: str) -> Path:
    base = Path("/private/tmp") if Path("/private/tmp").is_dir() else Path(os.environ.get("TMPDIR", "/tmp"))
    return base / f"semantic-mutation-{rev_sha[:10]}"


def read_in(root: Path) -> Callable[[str], str | None]:
    def read(path: str) -> str | None:
        file = root / path
        return file.read_text(encoding="utf-8") if file.is_file() else None

    return read


def test_files_in(root: Path, directories: Iterable[str]) -> list[str]:
    out: list[str] = []
    for d in directories:
        base = root / d
        if base.is_dir():
            out += [f"{d}/{p.name}" for p in base.iterdir() if p.is_file() and TEST_FILE.search(p.name)]
    return sorted(out)


# ---------------------------------------------------------------------------------------
# Command line
# ---------------------------------------------------------------------------------------


def add_selection(parser: argparse.ArgumentParser) -> None:
    parser.add_argument("--package", choices=PACKAGES)
    parser.add_argument("--family")
    parser.add_argument("--id", action="append", default=[])
    parser.add_argument("--ids-file", type=Path, help="mutant ids, one per line")
    parser.add_argument("--source")
    parser.add_argument("--limit", type=int)
    parser.add_argument("--touched", metavar="RANGE", help="a git diff range; select the mutants whose sites it touches")
    parser.add_argument("--touched-level", choices=("site", "file"), default="site")
    parser.add_argument("--also-test-changes", action="store_true")
    parser.add_argument("--registry", type=Path, default=REGISTRY_DIR)


def selected(args: argparse.Namespace, mutants: Sequence[Mutant]) -> list[Mutant]:
    ids = list(args.id) + (args.ids_file.read_text(encoding="utf-8").split() if args.ids_file else [])
    chosen = select(mutants, package=args.package, family=args.family, ids=ids, source=args.source)
    if args.touched:
        diff = git(REPO_ROOT, "diff", "-U0", args.touched)
        chosen = select_touched(chosen, read_in(REPO_ROOT), parse_diff_hunks(diff), args.touched_level, args.also_test_changes)
    return chosen if args.limit is None else chosen[: args.limit]


def command_run(args: argparse.Namespace) -> int:
    mutants, accepted, problems = load_registry(args.registry)
    if problems:
        print("\n".join(problems), file=sys.stderr)
        return EXIT_NOT_EXECUTED
    chosen = selected(args, mutants)
    if not chosen:
        print("no mutant selected" + (" (allowed)" if args.allow_empty else ": the audit was not executed"))
        return EXIT_ACCEPTED if args.allow_empty else EXIT_NOT_EXECUTED
    if args.strict and (args.dry_run or args.baseline_only or args.build_only):
        mode = "--dry-run" if args.dry_run else "--baseline-only" if args.baseline_only else "--build-only"
        print(f"semantic_mutation: --strict with {mode} audits no mutant: not executed (exit 2); use it without --strict", file=sys.stderr)
        return EXIT_NOT_EXECUTED
    rev_sha = git(REPO_ROOT, "rev-parse", args.rev)
    scratch = args.scratch or default_scratch(rev_sha)
    if args.dry_run:
        for m in chosen:
            print(f"{m.id}\t{m.file}\t{', '.join(m.expected_tests)}")
        print(f"{len(chosen)} mutants; scratch {scratch}; scheduler {args.scheduler}")
        return 0
    slot_script = Path(args.slot) if args.slot else main_checkout(REPO_ROOT) / ".tmp" / "sched" / "slot.sh"
    prefix = slot_command(slot_script, args.owner)
    if args.scheduler == "hold" and os.environ.get("SEMANTIC_MUTATION_SLOT_HELD") != "1":
        env = dict(os.environ, SEMANTIC_MUTATION_SLOT_HELD="1")
        return subprocess.run(prefix + [sys.executable, os.path.abspath(sys.argv[0]), *sys.argv[1:]], env=env).returncode
    problem = prepare_scratch(scratch, args.rev, REPO_ROOT)
    if problem:
        print(f"semantic_mutation: {problem}", file=sys.stderr)
        return 2
    fetched = subprocess.run(["moon", "check", "--target", "native", "--no-mbti"], cwd=scratch, capture_output=True, text=True)  # fetches the dependencies; the runs are --frozen
    if fetched.returncode != 0:
        print(f"semantic_mutation: the baseline does not type-check in {scratch}:\n{fetched.stdout[-800:]}{fetched.stderr[-800:]}", file=sys.stderr)
        return 2
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))  # the `finally` of a mutant restores the file
    settings = Settings(scratch, args.scheduler, prefix, args.test_timeout, args.mutant_timeout, args.matrix)
    settings.build_only = args.build_only
    explicit = [parse_column(c) for c in args.column]
    stats: dict[str, Any] = {}
    try:
        with Lock(scratch):
            if args.baseline_only:
                return baseline_report(settings, chosen, explicit, args.columns)
            results = run_all(settings, chosen, explicit, args.columns, args.schema, stats)
    except RuntimeError as error:
        print(f"semantic_mutation: {error}", file=sys.stderr)
        return 2
    meta = report_meta(rev_sha, args.scheduler, stats, args.schema)
    reasons = acceptance(results, [m.id for m in chosen], accepted)
    verdict = {"mode": "strict" if args.strict else "exploratory", "executed": True, "accepted": not reasons, "reasons": reasons}
    out: dict[str, Any] = {"schema": 2, "meta": meta, "results": results, "matrix": matrix(results), "cuts": report_cuts(results, accepted), "acceptance": verdict}
    if args.out:
        args.out.write_text(json.dumps(out, indent=1) + "\n", encoding="utf-8")
    print(format_report(results, accepted, meta))
    print(format_acceptance(verdict))
    return run_exit_status(args.strict, reasons)


def load_text() -> str:
    load = host.load_average()
    return f"{load[0]:.1f}" if load else "unknown"


def report_meta(rev_sha: str, scheduler: str, stats: Mapping[str, Any], schema: bool) -> dict[str, Any]:
    """The `meta` of a report; the package columns left out for want of a test are listed in every mode, the schema stats only with `--schema`."""
    return {
        "revision": rev_sha, "scheduler": scheduler, "load_average_end": [round(x, 2) for x in host.load_average()], "date": time.strftime("%Y-%m-%d %H:%M:%S"),
        "columns_without_tests": list(stats.get("columns_without_tests", [])), **({"schema": dict(stats)} if schema else {}),
    }


def baseline_report(settings: Settings, chosen: Sequence[Mutant], explicit: Sequence[Column] = (), mode: str = "expected") -> int:
    """The unmutated run of every column the selection names: a column that runs no test (a
    selector that matches nothing) or fails is a registry or baseline problem, not a survivor."""
    columns: dict[str, Column] = {}
    left_out: set[str] = set()
    for m in chosen:
        planned, dropped = mutant_columns(settings.scratch, m, explicit, mode)
        columns.update({c.key: c for c in planned})
        left_out.update(dropped)
    if left_out:
        print(f"{len(left_out)} package columns select no test and are left out: {', '.join(sorted(left_out))}", flush=True)
    problems = 0
    for key, column in sorted(columns.items()):
        result = run_column(settings, column)
        problems += result.kind != "pass"
        print(f"{result.kind}\t{result.total} tests\t{result.seconds:.1f}s\t{key}\t{result.reason}", flush=True)
    print(f"{len(columns)} columns, {problems} not passing")
    return 1 if problems else 0


def mutant_columns(scratch: Path, m: Mutant, explicit: Sequence[Column], mode: str) -> tuple[list[Column], list[str]]:
    """The columns a mutant runs and the package columns left out because they select no test."""
    if explicit:
        return list(explicit), []
    expected = m.columns()

    def read(path: str) -> str | None:
        file = scratch / path
        return file.read_text(encoding="utf-8") if file.is_file() else None

    def files_of(path: str) -> list[str]:
        target = scratch / path
        if target.is_dir():
            return sorted(f"{path}/{f.name}" for f in target.glob("*.mbt"))
        return [path] if target.is_file() else []

    if mode != "package":
        return [*expected, *panic_columns(expected, files_of, read)], []
    directories = {c.path if not TEST_FILE.search(c.path) else c.path.rsplit("/", 1)[0] for c in expected}
    known = {e.key for e in expected}
    extra = [c for c in package_columns(test_files_in(scratch, directories), expected) if c.key not in known]

    kept, left_out = drop_testless(extra, read)
    native = list(expected) + kept
    return [*native, *panic_columns(native, files_of, read)], left_out


def run_all(settings: Settings, chosen: Sequence[Mutant], explicit: Sequence[Column], mode: str, schema: bool = False, stats: dict[str, Any] | None = None) -> list[dict[str, Any]]:
    scratch = settings.scratch
    stats = {} if stats is None else stats
    cache: dict[str, Mapping[str, str]] = {}

    def levels(path: str) -> Mapping[str, str]:
        if path not in cache:
            file = scratch / path
            cache[path] = parse_test_levels(file.read_text(encoding="utf-8")) if file.is_file() else {}
        return cache[path]

    dropped: set[str] = set()

    def columns_of(m: Mutant) -> list[Column]:
        columns, left_out = mutant_columns(scratch, m, explicit, mode)
        dropped.update(left_out)
        return columns

    plans = {m.id: columns_of(m) for m in chosen}
    if dropped:
        print(f"{len(dropped)} package columns select no test and are left out: {', '.join(sorted(dropped))}", flush=True)
        stats["columns_without_tests"] = sorted(dropped)
    if settings.build_only:  # one check per module touched by the expected tests
        plans = {m.id: [Column(f"{c.module}/")] for m in chosen for c in m.columns()[:1]}
    warm = warm_columns(chosen, plans)
    done: dict[str, dict[str, Any]] = {}

    def single(m: Mutant, base: Mapping[str, MoonResult]) -> None:
        done[m.id] = run_mutant(settings, m, plans[m.id], base, levels)
        print(f"{m.id}\t{done[m.id]['status']}\t{done[m.id]['seconds']}s\tload {load_text()}", flush=True)

    base: dict[str, MoonResult] = {}
    rest = list(chosen)
    if schema and not settings.build_only:
        started = time.time()
        with SchemaTree(scratch) as tree:
            plan, fallback = build_schema(settings, tree, chosen)
            stats["schema_check_seconds"] = round(time.time() - started, 1)
            guarded = [m for m in chosen if m.id in plan.numbers]
            if guarded and not canary_ok(settings):
                print("semantic_mutation: the switch reader failed its self test; no mutant is guarded", file=sys.stderr)
                fallback = {m.id: "the switch reader failed its self test" for m in chosen}
                guarded = []
            if guarded:
                started = time.time()
                native_plans = {m.id: native_columns(plans[m.id]) for m in guarded}  # the mutant switch reads the environment in C: native only
                base = baseline(settings, [c for m in guarded for c in native_plans[m.id]], warm)  # switches off: the batch build happens here
                stats["schema_baseline_seconds"] = round(time.time() - started, 1)
                for m in list(guarded):
                    done[m.id] = run_mutant(settings, m, native_plans[m.id], base, levels, switch=plan.numbers[m.id])
                    if needs_panic_run(plans[m.id], done[m.id]):
                        del done[m.id]  # not killed on native: the wasm-gc panic columns decide, in one rewritten build
                        guarded.remove(m)
                        fallback[m.id] = PANIC_RERUN_REASON
                        continue
                    print(f"{m.id}\t{done[m.id]['status']}\t{done[m.id]['seconds']}s\tschema {plan.numbers[m.id]}\tload {load_text()}", flush=True)
        stats["schema_guarded"] = len(guarded)
        stats["schema_fallback"] = {m.id: fallback.get(m.id, "") for m in chosen if m.id not in {g.id for g in guarded}}
        rest = [m for m in chosen if m.id not in done]
        for m in rest:
            print(f"{m.id}\tfalls back to one build: {stats['schema_fallback'].get(m.id) or 'the batch was not usable'}", flush=True)
    missing = [c for m in rest for c in plans[m.id] if c.key not in base]
    base = {**base, **baseline(settings, missing, warm)}
    for m in rest:
        single(m, base)
    return [done[m.id] for m in chosen]


def command_check(args: argparse.Namespace) -> int:
    mutants, _, _ = load_registry(args.registry)
    if args.moved_report:  # the nightly: moved sites are tasks, only a malformed registry fails
        structural, moved = moved_report(REPO_ROOT, args.registry)
        print("\n".join(structural))
        print("\n".join(f"MOVED {line}" for line in moved))
        print(f"{len(mutants)} mutants, {len(moved)} moved sites (re-pin each: `semantic_mutation.py repin <id>`), {len(structural)} structural problems")
        return 1 if structural else 0
    touched: set[str] | None = None
    changed: set[str] = set()
    if args.touched:
        usable, touched, changed = gate_scope(REPO_ROOT, args.registry, args.touched)
        if not usable:
            print(f"git cannot diff against {args.touched}", file=sys.stderr)
            return 2
    problems = check_registry(REPO_ROOT, args.registry, touched, changed)
    for line in problems:
        print(line)
    scope = "all (no change range)" if touched is None else f"the mutants of {len(touched)} changed paths"
    print(f"{len(mutants)} mutants, {len(problems)} problems ({scope})")
    return 1 if problems else 0


def command_repin(args: argparse.Namespace) -> int:
    mutants, _, problems = load_registry(args.registry)
    found = [m for m in mutants if m.id == args.id]
    if not found:
        print(f"no mutant {args.id}", file=sys.stderr)
        return 2
    m = found[0]
    text = (REPO_ROOT / m.file).read_text(encoding="utf-8")
    if not (args.site_file and args.replacement_file):
        print(f"{m.id}: the site occurs {text.count(m.site)} times in {m.file}\n--- site\n{m.site}\n--- replacement\n{m.replacement}\n--- closest places now")
        for line, ratio, window in closest_windows(text, m.site):
            print(f"[{m.file}:{line} similarity {ratio}]\n{window}\n")
        print("Write the new site and replacement to two files and run again with --site-file F --replacement-file G.")
        return 0
    site, replacement = args.site_file.read_text(encoding="utf-8"), args.replacement_file.read_text(encoding="utf-8")
    path = args.registry / f"{m.package}.json"
    data = repin(json.loads(path.read_text(encoding="utf-8")), m.id, site, replacement)
    path.write_text(canonical_json(data), encoding="utf-8")
    left = check_registry(REPO_ROOT, args.registry)
    print("\n".join(left) or f"{m.id} re-pinned; the registry is sound")
    return 1 if left else 0


def command_list(args: argparse.Namespace) -> int:
    mutants, _, problems = load_registry(args.registry)
    if problems:
        print("\n".join(problems), file=sys.stderr)
        return 1
    for m in selected(args, mutants):
        print(f"{m.id}\t{m.family}\t{m.file}\t{', '.join(m.expected_tests)}")
    return 0


def command_report(args: argparse.Namespace) -> int:
    data = json.loads(args.report.read_text(encoding="utf-8"))
    _, accepted, problems = load_registry(args.registry)
    if problems:
        print("\n".join(problems), file=sys.stderr)
    if args.accepted:
        print(accepted_table(accepted, data["results"]))
    else:
        print(format_report(data["results"], accepted, data.get("meta")))
    if args.strict:  # the acceptance of a saved report: its own mutants are the selection
        reasons = acceptance(data["results"], [r["id"] for r in data["results"]], accepted)
        print(format_acceptance({"mode": "strict", "accepted": not reasons, "reasons": reasons}))
        return EXIT_REJECTED if reasons else EXIT_ACCEPTED
    return EXIT_ACCEPTED


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)
    check = sub.add_parser("check")
    check.add_argument("--registry", type=Path, default=REGISTRY_DIR)
    check.add_argument("--touched", metavar="BASE", help="the gate: only the mutants of the files (and test paths) that differ from BASE must still match")
    check.add_argument("--moved-report", action="store_true", help="the nightly: list every moved site; exit 1 only for a malformed registry")
    fix = sub.add_parser("repin", help="show where a moved site went, or write its new site and replacement")
    fix.add_argument("id")
    fix.add_argument("--site-file", type=Path)
    fix.add_argument("--replacement-file", type=Path)
    fix.add_argument("--registry", type=Path, default=REGISTRY_DIR)
    listing = sub.add_parser("list")
    add_selection(listing)
    run = sub.add_parser("run")
    add_selection(run)
    run.add_argument("--rev", default="HEAD")
    run.add_argument("--scratch", type=Path)
    run.add_argument("--columns", choices=("expected", "package"), default="expected")
    run.add_argument("--column", action="append", default=[], metavar="PATH[::GLOB]")
    run.add_argument("--matrix", action="store_true")
    run.add_argument("--schema", action="store_true", help="mutant schemata: build the batch once with every guardable site behind a runtime switch; mutants that cannot be guarded run one build each, as without it")
    run.add_argument("--scheduler", choices=("hold", "per-run", "none"), default="hold")
    run.add_argument("--slot", help="path of slot.sh (default: .tmp/sched/slot.sh of the main checkout)")
    run.add_argument("--owner", default="semantic-mutation")
    run.add_argument("--test-timeout", type=float, default=300.0)
    run.add_argument("--mutant-timeout", type=float, default=900.0)
    run.add_argument("--out", type=Path)
    run.add_argument("--strict", action="store_true", help="acceptance gate: exit 1 unless every mutant is KILLED, PROVEN_EQUIVALENT or an accepted survivor and the execution was complete; without it the run is exploratory (reports, exit 0 once executed; 2 when nothing could execute)")
    run.add_argument("--allow-empty", action="store_true", help="an empty selection (for example --touched with no touched mutant) is a success; without it it is exit 2")
    run.add_argument("--dry-run", action="store_true")
    run.add_argument("--baseline-only", action="store_true", help="run the unmutated columns only: finds selectors that match no test and failing baselines")
    run.add_argument("--build-only", action="store_true", help="only type-check each mutant (moon check): lists the build failures, runs no test")
    report = sub.add_parser("report")
    report.add_argument("report", type=Path)
    report.add_argument("--accepted", action="store_true")
    report.add_argument("--strict", action="store_true", help="exit 1 unless the saved run is acceptable (see run --strict)")
    report.add_argument("--registry", type=Path, default=REGISTRY_DIR)
    args = parser.parse_args(argv)
    return {"check": command_check, "repin": command_repin, "list": command_list, "run": command_run, "report": command_report}[args.command](args)


if __name__ == "__main__":
    raise SystemExit(main())
