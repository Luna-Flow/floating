from __future__ import annotations

import io
import json
import shutil
import tempfile
import textwrap
import unittest
from collections import Counter
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path

import check_test_oracles as oracles
import test_inventory as inv

HANDWRITTEN = '''\
///|
// oracle: A
// source: written out from IEEE 754-2019 7.2 for the ten operand classes
// shares: nothing
// obligation: standard conformance
test "alpha" {
  assert_eq(f(1), 1)
}

///|
// oracle: B, S
// source: a second algorithm in this repository, checked by a table
// shares: add
// primitives: add has level A tests in b_test
test "beta" {
  assert_eq(f(2), 2)
}

///|
test "gamma" {
  assert_eq(f(3), 3)
}

///|
// Oracle (level S): a round trip of the parser.
test "delta" {
  assert_eq(from_string(to_string(x)), x)
}

///|
// oracle: C
// source: the code under test itself
// shares: everything
test "epsilon" {
  assert_eq(f(5), 5)
}

///|
test "zeta" { assert_eq(f(6), 6) }
'''

TABLE = '''\
// oracle-file: A
// producer: tools/gen.py
// input: none
// library-ran: no

///|
// oracle: as the file
test "row one" {
  assert_eq(1, 1)
}
'''


class InventoryTest(unittest.TestCase):
    def make_root(self, files: dict[str, str], debt: str = "") -> Path:
        root = Path(tempfile.mkdtemp(prefix="inventory-"))
        self.addCleanup(lambda: shutil.rmtree(root, True))
        for name, text in files.items():
            path = root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(textwrap.dedent(text))
        (root / "tools").mkdir(exist_ok=True)
        (root / "tools" / "gen.py").write_text("")
        (root / "tools" / "oracle_debt.txt").write_text(debt)
        return root

    def scan(self, files: dict[str, str], debt: str = "", timing: dict | None = None):
        root = self.make_root(files, debt)
        return root, *inv.scan(root, timing or {})

    def by_name(self, records):
        return {record["name"]: record for record in records}

    def test_each_kind_of_declaration_is_read_as_the_checker_counts_it(self) -> None:
        _, records, _ = self.scan({"library/src/p/a_wbtest.mbt": HANDWRITTEN})
        named = self.by_name(records)
        self.assertEqual(["alpha", "beta", "gamma", "delta", "epsilon", "zeta"], [r["name"] for r in records])
        self.assertEqual(("key", "A", ["A"]), (named["alpha"]["declaration"], named["alpha"]["oracle_level"], named["alpha"]["declared_levels"]))
        self.assertEqual(("key", "B", ["B"], ["B", "S"]), (named["beta"]["declaration"], named["beta"]["oracle_level"], named["beta"]["declared_levels"], named["beta"]["stated_levels"]))
        self.assertEqual(("none", "none", []), (named["gamma"]["declaration"], named["gamma"]["oracle_level"], named["gamma"]["declared_levels"]))
        self.assertEqual(("prose", "prose S"), (named["delta"]["declaration"], named["delta"]["oracle_level"]))
        self.assertEqual(("invalid", "invalid", []), (named["epsilon"]["declaration"], named["epsilon"]["oracle_level"], named["epsilon"]["declared_levels"]))
        self.assertEqual("none", named["zeta"]["oracle_level"])

    def test_header_lines_are_copied_and_absent_ones_are_null(self) -> None:
        _, records, _ = self.scan({"library/src/p/a_wbtest.mbt": HANDWRITTEN})
        named = self.by_name(records)
        alpha = named["alpha"]
        self.assertEqual("written out from IEEE 754-2019 7.2 for the ten operand classes", alpha["source"])
        self.assertEqual("nothing", alpha["shares"])
        self.assertEqual((["// shares: a"], "unknown"), inv.split_obligation(["// shares: a", "// obligation:"]))
        self.assertEqual((["// shares: x"], "kind two"), inv.split_obligation(["// shares: x", "// obligation: kind", "// two"]))
        self.assertIsNone(alpha["primitives"])
        self.assertIsNone(alpha["producer"])
        self.assertEqual("standard conformance", alpha["obligation"])
        self.assertEqual("add has level A tests in b_test", named["beta"]["primitives"])
        self.assertEqual("unknown", named["beta"]["obligation"])
        self.assertEqual("unknown", alpha["semantic_class"])
        self.assertEqual("unknown", alpha["block_seconds"])
        self.assertIsNone(named["gamma"]["source"])

    def test_package_line_and_end_of_block(self) -> None:
        _, records, _ = self.scan({"library/src/p/q/a_wbtest.mbt": HANDWRITTEN})
        named = self.by_name(records)
        self.assertEqual("library/src/p/q", named["alpha"]["package"])
        self.assertEqual(6, named["alpha"]["line"])
        self.assertEqual((8, 3), (named["alpha"]["end_line"], named["alpha"]["source_lines"]))
        self.assertEqual((1, 1), (named["zeta"]["end_line"] - named["zeta"]["line"] + 1, named["zeta"]["source_lines"]))

    def test_an_end_that_cannot_be_found_is_unknown(self) -> None:
        lines = ['test "a" {', "  x", 'test "b" {', "}"]
        self.assertIsNone(inv.block_end(lines, 1, 3))
        self.assertEqual(4, inv.block_end(lines, 3, None))
        self.assertEqual(1, inv.block_end(['test "c" { ok }'], 1, None))

    def test_file_declaration_covers_the_blocks_that_say_as_the_file(self) -> None:
        _, records, _ = self.scan({"library/src/p/x_rows_wbtest.mbt": TABLE})
        row = records[0]
        self.assertEqual(("as_the_file", ["A"]), (row["declaration"], row["declared_levels"]))
        self.assertEqual({"levels": ["A"], "producer": "tools/gen.py"}, row["file_oracle_header"])
        self.assertTrue(row["generated_table_by_name"])

    def test_a_block_in_the_debt_list_is_not_counted(self) -> None:
        _, records, _ = self.scan({"library/src/p/a_wbtest.mbt": 'test "old" { }\n'}, debt="library/src/p/a_wbtest.mbt::old\tA\n")
        self.assertEqual(("debt", "debt", True), (records[0]["declaration"], records[0]["oracle_level"], records[0]["in_debt_list"]))

    def test_generated_names(self) -> None:
        for name, expected in [
            ("library/src/p/arith_rows_wbtest.mbt", True),
            ("library/src/p/bottom_table_wbtest.mbt", True),
            ("library/src/p/bottom_table_check_wbtest.mbt", True),
            ("library/src/p/arith_wbtest.mbt", False),
            ("library/src/rows_of_things/arith_wbtest.mbt", False),
            ("library/src/p/arrows_wbtest.mbt", False),
            ("library/src/p/tablet_wbtest.mbt", False),
        ]:
            self.assertEqual(expected, inv.is_generated_name(name), name)

    def test_timing_is_joined_by_file_and_unknown_without_it(self) -> None:
        files = {"library/src/p/a_wbtest.mbt": 'test "a" {\n}\n', "library/src/p/b_wbtest.mbt": 'test "b" {\n}\n'}
        timing = inv.timing_by_file([{"file": "library/src/p/a_wbtest.mbt", "tests": 1, "seconds": 1.5}])
        _, records, _ = self.scan(files, timing=timing)
        self.assertEqual([1.5, "unknown"], [r["file_seconds"] for r in records])
        self.assertEqual(["unknown"] * 2, [r["file_seconds"] for r in self.scan(files)[1]])

    def test_signals(self) -> None:
        text = textwrap.dedent(
            '''\
            ///|
            // oracle: S
            // source: the numbers from running the library once and pasting the output
            // shares: nothing
            test "s" {
              assert_eq(x, x)
              let y = from_string(to_string(x))
            }
            '''
        )
        _, records, _ = self.scan({"library/src/p/a_wbtest.mbt": text})
        signals = records[0]["signals"]
        self.assertTrue(signals["source_admits_library"])
        self.assertTrue(signals["same_argument_assert"])
        self.assertTrue(signals["roundtrip_on_one_line"])
        self.assertEqual(2, signals["body_lines"])

    def test_continuation_lines_of_other_keys_survive_with_and_without_an_obligation(self) -> None:
        for obligation in (["// obligation: rounding"], []):
            comment = ["// oracle: A", "// source: first half", "// second half", "// shares: x", "// and y"] + obligation
            rest, kind = inv.split_obligation(comment)
            self.assertEqual(comment[:5], rest)
            values = oracles.parse_keys(rest)
            self.assertEqual("first half second half", values["source"])
            self.assertEqual("x and y", values["shares"])
            self.assertEqual("rounding" if obligation else "unknown", kind)
        rest, kind = inv.split_obligation(["// source: s", "// obligation: k", "// more", "// shares: z", "// zz"])
        self.assertEqual((["// source: s", "// shares: z", "// zz"], "k more"), (rest, kind))

    def test_a_parse_and_a_format_on_different_lines_is_not_a_round_trip(self) -> None:
        text = 'test "p" {\n  let x = Decimal::from_string("1").unwrap()\n  assert_eq(x.to_string(), "1")\n}\n'
        _, records, _ = self.scan({"library/src/p/a_wbtest.mbt": text})
        self.assertFalse(records[0]["signals"]["roundtrip_on_one_line"])

    def test_clean_block_has_no_signals(self) -> None:
        _, records, _ = self.scan({"library/src/p/a_wbtest.mbt": HANDWRITTEN})
        signals = self.by_name(records)["alpha"]["signals"]
        self.assertEqual((False, False, False), (signals["source_admits_library"], signals["same_argument_assert"], signals["roundtrip_on_one_line"]))

    def test_duplicate_bodies_need_four_lines_and_ignore_comments_and_spacing(self) -> None:
        body = "  let a = 1\n  let b = 2\n  let c = 3\n  assert_eq(a + b, c)\n"
        files = {
            "library/src/p/a_wbtest.mbt": f'///|\n// oracle: A\ntest "one" {{\n{body}}}\n\n///|\ntest "short" {{\n  ok\n  ok\n}}\n',
            "library/src/q/a_wbtest.mbt": f'///|\ntest "two" {{\n  // note\n{body.replace("let a", "let   a")}}}\n\n///|\ntest "short" {{\n  ok\n  ok\n}}\n',
        }
        _, records, _ = self.scan(files)
        groups = inv.duplicate_bodies(records)
        self.assertEqual([["one", "two"]], [[r["name"] for r in g] for g in groups])
        self.assertEqual([], inv.repeated_names(records))
        more = self.scan({"library/src/p/a_wbtest.mbt": 'test "same" { }\n', "library/src/p/b_wbtest.mbt": 'test "same" { }\n', "library/src/q/a_wbtest.mbt": 'test "same" { }\n'})[1]
        self.assertEqual([["same", "same"]], [[r["name"] for r in g] for g in inv.repeated_names(more) if len(g) == 2])

    def test_summary_counts_and_table_share(self) -> None:
        root, records, file_lines = self.scan({"library/src/p/a_wbtest.mbt": HANDWRITTEN, "library/src/p/x_rows_wbtest.mbt": TABLE})
        summary = inv.summary_tables(records, file_lines)
        self.assertEqual(7, summary["blocks"])
        self.assertEqual({"A": 2, "B": 1, "invalid": 1, "none": 2, "prose S": 1}, summary["by_package"]["library/src/p"])
        a_lines = len(textwrap.dedent(HANDWRITTEN).splitlines())
        x_lines = len(TABLE.splitlines())
        self.assertEqual((19, 3, 0), (summary["block_lines"], summary["block_lines_in_generated_files"], summary["block_lines_unknown"]))
        self.assertEqual(x_lines, summary["generated_table_lines"])
        self.assertAlmostEqual(x_lines / (a_lines + x_lines), summary["generated_table_share"])
        self.assertEqual(
            {"no_declaration": 2, "invalid_declaration": 1, "shares_named": 2, "shares_nothing": 1, "shares_absent": 4, "primitives_present": 1, "obligation_present": 1},
            {k: v for k, v in summary["headers"].items() if k in ("no_declaration", "invalid_declaration", "shares_named", "shares_nothing", "shares_absent", "primitives_present", "obligation_present")},
        )

    def test_compare_counts_reports_a_difference_and_accepts_equal(self) -> None:
        _, records, _ = self.scan({"library/src/p/a_wbtest.mbt": HANDWRITTEN})
        self.assertEqual([], inv.compare_counts(records, Counter({"A": 1, "B": 1, "prose S": 1})))
        self.assertEqual(["declared level 'A': inventory 1, check_test_oracles 2"], inv.compare_counts(records, Counter({"A": 2, "B": 1, "prose S": 1})))

    def test_check_counts_on_a_small_root_agrees_with_the_checker(self) -> None:
        root = self.make_root({"library/src/p/a_wbtest.mbt": HANDWRITTEN, "library/src/p/x_rows_wbtest.mbt": TABLE})
        _, declared, _ = oracles.check(root)
        records, _ = inv.scan(root, {})
        self.assertEqual({"A": 2, "B": 1, "prose S": 1}, dict(declared))
        self.assertEqual(declared, inv.counted_levels(records))
        out, err = io.StringIO(), io.StringIO()
        with redirect_stdout(out), redirect_stderr(err):
            code = inv.main(["--root", str(root), "--check-counts"])
        self.assertEqual((0, ""), (code, err.getvalue()))

    def test_check_counts_on_the_whole_repository(self) -> None:
        records, _ = inv.scan(inv.REPO, {})
        _, declared, _ = oracles.check(inv.REPO)
        self.assertEqual(declared, inv.counted_levels(records))
        self.assertEqual(sum(1 for path in oracles.test_files(inv.REPO) for _ in oracles.parse_blocks(path, inv.REPO)), len(records))

    def test_json_output_is_one_record_per_block(self) -> None:
        root = self.make_root({"library/src/p/a_wbtest.mbt": HANDWRITTEN})
        out = io.StringIO()
        with redirect_stdout(out):
            self.assertEqual(0, inv.main(["--root", str(root)]))
        self.assertEqual(6, len(json.loads(out.getvalue())))


if __name__ == "__main__":
    unittest.main()
