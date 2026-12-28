#!/usr/bin/env python3

import zipfile
from collections.abc import Callable
from pathlib import Path

from corpus_common import (
    corpus_files,
    ensure_archive,
    ensure_artifact,
    extract_flat,
    run_fetcher,
    staged_directory,
    write_stamp,
)


REPO_ROOT = Path(__file__).resolve().parent.parent
DEFAULT_MANIFEST = REPO_ROOT / "testdata/decimal_gda/corpora.json"


def validate_archive(archive: Path, spec: dict) -> list[zipfile.ZipInfo]:
    members = corpus_files(archive, ".decTest")
    expected = spec["expectedDecTestFiles"]
    if len(members) != expected:
        raise ValueError(
            f"unexpected .decTest count in {archive}: expected {expected}, got {len(members)}"
        )
    return members


def extract(archive: Path, destination: Path, members: list[zipfile.ZipInfo]) -> None:
    with staged_directory(destination) as temporary:
        extract_flat(archive, temporary, members)


def sync_corpus(
    name: str,
    spec: dict,
    verify_only: bool,
    force: bool,
    *,
    root: Path = REPO_ROOT,
    ensure: Callable[..., None] = ensure_artifact,
) -> None:
    archive, destination = ensure_archive(root, spec, verify_only, force, ensure)
    members = validate_archive(archive, spec)
    if not verify_only:
        extract(archive, destination, members)
        stamp = {
            "url": spec["url"],
            "sha256": spec["sha256"],
            "decTestFiles": len(members),
        }
        write_stamp(destination, stamp)
    action = "verified" if verify_only else "installed"
    print(f"{action} {name}: {len(members)} files, sha256 {spec['sha256']}")


def main(argv: list[str] | None = None) -> int:
    return run_fetcher(
        argv,
        description="Fetch pinned GDA decimal test corpora",
        default_manifest=DEFAULT_MANIFEST,
        collection="corpora",
        item_label="corpus",
        sync=sync_corpus,
        error_prefix="decimal corpus fetch failed",
    )


if __name__ == "__main__":
    raise SystemExit(main())
