#!/usr/bin/env python3
"""List and verify the raw downloads for one nightly conformance job.

Both invocations write step outputs for GitHub Actions. Never cache an
extracted tree or an executable. The normal gate handles installation.
"""

import argparse
import re
import sys
from pathlib import Path

from corpus_common import download, load_manifest, repo_path, sha256


REPO_ROOT = Path(__file__).resolve().parent.parent
COLLECTIONS = {"binary": "artifacts", "decimal_gda": "corpora", "interval": "corpora"}


def inputs(root: Path, scope: str) -> dict[Path, dict]:
    collection = COLLECTIONS[scope]
    manifest = load_manifest(root / "testdata" / scope / "corpora.json", collection)
    result = {}
    for item in manifest[collection].values():
        name = item["destination"] if item.get("kind") == "file" else item["archive"]
        path = repo_path(root, name)
        # Cache paths are glob patterns and step outputs are line-oriented.
        # Allow only literal repository paths, including after a restore.
        if not re.fullmatch(r"[\w./-]+", name) or path.relative_to(root).as_posix() != name:
            raise ValueError(f"invalid download path: {name!r}")
        result[path] = item
    return result


def refresh(files: dict[Path, dict]) -> bool:
    changed = False
    for path, item in files.items():
        if path.is_file() and sha256(path) == item["sha256"]:
            continue
        print(f"fetching {path.name}", file=sys.stderr)
        # A corrupt cache entry can be replaced. The downloader still fails
        # on a complete response with a bad digest, before replacing the file.
        download(item["url"], item["sha256"], path)
        changed = True
    return changed


def main(argv: list[str] | None = None, *, root: Path = REPO_ROOT) -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("scope", choices=COLLECTIONS)
    parser.add_argument("--plan", action="store_true")
    args = parser.parse_args(argv)
    files = inputs(root, args.scope)
    if args.plan:
        digest = sha256(root / "testdata" / args.scope / "corpora.json")
        print(f"prefix=corpora-v2-{args.scope}-{digest}-")
        print("paths<<END_PATHS")
        for path in files:
            print(path.relative_to(root).as_posix())
        print("END_PATHS")
    else:
        print(f"changed={str(refresh(files)).lower()}")


if __name__ == "__main__":
    main()
