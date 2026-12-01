#!/usr/bin/env python3
"""Rows for the directed add, sub, mul and div of operands of one or two words (loop round 2b).

Writes `library/src/binary/pair_ctx_rows_wbtest.mbt`: `add_ctx`, `sub_ctx`, `mul_ctx` and `div_ctx` of
finite nonzero operands of 1 to 128 bits (a one-word or a two-word coefficient) in a context of its own
precision, which is narrower than, equal to or wider than the operands, at the band edges 2, 24, 53,
61, 62, 63, 64, 65, 96, 127, 128, 129 and 200, in all five rounding directions (IEEE 754-2019 4.3.1,
4.3.2). The operands are built to hit what a two-word route gets wrong: ties and neighbours of ties,
carries out of all-ones, the carry between the two words, exact cancellation and heavy cancellation,
gaps around the precision plus 3, exact quotients and their neighbours, and exponents at the limit
`2^28` of the fast routes (268435455, 268435456, 268435457) and at the overflow and underflow ends of
the implementation range.

The expected value and the flags are exact rational arithmetic (`fractions`) and the rounding rule of
`generate_hex_ctx_rows` (`round_grid`, `render`, `convert_far`). They do not come from the library,
which did not run. A table row is

    (operation, p, rounding, left, right, expected, flags)

where `left` and `right` are hexSequences of at most 128 bits and `p` the precision of the context.

    python3 tools/generate_pair_ctx_rows.py && moon fmt
    python3 tools/generate_pair_ctx_rows.py --check
"""

from __future__ import annotations

import random
from fractions import Fraction
from pathlib import Path

import generate_arith_rows as base
import generate_hex_ctx_rows as rounding
import table_io

table_io.register(__file__)

ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / "library/src/binary/pair_ctx_rows_wbtest.mbt"
MODES = base.MODES
IMPL_EMIN, IMPL_EMAX = base.IMPL_EMIN, base.IMPL_EMAX
PRECISIONS = [2, 24, 53, 61, 62, 63, 64, 65, 96, 127, 128, 129, 200]
EDGE_WIDTHS = [1, 53, 62, 63, 64, 65, 96, 127, 128]
LIMIT = 268435456  # binary_fast_exponent_limit: the fast routes decline an exponent beyond it
Operand = base.Operand


def exact(op: str, left: Operand, right: Operand) -> tuple[Fraction, int]:
    """The exact result as (F, E): the value is F * 2^E, with F of moderate size."""
    (ln, lm, le), (rn, rm, re) = left, right
    if op in ("add", "sub"):
        sign_right = -1 if (rn != (op == "sub")) else 1
        sign_left = -1 if ln else 1
        shift = min(le, re)
        assert max(le, re) - shift < 4000, "operands too far apart for the generator"
        return Fraction(sign_left * lm * 2 ** (le - shift) + sign_right * rm * 2 ** (re - shift)), shift
    sign = -1 if ln != rn else 1
    if op == "mul":
        return Fraction(sign * lm * rm), le + re
    assert op == "div"
    return Fraction(sign * lm, rm), le - re


def expected(op: str, left: Operand, right: Operand, p: int, mode: str) -> tuple[str, str]:
    """(printed result, flags) of the operation in the context (p, implementation range, mode)."""
    value, shift = exact(op, left, right)
    if value == 0:
        return ("-0" if mode == "RTN" else "0"), "---"
    negative = value < 0
    magnitude = -value if negative else value
    top = rounding.binade(magnitude) + shift
    assert IMPL_EMIN + p + 2 < top < IMPL_EMAX - 2, "use an overflow or underflow row"
    grid = rounding.binade(magnitude) - p + 1
    count = rounding.round_grid(magnitude, grid, mode, negative)
    inexact = Fraction(count) * Fraction(2) ** grid != magnitude
    return rounding.render(negative, count, grid + shift), ("I--" if inexact else "---")


def bits_of(rng: random.Random, width: int) -> int:
    """A positive integer of exactly `width` bits: random, sparse, all ones or a power of two plus one."""
    return base.bits(rng, width, rng.randrange(4))


def operand(rng: random.Random, width: int, around: int, negative: bool | None = None) -> Operand:
    return (rng.random() < 0.5 if negative is None else negative), bits_of(rng, width), around + rng.randint(-3, 3)


def cases(rng: random.Random, op: str, p: int, wl: int, wr: int) -> list[tuple[Operand, Operand]]:
    """Operand pairs for one operation, one context precision and the operand widths (wl, wr)."""
    around = rng.randint(-120, 120)
    a = operand(rng, wl, around)
    b = operand(rng, wr, around + rng.randint(-(wl + 3), wr + 3))
    out = [(a, b)]
    if op in ("add", "sub"):
        # a tie and its neighbours: b is half an ulp of a at the context precision (or a quarter, a bit more)
        ulp = max(wl - p, 0)
        mantissa = a[1]
        out.append((a, (b[0], 1, a[2] + ulp - 1)))
        out.append((a, (b[0], 3, a[2] + ulp - 2)))
        out.append((a, (b[0], (1 << min(wr, 40)) | 1, a[2] + ulp - 1 - min(wr, 40))))
        # a carry out of all ones, and the carry between the two words
        ones = (False, (1 << wl) - 1, around)
        out.append((ones, (b[0], 1, around)))
        out.append((ones, (b[0], (1 << wr) - 1, around - rng.randint(0, wr))))
        # exact and heavy cancellation (b = a, a plus a few low bits)
        out.append((a, (not a[0] if op == "add" else a[0], mantissa, a[2])))
        delta = bits_of(rng, rng.randint(1, min(wl, 30)))
        out.append(((a[0], mantissa + delta, a[2]), ((not a[0]) if op == "add" else a[0], mantissa, a[2])))
        # a gap around precision + 3 on both sides of the far test
        for gap in (p + 2, p + 3, p + 4):
            out.append((a, (b[0], bits_of(rng, wr), a[2] + wl - wr - gap)))
            out.append(((a[0], bits_of(rng, wr), a[2] + wl - wr - gap), b))
    elif op == "mul":
        ones = (False, (1 << wl) - 1, around)
        out.append((ones, (False, (1 << wr) - 1, around + 1)))
        out.append(((False, (1 << (wl - 1)) + 1, 0), (False, (1 << (wr - 1)) + 1, 0)))
        out.append((a, (b[0], 3, b[2])))
    else:
        divisor = bits_of(rng, wr)
        room = max(1, min(wl, 128) - divisor.bit_length() + 1)
        quotient = bits_of(rng, rng.randint(1, room))
        dividend = divisor * quotient
        if dividend.bit_length() <= 128:
            out.append(((a[0], dividend, a[2]), (b[0], divisor, a[2])))
            for step in (1, -1):
                if 0 < dividend + step and (dividend + step).bit_length() <= 128:
                    out.append(((a[0], dividend + step, a[2]), (b[0], divisor, a[2])))
        out.append(((False, (1 << wl) - 1, 0), (False, 1 << (wr - 1), 0)))
        out.append(((False, 1, 0), (False, (1 << wr) - 1, 0)))
        out.append(((False, (1 << wl) - 1, 0), (False, (1 << wr) - 3 if wr > 2 else 1, 0)))
    # a constructed operand may need more than two words: those pairs are not cases of this table
    return [(l, r) for l, r in out if 1 <= l[1].bit_length() <= 128 and 1 <= r[1].bit_length() <= 128]


def edge_rows(rng: random.Random) -> list[tuple]:
    """Exponents at the limit of the fast routes and at the ends of the implementation range."""
    rows: list[tuple] = []

    def add_row(op: str, p: int, mode: str, left: Operand, right: Operand) -> None:
        text, flags = expected(op, left, right, p, mode)
        rows.append((op, p, mode, base.hex_text(left), base.hex_text(right), text, flags))

    for p in (62, 63, 64, 128):
        for exponent in (LIMIT - 1, LIMIT, LIMIT + 1, -LIMIT + 1, -LIMIT, -LIMIT - 1, 1 << 29, -(1 << 29)):
            for op in ("add", "sub", "mul", "div"):
                for mode in MODES:
                    left = (False, bits_of(rng, 100), exponent)
                    right = (op == "add", bits_of(rng, 99), exponent - rng.randint(-10, 10) if op in ("add", "sub") else 0)
                    if op == "div":
                        right = (False, bits_of(rng, 70), 0)
                    if op == "mul" and abs(exponent) >= 1 << 29:
                        right = (False, bits_of(rng, 80), 0)
                    add_row(op, p, mode, left, right)
    # overflow and underflow of the product and the quotient: the exponents the fast routes decline
    top = IMPL_EMAX - 128
    for p in (63, 100, 128):
        for mode in MODES:
            for negative in (False, True):
                big = (negative, bits_of(rng, 100), top - 100)
                small = (False, bits_of(rng, 90), -top + 100)
                for op, left, right in (("mul", big, big), ("mul", small, small), ("div", big, small), ("div", small, big)):
                    value_top = (left[2] + left[1].bit_length() + right[2] + right[1].bit_length() if op == "mul"
                                 else left[2] + left[1].bit_length() - right[2] - right[1].bit_length())
                    if abs(value_top) <= IMPL_EMAX + 10:
                        continue
                    sign = left[0] != right[0] if op in ("mul", "div") else False
                    mant = left[1] * right[1] if op == "mul" else left[1]
                    exponent = left[2] + right[2] if op == "mul" else left[2] - right[2]
                    text, flags = rounding.convert_far(mant, exponent, sign, p, IMPL_EMIN, IMPL_EMAX, mode)
                    rows.append((op, p, mode, base.hex_text(left), base.hex_text(right), text, flags))
    return rows


def build() -> list[tuple]:
    rows: list[tuple] = []
    rng = random.Random(20261201)
    counter = 0
    for op in ("add", "sub", "mul", "div"):
        for p in PRECISIONS:
            pairs = [(w, w) for w in (53, 63, 64, 65, 127, 128)] + [(rng.choice(EDGE_WIDTHS), rng.choice(EDGE_WIDTHS)) for _ in range(4)]
            for wl, wr in pairs:
                chosen = cases(rng, op, p, wl, wr)
                for left, right in chosen[:1] + rng.sample(chosen[1:], min(3, len(chosen) - 1)):
                    counter += 1
                    mode = MODES[counter % 5]
                    text, flags = expected(op, left, right, p, mode)
                    rows.append((op, p, mode, base.hex_text(left), base.hex_text(right), text, flags))
    rows += edge_rows(rng)
    return rows


def plain_rows(rng: random.Random) -> list[tuple]:
    """The plain operators on operands of different precisions: the result is rounded to nearest even at the larger
    precision, whichever operand comes first. Row: (operation, left precision, right precision, left, right, expected)."""
    rows: list[tuple] = []
    for op in ("add", "sub", "mul", "div"):
        for pl, pr in ((100, 128), (128, 100), (100, 100), (128, 128), (53, 128), (128, 53)):
            for _ in range(3):
                left = operand(rng, pl, rng.randint(-20, 20))
                right = operand(rng, pr, rng.randint(-20, 20))
                p = max(pl, pr)
                text, _flags = expected(op, left, right, p, "RNE")
                rows.append((op, pl, pr, base.hex_text(left), base.hex_text(right), text))
    return rows


def render_file(rows: list[tuple], plain: list[tuple]) -> str:
    lines = [
        "// Generated by tools/generate_pair_ctx_rows.py; do not edit.",
        "// add_ctx, sub_ctx, mul_ctx and div_ctx of operands of one or two words, exact rational arithmetic and the",
        "// rounding rule of IEEE 754-2019 4.3.1 and 4.3.2: (operation, p, rounding, left, right, expected, flags).",
        "// oracle-file: A",
        "// producer: tools/generate_pair_ctx_rows.py",
        "// input: operands of 1 to 128 bits, a context narrower than, equal to and wider than them (ties, carries, cancellation, gaps, exact quotients, exponents at the limit of the fast routes and at the ends of the range)",
        "// library-ran: no",
        "",
        "///|",
        "fn pair_ctx_rows() -> Array[(String, Int32, String, String, String, String, String)] {",
        "  [",
    ]
    for op, p, mode, left, right, text, flags in rows:
        lines.append(f'    ("{op}", {p}, "{mode}", "{left}", "{right}", "{text}", "{flags}"),')
    lines += ["  ]", "}", "", "///|",
              "/// The plain operators, nearest even at the larger operand precision: (operation, left precision, right precision, left, right, expected).",
              "fn pair_plain_rows() -> Array[(String, Int32, Int32, String, String, String)] {", "  ["]
    for op, pl, pr, left, right, text in plain:
        lines.append(f'    ("{op}", {pl}, {pr}, "{left}", "{right}", "{text}"),')
    lines += ["  ]", "}", ""]
    return "\n".join(lines)


def outputs() -> list[table_io.Output]:
    return [table_io.Output(OUTPUT, render_file(build(), plain_rows(random.Random(20261202))))]


def main(argv: list[str] | None = None) -> int:
    return table_io.run(Path(__file__).name, outputs, argv, description=__doc__)


if __name__ == "__main__":
    raise SystemExit(main())
