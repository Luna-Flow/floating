import io
import subprocess
import unittest
from contextlib import redirect_stderr, redirect_stdout
from unittest.mock import patch

import check_doc_examples as tool


def page(slug: str) -> tool.Page:
    return tool.Page(
        path=tool.MANUAL_ROOT / f"{slug}.md",
        slug=slug,
        blocks=("test \"x\" { assert_eq(1, 1) }",),
        aliases=(),
        unknown_aliases=(),
    )


class DocExamplesTests(unittest.TestCase):
    def test_one_moon_call_covers_every_page(self) -> None:
        directories = [tool.LIBRARY_GENERATED_ROOT / "a", tool.LIBRARY_GENERATED_ROOT / "b"]
        command = tool.moon_test_command(directories, "native")
        self.assertEqual(command.count("test"), 1)
        self.assertEqual(
            command[3:5],
            ("library/src/_generated_doc_examples/a", "library/src/_generated_doc_examples/b"),
        )
        self.assertEqual(command[-3:], ("--target", "native", "--deny-warn"))

    def test_pages_using_a_tools_package_are_compiled_in_the_tools_module(self) -> None:
        library_page = page("internal")
        tools_page = page("cli")
        tools_page = tool.Page(
            tools_page.path, tools_page.slug, tools_page.blocks, ("gda_expr", "decimal"), ()
        )
        self.assertEqual(tool.generated_root(library_page), tool.LIBRARY_GENERATED_ROOT)
        self.assertEqual(tool.generated_root(tools_page), tool.TOOLS_GENERATED_ROOT)
        aliases = tool.alias_map()
        self.assertEqual(aliases["gda_expr"], "Luna-Flow/floating-tools/frontend/gda_expr")
        self.assertEqual(aliases["decimal"], "Luna-Flow/floating/decimal")

    def run_checker(self, stdout: str, stderr: str = "", status: int = 0) -> tuple[int, str]:
        result = subprocess.CompletedProcess(["moon"], status, stdout, stderr)
        log = io.StringIO()
        with (
            patch.object(tool, "GENERATED_ROOTS", ()),
            patch.object(tool, "collect_pages", return_value=[page("example")]),
            patch.object(tool, "write_package", return_value=tool.LIBRARY_GENERATED_ROOT / "example"),
            patch.object(tool.subprocess, "run", return_value=result),
            redirect_stdout(log),
            redirect_stderr(log),
        ):
            code = tool.main([])
        return code, log.getvalue()

    def test_all_summaries_contribute_only_executed_tests(self) -> None:
        old = "Total tests: 1, passed: 1, failed: 0."
        current = "Total tests: 5, passed: 3, failed: 0, skipped: 2."
        self.assertEqual(tool.parse_totals(old + "\r\n" + current), (4, 4, 0))
        code, log = self.run_checker(old, current)
        self.assertEqual(code, 0)
        self.assertIn("4 tests pass", log)

    def test_a_pass_cannot_mask_a_failed_empty_or_invalid_summary(self) -> None:
        good = "Total tests: 1, passed: 1, failed: 0."
        for bad in (
            "Total tests: 2, passed: 0, failed: 1, skipped: 1.",
            "Total tests: 2, passed: 0, failed: 0, skipped: 2.",
            "Total tests: 0, passed: 0, failed: 0.",
            "Total tests: 2, passed: 2, failed: 0, skipped: 1.",
            "Total tests: 1, passed: 1, failed: 0, skipped: ?.",
        ):
            for output in (bad, bad + "\n" + good, good + "\n" + bad):
                with self.subTest(output=output):
                    code, log = self.run_checker(output)
                    self.assertEqual(code, 1)
                    self.assertIn(bad, log)
                    self.assertNotIn("tests pass", log)

    def test_a_pass_requires_a_summary_and_a_clean_exit(self) -> None:
        self.assertEqual(self.run_checker("no summary")[0], 1)
        self.assertEqual(self.run_checker("Total tests: 1, passed: 1, failed: 0.", status=1)[0], 1)

    def test_failures_are_attributed_to_pages_by_package_directory(self) -> None:
        pages = [page("getting_started"), page("verification")]
        output = "[Luna-Flow/floating/_generated_doc_examples/verification] test ... library/src/_generated_doc_examples/verification/README.mbt.md:12 failed"
        self.assertEqual([p.slug for p in tool.failing_pages(output, pages)], ["verification"])
        windows = r"tooling\src\_generated_doc_examples\verification\README.mbt.md:12 failed"
        self.assertEqual(tool.failing_pages(windows, pages), [pages[1]])
        self.assertEqual(tool.failing_pages("other output", pages), [])

    def test_checkable_blocks_skip_nocheck(self) -> None:
        text = "```moonbit\nlet a = 1\n```\n```moonbit nocheck\nlet b = 2\n```\n"
        self.assertEqual(tool.checkable_blocks(text), ["let a = 1"])


if __name__ == "__main__":
    unittest.main()
