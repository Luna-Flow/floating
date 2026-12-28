"""Inputs and libmpdec rounding for the decimal row generators."""

from __future__ import annotations

import decimal
import random

# The iteration order determines row order. Each generator takes its own copy.
ALL_ROUNDINGS = {
    "half_even": decimal.ROUND_HALF_EVEN,
    "half_up": decimal.ROUND_HALF_UP,
    "half_down": decimal.ROUND_HALF_DOWN,
    "down": decimal.ROUND_DOWN,
    "ceiling": decimal.ROUND_CEILING,
    "floor": decimal.ROUND_FLOOR,
    "up": decimal.ROUND_UP,
    "zero_five_up": decimal.ROUND_05UP,
}
IEEE_ROUNDINGS = {name: ALL_ROUNDINGS[name] for name in ("half_even", "half_up", "down", "ceiling", "floor")}


def digits_text(generator: random.Random, count: int) -> str:
    """Runs of nines and zeros make carries and cancellations frequent."""
    style = generator.randrange(5)
    out = []
    for index in range(count):
        if style == 0:
            digit = 9
        elif style == 1 and generator.randrange(3) != 0:
            digit = 0
        else:
            digit = generator.randrange(10)
        out.append("1" if index == 0 and digit == 0 else str(digit))
    return "".join(out)


def letters(flags: dict) -> str:
    signals = ((decimal.Inexact, "x"), (decimal.Overflow, "o"), (decimal.Underflow, "u"))
    return "".join(letter for signal, letter in signals if flags.get(signal)) or "-"


def round_with_flags(
    value: decimal.Decimal, precision: int, e_min: int, e_max: int, clamp: bool, rounding: str
) -> tuple[str, str]:
    ctx = decimal.Context(
        prec=precision,
        rounding=rounding,
        Emin=e_min,
        Emax=e_max,
        clamp=1 if clamp else 0,
        traps=[],
    )
    result = ctx.plus(value)
    return str(result), letters(ctx.flags)
