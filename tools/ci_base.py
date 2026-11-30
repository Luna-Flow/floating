#!/usr/bin/env python3
"""The base revision of the change a CI run checks (`SEMANTIC_MUTATION_BASE`).

The quick gate checks the mutants of the files a change touches (`semantic_mutation.py check
--touched BASE`). BASE must be the REAL range the event describes, never a guess:

    pull_request     the base commit of the pull request (the checkout is its merge commit)
    push             `github.event.before`, the tip the push replaced: a push of several commits, a
                     merge commit and a squash merge are all `before..after`
    anything else    no range: FULL
    first push of a ref (before is all zeros), a force push whose old tip cannot be fetched, a
    base that cannot be fetched (a shallow checkout without it): FULL

FULL means "no reliable range": the gate then checks every mutant of the registry, which can be
red for a site that moved earlier but is never silently green. An empty change set is never
produced by a fallback.

    ci_base.py --event E [--pr-base SHA] [--before SHA] [--github-env FILE]

prints the decision and, with `--github-env`, appends `SEMANTIC_MUTATION_BASE=<sha or FULL>` to it.
"""

from __future__ import annotations

import argparse
import subprocess
import sys
from collections.abc import Callable, Sequence
from pathlib import Path

FULL = "FULL"


def decide_base(event: str, before: str, pr_base: str, fetch: Callable[[str], bool]) -> tuple[str, str]:
    """(base or FULL, the reason). `fetch(sha)` makes the commit available and says whether it is."""
    if event == "pull_request":
        if pr_base and fetch(pr_base):
            return pr_base, "the base commit of the pull request"
        return FULL, "the base of the pull request is missing or cannot be fetched"
    if event == "push":
        if set(before) <= {"0"}:  # empty or all zeros
            return FULL, "the first push of a ref has no previous tip"
        if fetch(before):
            return before, "the tip that the push replaced"
        return FULL, "the previous tip cannot be fetched (a force push or a shallow history)"
    return FULL, f"the event '{event}' describes no change range"


def git_fetch(repo: Path, sha: str) -> bool:
    """Fetch one commit by id (depth 1) and check it is a commit."""
    if subprocess.run(["git", "cat-file", "-e", f"{sha}^{{commit}}"], cwd=repo, capture_output=True).returncode == 0:
        return True
    subprocess.run(["git", "fetch", "--no-tags", "--depth=1", "origin", sha], cwd=repo, capture_output=True)
    return subprocess.run(["git", "cat-file", "-e", f"{sha}^{{commit}}"], cwd=repo, capture_output=True).returncode == 0


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--event", required=True)
    parser.add_argument("--pr-base", default="")
    parser.add_argument("--before", default="")
    parser.add_argument("--github-env", type=Path)
    args = parser.parse_args(argv)
    repo = Path(__file__).resolve().parent.parent
    base, reason = decide_base(args.event, args.before, args.pr_base, lambda sha: git_fetch(repo, sha))
    print(f"ci_base: SEMANTIC_MUTATION_BASE={base} ({reason})")
    if args.github_env:
        with args.github_env.open("a", encoding="utf-8") as handle:
            handle.write(f"SEMANTIC_MUTATION_BASE={base}\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
