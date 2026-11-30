#!/usr/bin/env python3
"""The registry of semantic mutants may grow and be repaired, but it may not silently get weaker.

`tools/mutants/*.json` is the evidence that the tests can see a class of defects. A change of it
that makes the evidence weaker (a deleted mutant, a replacement that no longer expresses the
defect, fewer or weaker expected tests, a kill that is only a timeout, a survivor that is now
"equivalent" or accepted) must say so, with a reason and the ORIGINAL obligation, in
`tools/mutants/history.json`. This checks the registry against a base revision:

    mutant_degradation.py check --base REV [--registry DIR] [--introduce]

Exit 0 no degradation, 1 degradations without an entry, 2 not executed (a base with no registry: a
base that lost its registry must not read as a clean start; `--introduce` says this change
introduces it).

Degradations, by `change` kind (an entry of `history.json` needs the same id, the kind, a reason and
`original_obligation` equal to the obligation the mutant had at the base):
    deleted        the id is gone (`successor` names the id that carries the obligation, if any)
    renamed        the id is gone and a new id has the same file and site (the history of the old
                   id must not be dodged; the new one is then compared with the old one as well)
    replacement    the edit the pair (site, replacement) expresses changed: what the replacement removes and
                   inserts, the common prefix and suffix taken away
    site           the site changed and the edit did not move with it, or the same edit moved to
                   surroundings less than 60 % alike (a re-pin keeps the EDIT byte for byte and only
                   the context around it changes: a moved line, a renamed neighbour)
    file           the mutated file changed
    tests          an expected test is no longer covered (removed, a glob added, a directory
                   narrowed to a file)
    oracle         the best oracle level of the expected test files got worse (A, B, E, S)
    kill_kind      assertion became termination (a timeout then counts as a kill)
    equivalence    an equivalence argument was added, or a conditional one became proven
    obligation     the obligation, or its kind, changed
    accepted       an accepted survivor was added or changed (an entry with status
                   'pending approval' is not an acceptance and needs no entry)
`history.json` is append-only: an entry of the base may not be removed or edited. Entries record
evolution; they do not authorise anything beyond the change they name.
"""

from __future__ import annotations

import argparse
import dataclasses
import difflib
import fnmatch
import json
import subprocess
import sys
from collections.abc import Callable, Mapping, Sequence
from pathlib import Path
from typing import Any

import semantic_mutation as sm

REPO_ROOT = Path(__file__).resolve().parent.parent
CHANGES = ("deleted", "renamed", "replacement", "site", "file", "tests", "oracle", "kill_kind", "equivalence", "obligation", "accepted")
RANK = {"A": 0, "B": 1, "E": 2, "S": 3}  # smaller is more independent; anything else is unknown (worst)
PENDING = "pending approval"  # an accepted-survivor entry that no authorised person has approved yet
SITE_ALIKE = 0.6
FULL_CHECK = "FULL"  # what tools/ci_base.py writes when the event has no reliable change range


@dataclasses.dataclass(frozen=True)
class State:
    """One state of the registry: the mutants by id, the accepted survivors by mutant, the history."""

    mutants: Mapping[str, Mapping[str, Any]]
    accepted: Mapping[str, Mapping[str, Any]]
    history: Sequence[Mapping[str, Any]]
    present: bool = True  # whether any registry file existed in this state


class BaseHasNoRegistry(Exception):
    """The base revision holds no registry: every mutant would look new. Introducing a registry
    is deliberate (`--introduce`); a base that lost its registry must not read as a clean start."""


def normalise(text: str) -> str:
    return " ".join(text.split())


def column_covered(old: sm.Column, new: Sequence[sm.Column]) -> bool:
    """Whether some new column runs everything the old one ran: the same path (or a directory that
    contains it) and no narrower name glob."""
    for n in new:
        inside = n.path == old.path or old.path.startswith(n.path.rstrip("/") + "/")
        if inside and (n.glob is None or n.glob == old.glob):
            return True
    return False


def tests_narrowed(old_tests: Sequence[str], new_tests: Sequence[str]) -> list[str]:
    new_columns = [sm.parse_column(t) for t in new_tests]
    return [t for t in old_tests if not column_covered(sm.parse_column(t), new_columns)]


def best_rank(levels: Sequence[str]) -> int:
    return min((RANK.get(level, 4) for level in levels), default=4)


def edit_of(site: str, replacement: str) -> tuple[str, str]:
    """The edit a pair expresses: what the replacement removes and inserts, with the common prefix
    and suffix (the context) taken away. Two pairs with the same edit are the same mutation in
    different surroundings."""
    start = 0
    while start < min(len(site), len(replacement)) and site[start] == replacement[start]:
        start += 1
    end = 0
    while end < min(len(site), len(replacement)) - start and site[len(site) - 1 - end] == replacement[len(replacement) - 1 - end]:
        end += 1
    return site[start : len(site) - end], replacement[start : len(replacement) - end]


def detect(
    old: Mapping[str, Any], new: Mapping[str, Any], old_levels: Sequence[str] = (), new_levels: Sequence[str] = ()
) -> list[tuple[str, str]]:
    """The degradations of one mutant between two states: (change kind, what changed)."""
    out: list[tuple[str, str]] = []
    if old["file"] != new["file"]:
        out.append(("file", f"{old['file']} -> {new['file']}"))
    same_edit = edit_of(old["site"], old["replacement"]) == edit_of(new["site"], new["replacement"])
    if old["replacement"] != new["replacement"] and not same_edit:
        out.append(("replacement", "the edit the pair expresses changed to " + repr(edit_of(new["site"], new["replacement"]))))
    if old["site"] != new["site"]:
        alike = difflib.SequenceMatcher(None, old["site"], new["site"]).ratio()
        if not same_edit and old["replacement"] == new["replacement"]:
            out.append(("site", "the site changed and with it the edit the pair expresses"))
        elif same_edit and alike < SITE_ALIKE:  # a changed file is reported as `file`
            out.append(("site", f"the surroundings of the same edit are only {alike:.2f} alike"))
    lost = tests_narrowed(old["expected_tests"], new["expected_tests"])
    if lost:
        out.append(("tests", "not covered any more: " + "; ".join(lost)))
    if best_rank(new_levels) > best_rank(old_levels):
        out.append(("oracle", f"best level of the expected tests {sorted(set(old_levels))} -> {sorted(set(new_levels))}"))
    if old.get("kill_kind", "assertion") != new.get("kill_kind", "assertion") and new.get("kill_kind") == "termination":
        out.append(("kill_kind", "assertion -> termination"))
    old_eq, new_eq = old.get("equivalence"), new.get("equivalence")
    if new_eq is not None and (old_eq is None or (old_eq.get("scope") == "conditional" and new_eq.get("scope") == "proven")):
        out.append(("equivalence", f"{'none' if old_eq is None else old_eq['scope']} -> {new_eq['scope']}"))
    if old["obligation"] != new["obligation"] or old["obligation_kind"] != new["obligation_kind"]:
        out.append(("obligation", "the obligation or its kind changed"))
    return out


def find_renames(old: Mapping[str, Mapping[str, Any]], new: Mapping[str, Mapping[str, Any]]) -> dict[str, str]:
    """Old id -> new id, for a deleted id whose file and site a new id has taken over."""
    gone = {i: m for i, m in old.items() if i not in new}
    added = {i: m for i, m in new.items() if i not in old}
    renames: dict[str, str] = {}
    for oid, om in sorted(gone.items()):
        for nid, nm in sorted(added.items()):
            if nid not in renames.values() and (om["file"], om["site"]) == (nm["file"], nm["site"]):
                renames[oid] = nid
                break
    return renames


def count_entries(history: Sequence[Mapping[str, Any]], mutant_id: str, change: str, original_obligation: str) -> int:
    """History entries with the id and kind, a reason and the original obligation, verbatim."""
    return sum(
        1 for e in history
        if e.get("id") == mutant_id and e.get("change") == change and str(e.get("reason", "")).strip()
        and normalise(str(e.get("original_obligation", ""))) == normalise(original_obligation)
    )


def entry_covers(history: Sequence[Mapping[str, Any]], mutant_id: str, change: str, original_obligation: str, before: Sequence[Mapping[str, Any]] = ()) -> bool:
    """A NEW such entry: more of them than at the base, so an old entry cannot excuse a new change."""
    return count_entries(history, mutant_id, change, original_obligation) > count_entries(before, mutant_id, change, original_obligation)


def degradation_problems(
    old: State,
    new: State,
    old_levels: Callable[[Mapping[str, Any]], Sequence[str]] = lambda m: (),
    new_levels: Callable[[Mapping[str, Any]], Sequence[str]] = lambda m: (),
) -> list[str]:
    """Every degradation of `new` against `old` that its history does not account for."""
    problems: list[str] = []
    old_entries, new_entries = list(old.history), list(new.history)
    for e in old_entries:  # append-only
        if e not in new_entries:
            problems.append(f"history: the entry for {e.get('id')} ({e.get('change')}) was removed or edited; the history is append-only")
    for e in new_entries:
        if e.get("change") not in CHANGES:
            problems.append(f"history: {e.get('id')}: unknown change kind {e.get('change')!r}")
    renames = find_renames(old.mutants, new.mutants)
    for oid, om in sorted(old.mutants.items()):
        original = om["obligation"]
        if oid in renames:
            nid = renames[oid]
            if not entry_covers(new.history, oid, "renamed", original, old.history):
                problems.append(f"{oid}: renamed to {nid} without a history entry (change 'renamed', a reason, the original obligation)")
            found = detect(om, new.mutants[nid], old_levels(om), new_levels(new.mutants[nid]))
            subject = nid
        elif oid not in new.mutants:
            if not entry_covers(new.history, oid, "deleted", original, old.history):
                problems.append(f"{oid}: deleted without a history entry (change 'deleted', a reason, the original obligation)")
            continue
        else:
            found = detect(om, new.mutants[oid], old_levels(om), new_levels(new.mutants[oid]))
            subject = oid
        for change, what in found:
            if not (entry_covers(new.history, oid, change, original, old.history) or entry_covers(new.history, subject, change, original, old.history)):
                problems.append(f"{subject}: {change} ({what}) without a history entry (id, change '{change}', a reason, the original obligation)")
    for mid, entry in sorted(new.accepted.items()):
        if entry.get("status") == PENDING:
            continue  # not an acceptance: the strict gate counts it as unaccepted
        if old.accepted.get(mid) != entry:
            original = new.mutants.get(mid, old.mutants.get(mid, {})).get("obligation", "")
            if not entry_covers(new.history, mid, "accepted", original, old.history):
                problems.append(f"{mid}: accepted survivor added or changed without a history entry (change 'accepted', a reason, the original obligation)")
    return problems  # an acceptance withdrawn makes the registry stronger: nothing to say


# ---------------------------------------------------------------------------------------
# Files and git
# ---------------------------------------------------------------------------------------


def state_from_texts(read: Callable[[str], str | None]) -> State:
    """A State from a reader of registry files by name (None when a file does not exist)."""
    mutants: dict[str, Mapping[str, Any]] = {}
    present = False
    for package in sm.PACKAGES:
        text = read(f"{package}.json")
        present = present or text is not None
        for m in (json.loads(text).get("mutants", []) if text else []):
            mutants[m["id"]] = m
    acc_text = read(sm.ACCEPTED_FILE)
    accepted = {a["mutant"]: a for a in (json.loads(acc_text).get("accepted", []) if acc_text else [])}
    hist_text = read(sm.HISTORY_FILE)
    history = list(json.loads(hist_text).get("entries", [])) if hist_text else []
    return State(mutants, accepted, history, present)


def state_at(repo: Path, base: str, relative: str) -> State:
    def read(name: str) -> str | None:
        done = subprocess.run(["git", "show", f"{base}:{relative}/{name}"], cwd=repo, capture_output=True, text=True)
        return done.stdout if done.returncode == 0 else None

    return state_from_texts(read)


def state_now(directory: Path) -> State:
    def read(name: str) -> str | None:
        path = directory / name
        return path.read_text(encoding="utf-8") if path.is_file() else None

    return state_from_texts(read)


def levels_of(read: Callable[[str], str | None]) -> Callable[[Mapping[str, Any]], list[str]]:
    """The oracle levels of the blocks a mutant's expected FILE columns run (a directory column
    contributes nothing: its levels are unknown)."""

    def of(mutant: Mapping[str, Any]) -> list[str]:
        out: list[str] = []
        for text in mutant["expected_tests"]:
            column = sm.parse_column(text)
            if not sm.TEST_FILE.search(column.path):
                continue
            source = read(column.path)
            if source is None:
                continue
            for name, level in sm.parse_test_levels(source).items():
                if column.glob is None or fnmatch.fnmatchcase(name, column.glob):
                    out.append(level)
        return out

    return of


def check_against(repo: Path, directory: Path, base: str, introduce: bool = False) -> list[str]:
    try:
        relative = directory.resolve().relative_to(repo.resolve()).as_posix()
    except ValueError:
        return [f"{directory} is not inside {repo}: cannot read it at {base}"]
    probe = subprocess.run(["git", "rev-parse", "--verify", "--quiet", f"{base}^{{commit}}"], cwd=repo, capture_output=True, text=True)
    if probe.returncode != 0:
        return [f"{base} is not a commit: no registry to compare with"]

    def read_base(path: str) -> str | None:
        done = subprocess.run(["git", "show", f"{base}:{path}"], cwd=repo, capture_output=True, text=True)
        return done.stdout if done.returncode == 0 else None

    def read_now(path: str) -> str | None:
        file = repo / path
        return file.read_text(encoding="utf-8") if file.is_file() else None

    old = state_at(repo, base, relative)
    if not old.present and not introduce:
        raise BaseHasNoRegistry(f"{base} has no registry in {relative}: pass --introduce if this change introduces it")
    return degradation_problems(old, state_now(directory), levels_of(read_base), levels_of(read_now))


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)
    check = sub.add_parser("check")
    check.add_argument("--base", required=True)
    check.add_argument("--registry", type=Path, default=sm.REGISTRY_DIR)
    check.add_argument("--introduce", action="store_true", help="the base has no registry because this change introduces it")
    args = parser.parse_args(argv)
    try:
        problems = check_against(REPO_ROOT, args.registry, args.base, args.introduce)
    except BaseHasNoRegistry as error:
        print(f"mutant_degradation: {error}", file=sys.stderr)
        return 2
    print("\n".join(problems) or f"the registry does not degrade against {args.base}")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
