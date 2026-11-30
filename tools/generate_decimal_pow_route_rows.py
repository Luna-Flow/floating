#!/usr/bin/env python3
"""Rows for `Decimal::pow_ctx`, one group per class of the route review (decimal power).

Writes `library/src/decimal/pow_route_rows_wbtest.mbt`, the table `pow_route_rows`:
`(class, precision, e_max, rounding, base, exponent, text, flags)`, text in the `Decimal::to_string` form and flags
inexact (x), underflow (u), overflow (o), division by zero (z), invalid operation (i). The expected value is computed by
CPython `decimal` (libmpdec): an exact integer power by exact arithmetic then one rounding; a power with a non-integer exponent at
`PRECISE` digits, then rounded once to the row's precision (correct unless the exact value lies within 10^-70 of a rounding
boundary, which these rows do not; a result that is exact is exact at `PRECISE` digits too and flags come from that run).
Classes: PI (integer exponent in the GDA range), PT (power of ten base), PH (integer exponent beyond the
machine range), PN (positive base, non-integer exponent), PQ (exponent 1/2).

    python3 tools/generate_decimal_pow_route_rows.py && moon fmt
    python3 tools/generate_decimal_pow_route_rows.py --check
"""

from __future__ import annotations

import argparse
import decimal
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / "library/src/decimal/pow_route_rows_wbtest.mbt"
sys.set_int_max_str_digits(0)
PRECISE = 90
ROUNDINGS = {
    "half_even": decimal.ROUND_HALF_EVEN, "down": decimal.ROUND_DOWN, "ceiling": decimal.ROUND_CEILING,
    "floor": decimal.ROUND_FLOOR, "half_up": decimal.ROUND_HALF_UP,
}
CONTEXTS = [(3, 99), (16, 999), (7, 9), (34, 999999)]
PAIRS = {
    "PI": [("2", "2"), ("2", "3"), ("2", "-1"), ("2", "-3"), ("2", "10"), ("2", "40"), ("2", "-17"), ("2", "1000"),
           ("0.5", "30"), ("-3", "3"), ("-3", "4"), ("-3", "-5"), ("1.5", "50"), ("123456789", "7"), ("7", "-9"),
           ("1.0000001", "100000"), ("0.9999999", "-100000")],
    "PT": [("10", "2"), ("10", "-3"), ("10", "999999999"), ("10", "-999999999"), ("0.1", "5"),            ("1E+5", "3"), ("1E+5", "1.5"), ("10", "1.5"),
           ("10", "1000000000"), ("10", "-1000000000"), ("10", "2000000000")],
    "PH": [("2", "10000000000"), ("2", "-10000000000"), ("0.5", "10000000000"), ("0.5", "-10000000000"), ("2", "2147483648"),
           ("2", "1500000000"), ("2", "-1500000000"), ("0.5", "1500000000"), ("3", "-2000000000")],
    "PN": [("2", "0.3"), ("3", "1.5"), ("0.5", "-0.5"), ("10", "0.3"), ("7", "2.5"), ("2", "-1.5"), ("1.0000001", "0.5000001"),
           ("2", "0.0000001"), ("1.00000000000000000000000000000000000000001", "0.3"),
           ("0.99999999999999999999999999999999999999999", "0.3"), ("4", "0.75"), ("8", "0.6666666666666666666666")],
    "PQ": [("2", "0.5"), ("3", "0.5"), ("7", "0.5"), ("0.3", "0.5"), ("123456789", "0.5")],
}


def run(p: int, e_max: int, rounding: str, base: str, exponent: str) -> tuple[str, str]:
    ctx = decimal.Context(prec=PRECISE, Emin=-10**15, Emax=10**15, rounding=decimal.ROUND_HALF_EVEN, traps=[])
    ctx.clear_flags()
    wide_result = ctx.power(decimal.Decimal(base), decimal.Decimal(exponent))
    exact = not ctx.flags[decimal.Inexact]
    final = decimal.Context(prec=p, Emin=1 - e_max, Emax=e_max, rounding=ROUNDINGS[rounding], clamp=0, traps=[])
    final.clear_flags()
    if wide_result.is_finite() and wide_result != 0:
        rounded = final.plus(wide_result)
    else:
        rounded = wide_result
    inexact = (not exact) or final.flags[decimal.Inexact]
    flags = "".join(
        letter if on else "."
        for letter, on in (
            ("x", inexact), ("u", final.flags[decimal.Underflow]), ("o", final.flags[decimal.Overflow]),
            ("z", ctx.flags[decimal.DivisionByZero]), ("i", ctx.flags[decimal.InvalidOperation]),
        )
    )
    return str(rounded).replace("Infinity", "inf").replace("sNaN", "nan").replace("NaN", "nan"), flags


def render() -> str:
    out = [
        "///|", "// oracle-file: A", "// producer: tools/generate_decimal_pow_route_rows.py (CPython `decimal`, libmpdec)",
        "// input: base and exponent pairs chosen by class of the power flow (integer exponent, power of ten base, exponent beyond the machine range, non-integer exponent, exponent 1/2) in four contexts and five rounding modes",
        "// library-ran: no", "// shares: nothing in the table; the test parses the operands with Decimal::from_string and compares to_string text and five flags",
        "// check: python3 tools/generate_decimal_pow_route_rows.py --check", "", "///|",
        "fn pow_route_rows() -> Array[(String, Int32, Int32, String, String, String, String, String)] {", "  [",
    ]
    for cls, pairs in PAIRS.items():
        for base, exponent in pairs:
            for p, e_max in CONTEXTS:
                for rounding in ROUNDINGS:
                    text, flags = run(p, e_max, rounding, base, exponent)
                    out.append(f'    ("{cls}", {p}, {e_max}, "{rounding}", "{base}", "{exponent}", "{text}", "{flags}"),')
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
