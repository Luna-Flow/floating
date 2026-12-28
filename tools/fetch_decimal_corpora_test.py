#!/usr/bin/env python3

import json
import tempfile
import unittest
import zipfile
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path

import fetch_decimal_corpora as fetcher


def make_zip(path: Path, members: dict[str, bytes]) -> None:
    with zipfile.ZipFile(path, "w") as bundle:
        for name, data in members.items():
            bundle.writestr(name, data)


def fake_ensure(calls: list):
    def ensure(url, expected_hash, destination, *, verify_only, force=False):
        calls.append((url, expected_hash, destination, verify_only, force))

    return ensure


MEMBERS = {
    "dectest/": b"",
    "dectest/add.decTest": b"ADD",
    "dectest/sub/base.decTest": b"BASE",
    "dectest/readme.txt": b"text",
    "dectest/Notes.dectest": b"wrong case",
}


class ValidateArchiveTests(unittest.TestCase):
    def test_only_decTest_files_are_selected(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            archive = Path(directory) / "a.zip"
            make_zip(archive, MEMBERS)
            members = fetcher.validate_archive(archive, {"expectedDecTestFiles": 2})
            self.assertEqual(
                [m.filename for m in members],
                ["dectest/add.decTest", "dectest/sub/base.decTest"],
            )

    def test_a_wrong_count_names_both_numbers(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            archive = Path(directory) / "a.zip"
            make_zip(archive, MEMBERS)
            with self.assertRaisesRegex(
                ValueError, r"expected 3, got 2"
            ):
                fetcher.validate_archive(archive, {"expectedDecTestFiles": 3})

    def test_an_unsafe_member_is_rejected_before_counting(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            archive = Path(directory) / "a.zip"
            make_zip(archive, {"../x.decTest": b"x"})
            with self.assertRaisesRegex(ValueError, "unsafe archive member"):
                fetcher.validate_archive(archive, {"expectedDecTestFiles": 1})

    def test_an_unsafe_member_cannot_hide_behind_a_different_suffix(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            archive = Path(directory) / "a.zip"
            make_zip(archive, {**MEMBERS, "../readme.txt": b"x"})
            with self.assertRaisesRegex(ValueError, "unsafe archive member"):
                fetcher.validate_archive(archive, {"expectedDecTestFiles": 2})


class ExtractTests(unittest.TestCase):
    def test_files_are_flattened_to_their_base_names(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            archive = base / "a.zip"
            make_zip(archive, MEMBERS)
            members = fetcher.validate_archive(archive, {"expectedDecTestFiles": 2})
            destination = base / "out"
            fetcher.extract(archive, destination, members)
            self.assertEqual(
                sorted(p.name for p in destination.iterdir()),
                ["add.decTest", "base.decTest"],
            )
            self.assertEqual((destination / "base.decTest").read_bytes(), b"BASE")


class SyncCorpusTests(unittest.TestCase):
    SPEC = {
        "url": "https://example.invalid/d.zip",
        "sha256": "ef" * 32,
        "archive": ".tmp/d.zip",
        "destination": ".tmp/dec",
        "expectedDecTestFiles": 2,
    }

    def prepare(self, directory: str) -> Path:
        root = Path(directory).resolve()
        (root / ".tmp").mkdir()
        make_zip(root / ".tmp/d.zip", MEMBERS)
        return root

    def test_install_writes_the_files_the_stamp_and_the_report(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = self.prepare(directory)
            calls: list = []
            out = StringIO()
            with redirect_stdout(out):
                fetcher.sync_corpus("official", self.SPEC, False, False, root=root, ensure=fake_ensure(calls))
            destination = root / ".tmp/dec"
            self.assertEqual(
                json.loads((destination / ".corpus.json").read_text(encoding="utf-8")),
                {"url": "https://example.invalid/d.zip", "sha256": "ef" * 32, "decTestFiles": 2},
            )
            self.assertEqual(
                sorted(p.name for p in destination.glob("*.decTest")),
                ["add.decTest", "base.decTest"],
            )
            self.assertEqual(out.getvalue(), f"installed official: 2 files, sha256 {'ef' * 32}\n")
            self.assertEqual(calls, [(self.SPEC["url"], "ef" * 32, root / ".tmp/d.zip", False, False)])

    def test_verify_only_leaves_the_destination_alone(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = self.prepare(directory)
            out = StringIO()
            with redirect_stdout(out):
                fetcher.sync_corpus("official", self.SPEC, True, True, root=root, ensure=fake_ensure([]))
            self.assertFalse((root / ".tmp/dec").exists())
            self.assertEqual(out.getvalue(), f"verified official: 2 files, sha256 {'ef' * 32}\n")

    def test_a_bad_destination_fails_before_fetch_even_when_verifying(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            calls = []
            spec = {**self.SPEC, "destination": "../outside"}
            with self.assertRaisesRegex(ValueError, "manifest path escapes repository"):
                fetcher.sync_corpus("official", spec, True, False, root=Path(directory).resolve(), ensure=fake_ensure(calls))
            self.assertEqual(calls, [])

    def test_a_wrong_member_count_installs_nothing(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = self.prepare(directory)
            spec = {**self.SPEC, "expectedDecTestFiles": 5}
            with self.assertRaisesRegex(ValueError, "expected 5, got 2"):
                fetcher.sync_corpus("official", spec, False, False, root=root, ensure=fake_ensure([]))
            self.assertFalse((root / ".tmp/dec").exists())


if __name__ == "__main__":
    unittest.main()
