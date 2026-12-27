#!/usr/bin/env python3
"""Regression tests for tools/run_moon_clean_exec.sh."""

from __future__ import annotations

import os
import stat
import subprocess
import tempfile
import unittest
from pathlib import Path


def assert_true(value: bool, message: str) -> None:
    if not value:
        raise AssertionError(message)


def write_executable(path: Path, content: str) -> None:
    path.write_text(content, encoding="utf-8", newline="\n")
    current_mode = path.stat().st_mode
    path.chmod(current_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)


class WasmLinkTests(unittest.TestCase):
    def test_whole_program_default_and_explicit_override(self) -> None:
        wrapper = Path(__file__).resolve().with_name("run_moon_clean_exec.sh")
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "bin").mkdir()
            write_executable(root / "bin" / "moon", '#!/bin/sh\nprintf "%s\\n" "$MOON_SEPARATE_COMPILATION" "$@"\n')
            env = os.environ.copy()
            env["PATH"] = str(root / "bin") + os.pathsep + env["PATH"]
            env.pop("CODEX_MOON_TARGET_DIR", None)
            env.pop("MOON_SEPARATE_COMPILATION", None)
            for cmd, target, override in (("test", "wasm", None), ("build", "all", None), ("test", "wasm", "1")):
                with self.subTest(command=cmd, target=target, override=override):
                    child = env if override is None else dict(env, MOON_SEPARATE_COMPILATION=override)
                    args = [cmd, "--target", target, "--deny-warn"]
                    out = subprocess.check_output(["sh", str(wrapper), *args], cwd=root, env=child, text=True)
                    self.assertEqual(out.splitlines(), [override or "0", "--target-dir", "_build", *args])

    def test_cleanup_and_forwarding(self) -> None:
        self.assertEqual(main(), 0)


def main() -> int:
    repo_root = Path(__file__).resolve().parents[1]
    wrapper = repo_root / "tools" / "run_moon_clean_exec.sh"
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        build_dir = root / "_build" / "wasm-gc" / "debug" / "test"
        build_dir.mkdir(parents=True, exist_ok=True)
        db = build_dir / "test.moon_db"
        shm = build_dir / "test.moon_db-shm"
        wal = build_dir / "test.moon_db-wal"
        db.write_text("stale-db", encoding="utf-8")
        shm.write_text("stale-shm", encoding="utf-8")
        wal.write_text("stale-wal", encoding="utf-8")

        fake_bin = root / "bin"
        fake_bin.mkdir()
        fake_moon = fake_bin / "moon"
        marker = root / "fake-moon-ok.txt"
        write_executable(
            fake_moon,
            f"""#!/bin/sh
set -eu
test ! -e "_build/wasm-gc/debug/test/test.moon_db"
test ! -e "_build/wasm-gc/debug/test/test.moon_db-shm"
test ! -e "_build/wasm-gc/debug/test/test.moon_db-wal"
printf '%s\\n' "$*" > "{marker.name}"
""",
        )

        env = os.environ.copy()
        env["PATH"] = str(fake_bin) + os.pathsep + env["PATH"]
        env.pop("CODEX_MOON_TARGET_DIR", None)
        completed = subprocess.run(
            ["sh", str(wrapper), "test", "tooling/src/consistency/core_wbtest.mbt", "--no-parallelize"],
            cwd=root,
            env=env,
            text=True,
            capture_output=True,
        )
        assert_true(completed.returncode == 0, f"wrapper should succeed: {completed.stderr}")
        assert_true(not db.exists(), "wrapper should remove stale test.moon_db before invoking moon")
        assert_true(not shm.exists(), "wrapper should remove stale test.moon_db-shm before invoking moon")
        assert_true(not wal.exists(), "wrapper should remove stale test.moon_db-wal before invoking moon")
        assert_true(marker.exists(), "fake moon should have been invoked after cleanup")
        invoked = marker.read_text(encoding="utf-8").strip()
        assert_true(
            invoked == "--target-dir _build test tooling/src/consistency/core_wbtest.mbt --no-parallelize",
            f"wrapper should forward moon arguments verbatim, got: {invoked!r}",
        )

        isolated_target = root / "custom-target"
        isolated_target.mkdir()
        custom_db = isolated_target / "test.moon_db"
        custom_db.write_text("custom-stale-db", encoding="utf-8")
        custom_marker = root / "fake-moon-custom.txt"
        write_executable(
            fake_moon,
            f"""#!/bin/sh
set -eu
test ! -e "custom-target/test.moon_db"
printf '%s\\n' "$*" > "{custom_marker.name}"
""",
        )
        env["CODEX_MOON_TARGET_DIR"] = "custom-target"
        completed = subprocess.run(
            ["sh", str(wrapper), "check", "library/src/decimal"],
            cwd=root,
            env=env,
            text=True,
            capture_output=True,
        )
        assert_true(completed.returncode == 0, f"wrapper should support custom target dir: {completed.stderr}")
        assert_true(not custom_db.exists(), "wrapper should remove stale db files from custom target dir")
        assert_true(custom_marker.exists(), "fake moon should have been invoked with custom target dir")
        custom_invoked = custom_marker.read_text(encoding="utf-8").strip()
        assert_true(
            custom_invoked == "--target-dir custom-target check library/src/decimal",
            f"wrapper should pass custom target dir through to moon, got: {custom_invoked!r}",
        )
    print("[test] run_moon_clean_exec removes stale test.moon_db files before invoking moon")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
