import unittest

import check_oracle_tables as tables


class NamedToolsTest(unittest.TestCase):
    def test_only_comment_lines_count(self) -> None:
        text = (
            "// oracle-file: A\n"
            "// producer: tools/generate_a_rows.py\n"
            "// source: computed by tools/interval_b_oracle.py and checked\n"
            "let s = \"tools/not_a_comment.py\"\n"
        )
        self.assertEqual(tables.named_tools([text]), {"generate_a_rows.py", "interval_b_oracle.py"})

    def test_several_files(self) -> None:
        self.assertEqual(tables.named_tools(["// tools/a.py", "  // tools/b.py tools/a.py"]), {"a.py", "b.py"})


class CheckOptionTest(unittest.TestCase):
    def test_detects_argparse_option(self) -> None:
        self.assertTrue(tables.has_check_option('group.add_argument("--check", action="store_true")'))
        self.assertTrue(tables.has_check_option("parser.add_argument(\n    '--check', metavar='FILE')"))

    def test_ignores_other_mentions(self) -> None:
        self.assertFalse(tables.has_check_option('"""`--check` compares the corpus"""'))
        self.assertFalse(tables.has_check_option('subprocess.run(["git", "apply", "--check", patch])'))


class PlanTest(unittest.TestCase):
    def plan(self, **overrides):
        base = dict(
            tools_with_check={"a.py", "b.py", "c.py", "d.py"},
            existing={"a.py", "b.py", "c.py", "d.py", "gate.py"},
            named={"a.py", "b.py"},
            file_arguments={"c.py": "x.mbt"},
            exempt={"d.py": "a gate stage", "gate.py": "the gate"},
        )
        base.update(overrides)
        return tables.make_plan(**base)

    def test_run_is_named_plus_file_arguments_minus_exempt(self) -> None:
        plan = self.plan()
        self.assertEqual(plan.run, ("a.py", "b.py", "c.py"))
        self.assertEqual((plan.forgotten, plan.stale), ((), ()))

    def test_a_new_generator_is_forgotten(self) -> None:
        plan = self.plan(tools_with_check={"a.py", "b.py", "c.py", "d.py", "new.py"}, existing={"a.py", "b.py", "c.py", "d.py", "gate.py", "new.py"})
        self.assertEqual(plan.forgotten, ("new.py",))

    def test_exempt_wins_over_named(self) -> None:
        plan = self.plan(named={"a.py", "b.py", "d.py"})
        self.assertNotIn("d.py", plan.run)

    def test_stale_tables(self) -> None:
        plan = self.plan(file_arguments={"c.py": "x.mbt", "gone.py": "y.mbt"}, exempt={"d.py": "r", "missing.py": "r"})
        self.assertEqual(plan.stale, ("gone.py", "missing.py"))


class RunTest(unittest.TestCase):
    def test_command(self) -> None:
        self.assertEqual(tables.command("a.py", {}, python="py"), ["py", "tools/a.py", "--check"])
        self.assertEqual(tables.command("c.py", {"c.py": "x.mbt"}, python="py"), ["py", "tools/c.py", "--check", "x.mbt"])

    def test_status(self) -> None:
        self.assertEqual(tables.status_of(0, ""), "ok")
        self.assertEqual(tables.status_of(1, "rows differ"), "FAIL")
        self.assertEqual(tables.status_of(0, "no MPFR under the prefix; check skipped"), "SKIP")
        self.assertEqual(tables.status_of(2, "check skipped"), "FAIL")

    def test_failed(self) -> None:
        self.assertFalse(tables.failed(["ok", "SKIP"], strict=False))
        self.assertTrue(tables.failed(["ok", "SKIP"], strict=True))
        self.assertTrue(tables.failed(["ok", "FAIL"], strict=False))

    def test_line(self) -> None:
        self.assertEqual(tables.format_line("a.py", "ok", 1.5), "ok   " + "a.py".ljust(48) + "    1.5 s")


class RepositoryTest(unittest.TestCase):
    def test_the_lists_cover_every_generator_of_the_repository(self) -> None:
        tools_with_check, existing, named = tables.scan(tables.REPO)
        plan = tables.make_plan(tools_with_check, existing, named, tables.FILE_ARGUMENTS, tables.EXEMPT)
        self.assertEqual((plan.forgotten, plan.stale), ((), ()))
        self.assertGreater(len(plan.run), 40)


if __name__ == "__main__":
    unittest.main()
