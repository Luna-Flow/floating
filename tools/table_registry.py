#!/usr/bin/env python3
"""The tools that follow the table contract of `table_io.py`, listed by module name.

The nightly `check_oracle_tables.py` runs the `--check` of these tools (the table generators; the oracle
programs `*_oracle.py` stay outside it and are found by their `--check` option as before). A tool is in the list when its
module is named in `MODULES` and calls `table_io.register_generator` or `table_io.register` at import. `load` imports
every module of the list and fails when one does not register, so a tool cannot be listed and not follow
the contract. A tool that registers but is not listed is found by `table_registry_test.py`.

Add a new table generator here, in the same change that adds it.
"""

from __future__ import annotations

import importlib

import table_io

MODULES: tuple[str, ...] = (
    "generate_arith_rows",
    "generate_clamp_fold_rows",
    "generate_decimal_add_sub_rows",
    "generate_decimal_atan2pi_scaled_rows",
    "generate_decimal_conversion_route_rows",
    "generate_decimal_conversion_rows",
    "generate_decimal_ctx_limit_rows",
    "generate_decimal_digits_rows",
    "generate_decimal_div_range_rows",
    "generate_decimal_div_route_rows",
    "generate_decimal_exp_range_rows",
    "generate_decimal_gda_endpoint_rows",
    "generate_decimal_gda_exp_extreme_rows",
    "generate_decimal_gda_exp_rows",
    "generate_decimal_gda_from_binary_rows",
    "generate_decimal_gda_plain_rows",
    "generate_decimal_gda_power_half_rows",
    "generate_decimal_huge_trig_rows",
    "generate_decimal_ieee_ops_rows",
    "generate_decimal_oracle_rows",
    "generate_decimal_pi_inverse_rows",
    "generate_decimal_plain_ctx_rows",
    "generate_decimal_pm1_rows",
    "generate_decimal_pow_route_rows",
    "generate_decimal_quantum_rows",
    "generate_decimal_rcp_rows",
    "generate_decimal_to_bin_rows",
    "generate_div_long_rows",
    "generate_enclosure_rows",
    "generate_expm1_rows",
    "generate_exponent_field_rows",
    "generate_function_boundary_rows",
    "generate_hex_agree_rows",
    "generate_hex_ctx_rows",
    "generate_interchange_rows",
    "generate_pair_ctx_rows",
    "generate_round_rows",
    "generate_to_binary_large_rows",
)


def load() -> tuple[str, ...]:
    """Import every listed module; the file names (`generate_x.py`) of the tools that registered."""
    for module in MODULES:
        importlib.import_module(module)
    registered = set(table_io.registered())
    missing = [module for module in MODULES if f"{module}.py" not in registered]
    if missing:
        raise RuntimeError(f"listed in table_registry.MODULES but not registered through table_io: {', '.join(missing)}")
    return tuple(f"{module}.py" for module in MODULES)
