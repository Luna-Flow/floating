#!/usr/bin/env python3
"""Rows for `Decimal::div_ctx`, one group per class of the route review (decimal division).

Writes `library/src/decimal/div_route_rows_wbtest.mbt`, the table `div_route_rows`:
`(class, precision, e_min, e_max, rounding, clamp, lhs, rhs, text, flags)`, text in the `Decimal::to_string` form (lower case `inf`,
`nan`) and flags inexact (x), underflow (u), overflow (o), division by zero (z), invalid operation (i), all computed by CPython
`decimal` (libmpdec) in the row's context (Emin, Emax, clamp, rounding). The operand pairs are chosen by class: S (NaN, zero
divisor, infinities, zero dividend), FA (exponent gap beyond 10^9), FB (divisor a power of ten), FC (other exact quotients), FD
(inexact, normal range), FE (inexact, overflow side), FF (inexact, subnormal). Contexts: five, with all eight rounding modes.

    python3 tools/generate_decimal_div_route_rows.py && moon fmt
    python3 tools/generate_decimal_div_route_rows.py --check
"""

from __future__ import annotations

import argparse
import decimal
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / "library/src/decimal/div_route_rows_wbtest.mbt"
ROUNDINGS = {
    "half_even": decimal.ROUND_HALF_EVEN, "half_up": decimal.ROUND_HALF_UP, "half_down": decimal.ROUND_HALF_DOWN,
    "down": decimal.ROUND_DOWN, "ceiling": decimal.ROUND_CEILING, "floor": decimal.ROUND_FLOOR, "up": decimal.ROUND_UP,
    "zero_five_up": decimal.ROUND_05UP,
}
CONTEXTS = [(7, -95, 96, True), (16, -383, 384, True), (3, -8, 9, False), (1, -2, 3, False), (5, -999999, 999999, False)]
PAIRS = {
    "S": [("sNaN", "3"), ("NaN", "2"), ("3", "-NaN5"), ("Infinity", "0"), ("0", "0"), ("1", "0"), ("-1", "0E-3"),
          ("Infinity", "-Infinity"), ("Infinity", "3"), ("-Infinity", "-3"), ("3", "Infinity"), ("-5", "Infinity"),
          ("0E5", "7"), ("-0", "7E-3"), ("0", "-7")],
    "FA": [("1E+2000000000", "1E-1000000000"), ("1E-2000000000", "1E+1000000000"), ("7E+1500000000", "3E-1000000000"),
           ("5E-1500000000", "3E+1000000000")],
    "FB": [("12345", "100"), ("1", "10"), ("-7", "1000"), ("99", "1E+5"), ("123456789012345678901234567890", "1E+29"),
           ("3E+90", "1E-10"), ("1E-90", "1E+10"), ("12", "1E+0")],
    "FC": [("1", "8"), ("7", "7"), ("123456789", "476837158203125"), ("3", "64"), ("1E+95", "5"), ("1E-95", "8"), ("22", "-4"),
           ("1000", "16"), ("5", "1024")],
    "FD": [("1", "3"), ("2", "7"), ("-10", "3"), ("123456789012345678901234567890", "7"), ("1", "123456789012"), ("22", "7E-3")],
    "FE": [("1E+99", "3"), ("1E+96", "7E-3"), ("9E+95", "1E-5"), ("-1E+99", "3"), ("1E+2000", "7")],
    "FF": [("1E-99", "3"), ("1E-95", "7"), ("5E-96", "11"), ("-1E-99", "3"), ("1E-90", "7E+10")],
}
sys.set_int_max_str_digits(0)


def expected(p: int, e_min: int, e_max: int, rounding: str, clamp: bool, a: str, b: str) -> tuple[str, str]:
    ctx = decimal.Context(prec=p, Emin=e_min, Emax=e_max, rounding=ROUNDINGS[rounding], clamp=1 if clamp else 0, traps=[])
    ctx.clear_flags()
    result = ctx.divide(decimal.Decimal(a), decimal.Decimal(b))
    flags = "".join(
        letter if ctx.flags[signal] else "."
        for letter, signal in (
            ("x", decimal.Inexact), ("u", decimal.Underflow), ("o", decimal.Overflow),
            ("z", decimal.DivisionByZero), ("i", decimal.InvalidOperation),
        )
    )
    return str(result).replace("Infinity", "inf").replace("NaN", "nan").replace("sNaN", "nan"), flags


def render() -> str:
    out = [
        "///|", "// oracle-file: A", "// producer: tools/generate_decimal_div_route_rows.py (CPython `decimal`, libmpdec)",
        "// input: operand pairs chosen by class of the division flow (specials, far exponents, power-of-ten divisor, other exact quotients, inexact normal, inexact overflow side, inexact subnormal) in five contexts of precision 1 to 16 and all eight rounding modes",
        "// library-ran: no",
        "// shares: nothing in the table; the test parses the operands with Decimal::from_string_ctx and compares to_string text and five flags",
        "// check: python3 tools/generate_decimal_div_route_rows.py --check", "", "///|",
        "fn div_route_rows() -> Array[(String, Int32, Int32, Int32, String, Bool, String, String, String, String)] {", "  [",
    ]
    for cls, pairs in PAIRS.items():
        for a, b in pairs:
            for p, e_min, e_max, clamp in CONTEXTS:
                for rounding in ROUNDINGS:
                    text, flags = expected(p, e_min, e_max, rounding, clamp, a, b)
                    out.append(
                        f'    ("{cls}", {p}, {e_min}, {e_max}, "{rounding}", {"true" if clamp else "false"}, "{a}", "{b}", "{text}", "{flags}"),'
                    )
    out += ["  ]", "}", ""]
    return "\n".join(out)


def squeeze(text: str) -> str:
    squeezed = "".join(text.split())
    for closer in (")", "]", "}"):
        squeezed = squeezed.replace("," + closer, closer)
    return squeezed


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--check", action="store_true")
    arguments = parser.parse_args(argv)
    text = render()
    if arguments.check:
        committed = OUTPUT.read_text(encoding="utf-8") if OUTPUT.exists() else ""
        if squeeze(committed) == squeeze(text):
            print("rows match")
            return 0
        print(f"{OUTPUT} differs from the generator", file=sys.stderr)
        return 1
    OUTPUT.write_text(text, encoding="utf-8")
    print(f"wrote {OUTPUT}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
