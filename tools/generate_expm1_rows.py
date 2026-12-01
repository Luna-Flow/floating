#!/usr/bin/env python3
"""Rows for `expm1`, `exp2m1` and `exp10m1` (IEEE 754-2019 9.2) rounded once, from arithmetic that is not the library's.

Writes `library/src/binary/expm1_family_rows_wbtest.mbt`. The value of `e^x - 1`, `2^x - 1`, `10^x - 1` is computed with
Python `decimal` (`Decimal.exp` and `Decimal.ln`, correctly rounded to a context of more than `0.30103 p + 80 +
leading zeros` digits), compared at two precisions (the rounding decision must not change), converted to an exact
`Fraction` and rounded by the rule of `generate_hex_ctx_rows` (a quantum of the binade, five rounding directions,
the overflow and the subnormal range of the interchange format). Nothing comes from the library. A row is

    (operation, p, e_max, rounding, x, expected, flags)

with `x` a hexSequence of at most `p` bits and `e_max` the exponent range of the context (the implementation range
or binary64). The argument classes follow the routes of the code: tiny (around the shortcut of the tiny-argument
result), small (below 1/4: the fixed-point series), 1/4 and above (the `exp` enclosure), large, negative and the
saturation to -1, and near the overflow and underflow of binary64.

    python3 tools/generate_expm1_rows.py && moon fmt
    python3 tools/generate_expm1_rows.py --check
"""

from __future__ import annotations

import decimal
import random
from fractions import Fraction
from pathlib import Path

import generate_hex_ctx_rows as rounding
import table_io

table_io.register(__file__)

ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / "library/src/binary/expm1_family_rows_wbtest.mbt"
MODES = ["RNE", "RNA", "RTZ", "RTP", "RTN"]
IMPL_EMAX = 1073741823
PRECISIONS = [11, 24, 53, 64, 113, 200, 513, 1100]
OPS = ("expm1", "exp2m1", "exp10m1")


def hex_text(negative: bool, mantissa: int, exponent: int) -> str:
    return f"{'-' if negative else ''}0x{mantissa:x}p{exponent}"


def value_of(negative: bool, mantissa: int, exponent: int) -> Fraction:
    magnitude = Fraction(mantissa) * Fraction(2) ** exponent
    return -magnitude if negative else magnitude


def decimal_of(value: Fraction, digits: int) -> decimal.Decimal:
    with decimal.localcontext() as context:
        context.prec = digits
        return decimal.Decimal(value.numerator) / decimal.Decimal(value.denominator)


def minus_one_exact(op: str, x: Fraction, digits: int) -> Fraction:
    """`f(x) - 1` for `f` the exponential of the operation, as a Fraction, from `digits` decimal digits."""
    if op != "expm1" and x.denominator == 1 and abs(x) < 5000:
        # an integer argument gives an exact result (2^n - 1, 10^n - 1): no decimal approximation
        return Fraction(2 if op == "exp2m1" else 10) ** int(x) - 1
    with decimal.localcontext() as context:
        context.prec = digits
        context.Emax = decimal.MAX_EMAX
        context.Emin = decimal.MIN_EMIN
        argument = decimal_of(x, digits)
        if op == "exp2m1":
            argument = argument * decimal.Decimal(2).ln()
        elif op == "exp10m1":
            argument = argument * decimal.Decimal(10).ln()
        # the subtraction is exact in Fractions: `exp(x) - 1` in decimal would round a tiny `exp(x)` away from 1
        return Fraction(argument.exp()) - 1


def rounded(value: Fraction, p: int, emax: int, mode: str) -> tuple[str, str]:
    negative = value < 0
    magnitude = -value if negative else value
    if emax == IMPL_EMAX:
        grid = rounding.binade(magnitude) - p + 1
        count = rounding.round_grid(magnitude, grid, mode, negative)
        exact = count * Fraction(2) ** grid == magnitude
        return rounding.render(negative, count, grid), ("---" if exact else "I--")
    return rounding.convert(magnitude, negative, p, 1 - emax, emax, mode, "before")


def expected_row(op: str, p: int, emax: int, mode: str, x: tuple[bool, int, int]) -> tuple[str, str]:
    value = value_of(*x)
    leading = max(0, -(rounding.binade(abs(value)) if value != 0 else 0))
    base = int(0.30103 * p) + 80 + leading
    answers = []
    for digits in (base, base + 40):
        answers.append(rounded(minus_one_exact(op, value, digits), p, emax, mode))
    assert answers[0] == answers[1], (op, p, x, mode, answers)
    return answers[0]


def argument(rng: random.Random, p: int, top: int, negative: bool = False) -> tuple[bool, int, int]:
    """A `p`-bit argument whose leading bit is 2^top."""
    mantissa = (1 << (p - 1)) | rng.getrandbits(p - 1)
    return negative, mantissa, top - p + 1


def cases(rng: random.Random, p: int, op: str) -> list[tuple[bool, int, int]]:
    tops = [-(p // 2) - 4, -(p // 2), -(p // 3), -6, -3, -2, -1, 0, 2, 4]
    out = [argument(rng, p, top) for top in tops]
    out.append(argument(rng, p, 3, True))
    out.append(argument(rng, p, 4, True))
    out.append(argument(rng, p, 5, True))
    out.append((False, 1, -2))  # 1/4, the dispatch of the code
    out.append((False, 1, -3))
    out.append(argument(rng, p, -(p // 2) - 1, True))
    return out


def binary64_cases() -> list[tuple[str, tuple[bool, int, int]]]:
    out: list[tuple[str, tuple[bool, int, int]]] = []
    # exp: overflow at 709.78, exp2: 1024, exp10: 308.25
    for x in (709, 709.5, 709.78, 710, 745.5, -40, -745, -1000, 2.0**-1074, 2.0**-1000):
        out.append(("expm1", float_to_operand(x)))
    for x in (1023, 1023.5, 1023.99, 1024, -1000, -2000, 2.0**-1074):
        out.append(("exp2m1", float_to_operand(x)))
    for x in (307, 308, 308.25, 308.3, 309, -300, -400, 2.0**-1074):
        out.append(("exp10m1", float_to_operand(x)))
    return out


def float_to_operand(x: float) -> tuple[bool, int, int]:
    numerator, denominator = abs(x).as_integer_ratio()
    exponent = denominator.bit_length() - 1
    return x < 0, numerator, -exponent


def build() -> list[tuple]:
    rows: list[tuple] = []
    rng = random.Random(20261201)
    for p in PRECISIONS:
        modes = MODES if p <= 113 else ["RNE", "RTP"]
        for op in OPS:
            for x in cases(rng, p, op):
                for mode in modes:
                    expected, flags = expected_row(op, p, IMPL_EMAX, mode, x)
                    rows.append((op, p, IMPL_EMAX, mode, hex_text(*x), expected, flags))
    for op, x in binary64_cases():
        for mode in MODES:
            expected, flags = expected_row(op, 53, 1023, mode, x)
            rows.append((op, 53, 1023, mode, hex_text(*x), expected, flags))
    return rows


def series_integers(work: int, x: tuple[bool, int, int]) -> tuple[int, int, int, int]:
    """(lower, upper, F, n): the integers of the enclosure of the fixed-point series of exp without its first term, in units of
    2^-F, from an independent implementation of the recurrence of `fixed_exp_series`: `t_0 = 2^F`, `t_i =
    floor(floor(t_(i-1) N / 2^s) / i)` for the odd numerator `N` and `value = N / 2^s`, summed up to and including the first
    term below 2^8; lower = S - 2^F, upper = S + t_n + (3 n + 4) - 2^F, `F = work + 16 + zeros`."""
    _, mantissa, exponent = x
    shift = -exponent
    odd = mantissa >> ((mantissa & -mantissa).bit_length() - 1)
    shift -= (mantissa & -mantissa).bit_length() - 1
    zeros = shift - odd.bit_length()
    fractional = work + 16 + zeros
    term = 1 << fractional
    total = term
    index = 0
    while True:
        index += 1
        term = ((term * odd) >> shift) // index
        total += term
        if term < 256:
            break
    return total - (1 << fractional), total + term + 3 * index + 4 - (1 << fractional), fractional, index


def integer_rows() -> list[tuple]:
    """(work, x, F, n, lower, upper, floor, ceiling): `floor` and `ceiling` are the integers around `2^F expm1(x)` (from Python decimal at
    two precisions, the same pair both times), for arguments below 1/4 whose leading zeros are below work / 2."""
    rng = random.Random(20261203)
    rows: list[tuple] = []
    for work in (4, 5, 8, 12, 24, 53, 64, 65, 117, 128, 200, 600):
        for top in (-3, -4, -5, -work // 4 - 3, -work // 2):
            if top > -3 or 2 * (-top - 1) >= work:
                continue
            x = argument(rng, max(1, min(work, 20)), top)
            lower, upper, fractional, index = series_integers(work, x)
            pairs = []
            for extra in (60, 100):
                digits = int(0.30103 * fractional) + extra + max(0, -rounding.binade(value_of(*x)))
                scaled = minus_one_exact("expm1", value_of(*x), digits) * (1 << fractional)
                pairs.append((scaled.numerator // scaled.denominator, -((-scaled.numerator) // scaled.denominator)))
            assert pairs[0] == pairs[1], (work, x)
            rows.append((work, hex_text(*x), fractional, index, lower, upper, pairs[0][0], pairs[0][1]))
    return rows


def enclosure_rows() -> list[tuple]:
    """(work, x, lower, upper): hexSequences of a true value of expm1(x) enclosed to `2 work + 64` bits, for the direct test of
    the enclosures of the series and of the exp route (`lower <= expm1(x) <= upper` must be inside the enclosure under test)."""
    rows: list[tuple] = []
    rng = random.Random(20261202)
    cases = []
    for work in (24, 53, 64, 65, 117, 128, 129, 200, 600, 1088):
        for top in [-(work // 2) + 1, -(work // 3), -12, -6, -4, -3, -2, -1, 0, 1, 3, 6]:
            cases.append((work, argument(rng, work - 8, top)))
    for work, x in cases:
        precision = 2 * work + 64
        value = value_of(*x)
        digits = int(0.30103 * precision) + 80 + max(0, -rounding.binade(value))
        exact = minus_one_exact("expm1", value, digits)
        slack = abs(exact) * Fraction(1, 10 ** (digits - 10))
        grid = rounding.binade(exact) - precision + 1
        low = rounding.round_grid(exact - slack, grid, "RTZ", False) * Fraction(2) ** grid
        high = (rounding.round_grid(exact + slack, grid, "RTZ", False) + 1) * Fraction(2) ** grid
        rows.append((work, hex_text(*x), hex_text(False, low.numerator, -(low.denominator.bit_length() - 1)), hex_text(False, high.numerator, -(high.denominator.bit_length() - 1))))
    return rows


def render_file(rows: list[tuple]) -> str:
    lines = [
        "// Generated by tools/generate_expm1_rows.py; do not edit.",
        "// expm1, exp2m1 and exp10m1 rounded once, from Python decimal at more than 0.30103 p + 80 digits and exact Fractions:",
        "// (operation, p, e_max, rounding, x, expected, flags).",
        "// oracle-file: A",
        "// producer: tools/generate_expm1_rows.py",
        "// input: arguments of p bits (tiny, below 1/4, 1/4 and above, large, negative, near the overflow and the underflow of binary64)",
        "// library-ran: no",
        "",
        "///|",
        "fn expm1_family_rows() -> Array[(String, Int32, Int32, String, String, String, String)] {",
        "  [",
    ]
    for op, p, emax, mode, x, expected, flags in rows:
        lines.append(f'    ("{op}", {p}, {emax}, "{mode}", "{x}", "{expected}", "{flags}"),')
    lines += ["  ]", "}", ""]
    lines += [
        "///|",
        "/// (working precision, x, lower, upper): hexSequences of an enclosure of expm1(x) of 2 work + 64 bits.",
        "fn expm1_enclosure_rows() -> Array[(Int32, String, String, String)] {",
        "  [",
    ]
    for work, x, low, high in enclosure_rows():
        lines.append(f'    ({work}, "{x}", "{low}", "{high}"),')
    lines += ["  ]", "}", ""]
    lines += [
        "///|",
        "/// (working precision, x, F, n, lower, upper, floor, ceiling): the integers of the enclosure of the fixed-point series and the integers around 2^F expm1(x), decimal strings.",
        "fn expm1_integer_rows() -> Array[(Int32, String, Int32, Int32, String, String, String, String)] {",
        "  [",
    ]
    for work, x, fractional, index, lower, upper, floor, ceiling in integer_rows():
        lines.append(f'    ({work}, "{x}", {fractional}, {index}, "{lower}", "{upper}", "{floor}", "{ceiling}"),')
    lines += ["  ]", "}", ""]
    return "\n".join(lines)


def outputs() -> list[table_io.Output]:
    return [table_io.Output(OUTPUT, render_file(build()))]


def main(argv: list[str] | None = None) -> int:
    return table_io.run(Path(__file__).name, outputs, argv, description=__doc__)


if __name__ == "__main__":
    raise SystemExit(main())
