from __future__ import annotations

import shutil
import tempfile
import unittest
from pathlib import Path

import check_install_lines as cil

OK = "```bash\nmoon add Luna-Flow/floating@0.12.0\n```\n"
V = {"floating": "0.12.0", "floating-tools": "0.12.0"}
TOOLS = "moon add Luna-Flow/floating-tools@0.12.0\n"


class StaleLinesTest(unittest.TestCase):
    def test_matching_line_passes(self) -> None:
        self.assertEqual(cil.stale_lines(OK, {**V, "floating": "0.12.0"}), [])

    def test_old_version_fails(self) -> None:
        text = "x\nmoon add Luna-Flow/floating@0.11.0\n"
        self.assertEqual(cil.stale_lines(text, {**V, "floating": "0.12.0"}), [(2, "floating", "0.11.0")])

    def test_pre_label_fails_against_release(self) -> None:
        self.assertEqual(cil.stale_lines("moon add Luna-Flow/floating@0.12.0-pre", {**V, "floating": "0.12.0"}), [(1, "floating", "0.12.0-pre")])

    def test_release_fails_against_pre(self) -> None:
        self.assertEqual(cil.stale_lines(OK, {**V, "floating": "0.12.0-pre"}), [(2, "floating", "0.12.0")])

    def test_inline_code_in_prose(self) -> None:
        text = "run `moon add Luna-Flow/floating@0.10.2` now"
        self.assertEqual(cil.stale_lines(text, {**V, "floating": "0.12.0"}), [(1, "floating", "0.10.2")])

    def test_tools_module_matches(self) -> None:
        self.assertEqual(cil.stale_lines(TOOLS, V), [])

    def test_tools_module_old_version_fails(self) -> None:
        text = "x\nmoon add Luna-Flow/floating-tools@0.11.0\n"
        self.assertEqual(cil.stale_lines(text, V), [(2, "floating-tools", "0.11.0")])

    def test_modules_are_compared_with_their_own_version(self) -> None:
        versions = {"floating": "0.12.0", "floating-tools": "0.13.0"}
        text = "moon add Luna-Flow/floating@0.12.0\nmoon add Luna-Flow/floating-tools@0.12.0\n"
        self.assertEqual(cil.stale_lines(text, versions), [(2, "floating-tools", "0.12.0")])

    def test_tools_history_block_is_skipped(self) -> None:
        text = "```bash history\nmoon add Luna-Flow/floating-tools@0.11.0\n```\n"
        self.assertEqual(cil.stale_lines(text, V), [])

    def test_placeholder_is_accepted(self) -> None:
        text = "moon add Luna-Flow/floating-tools@X.Y.Z\nmoon add Luna-Flow/floating@X.Y.Z\n"
        self.assertEqual(cil.stale_lines(text, V), [])

    def test_history_block_is_skipped(self) -> None:
        text = "```bash history\nmoon add Luna-Flow/floating@0.10.2\n```\nmoon add Luna-Flow/floating@0.10.2\n"
        self.assertEqual(cil.stale_lines(text, {**V, "floating": "0.12.0"}), [(4, "floating", "0.10.2")])

    def test_plain_block_is_not_skipped(self) -> None:
        text = "```bash\nmoon add Luna-Flow/floating@0.10.2\n```\n"
        self.assertEqual(cil.stale_lines(text, {**V, "floating": "0.12.0"}), [(2, "floating", "0.10.2")])

    def test_module_version(self) -> None:
        self.assertEqual(cil.module_version('name = "a"\n\nversion = "0.12.0"\n'), "0.12.0")
        self.assertIsNone(cil.module_version("name = 1\n"))


class MainTest(unittest.TestCase):
    def make_root(self, page: str) -> Path:
        root = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, root)
        (root / "library").mkdir()
        (root / "library/moon.mod").write_text('version = "0.12.0"\n')
        (root / "tooling").mkdir()
        (root / "tooling/moon.mod").write_text('version = "0.12.0"\n')
        (root / "doc/manual/floating/tutorial").mkdir(parents=True)
        (root / "doc/manual/floating/tutorial/a.md").write_text(page)
        return root

    def test_clean_tree(self) -> None:
        self.assertEqual(cil.main(["--root", str(self.make_root(OK))]), 0)

    def test_stale_tree(self) -> None:
        self.assertEqual(cil.main(["--root", str(self.make_root(OK.replace("0.12.0", "0.11.0")))]), 1)

    def test_stale_tools_line_in_tree(self) -> None:
        self.assertEqual(cil.main(["--root", str(self.make_root(OK + TOOLS.replace("0.12.0", "0.11.0")))]), 1)

    def test_clean_tools_line_in_tree(self) -> None:
        self.assertEqual(cil.main(["--root", str(self.make_root(OK + TOOLS))]), 0)

    def test_missing_tools_version(self) -> None:
        root = self.make_root(OK)
        (root / "tooling/moon.mod").write_text("name = 1\n")
        self.assertEqual(cil.main(["--root", str(root)]), 1)

    def test_missing_version(self) -> None:
        root = self.make_root(OK)
        (root / "library/moon.mod").write_text("name = 1\n")
        self.assertEqual(cil.main(["--root", str(root)]), 1)


if __name__ == "__main__":
    unittest.main()
