"""Tests of tools/table_io.py. Every expected string is written out by hand; none is produced by
`table_io` or by a copy of its code. The old normalisers below are copies of the rules that the
generators used before this module; they are the reference for what the new rule must not accept."""

from __future__ import annotations

import io
import re
import sys
import tempfile
import unittest
import unittest.mock
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import table_io  # noqa: E402


def old_join_split(text: str) -> str:  # arith, round, div_long, enclosure, exponent_field, hex_*, function_boundary
    return "".join(text.split()).replace(",)", ")").replace(",]", "]")


def old_re_sub(text: str) -> str:  # ctx_limit, gda_*, ieee_ops, pm1, rcp
    return re.sub(r"\s+", "", text).replace(",)", ")").replace(",]", "]")


def old_paren_only(text: str) -> str:  # div_range, quantum
    return "".join(text.split()).replace(",)", ")")


def old_no_comma(text: str) -> str:  # clamp_fold
    return "".join(text.split())


def old_all_closers(text: str) -> str:  # atan2pi_scaled, conversion, exp_range, to_bin, interchange, oracle_rows, plain_ctx
    squeezed = "".join(text.split())
    for closer in (")", "]", "}"):
        squeezed = squeezed.replace("," + closer, closer)
    return squeezed


OLD_RULES = {
    "join_split": old_join_split,
    "re_sub": old_re_sub,
    "paren_only": old_paren_only,
    "no_comma": old_no_comma,
    "all_closers": old_all_closers,
}

TABLE = 'fn rows() -> Array[(String, Int)] {\n  [\n    ("a  b", 1), ("c", 2),\n  ]\n}\n'
REWRAPPED = 'fn rows() -> Array[(String, Int)] {\n  [\n    ("a  b", 1),\n    ("c", 2)\n  ]\n}\n'


class NormalisedTest(unittest.TestCase):
    def test_whitespace_and_trailing_commas_inside_brackets_go(self) -> None:
        self.assertEqual(table_io.normalised("(1, 2,\n)"), "(1,2)")
        self.assertEqual(table_io.normalised("[\n  1,\n  2,\n]"), "[1,2]")
        self.assertEqual(table_io.normalised("{ a: 1 }"), "{a:1}")
        self.assertEqual(table_io.normalised("{ a: 1, }"), "{a:1,}")  # no table has a comma before `}`: a difference

    def test_rewrapped_table_is_the_same_table(self) -> None:
        self.assertEqual(table_io.normalised(TABLE), table_io.normalised(REWRAPPED))

    def test_names_do_not_fuse(self) -> None:
        self.assertEqual(table_io.normalised("let   x"), "let x")
        self.assertEqual(table_io.normalised("letx"), "letx")
        self.assertNotEqual(table_io.normalised("let x"), table_io.normalised("letx"))

    def test_string_literals_are_verbatim(self) -> None:
        self.assertEqual(table_io.normalised('("a  b", 1)'), '("a  b",1)')
        self.assertEqual(table_io.normalised('("a \\" ,)", 1)'), '("a \\" ,)",1)')

    def test_comment_and_multiline_string_lines_are_verbatim(self) -> None:
        self.assertEqual(table_io.normalised("  // a   b  \nx"), "// a   b\nx")
        self.assertEqual(table_io.normalised("  #|a  b \nx"), "#|a  b\nx")
        self.assertEqual(table_io.normalised("//c\n\nx"), "//c\nx")

    def test_a_line_break_outside_brackets_is_kept(self) -> None:
        self.assertEqual(table_io.normalised("let a = 1\nlet b = 2"), "let a=1\nlet b=2")
        self.assertEqual(table_io.normalised("let a = 1\n\n\nlet b = 2"), "let a=1\nlet b=2")

    def test_a_comma_that_is_not_trailing_stays(self) -> None:
        self.assertEqual(table_io.normalised("(1 ,2)"), "(1,2)")
        self.assertEqual(table_io.normalised("(1,)"), "(1)")

    def test_depth_returns_to_zero_after_each_bracket(self) -> None:
        # a line break between two statements counts again after an earlier bracket closed
        self.assertNotEqual(table_io.normalised("f(1)\ng(2)"), table_io.normalised("f(1) g(2)"))
        self.assertEqual(table_io.normalised("f(1)\ng(2)"), "f(1)\ng(2)")
        function = "fn f() -> Int {\n  [1, 2]\n}\nfn g() -> Int {\n  3\n}\n"
        self.assertEqual(table_io.normalised(function), "fn f()->Int{[1,2]}\nfn g()->Int{3}")
        self.assertNotEqual(table_io.normalised(function), table_io.normalised(function.replace("}\nfn g", "} fn g")))

    def test_an_underscore_is_part_of_a_name(self) -> None:
        self.assertEqual(table_io.normalised("a  _b"), "a _b")
        self.assertNotEqual(table_io.normalised("a _b"), table_io.normalised("a_b"))
        self.assertNotEqual(table_io.normalised("x_ y"), table_io.normalised("x_y"))

    def test_empty_text(self) -> None:
        self.assertEqual(table_io.normalised(""), "")
        self.assertEqual(table_io.normalised(" \n "), "")


class PerturbationTest(unittest.TestCase):
    """For each rule that a generator used: whitespace only passes, a changed digit fails and a moved
    trailing comma fails, under the new rule; and what the new rule accepts that the old one rejected."""

    BASE = '[\n  ("x", 1, 22),\n  ("y", 3, 4),\n]\n'

    def test_whitespace_only_passes_everywhere(self) -> None:
        spaced = '[ ("x",1,22) , ("y", 3,\n 4)\n,\n]'
        self.assertEqual(table_io.normalised(self.BASE), table_io.normalised(spaced))
        for name, rule in OLD_RULES.items():
            if name != "no_comma":  # the comma-free variant also drops nothing, but needs the same commas
                self.assertEqual(rule(self.BASE), rule(spaced), name)

    def test_a_changed_digit_fails(self) -> None:
        digit = '[\n  ("x", 1, 23),\n  ("y", 3, 4),\n]\n'
        self.assertNotEqual(table_io.normalised(self.BASE), table_io.normalised(digit))
        for name, rule in OLD_RULES.items():
            self.assertNotEqual(rule(self.BASE), rule(digit), name)

    def test_a_moved_trailing_comma_fails(self) -> None:
        moved = '[\n  ("x", 1, 22,),\n  ("y", 3, 4)\n]\n'  # the comma before `)` moved off the last row
        shifted = '[\n  ("x", 1, 22),\n  ("y", 3, 4),\n,]\n'  # a second comma before the closer
        self.assertEqual(table_io.normalised(self.BASE), table_io.normalised(moved))  # both are trailing commas
        self.assertEqual(table_io.normalised(shifted), '[("x",1,22),("y",3,4),]')
        self.assertNotEqual(table_io.normalised(self.BASE), table_io.normalised(shifted))
        misplaced = '[\n  ("x", 1,) 22,\n  ("y", 3, 4),\n]\n'
        self.assertNotEqual(table_io.normalised(self.BASE), table_io.normalised(misplaced))

    def test_comma_between_two_values_moved_fails(self) -> None:
        before = '(1, 2)'
        after = '(1 2,)'
        self.assertNotEqual(table_io.normalised(before), table_io.normalised(after))
        self.assertNotEqual(old_all_closers(before), old_all_closers(after))

    def test_the_new_rule_rejects_what_the_old_one_accepted(self) -> None:
        # whitespace inside a string literal
        a, b = '("a b", 1)', '("ab", 1)'
        self.assertEqual(old_join_split(a), old_join_split(b))
        self.assertNotEqual(table_io.normalised(a), table_io.normalised(b))
        # two names that fused
        a, b = "let x = 1", "letx = 1"
        self.assertEqual(old_re_sub(a), old_re_sub(b))
        self.assertNotEqual(table_io.normalised(a), table_io.normalised(b))
        # two lines joined outside any bracket
        a, b = "let a = 1\nlet b = 2", "let a = 1 let b = 2"
        self.assertEqual(old_all_closers(a), old_all_closers(b))
        self.assertNotEqual(table_io.normalised(a), table_io.normalised(b))
        # whitespace inside a comment
        a, b = "// a b\nx", "// ab\nx"
        self.assertEqual(old_join_split(a), old_join_split(b))
        self.assertNotEqual(table_io.normalised(a), table_io.normalised(b))

    def test_the_new_rule_accepts_what_the_weaker_old_rules_rejected(self) -> None:
        # `,]` before a closing bracket: the comma-free and the paren-only rules kept it
        a, b = "[1, 2,]", "[1, 2]"
        self.assertEqual(table_io.normalised(a), table_io.normalised(b))
        self.assertNotEqual(old_no_comma(a), old_no_comma(b))
        self.assertNotEqual(old_paren_only(a), old_paren_only(b))
        a, b = "(1, 2,)", "(1, 2)"
        self.assertNotEqual(old_no_comma(a), old_no_comma(b))

    def test_a_comma_before_a_brace_is_still_a_difference(self) -> None:
        a, b = "{ x: 1, }", "{ x: 1 }"
        for name, rule in OLD_RULES.items():
            if name != "all_closers":
                self.assertNotEqual(rule(a), rule(b), name)
        self.assertNotEqual(table_io.normalised(a), table_io.normalised(b))


class SameTextTest(unittest.TestCase):
    def test_moonbit_files_ignore_layout(self) -> None:
        self.assertTrue(table_io.same_text(Path("t_wbtest.mbt"), TABLE, REWRAPPED))

    def test_moonbit_files_see_a_changed_value(self) -> None:
        self.assertFalse(table_io.same_text(Path("t_wbtest.mbt"), TABLE, TABLE.replace('"c", 2', '"c", 3')))

    def test_other_files_are_compared_byte_for_byte(self) -> None:
        self.assertTrue(table_io.same_text(Path("rows.txt"), "a b\n", "a b\n"))
        self.assertFalse(table_io.same_text(Path("rows.txt"), "a b\n", "a  b\n"))
        self.assertFalse(table_io.same_text(Path("rows.json"), '{"a": 1}\n', '{"a":1}\n'))
        self.assertFalse(table_io.same_text(Path("rows.itl"), "a\n", "a"))


class StaleFilesTest(unittest.TestCase):
    def test_a_missing_file_is_stale_and_a_matching_one_is_not(self) -> None:
        outputs = [table_io.Output(Path("a.txt"), "x\n"), table_io.Output(Path("b_wbtest.mbt"), "y\n"), table_io.Output(Path("c.txt"), "z\n")]
        committed = {Path("a.txt"): "x\n", Path("c.txt"): "other\n"}  # b_wbtest.mbt does not exist
        self.assertEqual(table_io.stale_files(outputs, committed.get), [Path("b_wbtest.mbt"), Path("c.txt")])
        self.assertEqual(table_io.stale_files(outputs[:1], committed.get), [])


class ParseModeTest(unittest.TestCase):
    def test_default_is_write(self) -> None:
        self.assertFalse(table_io.parse_mode([]).check)

    def test_write_option(self) -> None:
        self.assertFalse(table_io.parse_mode(["--write"]).check)

    def test_check_option(self) -> None:
        self.assertTrue(table_io.parse_mode(["--check"]).check)

    def test_both_options_are_an_error(self) -> None:
        with self.assertRaises(SystemExit) as raised, unittest.mock.patch("sys.stderr", io.StringIO()):
            table_io.parse_mode(["--check", "--write"])
        self.assertEqual(raised.exception.code, 2)

    def test_unknown_option_is_an_error(self) -> None:
        with self.assertRaises(SystemExit) as raised, unittest.mock.patch("sys.stderr", io.StringIO()):
            table_io.parse_mode(["--fast"])
        self.assertEqual(raised.exception.code, 2)


class MessageTest(unittest.TestCase):
    def test_messages(self) -> None:
        self.assertEqual(
            table_io.stale_message("generate_x.py", [Path("a.mbt"), Path("b.mbt")]),
            "generate_x.py: stale: a.mbt, b.mbt; run python3 tools/generate_x.py",
        )
        self.assertEqual(table_io.match_message("generate_x.py", 1), "generate_x.py: 1 file matches")
        self.assertEqual(table_io.match_message("generate_x.py", 3), "generate_x.py: 3 files match")
        outputs = [table_io.Output(Path("a.mbt"), "abc"), table_io.Output(Path("b.mbt"), "é")]
        self.assertEqual(table_io.wrote_message("generate_x.py", outputs), "generate_x.py: wrote 2 files, 5 bytes")
        self.assertEqual(table_io.wrote_message("generate_x.py", outputs[:1]), "generate_x.py: wrote 1 file, 3 bytes")

    def test_skipped_line_holds_the_word_the_nightly_looks_for(self) -> None:
        out = io.StringIO()
        self.assertEqual(table_io.skipped("t.py", "no C compiler", out), 0)
        self.assertEqual(out.getvalue(), "t.py: skipped: no C compiler\n")


class RunTest(unittest.TestCase):
    def setUp(self) -> None:
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.out = io.StringIO()
        self.err = io.StringIO()

    def call(self, argv: list[str], outputs: list[table_io.Output]) -> int:
        return table_io.run("generate_x.py", lambda: outputs, argv, stdout=self.out, stderr=self.err)

    def test_write_creates_the_files(self) -> None:
        target = self.root / "t_wbtest.mbt"
        self.assertEqual(self.call([], [table_io.Output(target, TABLE)]), 0)
        self.assertEqual(target.read_bytes(), TABLE.encode("utf-8"))
        self.assertEqual(self.out.getvalue(), f"generate_x.py: wrote 1 file, {len(TABLE)} bytes\n")
        self.assertEqual(self.err.getvalue(), "")

    def test_check_passes_on_a_rewrapped_file(self) -> None:
        target = self.root / "t_wbtest.mbt"
        target.write_text(REWRAPPED, encoding="utf-8")
        self.assertEqual(self.call(["--check"], [table_io.Output(target, TABLE)]), 0)
        self.assertEqual(self.out.getvalue(), "generate_x.py: 1 file matches\n")
        self.assertEqual(self.err.getvalue(), "")
        self.assertEqual(target.read_text(encoding="utf-8"), REWRAPPED)  # a check writes nothing

    def test_check_fails_with_one_line_on_stderr(self) -> None:
        target = self.root / "t_wbtest.mbt"
        target.write_text(TABLE.replace("22", "23").replace("2)", "9)"), encoding="utf-8")
        self.assertEqual(self.call(["--check"], [table_io.Output(target, TABLE)]), 1)
        self.assertEqual(self.out.getvalue(), "")
        self.assertEqual(self.err.getvalue(), f"generate_x.py: stale: {target}; run python3 tools/generate_x.py\n")

    def test_a_missing_file_is_stale(self) -> None:
        target = self.root / "missing.txt"
        self.assertEqual(self.call(["--check"], [table_io.Output(target, "a\n")]), 1)
        self.assertIn("stale", self.err.getvalue())
        self.assertFalse(target.exists())

    def test_several_files_are_named_in_the_one_line(self) -> None:
        good, bad_one, bad_two = (self.root / name for name in ("good.txt", "one.txt", "two.txt"))
        good.write_text("g\n", encoding="utf-8")
        outputs = [table_io.Output(good, "g\n"), table_io.Output(bad_one, "1\n"), table_io.Output(bad_two, "2\n")]
        self.assertEqual(self.call(["--check"], outputs), 1)
        self.assertEqual(self.err.getvalue(), f"generate_x.py: stale: {bad_one}, {bad_two}; run python3 tools/generate_x.py\n")

    def test_write_then_check_agree(self) -> None:
        outputs = [table_io.Output(self.root / "a.txt", "a\n"), table_io.Output(self.root / "b_wbtest.mbt", TABLE)]
        self.assertEqual(self.call(["--write"], outputs), 0)
        self.assertEqual(self.call(["--check"], outputs), 0)


class EmbeddedAndPrepareTest(unittest.TestCase):
    TABLE_ROWS = '///|\nlet rows : Array[(String, String)] = [\n  ("a", "b"),\n]\n'
    FILE = '// header\n\ntest "x" { assert_eq(1, 1) }\n\n' + TABLE_ROWS + '\ntest "y" { assert_eq(2, 2) }\n'

    def output(self, text: str, **kwargs) -> table_io.Output:
        return table_io.Output(Path("t_wbtest.mbt"), text, embedded=True, **kwargs)

    def test_a_table_inside_a_larger_file_matches(self) -> None:
        self.assertTrue(table_io.output_matches(self.output(self.TABLE_ROWS), self.FILE))

    def test_the_table_is_found_when_the_file_was_rewrapped(self) -> None:
        wrapped = self.FILE.replace('("a", "b"),', '(\n    "a",\n    "b",\n  ),')
        self.assertTrue(table_io.output_matches(self.output(self.TABLE_ROWS), wrapped))

    def test_a_changed_row_or_a_missing_table_does_not_match(self) -> None:
        self.assertFalse(table_io.output_matches(self.output(self.TABLE_ROWS.replace('"b"', '"c"')), self.FILE))
        self.assertFalse(table_io.output_matches(self.output(self.TABLE_ROWS), "// header\n"))

    def test_prepare_is_applied_to_both_texts(self) -> None:
        drop = lambda text: "".join(line for line in text.splitlines(keepends=True) if not line.startswith("// v"))
        generated = "// v 3.15\nrow 1\n"
        committed = "// v 3.13\nrow 1\n"
        plain = table_io.Output(Path("t.txt"), generated)
        self.assertFalse(table_io.output_matches(plain, committed))
        self.assertTrue(table_io.output_matches(table_io.Output(Path("t.txt"), generated, prepare=drop), committed))
        self.assertFalse(table_io.output_matches(table_io.Output(Path("t.txt"), generated.replace("1", "2"), prepare=drop), committed))

    def test_a_write_prints_an_embedded_table_and_writes_nothing(self) -> None:
        with tempfile.TemporaryDirectory() as name:
            target = Path(name) / "t_wbtest.mbt"
            out = io.StringIO()
            built = [table_io.Output(target, self.TABLE_ROWS, embedded=True, preface="// from Python 3\n")]
            self.assertEqual(table_io.write_outputs("t.py", built, out), 0)
            self.assertEqual(out.getvalue(), "// from Python 3\n" + self.TABLE_ROWS)
            self.assertFalse(target.exists())


class PartsTest(unittest.TestCase):
    """`check_outputs` and `write_outputs`, the two halves of `run`, for tools that add their own options."""

    def test_write_then_check(self) -> None:
        with tempfile.TemporaryDirectory() as name:
            target = Path(name) / "rows.txt"
            outputs = [table_io.Output(target, "a\n")]
            out, err = io.StringIO(), io.StringIO()
            self.assertEqual(table_io.write_outputs("t.py", outputs, out), 0)
            self.assertEqual(out.getvalue(), "t.py: wrote 1 file, 2 bytes\n")
            out = io.StringIO()
            self.assertEqual(table_io.check_outputs("t.py", outputs, out, err), 0)
            self.assertEqual((out.getvalue(), err.getvalue()), ("t.py: 1 file matches\n", ""))
            target.write_text("b\n", encoding="utf-8")
            out, err = io.StringIO(), io.StringIO()
            self.assertEqual(table_io.check_outputs("t.py", outputs, out, err), 1)
            self.assertEqual((out.getvalue(), err.getvalue()), ("", f"t.py: stale: {target}; run python3 tools/t.py\n"))


class RegistryTest(unittest.TestCase):
    def test_register_records_the_file_name(self) -> None:
        before = table_io.registered()
        table_io.register(Path("/somewhere/tools/zz_generate_probe_rows.py"))
        self.addCleanup(table_io._REGISTRY.pop, "zz_generate_probe_rows.py")
        after = table_io.registered()
        self.assertEqual(set(after) - set(before), {"zz_generate_probe_rows.py"})
        self.assertEqual(list(after), sorted(after))

    def test_registering_twice_is_one_entry(self) -> None:
        table_io.register("/x/tools/zz_twice.py")
        table_io.register("/x/tools/zz_twice.py")
        self.addCleanup(table_io._REGISTRY.pop, "zz_twice.py")
        self.assertEqual(table_io.registered().count("zz_twice.py"), 1)


if __name__ == "__main__":
    unittest.main()
