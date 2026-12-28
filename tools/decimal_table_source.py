"""MoonBit source shared by the decimal table generators.

Use functions for chunks to keep the Wasm module initializer below the local
variable limit. The compiled MPFR fixtures use a different declaration and
join their chunks with Array::append. Keep both layouts byte-stable.
"""

from __future__ import annotations

import decimal
import sys


def versions_comment() -> str:
    return (
        f"// generated with Python {sys.version.split()[0]}, "
        f"libmpdec {decimal.__libmpdec_version__}\n"
    )


def library_text(value: decimal.Decimal) -> str:
    """CPython result with the special spellings of Decimal::to_string."""
    text = str(value)
    return {"Infinity": "inf", "-Infinity": "-inf", "NaN": "nan"}.get(text, text)


def quote(text: str) -> str:
    return '"' + text.replace("\\", "\\\\").replace('"', '\\"') + '"'


def table_lines(name: str, row_type: str, rows: list[str], chunk_size: int) -> list[str]:
    """Each input line is a tuple including its trailing comma, without indentation."""
    out: list[str] = []
    starts = range(0, len(rows), chunk_size)
    for index, start in enumerate(starts):
        out += ["///|", f"fn {name}_{index}() -> Array[{row_type}] {{", "  ["]
        out.extend(f"    {row}" for row in rows[start : start + chunk_size])
        out += ["  ]", "}", ""]
    out += ["///|", f"fn {name}() -> Array[{row_type}] {{", f"  let rows : Array[{row_type}] = []"]
    out.extend(f"  for row in {name}_{index}() {{ rows.push(row) }}" for index in range(len(starts)))
    out += ["  rows", "}", ""]
    return out


def elementary_lines(name: str, row_type: str, rows: list[tuple], chunk_size: int) -> list[str]:
    """The two operand strings stay in the order specified by each generator."""
    tuples = [
        f"({quote(op)}, {quote(rounding)}, {p}, {lo}, {hi}, {'true' if clamp else 'false'}, "
        f"{quote(first)}, {quote(second)}, {quote(expected)}, {quote(flags)}),"
        for op, rounding, p, lo, hi, clamp, first, second, expected, flags in rows
    ]
    return table_lines(name, row_type, tuples, chunk_size)


def mpfr_lines(name: str, row_type: str, rows: list[str], chunk_size: int) -> list[str]:
    out: list[str] = []
    starts = range(0, len(rows), chunk_size)
    for index, start in enumerate(starts):
        out += ["", "///|", f"fn {name}_{index}() -> Array[", f"  {row_type},", "] {", "  ["]
        out.extend(f"  {row}" for row in rows[start : start + chunk_size])
        out += ["  ]", "}"]
    out += ["", "///|", f"fn {name}() -> Array[{row_type}] {{", "  let rows = []"]
    out.extend(f"  rows.append({name}_{index}())" for index in range(len(starts)))
    out += ["  rows", "}"]
    return out
