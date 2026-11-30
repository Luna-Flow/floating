#!/usr/bin/env python3
"""Run the opt-in `huge_trig_extreme` row table (decimal sin, cos, tan at `1E+999999`).

Each row costs 20 to 60 seconds (the argument reduction needs about 3.4 million
bits of pi), so the table is not part of `just gate decimal`. It is executed by
the same release-built conformance CLI as the gate's tables:

    python3 tools/run_huge_trig_extreme.py --target native
"""

from __future__ import annotations

import argparse
import subprocess
import sys
from collections.abc import Callable
from pathlib import Path

import decimal_row_table
import random_differential

ROOT = decimal_row_table.TABLE_ROOT.parents[3]


def run_tables(
    cli: list[str],
    target: str,
    names: tuple[str, ...],
    *,
    root: Path = ROOT,
    table_path: Callable[[str], Path] = decimal_row_table.table_path,
    run: Callable[..., "subprocess.CompletedProcess[str]"] = subprocess.run,
) -> tuple[list[str], int]:
    """Run each table through the CLI; return the report lines and the exit status.

    The caller prints the lines after every table has run (the script printed each
    line right after its table); a table that raises loses the lines before it.
    """
    lines = []
    status = 0
    for name in names:
        path = table_path(name)
        expected = decimal_row_table.count_rows(path.read_text(encoding="utf-8"))
        process = run(
            [*cli, "--backend", "mpfr", "--json", str(path)],
            cwd=root, check=False, capture_output=True, text=True,
        )
        outcome = decimal_row_table.evaluate_run(
            name, expected, process.returncode, process.stdout, process.stderr
        )
        lines.append(f"{name} on {target}: {outcome}")
        status = status or int(outcome.get("failedCases", 0) != 0)
    return lines, status


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--target", default="native", choices=random_differential.TARGETS)
    args = parser.parse_args(argv)
    cli = random_differential.conformance_cli(args.target)
    lines, status = run_tables(cli, args.target, decimal_row_table.OPT_IN_TABLES)
    for line in lines:
        print(line)
    return status


if __name__ == "__main__":
    sys.exit(main())
