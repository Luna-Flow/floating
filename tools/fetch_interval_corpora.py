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
DEFAULT_MANIFEST = REPO_ROOT / "testdata/interval/corpora.json"


def validate_archive(archive: Path, spec: dict) -> list[zipfile.ZipInfo]:
    members = corpus_files(archive, ".itl", parent="itl")
    if len(members) != spec["expectedItlFiles"]:
        raise ValueError(
            f"unexpected ITL count: expected {spec['expectedItlFiles']}, got {len(members)}"
        )
    return members


def install(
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
        with staged_directory(destination, prefix=".itf1788-") as temporary:
            extract_flat(archive, temporary, members)
            stamp = {
                "url": spec["url"],
                "revision": spec["revision"],
                "sha256": spec["sha256"],
                "itlFiles": len(members),
            }
            write_stamp(temporary, stamp)
    print(f"{'verified' if verify_only else 'installed'} {name}: {len(members)} ITL files")


def main(argv: list[str] | None = None) -> int:
    return run_fetcher(
        argv,
        description="Fetch pinned IEEE 1788 test corpora",
        default_manifest=DEFAULT_MANIFEST,
        collection="corpora",
        item_label="corpus",
        sync=install,
        error_prefix="interval corpus fetch failed",
    )


if __name__ == "__main__":
    raise SystemExit(main())
