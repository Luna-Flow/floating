"""Tests of tools/table_registry.py and of how the nightly finds its tools.

Before the registry the nightly found a tool by a regular expression for an `add_argument("--check"`
call over the text of every `tools/*.py`. Now it finds the generators that register through `table_io`
(`GENERATORS` below, written out: these are the tools the migration moved) and, by the same regular
expression, every other tool (the `*_oracle.py` programs, `check_manual_signatures.py` and the generators not
yet migrated). The expected set is derived from the tree, not counted: it is what the regular expression finds
in the files of `tools/`."""

from __future__ import annotations

import contextlib
import importlib
import io
import tempfile
import unittest
import unittest.mock
from pathlib import Path

import check_oracle_tables as nightly
import table_io
import table_registry

TOOLS = Path(__file__).resolve().parent

GENERATORS = frozenset(
    {
        "generate_arith_rows.py",
        "generate_clamp_fold_rows.py",
        "generate_decimal_add_sub_rows.py",
        "generate_decimal_atan2pi_scaled_rows.py",
        "generate_decimal_conversion_route_rows.py",
        "generate_decimal_conversion_rows.py",
        "generate_decimal_ctx_limit_rows.py",
        "generate_decimal_digits_rows.py",
        "generate_decimal_div_range_rows.py",
        "generate_decimal_div_route_rows.py",
        "generate_decimal_exp_range_rows.py",
        "generate_decimal_gda_endpoint_rows.py",
        "generate_decimal_gda_exp_extreme_rows.py",
        "generate_decimal_gda_exp_rows.py",
        "generate_decimal_gda_from_binary_rows.py",
        "generate_decimal_gda_plain_rows.py",
        "generate_decimal_gda_power_half_rows.py",
        "generate_decimal_huge_trig_rows.py",
        "generate_decimal_ieee_ops_rows.py",
        "generate_decimal_oracle_rows.py",
        "generate_decimal_pi_inverse_rows.py",
        "generate_decimal_plain_ctx_rows.py",
        "generate_decimal_pm1_rows.py",
        "generate_decimal_pow_route_rows.py",
        "generate_decimal_quantum_rows.py",
        "generate_decimal_rcp_rows.py",
        "generate_decimal_to_bin_rows.py",
        "generate_div_long_rows.py",
        "generate_enclosure_rows.py",
        "generate_expm1_rows.py",
        "generate_exponent_field_rows.py",
        "generate_function_boundary_rows.py",
        "generate_hex_agree_rows.py",
        "generate_hex_ctx_rows.py",
        "generate_interchange_rows.py",
        "generate_pair_ctx_rows.py",
        "generate_round_rows.py",
        "generate_to_binary_large_rows.py",
    })

def regex_found() -> set[str]:
    """The tools the old discovery finds in this tree: `add_argument("--check"` in a `tools/*.py` (not a test, not
    `table_io.py`, which only builds the option from a constant)."""
    return {
        path.name
        for path in TOOLS.glob("*.py")
        if not path.name.endswith("_test.py") and nightly.has_check_option(path.read_text(encoding="utf-8"))
    }


class RegistryTest(unittest.TestCase):
    def test_the_registry_holds_the_generators(self) -> None:
        self.assertEqual(set(table_registry.load()), GENERATORS)

    def test_the_list_has_no_duplicate_and_is_sorted(self) -> None:
        self.assertEqual(list(table_registry.MODULES), sorted(set(table_registry.MODULES)))

    def test_every_listed_tool_registered_itself(self) -> None:
        table_registry.load()
        self.assertTrue({f"{m}.py" for m in table_registry.MODULES} <= set(table_io.registered()))

    def test_a_listed_module_that_does_not_register_fails(self) -> None:
        original = table_registry.MODULES
        self.addCleanup(setattr, table_registry, "MODULES", original)
        table_registry.MODULES = original + ("check_oracle_tables_test",)  # imports, never registers
        with self.assertRaises(RuntimeError) as raised:
            table_registry.load()
        self.assertIn("check_oracle_tables_test", str(raised.exception))

    def test_a_tool_that_registers_is_listed(self) -> None:
        registering = set()
        for path in TOOLS.glob("*.py"):
            if path.name.endswith("_test.py") or path.name in ("table_io.py", "table_registry.py"):
                continue
            text = path.read_text(encoding="utf-8")
            if "table_io.register(" in text or "table_io.register_generator(" in text:
                registering.add(path.name)
        self.assertEqual(registering, set(table_registry.load()))

    def test_a_program_found_only_by_the_regular_expression_does_not_use_the_registry(self) -> None:
        for name in regex_found() - set(table_registry.load()):
            if name.endswith("_oracle.py") or name == "check_manual_signatures.py":
                self.assertNotIn("table_io", (TOOLS / name).read_text(encoding="utf-8"), name)


class NightlyDiscoveryTest(unittest.TestCase):
    def test_the_union_is_the_set_the_regular_expression_finds_in_the_tree(self) -> None:
        # while a generator keeps its `--check` text, the registry only names tools that the regular expression
        # finds too, so the union is exactly the regular expression's set: no tool is lost, none is added
        registered, _existing, _named = nightly.scan(nightly.REPO)
        self.assertEqual(registered, regex_found() | set(table_registry.load()))

    def test_a_registered_tool_has_the_option_text_or_runs_through_table_io(self) -> None:
        # a tool that the regular expression no longer finds (it was migrated) must be found by the registry:
        # it calls the contract itself
        for name in table_registry.load():
            text = (TOOLS / name).read_text(encoding="utf-8")
            self.assertTrue(nightly.has_check_option(text) or "table_io.register_generator(" in text, name)

    def test_standard_entry_points_check_once_and_report_their_own_filename(self) -> None:
        for name in sorted(GENERATORS - {"generate_decimal_pi_inverse_rows.py"}):  # additional CLI options
            with self.subTest(name=name):
                module = importlib.import_module(Path(name).stem)
                out = io.StringIO()
                with unittest.mock.patch.object(module, "outputs", return_value=[]) as build, contextlib.redirect_stdout(out):
                    self.assertEqual(module.main(["--check"]), 0)
                build.assert_called_once_with()
                self.assertEqual(out.getvalue(), f"{name}: 0 files match\n")

    def test_a_tool_found_by_either_way_and_in_no_list_is_forgotten(self) -> None:
        plan = nightly.make_plan({"generate_new_rows.py"}, {"generate_new_rows.py"}, set(), {})
        self.assertEqual(plan.forgotten, ("generate_new_rows.py",))
        self.assertEqual(plan.run, ())


class SyntheticTreeTest(unittest.TestCase):
    """`scan` and `make_plan` on a small tree made here, with the expected sets written out by hand."""

    CHECK = 'parser.add_argument("--check", action="store_true")\n'

    def setUp(self) -> None:
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.repo = Path(directory.name)
        (self.repo / "tools").mkdir()
        (self.repo / "library").mkdir()
        (self.repo / "tooling").mkdir()
        files = {
            "generate_registered_only.py": "table_io.run(...)\n",  # migrated: no `--check` text, registered
            "generate_regex_only.py": self.CHECK,  # not migrated: found by its option text
            "interval_x_oracle.py": self.CHECK,  # an untouched program
            "generate_neither.py": "print('no option, not registered')\n",
            "generate_both.py": self.CHECK + "table_io.register(__file__)\n",
            "generate_regex_only_test.py": self.CHECK,  # a test file is never a tool
        }
        for name, text in files.items():
            (self.repo / "tools" / name).write_text(text, encoding="utf-8")
        (self.repo / "library" / "t_wbtest.mbt").write_text(
            "// producer: tools/generate_registered_only.py\n// producer: tools/generate_regex_only.py\n"
            "// producer: tools/generate_both.py\n",
            encoding="utf-8",
        )

    def scan(self):
        return nightly.scan(self.repo, lambda: ("generate_registered_only.py", "generate_both.py"))

    def test_a_registered_tool_a_regex_tool_and_an_oracle_are_found_and_a_tool_found_by_neither_is_not(self) -> None:
        registered, existing, named = self.scan()
        self.assertEqual(
            registered,
            {"generate_registered_only.py", "generate_regex_only.py", "interval_x_oracle.py", "generate_both.py"},
        )
        self.assertEqual(
            existing,
            {"generate_registered_only.py", "generate_regex_only.py", "interval_x_oracle.py", "generate_neither.py", "generate_both.py"},
        )
        self.assertEqual(named, {"generate_registered_only.py", "generate_regex_only.py", "generate_both.py"})

    def test_the_registry_alone_finds_a_tool_and_the_regular_expression_alone_finds_a_tool(self) -> None:
        only_registry = nightly.scan(self.repo, lambda: ("generate_registered_only.py",))[0]
        self.assertIn("generate_registered_only.py", only_registry)
        self.assertIn("generate_regex_only.py", only_registry)  # the registry does not replace the regular expression
        nothing_registered = nightly.scan(self.repo, lambda: ())[0]
        self.assertNotIn("generate_registered_only.py", nothing_registered)
        self.assertEqual(nothing_registered, {"generate_regex_only.py", "interval_x_oracle.py", "generate_both.py"})

    def test_the_plan_runs_the_named_tools_and_forgets_the_found_ones_that_are_in_no_list(self) -> None:
        registered, existing, named = self.scan()
        plan = nightly.make_plan(registered, existing, named, {"interval_x_oracle.py": "an oracle program"})
        self.assertEqual(plan.run, ("generate_both.py", "generate_regex_only.py", "generate_registered_only.py"))
        self.assertEqual((plan.forgotten, plan.stale), ((), ()))
        # a tool nothing names: found but forgotten; the tool found by neither way is neither run nor forgotten
        plan = nightly.make_plan(registered, existing, named - {"generate_regex_only.py"}, {"interval_x_oracle.py": "x"})
        self.assertEqual(plan.forgotten, ("generate_regex_only.py",))
        self.assertNotIn("generate_neither.py", plan.run + plan.forgotten)


if __name__ == "__main__":
    unittest.main()
