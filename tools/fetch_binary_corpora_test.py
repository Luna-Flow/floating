#!/usr/bin/env python3

import json
import tempfile
import unittest
import zipfile
from contextlib import redirect_stderr, redirect_stdout
from io import StringIO
from pathlib import Path

import fetch_binary_corpora as fetcher


def make_zip(path: Path, members: dict[str, bytes]) -> None:
    with zipfile.ZipFile(path, "w") as bundle:
        for name, data in members.items():
            bundle.writestr(name, data)


class FakeEnsure:
    """Stands in for `ensure_artifact`: records its calls, downloads nothing."""

    def __init__(self) -> None:
        self.calls: list[tuple[str, str, Path, bool, bool]] = []

    def __call__(self, url, expected_hash, destination, *, verify_only, force=False):
        self.calls.append((url, expected_hash, destination, verify_only, force))


class ValidateZipTests(unittest.TestCase):
    def test_members_under_the_expected_root_are_returned_in_order(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            archive = Path(directory) / "a.zip"
            make_zip(archive, {"root/": b"", "root/a.c": b"x", "root/sub/b.h": b"y"})
            members = fetcher.validate_zip(archive, {"root": "root"})
            self.assertEqual(
                [m.filename for m in members], ["root/", "root/a.c", "root/sub/b.h"]
            )

    def test_a_member_outside_the_root_is_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            archive = Path(directory) / "a.zip"
            make_zip(archive, {"root/a.c": b"x", "other/b.c": b"y"})
            with self.assertRaisesRegex(ValueError, "escapes expected root: other/b.c"):
                fetcher.validate_zip(archive, {"root": "root"})

    def test_a_parent_reference_is_rejected_as_unsafe(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            archive = Path(directory) / "a.zip"
            make_zip(archive, {"root/../evil": b"x"})
            with self.assertRaisesRegex(ValueError, "unsafe archive member"):
                fetcher.validate_zip(archive, {"root": "root"})


class ExtractZipTests(unittest.TestCase):
    def test_the_root_directory_is_stripped_and_files_are_written(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            archive = base / "a.zip"
            make_zip(
                archive,
                {"root/": b"", "root/a.c": b"AAA", "root/sub/": b"", "root/sub/b.h": b"BB", "root/empty/": b""},
            )
            members = fetcher.validate_zip(archive, {"root": "root"})
            destination = base / "out"
            fetcher.extract_zip(archive, destination, "root", members)
            self.assertEqual(
                sorted(p.relative_to(destination).as_posix() for p in destination.rglob("*")),
                ["a.c", "empty", "sub", "sub/b.h"],
            )
            self.assertEqual((destination / "a.c").read_bytes(), b"AAA")
            self.assertEqual((destination / "sub/b.h").read_bytes(), b"BB")

    def test_a_member_that_is_only_the_root_name_is_skipped(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            archive = base / "a.zip"
            make_zip(archive, {"root": b"file named like the root", "root/a.c": b"A"})
            members = fetcher.validate_zip(archive, {"root": "root"})
            destination = base / "out"
            fetcher.extract_zip(archive, destination, "root", members)
            self.assertEqual([p.name for p in destination.iterdir()], ["a.c"])

    def test_an_existing_destination_is_replaced_not_merged(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            archive = base / "a.zip"
            make_zip(archive, {"root/new.c": b"N"})
            destination = base / "out"
            destination.mkdir()
            (destination / "old.c").write_text("O")
            members = fetcher.validate_zip(archive, {"root": "root"})
            fetcher.extract_zip(archive, destination, "root", members)
            self.assertEqual([p.name for p in destination.iterdir()], ["new.c"])


class SyncTests(unittest.TestCase):
    def spec_zip(self) -> dict:
        return {
            "kind": "zip",
            "url": "https://example.invalid/a.zip",
            "sha256": "ab" * 32,
            "archive": ".tmp/a.zip",
            "destination": ".tmp/out",
            "root": "root",
        }

    def test_sync_zip_checks_the_archive_then_installs_and_reports(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            (root / ".tmp").mkdir()
            make_zip(root / ".tmp/a.zip", {"root/f.txt": b"F"})
            ensure = FakeEnsure()
            out = StringIO()
            with redirect_stdout(out):
                fetcher.sync_zip("src", self.spec_zip(), False, True, root=root, ensure=ensure)
            self.assertEqual(
                ensure.calls,
                [("https://example.invalid/a.zip", "ab" * 32, root / ".tmp/a.zip", False, True)],
            )
            self.assertEqual((root / ".tmp/out/f.txt").read_bytes(), b"F")
            self.assertEqual(out.getvalue(), f"installed src: sha256 {'ab' * 32}\n")

    def test_sync_zip_verify_only_extracts_nothing(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            (root / ".tmp").mkdir()
            make_zip(root / ".tmp/a.zip", {"root/f.txt": b"F"})
            ensure = FakeEnsure()
            out = StringIO()
            with redirect_stdout(out):
                fetcher.sync_zip("src", self.spec_zip(), True, False, root=root, ensure=ensure)
            self.assertFalse((root / ".tmp/out").exists())
            self.assertTrue(ensure.calls[0][3])
            self.assertEqual(out.getvalue(), f"verified src: sha256 {'ab' * 32}\n")

    def test_sync_zip_refuses_a_destination_outside_the_root(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            spec = {**self.spec_zip(), "destination": "../escape"}
            with self.assertRaisesRegex(ValueError, "escapes repository"):
                fetcher.sync_zip("src", spec, False, False, root=root, ensure=FakeEnsure())

    def test_sync_file_downloads_to_the_destination_itself(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            spec = {"kind": "file", "url": "u", "sha256": "cd" * 32, "destination": "x/y.c"}
            ensure = FakeEnsure()
            out = StringIO()
            with redirect_stdout(out):
                fetcher.sync_file("f", spec, True, False, root=root, ensure=ensure)
            self.assertEqual(ensure.calls, [("u", "cd" * 32, root / "x/y.c", True, False)])
            self.assertEqual(out.getvalue(), f"verified f: sha256 {'cd' * 32}\n")


class MainTests(unittest.TestCase):
    def run_main(self, manifest: dict, argv: list[str]) -> tuple[int, str]:
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "corpora.json"
            path.write_text(json.dumps(manifest), encoding="utf-8")
            err = StringIO()
            with redirect_stderr(err), redirect_stdout(StringIO()):
                code = fetcher.main(["--manifest", str(path), *argv])
            return code, err.getvalue()

    def test_an_unsupported_kind_fails_with_exit_status_1(self) -> None:
        code, err = self.run_main({"schemaVersion": 1, "artifacts": {"a": {"kind": "tar"}}}, [])
        self.assertEqual(code, 1)
        self.assertEqual(
            err, "binary corpus fetch failed: unsupported artifact kind: tar\n"
        )

    def test_a_manifest_without_the_artifacts_table_is_rejected(self) -> None:
        code, err = self.run_main({"schemaVersion": 1, "corpora": {}}, [])
        self.assertEqual(code, 1)
        self.assertIn("unsupported corpus manifest", err)

    def test_an_unknown_name_is_rejected_with_the_label(self) -> None:
        code, err = self.run_main({"schemaVersion": 1, "artifacts": {}}, ["nope"])
        self.assertEqual(code, 1)
        self.assertEqual(err, "binary corpus fetch failed: unknown binary artifact: nope\n")


if __name__ == "__main__":
    unittest.main()
