#!/usr/bin/env python3
"""Rows for `Decimal::to_binary_bounds` and the exact arm of `Decimal::from_binary` (route review, decimal conversions).

Writes `library/src/decimal/decimal_conversion_route_rows_wbtest.mbt`, two tables:
`to_binary_bounds_route_rows` `(class, decimal text, precision, lower C, lower k, upper C, upper k)`, the two directed
roundings (toward negative, toward positive) of the exact value to `precision` bits, as signed coefficient `C` and
exponent `k` of `C * 2^k`; and `from_binary_route_rows` `(class, mantissa, exponent2, negative, precision, mode, coefficient,
exponent)`, the exact value `mantissa * 2^exponent2` rounded once to `precision` digits in the mode, with the preferred
exponent 0 for an exact result (IEEE 754-2019 5.4.2). Both come from exact integer arithmetic in Python (no `decimal`, no
library code). The classes are those of the route review (`PA` exact parts, `DR` directed bounds, `EX` exact, for
`from_binary` `E+` and `E-` the exact arm at a non-negative and a negative binary exponent, `BO` the bounded arm).

    python3 tools/generate_decimal_conversion_route_rows.py && moon fmt
    python3 tools/generate_decimal_conversion_route_rows.py --check
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / "library/src/decimal/decimal_conversion_route_rows_wbtest.mbt"
sys.set_int_max_str_digits(0)

BIN_COEFFS = [1, 3, 12345, 9007199254740993, 2**70 + 1]
PA_EXPONENTS = [-3000, -400, -30, -1, 0, 7, 400, 3000]
DR_EXPONENTS = [-250000, -100000, -5000, -4096, 4096, 5000, 100000, 250000]
BIN_PRECISIONS = [11, 53, 113]
EXACT_ROWS = [
    ("EX", "5E-1", 53), ("EX", "25E-2", 53), ("EX", "1E0", 11), ("EX", "-3E2", 53), ("EX", "375E-3", 11),
    ("EX", "1E4096", 10000), ("EX", "-1E4096", 10000),
]
FROM_MANTISSAS = [1, 3, 9007199254740991]
FROM_EXPONENTS = [-1024, -600, -64, -3, -1, 0, 1, 5, 64, 600, 1024]
BOUNDED_EXPONENTS = [-6000, -1100, 1100, 5000]
FROM_PRECISIONS = [1, 2, 7, 17, 34]
MODES = ["half_even", "half_up", "down", "ceiling", "floor"]


def round_binary(num: int, den: int, p: int, negative: bool, mode: str) -> tuple[int, int]:
    """num/den > 0 rounded to p bits toward negative ('floor') or positive ('ceiling'): (C, k) with C * 2^k, C odd."""
    k = num.bit_length() - den.bit_length() - p
    while True:
        n, d = (num, den << k) if k >= 0 else (num << -k, den)
        q, r = divmod(n, d)
        if q >= 1 << p:
            k += 1
            continue
        if q < 1 << (p - 1):
            k -= 1
            continue
        break
    if r:
        up = (not negative) if mode == "ceiling" else negative
        if up:
            q += 1
            if q == 1 << p:
                q >>= 1
                k += 1
    while q % 2 == 0:
        q //= 2
        k += 1
    return q, k


def bounds_row(cls: str, text: str, p: int) -> str:
    negative = text.startswith("-")
    body = text[1:] if negative else text
    c, e = body.split("E")
    c, e = int(c), int(e)
    num, den = (c * 10**e, 1) if e >= 0 else (c, 10 ** (-e))
    lo = round_binary(num, den, p, negative, "floor")
    hi = round_binary(num, den, p, negative, "ceiling")
    sign = -1 if negative else 1
    return f'    ("{cls}", "{text}", {p}, "{sign * lo[0]}", {lo[1]}, "{sign * hi[0]}", {hi[1]}),'


def digits(n: int) -> int:
    return len(str(n))


def from_ref(negative: bool, c: int, e2: int, p: int, mode: str) -> tuple[int, int]:
    if e2 >= 0:
        num, q = c << e2, 0
    else:
        num, q = c * 5 ** (-e2), e2
    stripped, zeros = num, 0
    while stripped % 10 == 0:
        stripped //= 10
        zeros += 1
    qs = q + zeros
    n = digits(stripped)
    if n <= p:
        e = qs if qs < 0 else max(0, n + qs - p)
        return stripped * 10 ** (qs - e), e
    drop = digits(num) - p
    div = 10**drop
    quotient, rem = divmod(num, div)
    twice = 2 * rem
    if mode == "half_even":
        up = twice > div or (twice == div and quotient & 1)
    elif mode == "half_up":
        up = twice >= div
    elif mode == "down":
        up = False
    elif mode == "ceiling":
        up = not negative
    else:
        up = negative
    if up:
        quotient += 1
    e = q + drop
    if quotient == 10**p:
        quotient //= 10
        e += 1
    return quotient, e


def render() -> str:
    out = [
        "///|",
        "// oracle-file: A",
        "// producer: tools/generate_decimal_conversion_route_rows.py (Python integer arithmetic)",
        "// input: decimal values of five coefficients at exponents of both signs below and above 4096 in magnitude, converted at 11, 53 and 113 bits; and binary values of three odd mantissas at binary exponents -1024 to 1024 (exact arm) and beyond 1024 in magnitude (bounded arm), rounded to 1 to 34 digits in five directions",
        "// library-ran: no",
        "// shares: nothing in the tables; the tests build the operands with Decimal::from_string and Binary::make and compare to_string text",
        "// check: python3 tools/generate_decimal_conversion_route_rows.py --check",
        "",
        "///|",
        "fn to_binary_bounds_route_rows() -> Array[(String, String, Int32, String, Int32, String, Int32)] {",
        "  [",
    ]
    for p in BIN_PRECISIONS:
        for cls, exps in (("PA", PA_EXPONENTS), ("DR", DR_EXPONENTS)):
            for e in exps:
                for c in BIN_COEFFS:
                    for sign in ("", "-"):
                        out.append(bounds_row(cls, f"{sign}{c}E{e}", p))
    for cls, text, p in EXACT_ROWS:
        out.append(bounds_row(cls, text, p))
    out += ["  ]", "}", "", "///|",
            "fn from_binary_route_rows() -> Array[(String, String, Int32, Bool, Int32, String, String, Int32)] {", "  ["]
    for p in FROM_PRECISIONS:
        for cls, exps in (("E", FROM_EXPONENTS), ("BO", BOUNDED_EXPONENTS)):
            for e2 in exps:
                for c in FROM_MANTISSAS:
                    for negative in (False, True):
                        for mode in MODES:
                            coef, exp = from_ref(negative, c, e2, p, mode)
                            tag = cls + ("+" if e2 >= 0 else "-") if cls == "E" else cls
                            signed = -coef if negative else coef
                            out.append(
                                f'    ("{tag}", "{c}", {e2}, {"true" if negative else "false"}, {p}, "{mode}", "{signed}", {exp}),'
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
