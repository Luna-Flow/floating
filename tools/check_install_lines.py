#!/usr/bin/env python3
"""Check that every `moon add` line of this repository names its module's version.

`moon add Luna-Flow/floating@<x>` must name the `version` of `library/moon.mod` and
`moon add Luna-Flow/floating-tools@<x>` the `version` of `tooling/moon.mod`. The
install lines of `README.md`, `library/README.md`, `tooling/README.md`,
`CONTRIBUTING.md` and `doc/manual/**/*.md` are checked, so that a version bump cannot
leave an old install line behind. The placeholder `X.Y.Z` is accepted.

A fenced block whose info string has the word `history` (```` ```bash history ````)
quotes an older release on purpose and is skipped; the changelogs are not scanned.

    check_install_lines.py [--root DIR]
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
INSTALL = re.compile(r"moon add Luna-Flow/(floating|floating-tools)@([^\s`'\")]+)")
VERSION = re.compile(r'^version\s*=\s*"([^"]+)"', re.MULTILINE)
MODULES = {"floating": "library/moon.mod", "floating-tools": "tooling/moon.mod"}
PLACEHOLDER = "X.Y.Z"  # the release procedure of CONTRIBUTING.md names a version it has not got yet
FENCE = re.compile(r"^\s*(`{3,}|~{3,})(.*)$")


def module_version(mod_text: str) -> str | None:
    match = VERSION.search(mod_text)
    return match.group(1) if match else None


def stale_lines(text: str, versions: dict[str, str]) -> list[tuple[int, str, str]]:
    """Return (line number, module, found version) of each install line that differs.

    `versions` maps a module name (`floating`, `floating-tools`) to its expected version.
    """
    found: list[tuple[int, str, str]] = []
    fence: str | None = None
    skipping = False
    for number, line in enumerate(text.splitlines(), start=1):
        opening = FENCE.match(line)
        if opening:
            marker = opening.group(1)
            if fence is None:
                fence = marker[0]
                skipping = "history" in opening.group(2).split()
            elif marker[0] == fence and not opening.group(2).strip():
                fence = None
                skipping = False
            continue
        if skipping:
            continue
        for match in INSTALL.finditer(line):
            module, found_version = match.group(1), match.group(2)
            if found_version != PLACEHOLDER and found_version != versions[module]:
                found.append((number, module, found_version))
    return found


def checked_files(root: Path) -> list[Path]:
    files = [root / "README.md", root / "library/README.md", root / "tooling/README.md", root / "CONTRIBUTING.md"]
    files += sorted((root / "doc/manual").glob("**/*.md"))
    return [path for path in files if path.is_file()]


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--root", type=Path, default=REPO_ROOT)
    args = parser.parse_args(argv)
    versions: dict[str, str] = {}
    for module, rel in MODULES.items():
        mod = args.root / rel
        version = module_version(mod.read_text()) if mod.is_file() else None
        if version is None:
            print(f"check_install_lines: no version in {rel}")
            return 1
        versions[module] = version
    errors = 0
    for path in checked_files(args.root):
        for number, module, found in stale_lines(path.read_text(), versions):
            rel = path.relative_to(args.root)
            print(f"{rel}:{number}: moon add names {module}@{found}, the {module} version is {versions[module]}")
            errors += 1
    if errors:
        return 1
    print("install lines: " + ", ".join(f"{module}@{version}" for module, version in versions.items()))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
