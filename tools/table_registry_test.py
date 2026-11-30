"""Tests of tools/table_registry.py and of how the nightly finds its tools.

Before the registry the nightly found a tool by a regular expression for an `add_argument("--check"`
call over the text of every `tools/*.py`: 47 tools. The two lists below are that set, written out, not
computed: the table generators (they register through `table_io`) and the programs that stay as they
are (the `*_oracle.py` programs and `check_manual_signatures.py`: the nightly still finds them by the
regular expression)."""

from __future__ import annotations

import unittest
from pathlib import Path

import check_oracle_tables as nightly
import table_io
import table_registry

TOOLS = Path(__file__).resolve().parent

GENERATORS = frozenset(
    {
        "generate_arith_rows.py",
        "generate_clamp_fold_rows.py",
        "generate_decimal_atan2pi_scaled_rows.py",
        "generate_decimal_conversion_rows.py",
        "generate_decimal_ctx_limit_rows.py",
        "generate_decimal_digits_rows.py",
        "generate_decimal_div_range_rows.py",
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
        "generate_decimal_quantum_rows.py",
        "generate_decimal_rcp_rows.py",
        "generate_decimal_to_bin_rows.py",
        "generate_div_long_rows.py",
        "generate_enclosure_rows.py",
        "generate_exponent_field_rows.py",
        "generate_function_boundary_rows.py",
        "generate_hex_agree_rows.py",
        "generate_hex_ctx_rows.py",
        "generate_interchange_rows.py",
        "generate_round_rows.py",
        "generate_to_binary_large_rows.py",
    }
)

UNTOUCHED = frozenset(
    {
        "check_manual_signatures.py",
        "decimal_kernel_oracle.py",
        "interval_basic_ops_oracle.py",
        "interval_bottom_oracle.py",
        "interval_corner_oracle.py",
        "interval_forward_oracle.py",
        "interval_literal_oracle.py",
        "interval_mid_oracle.py",
        "interval_pi_oracle.py",
        "interval_point_elementary_oracle.py",
        "interval_reverse_oracle.py",
        "interval_text_oracle.py",
        "itl_atan2_reverse_oracle.py",
        "itl_trig_reverse_oracle.py",
        "kernel_oracle.py",
    }
)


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
        registering = {
            path.name
            for path in TOOLS.glob("*.py")
            if not path.name.endswith("_test.py")
            and path.name not in ("table_io.py", "table_registry.py")
            and "table_io.register(" in path.read_text(encoding="utf-8")
        }
        self.assertEqual(registering, set(table_registry.load()))

    def test_the_untouched_programs_do_not_use_the_registry(self) -> None:
        for name in UNTOUCHED:
            self.assertNotIn("table_io", (TOOLS / name).read_text(encoding="utf-8"), name)


class NightlyDiscoveryTest(unittest.TestCase):
    def test_the_union_is_the_set_the_regular_expression_found_before(self) -> None:
        registered, _existing, _named = nightly.scan(nightly.REPO)
        self.assertEqual(registered, GENERATORS | UNTOUCHED)
        self.assertEqual(len(registered), 47)

    def test_the_two_groups_do_not_overlap(self) -> None:
        self.assertEqual(GENERATORS & UNTOUCHED, set())

    def test_a_migrated_generator_found_by_neither_way_is_not_run_and_a_found_one_in_no_list_is_forgotten(self) -> None:
        plan = nightly.make_plan({"generate_new_rows.py"}, {"generate_new_rows.py"}, set(), {}, {})
        self.assertEqual(plan.forgotten, ("generate_new_rows.py",))


if __name__ == "__main__":
    unittest.main()
