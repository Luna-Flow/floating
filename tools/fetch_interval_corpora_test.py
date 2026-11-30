#!/usr/bin/env python3

import json
import tempfile
import unittest
import zipfile
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path

import fetch_interval_corpora as fetcher


def make_zip(path: Path, members: dict[str, bytes]) -> None:
    with zipfile.ZipFile(path, "w") as bundle:
        for name, data in members.items():
            bundle.writestr(name, data)


def fake_ensure(calls: list):
    def ensure(url, expected_hash, destination, *, verify_only, force=False):
        calls.append((url, expected_hash, destination, verify_only, force))

    return ensure


MEMBERS = {
    "repo-abc/": b"",
    "repo-abc/itl/add.itl": b"ADD",
    "repo-abc/itl/more/mul.itl": b"MUL",
    "repo-abc/itl/notes.txt": b"text",
    "repo-abc/other/skip.itl": b"not under itl",
    "top.itl": b"one component only",
}


SPEC = {
    "url": "https://example.invalid/i.zip",
    "revision": "abc123",
    "sha256": "12" * 32,
    "archive": ".tmp/i.zip",
    "destination": ".tmp/itl",
    "expectedItlFiles": 1,
}


class ValidateArchiveTests(unittest.TestCase):
    def test_only_itl_files_directly_in_an_itl_directory_are_selected(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            archive = Path(directory) / "a.zip"
            make_zip(archive, MEMBERS)
            members = fetcher.validate_archive(archive, {"expectedItlFiles": 1})
            self.assertEqual([m.filename for m in members], ["repo-abc/itl/add.itl"])

    def test_a_wrong_count_is_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            archive = Path(directory) / "a.zip"
            make_zip(archive, MEMBERS)
            with self.assertRaisesRegex(ValueError, "expected 2, got 1"):
                fetcher.validate_archive(archive, {"expectedItlFiles": 2})

    def test_an_unsafe_member_is_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            archive = Path(directory) / "a.zip"
            make_zip(archive, {"../itl/x.itl": b"x"})
            with self.assertRaisesRegex(ValueError, "unsafe archive member"):
                fetcher.validate_archive(archive, {"expectedItlFiles": 1})


class InstallTests(unittest.TestCase):
    def prepare(self, directory: str) -> Path:
        root = Path(directory).resolve()
        (root / ".tmp").mkdir()
        make_zip(root / ".tmp/i.zip", MEMBERS)
        return root

    def test_install_writes_the_file_flat_with_the_stamp(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = self.prepare(directory)
            calls: list = []
            out = StringIO()
            with redirect_stdout(out):
                fetcher.install("itf1788", SPEC, False, False, root=root, ensure=fake_ensure(calls))
            destination = root / ".tmp/itl"
            self.assertEqual(
                sorted(p.name for p in destination.iterdir()), [".corpus.json", "add.itl"]
            )
            self.assertEqual((destination / "add.itl").read_bytes(), b"ADD")
            self.assertEqual(
                json.loads((destination / ".corpus.json").read_text(encoding="utf-8")),
                {
                    "url": "https://example.invalid/i.zip",
                    "revision": "abc123",
                    "sha256": "12" * 32,
                    "itlFiles": 1,
                },
            )
            self.assertEqual(out.getvalue(), "installed itf1788: 1 ITL files\n")
            self.assertEqual(calls, [(SPEC["url"], "12" * 32, root / ".tmp/i.zip", False, False)])

    def test_verify_only_installs_nothing_and_says_verified(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = self.prepare(directory)
            out = StringIO()
            with redirect_stdout(out):
                fetcher.install("itf1788", SPEC, True, False, root=root, ensure=fake_ensure([]))
            self.assertFalse((root / ".tmp/itl").exists())
            self.assertEqual(out.getvalue(), "verified itf1788: 1 ITL files\n")


if __name__ == "__main__":
    unittest.main()
