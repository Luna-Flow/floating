#!/usr/bin/env python3
"""Validate the checked-in IEEE decimal corpus and static oracle examples.

The authoritative corpus combines IEEE encoding formulas, exact
integer/rational arithmetic, and committed MPFR-directed elementary
enclosures. A small pinned decTest excerpt is supplementary diagnostics only;
no external implementation archive is required to run the gate.
"""

from __future__ import annotations

import argparse
import decimal
import json
import os
import re
import signal as signal_module
import subprocess
import sys
import time
from decimal import Context, Decimal, localcontext
from pathlib import Path
from typing import Any

import decimal_oracles
import decimal_row_table
import generate_decimal_elementary_oracle
import generate_decimal_total_order
import generate_ieee_decimal_vectors
from conformance_ui import SummaryRow, print_summary
from moon_test_summary import summaries

ROOT = Path(__file__).resolve().parent.parent
FIXTURE_ROOT = ROOT / "testdata/decimal/ieee"
MANIFEST_PATH = FIXTURE_ROOT / "manifest.json"
MATRIX_PATH = FIXTURE_ROOT / "conformance_matrix.json"
STANDARD_EXCERPT_PATH = FIXTURE_ROOT / "dectest_ieee_excerpt.json"
ELEMENTARY_ORACLE_PATH = FIXTURE_ROOT / "elementary_mpfr_oracle.json"
ELEMENTARY_INTERVAL_PATH = FIXTURE_ROOT / "mpfr-4.2.2-elementary-interval.txt"
TOTAL_ORDER_PATH = FIXTURE_ROOT / "total_order.json"
SUPPORTED_TARGETS = ("native", "wasm", "wasm-gc", "js")
DEFAULT_OUTPUT = ROOT / ".tmp/decimal-ieee-conformance"
FORMAT_BITS = {"decimal32": 32, "decimal64": 64, "decimal128": 128}
FORMAT_PRECISION = {"decimal32": 7, "decimal64": 16, "decimal128": 34}
FORMAT_EXPONENT = {"decimal32": 6, "decimal64": 8, "decimal128": 12}
FORMAT_COEFFICIENT = {"decimal32": 20, "decimal64": 50, "decimal128": 110}
FORMAT_BID_EXPONENT = {"decimal32": 8, "decimal64": 10, "decimal128": 14}
FORMAT_BID_SMALL_COEFFICIENT = {"decimal32": 23, "decimal64": 53, "decimal128": 113}
FORMAT_BIAS = {"decimal32": 101, "decimal64": 398, "decimal128": 6176}
FORMAT_EMIN = {"decimal32": -95, "decimal64": -383, "decimal128": -6143}
FORMAT_EMAX = {"decimal32": 96, "decimal64": 384, "decimal128": 6144}

FLAG_TYPES = {
    "Clamped": decimal.Clamped,
    "Inexact": decimal.Inexact,
    "InvalidOperation": decimal.InvalidOperation,
    "Overflow": decimal.Overflow,
    "Rounded": decimal.Rounded,
    "Subnormal": decimal.Subnormal,
    "Underflow": decimal.Underflow,
    "DivisionByZero": decimal.DivisionByZero,
}
# The flags of `DecimalFlags` (IEEE 754-2019 7.2 to 7.6). The GDA names of the
# fixtures (Rounded, Subnormal, Clamped) stay valid in the data; they are not
# compared.
IEEE_FLAGS = ("Inexact", "Underflow", "Overflow", "DivisionByZero", "InvalidOperation")


class CorpusError(ValueError):
    pass


def load_json(path: Path) -> dict[str, Any]:
    import json

    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise CorpusError(f"fixture must be an object: {path}")
    return value


def dpd_encode(lhs: int, mid: int, rhs: int) -> int:
    if not all(0 <= digit <= 9 for digit in (lhs, mid, rhs)):
        raise ValueError("DPD digit out of range")
    a, b, c, d = (lhs >> 3) & 1, (lhs >> 2) & 1, (lhs >> 1) & 1, lhs & 1
    e, f, g, h = (mid >> 3) & 1, (mid >> 2) & 1, (mid >> 1) & 1, mid & 1
    i, j, k, m = (rhs >> 3) & 1, (rhs >> 2) & 1, (rhs >> 1) & 1, rhs & 1
    p = b or (a and j) or (a and f and i)
    q = c or (a and k) or (a and g and i)
    r = d
    s = (f and (not a or not i)) or (not a and e and j) or (e and i)
    t = g or (not a and e and k) or (a and i)
    u = h
    v = a or e or i
    w = a or (e and i) or (not e and j)
    x = e or (a and i) or (not a and k)
    y = m
    return (
        (int(p) << 9) | (int(q) << 8) | (r << 7) | (int(s) << 6)
        | (int(t) << 5) | (u << 4) | (int(v) << 3) | (int(w) << 2)
        | (int(x) << 1) | y
    )


def dpd_decode(code: int) -> tuple[int, int, int]:
    if not 0 <= code < 1024:
        raise ValueError("DPD code out of range")
    p, q, r, s, t, u, v, w, x, y = ((code >> shift) & 1 for shift in range(9, -1, -1))
    a = int((v and w) and (not s or t or not x))
    b = int(p and (not v or not w or (s and not t and x)))
    c = int(q and (not v or not w or (s and not t and x)))
    d = r
    e = int(v and ((not w and x) or (not t and x) or (s and x)))
    f = int((s and (not v or not x)) or (p and not s and t and v and w and x))
    g = int((t and (not v or not x)) or (q and not s and t and w))
    h = u
    i = int(v and ((not w and not x) or (w and x and (s or t))))
    j = int((not v and w) or (s and v and not w and x) or (p and w and (not x or (not s and not t))))
    k = int((not v and x) or (t and not w and x) or (q and v and w and (not x or (not s and not t))))
    return ((a << 3) | (b << 2) | (c << 1) | d, (e << 3) | (f << 2) | (g << 1) | h, (i << 3) | (j << 2) | (k << 1) | y)


def decimal_context(format_name: str) -> Context:
    precision = FORMAT_PRECISION[format_name]
    return Context(
        prec=precision,
        Emin=FORMAT_EMIN[format_name],
        Emax=FORMAT_EMAX[format_name],
        clamp=1,
    )


def _hex_bits(bits: str, format_name: str) -> int:
    digits = FORMAT_BITS[format_name] // 4
    if not isinstance(bits, str) or len(bits.removeprefix("#")) != digits:
        raise CorpusError(f"invalid {format_name} interchange width")
    body = bits.removeprefix("#")
    try:
        return int(body, 16)
    except ValueError as error:
        raise CorpusError(f"invalid interchange bits: {bits}") from error


def _format_bits(value: int, format_name: str) -> str:
    return f"{value:0{FORMAT_BITS[format_name] // 4}X}"


def _dpd_digits_to_string(bits: int, groups: int) -> str:
    return "".join("%d%d%d" % dpd_decode((bits >> ((groups - i - 1) * 10)) & 0x3FF) for i in range(groups))


def _encode_dpd_case(case: dict[str, Any], format_name: str) -> int:
    total = FORMAT_BITS[format_name]
    exp_bits = FORMAT_EXPONENT[format_name]
    coeff_bits = FORMAT_COEFFICIENT[format_name]
    bias = FORMAT_BIAS[format_name]
    precision = FORMAT_PRECISION[format_name]
    sign = int(bool(case.get("negative", False))) << (total - 1)
    prefix_shift = coeff_bits + exp_bits
    kind = case.get("class")
    if kind == "infinity":
        return sign | (0b11110 << prefix_shift)
    if kind in {"qnan", "snan"}:
        payload = str(case.get("payload", "0"))
        payload = payload[-(precision - 1) :].rjust(precision - 1, "0")
        payload_bits = 0
        for offset in range(0, len(payload), 3):
            payload_bits = (payload_bits << 10) | dpd_encode(*(int(digit) for digit in payload[offset : offset + 3]))
        signal = int(kind == "snan") << (exp_bits - 1)
        return sign | (0b11111 << prefix_shift) | (signal << coeff_bits) | payload_bits
    coefficient = str(case.get("coefficient", "0")).rjust(precision, "0")[-precision:]
    msd = int(coefficient[0])
    exponent = int(case["exponent"]) + bias
    exp_msb = exponent >> exp_bits
    combination = (0b11000 | (exp_msb << 1) | (msd - 8)) if msd >= 8 else ((exp_msb << 3) | msd)
    continuation = coefficient[1:]
    coefficient_bits_value = 0
    for offset in range(0, len(continuation), 3):
        coefficient_bits_value = (coefficient_bits_value << 10) | dpd_encode(*(int(digit) for digit in continuation[offset : offset + 3]))
    return sign | (combination << prefix_shift) | ((exponent % (1 << exp_bits)) << coeff_bits) | coefficient_bits_value


def _decode_interchange_case(case: dict[str, Any], format_name: str, encoding: str) -> tuple[dict[str, Any], str]:
    bits = _hex_bits(case.get("bits", ""), format_name)
    total = FORMAT_BITS[format_name]
    precision = FORMAT_PRECISION[format_name]
    bias = FORMAT_BIAS[format_name]
    sign = bool((bits >> (total - 1)) & 1)
    exp_bits = FORMAT_EXPONENT[format_name]
    coeff_bits = FORMAT_COEFFICIENT[format_name]
    prefix_shift = coeff_bits + exp_bits
    combination = (bits >> prefix_shift) & 0x1F
    if combination == 0b11110:
        value = {"class": "infinity", "negative": sign}
        canonical = _encode_dpd_case(value, format_name) if encoding == "DPD" else (int(sign) << (total - 1)) | (0b11110 << prefix_shift)
        return value, _format_bits(canonical, format_name)
    if combination == 0b11111:
        signaling = bool((bits >> (coeff_bits + exp_bits - 1)) & 1)
        if encoding == "DPD":
            payload = str(int(_dpd_digits_to_string(bits & ((1 << coeff_bits) - 1), coeff_bits // 10)))
            payload = payload.lstrip("0") or "0"
        else:
            payload_value = bits & ((1 << coeff_bits) - 1)
            payload = str(payload_value) if payload_value < 10 ** (precision - 1) else "0"
        value = {"class": "snan" if signaling else "qnan", "negative": sign, "payload": payload}
        canonical = _encode_dpd_case(value, format_name) if encoding == "DPD" else _encode_bid_case(value, format_name)
        return value, _format_bits(canonical, format_name)
    if encoding == "DPD":
        exp_msb, msd = (((combination >> 1) & 0b11), 8 + (combination & 1)) if (combination & 0b11000) == 0b11000 else (((combination >> 3) & 0b11), combination & 0b111)
        continuation = _dpd_digits_to_string(bits & ((1 << coeff_bits) - 1), coeff_bits // 10)
        coefficient = int(str(msd) + continuation)
        exponent = ((exp_msb << exp_bits) | ((bits >> coeff_bits) & ((1 << exp_bits) - 1))) - bias
        value = {"class": "finite", "coefficient": str(coefficient), "exponent": exponent, "negative": sign}
        canonical = _encode_dpd_case(value, format_name)
    else:
        small_bits = FORMAT_BID_SMALL_COEFFICIENT[format_name]
        large_bits = small_bits - 2
        steering = (bits >> (total - 3)) & 0b11
        if steering == 0b11:
            encoded_exponent = (bits >> large_bits) & ((1 << FORMAT_BID_EXPONENT[format_name]) - 1)
            coefficient = (bits & ((1 << large_bits) - 1)) + (1 << small_bits)
        else:
            encoded_exponent = (bits >> small_bits) & ((1 << FORMAT_BID_EXPONENT[format_name]) - 1)
            coefficient = bits & ((1 << small_bits) - 1)
        canonical_coefficient = coefficient if coefficient < 10**precision else 0
        value = {"class": "finite", "coefficient": str(canonical_coefficient), "exponent": encoded_exponent - bias, "negative": sign}
        canonical = _encode_bid_case(value, format_name)
    return value, _format_bits(canonical, format_name)


def _encode_bid_case(case: dict[str, Any], format_name: str) -> int:
    total = FORMAT_BITS[format_name]
    coeff_bits = FORMAT_COEFFICIENT[format_name]
    exp_bits = FORMAT_EXPONENT[format_name]
    bias = FORMAT_BIAS[format_name]
    precision = FORMAT_PRECISION[format_name]
    sign = int(bool(case.get("negative", False))) << (total - 1)
    prefix_shift = coeff_bits + exp_bits
    kind = case.get("class")
    if kind == "infinity":
        return sign | (0b11110 << prefix_shift)
    if kind in {"qnan", "snan"}:
        payload = int(case.get("payload", "0"))
        payload = payload if payload < 10 ** (precision - 1) else 0
        signal = int(kind == "snan") << (exp_bits - 1)
        return sign | (0b11111 << prefix_shift) | (signal << coeff_bits) | payload
    coefficient = int(case.get("coefficient", "0"))
    exponent = int(case["exponent"]) + bias
    small_bits = FORMAT_BID_SMALL_COEFFICIENT[format_name]
    if coefficient < (1 << small_bits):
        return sign | (exponent << small_bits) | coefficient
    large_bits = small_bits - 2
    return sign | (0b11 << (total - 3)) | (exponent << large_bits) | (coefficient % (1 << large_bits))


def _validate_case(case: dict[str, Any], format_name: str, encoding: str) -> None:
    if not isinstance(case, dict) or not isinstance(case.get("id"), str):
        raise CorpusError(f"malformed interchange case in {format_name}/{encoding}")
    actual, canonical = _decode_interchange_case(case, format_name, encoding)
    for key, expected in actual.items():
        if case.get(key) != expected:
            raise CorpusError(f"{case['id']}: decoded {key}={expected!r}, fixture has {case.get(key)!r}")
    if case.get("canonical") != canonical:
        raise CorpusError(f"{case['id']}: canonical bits mismatch")


def _raised_flags(active: Context) -> set[str]:
    return {signal.__name__ for signal, raised in active.flags.items() if raised and signal.__name__ in FLAG_TYPES}


def check_conformance_matrix(path: Path = MATRIX_PATH) -> tuple[int, int]:
    matrix = load_json(path)
    if matrix.get("schemaVersion") != 1 or matrix.get("standard") != "IEEE 754-2019":
        raise CorpusError("unsupported IEEE conformance matrix")
    statuses = matrix.get("statuses")
    if not isinstance(statuses, list) or not statuses or not all(isinstance(item, str) for item in statuses):
        raise CorpusError("conformance matrix statuses must be a non-empty string array")
    known_statuses = set(statuses)
    seen: set[str] = set()
    counts = []
    for section in ("required", "recommended"):
        rows = matrix.get(section)
        if not isinstance(rows, list) or not rows:
            raise CorpusError(f"conformance matrix section {section!r} is empty")
        counts.append(len(rows))
        for row in rows:
            if not isinstance(row, dict) or not isinstance(row.get("operation"), str):
                raise CorpusError(f"malformed conformance matrix row in {section}")
            operation = row["operation"]
            if operation in seen:
                raise CorpusError(f"duplicate conformance matrix operation: {operation}")
            seen.add(operation)
            if not isinstance(row.get("api"), str) or not row["api"]:
                raise CorpusError(f"{operation}: missing API mapping")
            if row.get("status") not in known_statuses:
                raise CorpusError(f"{operation}: unknown conformance status")
    return counts[0], counts[1]


def _moon_string(value: str) -> str:
    import json

    return json.dumps(value)


def render_moon_fixture_test() -> str:
    rows: list[tuple[str, dict[str, Any], str, str]] = []
    for entry in load_json(MANIFEST_PATH)["fixtures"]:
        fixture = load_json(FIXTURE_ROOT / entry["path"])
        for row in fixture["operations"]:
            rows.append((entry["format"], row, entry["encoding"], entry["path"]))
    excerpt = load_json(STANDARD_EXCERPT_PATH)
    for row in excerpt["cases"]:
        rows.append((row["format"], row, "decTest", row["file"]))
    source = [
        "fn assert_ieee_fixture_flags(id : String, actual : DecimalFlags, expected : Array[String]) -> Unit raise {",
        "  assert_eq(actual.inexact(), expected.contains(\"Inexact\"), msg=id + \" inexact\")",
        "  assert_eq(actual.underflow(), expected.contains(\"Underflow\"), msg=id + \" underflow\")",
        "  assert_eq(actual.overflow(), expected.contains(\"Overflow\"), msg=id + \" overflow\")",
        "  assert_eq(actual.division_by_zero(), expected.contains(\"DivisionByZero\"), msg=id + \" division_by_zero\")",
        "  assert_eq(actual.invalid_operation(), expected.contains(\"InvalidOperation\"), msg=id + \" invalid_operation\")",
        "}",
        "",
        "// The `compare` rows of the fixtures are the quiet relation of IEEE 754-2019 5.11:",
        "// -1, 0, 1, or NaN for an unordered pair.",
        "fn ieee_fixture_compare(lhs : Decimal, rhs : Decimal) -> (String, DecimalFlags) {",
        "  let (relation, flags) = lhs.compare_quiet(rhs)",
        "  let text = match relation {",
        "    Less => \"-1\"",
        "    Equal => \"0\"",
        "    Greater => \"1\"",
        "    Unordered => \"NaN\"",
        "  }",
        "  (text, flags)",
        "}",
        "",
    ]
    for format_name, row, encoding, path in rows:
        operation = row["op"]
        name = f"IEEE fixture {format_name} {encoding} {row['id']}".replace('"', "'")
        ctx = f"DecimalContext::{format_name}()"
        lhs = f"Decimal::from_string({_moon_string(str(row['lhs']))}).unwrap()"
        rhs = f"Decimal::from_string({_moon_string(str(row['rhs']))}).unwrap()" if "rhs" in row else None
        if operation == "add":
            call = f"lhs.add_ctx({rhs}, ctx)"
        elif operation == "subtract":
            call = f"lhs.sub_ctx({rhs}, ctx)"
        elif operation == "multiply":
            call = f"lhs.mul_ctx({rhs}, ctx)"
        elif operation == "divide":
            call = f"lhs.div_ctx({rhs}, ctx)"
        elif operation == "fma":
            third = f"Decimal::from_string({_moon_string(str(row['third']))}).unwrap()"
            call = f"lhs.fma_ctx({rhs}, {third}, ctx)"
        elif operation == "sqrt":
            call = "lhs.sqrt_ctx(ctx)"
        elif operation == "quantize":
            call = f"lhs.quantize_ctx({rhs}, ctx)"
        elif operation == "remainder":
            call = f"lhs.remainder_ctx({rhs}, ctx)"
        elif operation == "compare":
            call = f"ieee_fixture_compare(lhs, {rhs})"
        else:
            raise CorpusError(f"unsupported operation in {path}: {operation}")
        expected = ", ".join(_moon_string(item) for item in row["flags"] if item in IEEE_FLAGS)
        source.extend([
            f"test {_moon_string(name)} {{",
            f"  let ctx = {ctx}",
            f"  let lhs = {lhs}",
            f"  let (actual, flags) = {call}",
            f"  assert_eq(actual.to_string(), {_moon_string(str(row['result']))}, msg={_moon_string(str(row['id']))})",
            f"  assert_ieee_fixture_flags({_moon_string(str(row['id']))}, flags, [{expected}])",
            "}",
            "",
        ])
    # The five rounding-direction attributes of IEEE 754-2019 4.3.
    rounding_variants = {
        "half_even": "RoundTiesToEven",
        "half_up": "RoundTiesToAway",
        "down": "RoundTowardZero",
        "ceiling": "RoundTowardPositive",
        "floor": "RoundTowardNegative",
    }
    format_parameters = {
        "decimal32": (7, -95, 96),
        "decimal64": (16, -383, 384),
        "decimal128": (34, -6143, 6144),
    }
    # One test per MPFR interval (its 24 format and rounding rows) instead of one
    # per row: the debug Wasm module registers every test in `_moonbit_init`,
    # whose local count V8 caps at 50,000, and 3,060 per-row tests exceed it.
    # Every assertion still carries the id of its row.
    groups: dict[str, list[dict[str, Any]]] = {}
    for row in load_json(ELEMENTARY_ORACLE_PATH)["rows"]:
        groups.setdefault(row["id"].rsplit("-", 2)[0], []).append(row)
    for group_id, group_rows in groups.items():
        source.append(f"test {_moon_string('IEEE elementary oracle ' + group_id)} {{")
        for row in group_rows:
            operation = row["operation"]
            precision, e_min, e_max = format_parameters[row["format"]]
            ctx = (
                "DecimalContext::new("
                f"precision={precision}, e_max={e_max}, "
                f"rounding=DecimalRoundingMode::{rounding_variants[row['rounding']]})"
            )
            rhs = (
                f"Decimal::from_string({_moon_string(row['right'])}).unwrap()"
                if "right" in row
                else None
            )
            unary = {
                "exp": "try_exp_ctx",
                "exp2": "try_exp2_ctx",
                "exp10": "try_exp10_ctx",
                "expm1": "try_expm1_ctx",
                "ln": "try_ln_ctx",
                "log2": "try_log2_ctx",
                "log10": "try_log10_ctx",
                "log1p": "try_log1p_ctx",
                "sin": "try_sin_ctx",
                "cos": "try_cos_ctx",
                "tan": "try_tan_ctx",
                "sinpi": "try_sinpi_ctx",
                "cospi": "try_cospi_ctx",
                "tanpi": "try_tanpi_ctx",
                "asin": "try_asin_ctx",
                "acos": "try_acos_ctx",
                "atan": "try_atan_ctx",
                "sinh": "try_sinh_ctx",
                "cosh": "try_cosh_ctx",
                "tanh": "try_tanh_ctx",
                "asinh": "try_asinh_ctx",
                "acosh": "try_acosh_ctx",
                "atanh": "try_atanh_ctx",
                "exp2m1": "try_exp2m1_ctx",
                "exp10m1": "try_exp10m1_ctx",
                "log2p1": "try_log2p1_ctx",
                "log10p1": "try_log10p1_ctx",
                "rsqrt": "try_rsqrt_ctx",
                "asinpi": "try_asinpi_ctx",
                "acospi": "try_acospi_ctx",
                "atanpi": "try_atanpi_ctx",
            }
            if operation == "sqrt":
                call = "lhs.sqrt_ctx(ctx)"
            elif operation == "rootn":
                call = f"lhs.try_rootn_ctx({row['integer']}, ctx).unwrap()"
            elif operation == "pown":
                call = f"lhs.try_pown_ctx({row['integer']}, ctx).unwrap()"
            elif operation == "pow":
                call = f"lhs.try_pow_ctx({rhs}, ctx).unwrap()"
            elif operation == "powr":
                call = f"lhs.try_powr_ctx({rhs}, ctx).unwrap()"
            elif operation == "compound":
                call = f"lhs.try_compound_ctx({row['integer']}, ctx).unwrap()"
            elif operation == "hypot":
                call = f"lhs.try_hypot_ctx({rhs}, ctx).unwrap()"
            elif operation == "atan2pi":
                call = f"lhs.try_atan2pi_ctx({rhs}, ctx).unwrap()"
            elif operation == "atan2":
                call = f"lhs.try_atan2_ctx({rhs}, ctx).unwrap()"
            elif operation in unary:
                call = f"lhs.{unary[operation]}(ctx).unwrap()"
            else:
                raise CorpusError(f"unsupported Decimal elementary oracle operation: {operation}")
            expected_flags = ", ".join(
                _moon_string(item) for item in row["flags"] if item in IEEE_FLAGS
            )
            source.extend(
                [
                    "  {",
                    f"    let ctx = {ctx}",
                    f"    let lhs = Decimal::from_string({_moon_string(row['left'])}).unwrap()",
                    f"    let (actual, flags) = {call}",
                    f"    let expected = Decimal::from_string({_moon_string(row['result'])}).unwrap()",
                    f"    assert_eq(actual.compare(expected), 0, msg={_moon_string(row['id'])})",
                    f"    assert_ieee_fixture_flags({_moon_string(row['id'])}, flags, [{expected_flags}])",
                    "  }",
                ]
            )
        source.extend(["}", ""])
    total_order = load_json(TOTAL_ORDER_PATH)
    for format_name, entry in total_order["formats"].items():
        operands = ", ".join(_moon_string(item) for item in entry["operands"])
        for op, method in (("totalOrder", "total_order"), ("totalOrderMag", "total_order_mag")):
            expected = ", ".join({"<": "-1", "=": "0", ">": "1"}[cell] for cell in entry[op])
            name = f"IEEE {op} {format_name}"
            # The boolean form is `x <= y` of the matrix cell; the three-way
            # `total_order_compare` is checked on the totalOrder matrix only.
            three_way = (
                [f"      assert_eq(lhs.total_order_compare(rhs), expected[i * n + j], msg=id)"]
                if op == "totalOrder"
                else []
            )
            source.extend(
                [
                    f"test {_moon_string(name)} {{",
                    f"  let operands = [{operands}]",
                    f"  let expected : Array[Int] = [{expected}]",
                    "  let n = operands.length()",
                    "  for i in 0..<n {",
                    "    let lhs = Decimal::from_string(operands[i]).unwrap()",
                    "    for j in 0..<n {",
                    "      let rhs = Decimal::from_string(operands[j]).unwrap()",
                    "      let id = operands[i] + \" \" + operands[j]",
                    f"      assert_eq(lhs.{method}(rhs), expected[i * n + j] <= 0, msg=id)",
                    f"      assert_eq(rhs.{method}(lhs), expected[i * n + j] >= 0, msg=id)",
                    *three_way,
                    "    }",
                    "  }",
                    "}",
                    "",
                ]
            )
    source.extend(render_moon_interchange_tests())
    return "\n".join(source)


def render_moon_interchange_tests() -> list[str]:
    """Run the bit-pattern cases and the 1,024 DPD declets against the library.

    The expected values come from this runner's own decoder and encoder
    (`_decode_interchange_case`, `dpd_decode`, `dpd_encode`: no library code): a
    pattern is decoded by the library and compared as class, sign, coefficient,
    exponent and payload, and re-encoded to its canonical hexadecimal text, compared
    as text. The declets are placed in the low coefficient bits of a decimal32 DPD
    pattern, decoded, and every digit triple is encoded back.
    """
    kinds = {"decimal32": "Decimal32", "decimal64": "Decimal64", "decimal128": "Decimal128"}
    out: list[str] = []
    for entry in load_json(MANIFEST_PATH)["fixtures"]:
        fixture = load_json(FIXTURE_ROOT / entry["path"])
        fmt, encoding = entry["format"], entry["encoding"]
        rows: list[str] = []
        for case in fixture["cases"]:
            value, canonical = _decode_interchange_case(case, fmt, encoding)
            bits = case["bits"].removeprefix("#").upper()
            kind = value["class"]
            payload = value.get("payload", value.get("coefficient", "0"))
            exponent = value.get("exponent", 0)
            rows.append(
                "    ("
                f"{_moon_string(case['id'])}, {_moon_string(bits)}, {_moon_string(kind)}, "
                f"{'true' if value['negative'] else 'false'}, {_moon_string(str(payload))}, "
                f"{exponent}, {_moon_string(canonical)}),"
            )
        out.extend(
            [
                f"test {_moon_string('IEEE interchange bit patterns ' + entry['path'])} {{",
                "  let rows : Array[(String, String, String, Bool, String, Int, String)] = [",
                *rows,
                "  ]",
                "  for row in rows {",
                "    let (id, bits, kind, negative, payload, exponent, canonical) = row",
                f"    let value = Decimal::from_interchange_hex_with_encoding(bits, DecimalInterchangeFormat::{kinds[fmt]}, DecimalInterchangeEncoding::{encoding}).unwrap()",
                "    assert_eq(value.is_sign_minus() || value.is_negative_zero(), negative, msg=id + \" sign\")",
                "    match kind {",
                "      \"infinity\" => assert_true(value.is_infinite(), msg=id)",
                "      \"qnan\" | \"snan\" => {",
                "        assert_true(value.is_nan(), msg=id)",
                "        assert_eq(value.is_signaling_nan(), kind == \"snan\", msg=id + \" kind\")",
                "        assert_eq(value.nan_payload().to_string(), payload, msg=id + \" payload\")",
                "      }",
                "      _ => {",
                "        assert_true(value.is_finite(), msg=id)",
                "        assert_eq(value.coefficient().to_string(), payload, msg=id + \" coefficient\")",
                "        assert_eq(value.exponent10(), exponent, msg=id + \" exponent\")",
                "      }",
                "    }",
                f"    let encoded = value.to_interchange_hex_with_encoding(DecimalInterchangeFormat::{kinds[fmt]}, DecimalInterchangeEncoding::{encoding}).0",
                "    assert_eq(encoded.to_upper().replace_all(old=\"#\", new=\"\"), canonical, msg=id + \" canonical\")",
                "  }",
                "}",
                "",
            ]
        )
    # all 1,024 declets: decoded from the low 10 bits of a decimal32 DPD pattern
    # (coefficient 0, exponent 0 in the other fields), and every digit triple encoded
    decode_rows: list[str] = []
    for code in range(1024):
        pattern = _encode_dpd_case({"class": "finite", "coefficient": "0", "exponent": 0}, "decimal32") | code
        digits = "%d%d%d" % dpd_decode(code)
        decode_rows.append(f"    ({_moon_string(_format_bits(pattern, 'decimal32'))}, {int(digits)}),")
    encode_rows: list[str] = []
    for value in range(1000):
        triple = "%03d" % value
        pattern = _encode_dpd_case({"class": "finite", "coefficient": triple, "exponent": 0}, "decimal32")
        encode_rows.append(f"    ({value}, {_moon_string(_format_bits(pattern, 'decimal32'))}),")
    out.extend(
        [
            f"test {_moon_string('IEEE DPD declets: all 1024 codes decoded')} {{",
            "  let rows : Array[(String, Int)] = [",
            *decode_rows,
            "  ]",
            "  for row in rows {",
            "    let (bits, expected) = row",
            "    let value = Decimal::from_interchange_hex_with_encoding(bits, DecimalInterchangeFormat::Decimal32, DecimalInterchangeEncoding::DPD).unwrap()",
            "    assert_eq(value.coefficient().to_string(), expected.to_string(), msg=bits)",
            "  }",
            "}",
            "",
            f"test {_moon_string('IEEE DPD declets: all 1000 digit triples encoded')} {{",
            "  let rows : Array[(Int, String)] = [",
            *encode_rows,
            "  ]",
            "  for row in rows {",
            "    let (coefficient, expected) = row",
            "    let value = Decimal::from_int(coefficient, precision=7)",
            "    let encoded = value.to_interchange_hex_with_encoding(DecimalInterchangeFormat::Decimal32, DecimalInterchangeEncoding::DPD).0",
            "    assert_eq(encoded.to_upper().replace_all(old=\"#\", new=\"\"), expected, msg=coefficient.to_string())",
            "  }",
            "}",
            "",
        ]
    )
    return out


def check_total_order() -> int:
    """The checked-in §5.10 corpus must equal a fresh generation and be a total order."""
    fixture = load_json(TOTAL_ORDER_PATH)
    if fixture != generate_decimal_total_order.fixture():
        raise CorpusError("totalOrder corpus is stale; run tools/generate_decimal_total_order.py --write")
    for format_name, entry in fixture["formats"].items():
        n = len(entry["operands"])
        if len(set(entry["operands"])) != n:
            raise CorpusError(f"{format_name}: totalOrder operands must be distinct")
        for op in ("totalOrder", "totalOrderMag"):
            cells = entry[op]
            sign = {"<": -1, "=": 0, ">": 1}
            at = lambda i, j: sign[cells[i * n + j]]
            for i in range(n):
                for j in range(n):
                    if at(i, j) != -at(j, i):
                        raise CorpusError(f"{format_name} {op}: not antisymmetric at {i}, {j}")
                    if op == "totalOrder" and (at(i, j) == 0) != (i == j):
                        raise CorpusError(f"{format_name} {op}: distinct operands compare equal at {i}, {j}")
            for i in range(n):
                for j in range(n):
                    if at(i, j) > 0:
                        continue
                    for k in range(n):
                        if at(j, k) <= 0 and at(i, k) > 0:
                            raise CorpusError(f"{format_name} {op}: not transitive at {i}, {j}, {k}")
    return generate_decimal_total_order.pair_count(fixture)


def check_elementary_oracle() -> int:
    fixture = load_json(ELEMENTARY_ORACLE_PATH)
    if fixture.get("schemaVersion") != 1:
        raise CorpusError("unsupported Decimal elementary oracle schema")
    intervals = generate_decimal_elementary_oracle.parse_intervals(
        ELEMENTARY_INTERVAL_PATH
    )
    expected_rows = generate_decimal_elementary_oracle.generate_rows(intervals)
    if fixture.get("rows") != expected_rows:
        raise CorpusError("Decimal elementary oracle does not match certified endpoints")
    return len(expected_rows)


def check_declets(path: Path) -> int:
    fixture = load_json(path)
    if fixture.get("codes") != {"start": 0, "stop": 1024, "step": 1}:
        raise CorpusError("DPD fixture must cover all 1024 declets")
    redundant = 0
    for code in range(1024):
        digits = dpd_decode(code)
        if dpd_encode(*digits) != code:
            redundant += 1
    if redundant != fixture.get("expectedRedundantCodes"):
        raise CorpusError("invalid DPD declet inventory")
    return 1024


def check_encoding_bridge() -> int:
    checked = 0
    for entry in load_json(MANIFEST_PATH)["fixtures"]:
        if entry["encoding"] != "DPD":
            continue
        format_name = str(entry["format"])
        fixture = load_json(FIXTURE_ROOT / entry["path"])
        for case in fixture["cases"]:
            value, _ = _decode_interchange_case(case, format_name, "DPD")
            bid_bits = _format_bits(_encode_bid_case(value, format_name), format_name)
            bridged, _ = _decode_interchange_case(
                {"bits": bid_bits}, format_name, "BID"
            )
            if value != bridged:
                raise CorpusError(f"{case['id']}: DPD/BID encoding bridge drift")
            checked += 1
    return checked


def check_fixture(path: Path, entry: dict[str, Any]) -> tuple[int, int]:
    fixture = load_json(path)
    if fixture.get("format") != entry.get("format") or fixture.get("encoding") != entry.get("encoding"):
        raise CorpusError(f"manifest/fixture mismatch: {path}")
    if fixture.get("schemaVersion") != 1:
        raise CorpusError(f"unsupported fixture schema: {path}")
    format_name = str(entry["format"])
    encoding = str(entry["encoding"])
    cases = fixture.get("cases")
    operations = fixture.get("operations")
    if not isinstance(cases, list) or not isinstance(operations, list):
        raise CorpusError(f"malformed fixture: {path}")
    case_ids: set[str] = set()
    for case in cases:
        _validate_case(case, format_name, encoding)
        if case["id"] in case_ids:
            raise CorpusError(f"duplicate interchange case id: {case['id']}")
        case_ids.add(case["id"])
    context = decimal_context(format_name)
    operation_ids: set[str] = set()
    for row in operations:
        if not isinstance(row, dict) or not isinstance(row.get("id"), str):
            raise CorpusError(f"malformed operation row: {path}")
        if row["id"] in operation_ids:
            raise CorpusError(f"duplicate operation id: {row['id']}")
        operation_ids.add(row["id"])
        if not isinstance(row.get("flags"), list) or not all(isinstance(item, str) for item in row["flags"]):
            raise CorpusError(f"{row['id']}: flags must be an array of names")
        unknown_flags = set(row["flags"]) - set(FLAG_TYPES)
        if unknown_flags:
            raise CorpusError(f"{row['id']}: unknown flags {sorted(unknown_flags)}")
        with localcontext(context) as active:
            active.clear_flags()
            lhs = Decimal(str(row["lhs"]))
            rhs = Decimal(str(row["rhs"])) if "rhs" in row else None
            op = row.get("op")
            if op == "add":
                actual = active.add(lhs, rhs)
            elif op == "subtract":
                actual = active.subtract(lhs, rhs)
            elif op == "multiply":
                actual = active.multiply(lhs, rhs)
            elif op == "divide":
                actual = active.divide(lhs, rhs)
            elif op == "fma":
                actual = active.fma(lhs, rhs, Decimal(str(row["third"])))
            elif op == "sqrt":
                actual = active.sqrt(lhs)
            elif op == "quantize":
                actual = active.quantize(lhs, rhs)
            elif op == "compare":
                actual = active.compare(lhs, rhs)
            else:
                raise CorpusError(f"unsupported operation: {op}")
            if str(actual) != row["result"]:
                raise CorpusError(f"{row['id']}: expected {row['result']}, got {actual}")
            expected_flags = set(row["flags"])
            actual_flags = _raised_flags(active)
            if actual_flags != expected_flags:
                raise CorpusError(
                    f"{row['id']}: expected flags {sorted(expected_flags)}, got {sorted(actual_flags)}"
                )
    return len(cases), len(operations)


def check_standard_excerpt(path: Path = STANDARD_EXCERPT_PATH) -> int:
    excerpt = load_json(path)
    if excerpt.get("schemaVersion") != 1 or excerpt.get("standard") != "IEEE 754-2019":
        raise CorpusError("unsupported decTest IEEE excerpt")
    source = excerpt.get("source")
    if not isinstance(source, dict) or source.get("kind") != "GDA decTest concrete-format excerpt":
        raise CorpusError("decTest IEEE excerpt is missing source provenance")
    files = source.get("files")
    if not isinstance(files, list) or not files or not all(isinstance(item, str) for item in files):
        raise CorpusError("decTest IEEE excerpt source files are malformed")
    cases = excerpt.get("cases")
    if not isinstance(cases, list) or not cases:
        raise CorpusError("decTest IEEE excerpt is empty")
    seen: set[str] = set()
    for row in cases:
        if not isinstance(row, dict) or not isinstance(row.get("id"), str):
            raise CorpusError("malformed decTest IEEE excerpt row")
        identifier = row["id"]
        if identifier in seen:
            raise CorpusError(f"duplicate decTest IEEE excerpt id: {identifier}")
        seen.add(identifier)
        format_name = row.get("format")
        if format_name not in FORMAT_BITS:
            raise CorpusError(f"{identifier}: unsupported excerpt format")
        if row.get("file") not in files:
            raise CorpusError(f"{identifier}: source file is not recorded")
        operation = row.get("op")
        if operation not in {"add", "subtract", "multiply", "divide", "fma", "quantize", "remainder"}:
            raise CorpusError(f"{identifier}: unsupported excerpt operation {operation!r}")
        if not isinstance(row.get("flags"), list) or not all(
            isinstance(item, str) and item in FLAG_TYPES for item in row["flags"]
        ):
            raise CorpusError(f"{identifier}: malformed excerpt flags")
        context = decimal_context(format_name)
        with localcontext(context) as active:
            active.clear_flags()
            lhs = Decimal(str(row["lhs"]))
            rhs = Decimal(str(row["rhs"])) if "rhs" in row else None
            if operation == "add":
                actual = active.add(lhs, rhs)
            elif operation == "subtract":
                actual = active.subtract(lhs, rhs)
            elif operation == "multiply":
                actual = active.multiply(lhs, rhs)
            elif operation == "divide":
                actual = active.divide(lhs, rhs)
            elif operation == "fma":
                actual = active.fma(lhs, rhs, Decimal(str(row["third"])))
            elif operation == "quantize":
                actual = active.quantize(lhs, rhs)
            else:
                actual = active.remainder(lhs, rhs)
            if str(actual) != row["result"]:
                raise CorpusError(f"{identifier}: expected {row['result']}, got {actual}")
            actual_flags = _raised_flags(active)
            if actual_flags != set(row["flags"]):
                raise CorpusError(
                    f"{identifier}: expected flags {sorted(row['flags'])}, got {sorted(actual_flags)}"
                )
    return len(cases)


def collect_corpus_checks() -> dict[str, Any]:
    required, recommended = check_conformance_matrix()
    oracle_routes = decimal_oracles.validate_manifest()
    static_examples = decimal_oracles.validate_static_examples(decimal_context)
    vector_plan = generate_ieee_decimal_vectors.load_plan()
    manifest = load_json(MANIFEST_PATH)
    if manifest.get("schemaVersion") != 2 or manifest.get("standard") != "IEEE 754-2019":
        raise CorpusError("unsupported IEEE manifest")
    for key, expected in (
        ("oracleManifest", "oracle_manifest.json"),
        ("staticOracleExamples", "oracle_static_examples.json"),
        ("elementaryOracle", "elementary_mpfr_oracle.json"),
        ("elementaryOracleIntervals", "mpfr-4.2.2-elementary-interval.txt"),
        ("vectorPlan", "vector_plan.json"),
    ):
        if manifest.get(key) != expected or not (FIXTURE_ROOT / expected).is_file():
            raise CorpusError(f"IEEE manifest is missing {key}")
    entries = manifest.get("fixtures")
    if not isinstance(entries, list) or len(entries) != 6:
        raise CorpusError("manifest must list six interchange fixtures")
    cases = operations = 0
    for entry in entries:
        checked_cases, checked_operations = check_fixture(FIXTURE_ROOT / entry["path"], entry)
        cases += checked_cases
        operations += checked_operations
    declets = check_declets(FIXTURE_ROOT / manifest["exhaustive"]["path"])
    bridge = check_encoding_bridge()
    elementary = check_elementary_oracle()
    total_order = check_total_order()
    return {
        "requiredOperations": required,
        "recommendedOperations": recommended,
        "oracleRoutes": oracle_routes,
        "staticExamples": static_examples,
        "vectorPlan": vector_plan,
        "cases": cases,
        "operations": operations,
        "declets": declets,
        "encodingBridge": bridge,
        "elementaryOracle": elementary,
        "totalOrderPairs": total_order,
    }


def check_corpus() -> tuple[int, int, int]:
    checks = collect_corpus_checks()
    return checks["cases"], checks["operations"], checks["declets"]


def _target_result(target: str, result: subprocess.CompletedProcess[str]) -> dict[str, Any]:
    """Count only executed tests and keep a process failure even without a test failure."""
    try:
        rows = summaries(f"{result.stdout}\n{result.stderr}")
    except ValueError as error:
        if result.returncode == 0:
            raise CorpusError(f"Invalid MoonBit test summary for target {target}: {error}") from error
        rows = []
    if result.returncode == 0:
        if not rows:
            raise CorpusError(f"MoonBit test output had no summary for target {target}")
        if any(row.executed == 0 for row in rows):
            raise CorpusError(f"MoonBit test summary had no executed tests for target {target}")
    passed = sum(row.passed for row in rows)
    failed = sum(row.failed for row in rows)
    if result.returncode != 0 and failed == 0:
        failed = 1
    return {
        "target": target,
        "totalCases": passed + failed,
        "passedCases": passed,
        "failedCases": failed,
        "exitCode": result.returncode,
    }


def selected_targets(targets: list[str]) -> list[str]:
    requested = targets or ["native"]
    invalid = set(requested) - set(SUPPORTED_TARGETS)
    if invalid:
        raise CorpusError(f"unsupported target(s): {sorted(invalid)}")
    if len(set(requested)) != len(requested):
        raise CorpusError("targets may only be specified once")
    return requested


GENERATED_FIXTURE_GLOB = "ieee_corpus_generated_*_wbtest.mbt"
# moonc 0.10.14 reports spurious labelled-argument syntax errors in a single
# ~25k-line test file; files of a few thousand lines compile normally. An
# elementary-oracle test holds the 24 rows of one MPFR interval, so a file
# takes far fewer tests than the single-row interchange tests need.
GENERATED_TESTS_PER_FILE = 25


def split_fixture_test(source: str, per_file: int = GENERATED_TESTS_PER_FILE) -> list[str]:
    prelude, *tests = source.split("\n\ntest ")
    tests = ["test " + test for test in tests]
    chunks = []
    for start in range(0, len(tests), per_file):
        body = "\n\n".join(tests[start : start + per_file])
        chunks.append((prelude + "\n\n" if start == 0 else "") + body.rstrip("\n") + "\n")
    return chunks or [prelude + "\n"]


def count_generated_tests(chunks: list[str]) -> int:
    """Number of `test` blocks in the generated chunks (what a target must run)."""
    return sum(len(re.findall(r"^test ", chunk, re.MULTILINE)) for chunk in chunks)


def check_executed_count(result: dict[str, Any], expected: int) -> dict[str, Any]:
    """Fail a target whose executed test count differs from the generated count.

    The gate runs only its own generated files, so a silent filter or a
    skipped file would otherwise shrink the evidence unnoticed.
    """
    if result["totalCases"] == expected:
        return result
    return {
        **result,
        "failedCases": max(result["failedCases"], 1),
        "exitCode": result["exitCode"] or 1,
        "countMismatch": {"expected": expected, "executed": result["totalCases"]},
    }


def remove_generated_files(directory: Path) -> list[Path]:
    """Delete the generated corpus files of `directory`; the pattern matches nothing else."""
    removed = sorted(directory.glob(GENERATED_FIXTURE_GLOB))
    for path in removed:
        path.unlink(missing_ok=True)
    return removed


def _test_package(workspace: Path, package: str, target: str) -> dict[str, Any]:
    # Keep each workspace's own build directory and locks. These direct
    # invocations need the same Wasm linker default as run_moon_clean_exec.sh.
    env = os.environ.copy()
    if target == "wasm" and not env.get("MOON_SEPARATE_COMPILATION"):
        env["MOON_SEPARATE_COMPILATION"] = "0"
    result = subprocess.run(
        ["moon", "test", package, "--target", target, "--no-parallelize"],
        cwd=workspace,
        env=env,
        check=False,
        capture_output=True,
        text=True,
    )
    if result.returncode:
        # Keep a linker error visible even if Moon produced no test counts.
        print(f"moon test {package} ({target}) exited with {result.returncode}", file=sys.stderr)
        for line in (result.stderr or result.stdout).splitlines()[:20]:
            print(line[:300], file=sys.stderr)
    return _target_result(target, result)


def run_targets(
    targets: list[str],
    fixture: str = "",
    generated_only: bool = False,
    root: Path = ROOT,
) -> list[dict[str, Any]]:
    """Run the generated corpus tests on each target.

    `generated_only` (the quick-gate smoke) runs just the generated tests, in a scratch workspace
    outside the repository's source trees (`run_scratch_smoke`): the ordinary `decimal` tests
    already run in the repository gate's native TEST stage. The full gate (`just gate decimal`)
    still runs the whole package on every target, so cross-target coverage of the ordinary tests
    is kept; its generated files live in `root/library/src/decimal` for the length of the run
    only, and a test must pass a temporary `root`: while the files exist, any `moon` command that
    scans the real tree plans them and then fails with "input ... missing" when they are deleted
    (#417). A SIGTERM (the gate stops its stages with one when another stage fails) is turned
    into an exit so that the `finally` below still removes the files; files left by a run that
    was killed harder are removed first, since the pattern is generated-only.
    """
    requested = selected_targets(targets)
    if generated_only:
        return run_scratch_smoke(requested, root)
    decimal_directory = root / "library/src/decimal"
    stale = remove_generated_files(decimal_directory)
    if stale:
        print(
            f"removed {len(stale)} generated IEEE fixture files left by an interrupted run",
            file=sys.stderr,
        )
    results: list[dict[str, Any]] = []
    generated_paths: list[Path] = []
    previous_handler = None
    try:
        try:
            previous_handler = signal_module.signal(
                signal_module.SIGTERM, lambda _signum, _frame: sys.exit(143)
            )
        except ValueError:  # not the main thread: the default handler stays
            previous_handler = None
        for index, chunk in enumerate(split_fixture_test(render_moon_fixture_test())):
            path = decimal_directory / f"ieee_corpus_generated_{index:02d}_wbtest.mbt"
            path.write_text(chunk, encoding="utf-8")
            generated_paths.append(path)
        for target in requested:
            results.append(_test_package(root, "library/src/decimal", target))
    finally:
        for path in generated_paths:
            path.unlink(missing_ok=True)
        if previous_handler is not None:
            signal_module.signal(signal_module.SIGTERM, previous_handler)
    return results


# The public types of `decimal` that the generated tests name; outside the package they are
# written `@decimal.<Name>`.
GENERATED_PUBLIC_TYPES = re.compile(
    r"\b(Decimal(?:Context|Flags|RoundingMode|InterchangeFormat|InterchangeEncoding)?)\b"
)
MOON_STRING_LITERAL = re.compile(r'"(?:\\.|[^"\\])*"')
SCRATCH_DIRECTORY = ".tmp/ieee-smoke"
SCRATCH_PACKAGE = "gen/src/ieee"


def qualify_public_names(source: str) -> str:
    """The generated test source with the `decimal` types written `@decimal.<Name>` (string
    literals are left alone), so that it compiles as a black-box test outside the package."""
    parts: list[str] = []
    position = 0
    for literal in MOON_STRING_LITERAL.finditer(source):
        parts.append(GENERATED_PUBLIC_TYPES.sub(r"@decimal.\1", source[position : literal.start()]))
        parts.append(literal.group(0))
        position = literal.end()
    parts.append(GENERATED_PUBLIC_TYPES.sub(r"@decimal.\1", source[position:]))
    return "".join(parts)


def write_scratch_workspace(root: Path, chunks: list[str]) -> Path:
    """Write the scratch workspace of the smoke below `root/.tmp/ieee-smoke` and return it: a
    `moon.work` with the repository's `library` module as a member next to a module `gen` whose one
    package holds the generated tests as black-box tests. Nothing is written into the sources of
    the repository, so no other `moon` command sees a generated file."""
    manifest = (root / "library/moon.mod").read_text(encoding="utf-8")
    version = re.search(r'^version\s*=\s*"([^"]+)"', manifest, re.MULTILINE)
    if version is None:
        raise CorpusError("library/moon.mod has no version line")
    scratch = root / SCRATCH_DIRECTORY
    package = scratch / SCRATCH_PACKAGE
    package.mkdir(parents=True, exist_ok=True)
    for old in package.glob("ieee_corpus_generated_*_test.mbt"):
        old.unlink()
    # A Windows separator in a quoted Moon string starts an escape sequence.
    library = json.dumps((root.resolve() / "library").as_posix(), ensure_ascii=False)
    (scratch / "moon.work").write_text(
        f'members = [\n  {library},\n  "./gen",\n]\n', encoding="utf-8"
    )
    (scratch / "gen/moon.mod").write_text(
        'name = "Luna-Flow/floating-ieee-smoke"\n\nversion = "0.0.0"\n\n'
        f'import {{\n  "Luna-Flow/floating@{version.group(1)}",\n}}\n\nsource = "src"\n',
        encoding="utf-8",
    )
    (package / "moon.pkg").write_text(
        'import {\n  "Luna-Flow/floating/decimal" @decimal,\n} for "test"\n', encoding="utf-8"
    )
    for index, chunk in enumerate(chunks):
        (package / f"ieee_corpus_generated_{index:02d}_test.mbt").write_text(chunk, encoding="utf-8")
    return scratch


def run_scratch_smoke(requested: list[str], root: Path) -> list[dict[str, Any]]:
    """Run the generated tests on each target from the scratch workspace and check that the
    number executed is the number generated. The workspace is kept between runs (its target
    directory holds the compiled library), only the generated files are rewritten."""
    chunks = split_fixture_test(qualify_public_names(render_moon_fixture_test()))
    expected = count_generated_tests(chunks)
    scratch = write_scratch_workspace(root, chunks)
    return [
        check_executed_count(_test_package(scratch, SCRATCH_PACKAGE, target), expected)
        for target in requested
    ]


def run_row_tables(targets: list[str]) -> list[dict[str, Any]]:
    """Run the elementary row tables on each target with the release-built CLI.

    The tables are data (`testdata/decimal/ieee/rows/*.txt`), read at run time by
    `floating-conformance --backend mpfr`, so a row change never recompiles the
    `decimal` test module.
    """
    import random_differential  # builds and launches `tooling/src/cli` per target

    results: list[dict[str, Any]] = []
    for target in selected_targets(targets):
        cli = random_differential.conformance_cli(target)
        for table in decimal_row_table.TABLES:
            path = decimal_row_table.table_path(table)
            expected = decimal_row_table.count_rows(path.read_text(encoding="utf-8"))
            process = subprocess.run(
                [*cli, "--backend", "mpfr", "--json", str(path)],
                cwd=ROOT,
                check=False,
                capture_output=True,
                text=True,
            )
            outcome = decimal_row_table.evaluate_run(
                table, expected, process.returncode, process.stdout, process.stderr
            )
            results.append({"target": target, **outcome})
    return results


def _plan(targets: list[str]) -> dict[str, Any]:
    manifest = load_json(MANIFEST_PATH)
    vector_plan = generate_ieee_decimal_vectors.load_plan()
    fixture_cases = 0
    fixture_operations = 0
    for entry in manifest.get("fixtures", []):
        fixture = load_json(FIXTURE_ROOT / entry["path"])
        fixture_cases += len(fixture.get("cases", []))
        fixture_operations += len(fixture.get("operations", []))
    excerpt = load_json(STANDARD_EXCERPT_PATH)
    return {
        "schemaVersion": 1,
        "runner": "ieee-decimal-oracles",
        "corpus": "checked-in",
        "targets": targets or ["native"],
        "checks": {
            "interchangeCases": fixture_cases,
            "authoritativeOperations": fixture_operations,
            "decTestExcerptRows": len(excerpt.get("cases", [])),
            "dpdDeclets": 1024,
            "staticOracleExamples": len(load_json(decimal_oracles.STATIC_EXAMPLES).get("examples", [])),
            "certifiedElementaryOracle": len(load_json(ELEMENTARY_ORACLE_PATH).get("rows", [])),
        },
        "vectorPlan": {
            "families": len(vector_plan["families"]),
            "targetCasesPerFamily": vector_plan["targetCasesPerFamily"],
        },
        "availableOracles": [
            name for name, details in decimal_oracles.probe().items() if details.get("available")
        ],
    }


def _report(
    checks: dict[str, Any],
    excerpt_cases: int,
    targets: list[dict[str, Any]],
    capabilities: dict[str, dict[str, Any]],
    elapsed: float,
    tables: list[dict[str, Any]] | None = None,
) -> dict[str, Any]:
    rows = [
        {"name": "interchange cases", "passedCases": checks["cases"], "totalCases": checks["cases"], "failedCases": 0},
        {"name": "authoritative operations", "passedCases": checks["operations"], "totalCases": checks["operations"], "failedCases": 0},
        {"name": "decTest excerpt", "passedCases": excerpt_cases, "totalCases": excerpt_cases, "failedCases": 0},
        {"name": "DPD declets", "passedCases": checks["declets"], "totalCases": checks["declets"], "failedCases": 0},
        {"name": "DPD/BID bridge", "passedCases": checks["encodingBridge"], "totalCases": checks["encodingBridge"], "failedCases": 0},
        {"name": "static Oracle examples", "passedCases": checks["staticExamples"], "totalCases": checks["staticExamples"], "failedCases": 0},
        {"name": "certified elementary Oracle", "passedCases": checks["elementaryOracle"], "totalCases": checks["elementaryOracle"], "failedCases": 0},
        {"name": "§5.10 totalOrder model", "passedCases": checks["totalOrderPairs"], "totalCases": checks["totalOrderPairs"], "failedCases": 0},
    ]
    rows.extend(
        {
            "name": f"public API: {target['target']}",
            "passedCases": target["passedCases"],
            "totalCases": target["totalCases"],
            "failedCases": target["failedCases"],
        }
        for target in targets
    )
    tables = tables or []
    rows.extend(
        {
            "name": f"elementary rows: {item['table']} on {item['target']}",
            "passedCases": item["passedCases"],
            "totalCases": item["totalCases"],
            "failedCases": item["failedCases"],
        }
        for item in tables
    )
    summary = {
        "totalCases": sum(row["totalCases"] for row in rows),
        "passedCases": sum(row["passedCases"] for row in rows),
        "failedCases": sum(row["failedCases"] for row in rows),
        "failedIds": [target["target"] for target in targets if target["failedCases"]]
        + [f"{item['table']}@{item['target']}" for item in tables if item["failedCases"]],
        "elapsedSeconds": round(elapsed, 3),
    }
    return {
        "schemaVersion": 1,
        "runner": "ieee-decimal-oracles",
        "standard": "IEEE 754-2019",
        "checks": checks,
        "excerptCases": excerpt_cases,
        "targets": targets,
        "rowTables": tables,
        "oracles": capabilities,
        "summary": summary,
    }


def _print_report(report: dict[str, Any]) -> None:
    rows = [
        SummaryRow(
            row["name"],
            row["passedCases"],
            row["totalCases"],
            row["failedCases"],
        )
        for row in [
            {
                "name": "interchange cases",
                "passedCases": report["checks"]["cases"],
                "totalCases": report["checks"]["cases"],
                "failedCases": 0,
            },
            {
                "name": "authoritative operations",
                "passedCases": report["checks"]["operations"],
                "totalCases": report["checks"]["operations"],
                "failedCases": 0,
            },
            {
                "name": "decTest excerpt",
                "passedCases": report["excerptCases"],
                "totalCases": report["excerptCases"],
                "failedCases": 0,
            },
            {
                "name": "DPD declets",
                "passedCases": report["checks"]["declets"],
                "totalCases": report["checks"]["declets"],
                "failedCases": 0,
            },
            {
                "name": "DPD/BID bridge",
                "passedCases": report["checks"]["encodingBridge"],
                "totalCases": report["checks"]["encodingBridge"],
                "failedCases": 0,
            },
            {
                "name": "static Oracle examples",
                "passedCases": report["checks"]["staticExamples"],
                "totalCases": report["checks"]["staticExamples"],
                "failedCases": 0,
            },
            {
                "name": "certified elementary Oracle",
                "passedCases": report["checks"]["elementaryOracle"],
                "totalCases": report["checks"]["elementaryOracle"],
                "failedCases": 0,
            },
            {
                "name": "§5.10 totalOrder model",
                "passedCases": report["checks"]["totalOrderPairs"],
                "totalCases": report["checks"]["totalOrderPairs"],
                "failedCases": 0,
            },
        ]
        + [
            {
                "name": f"public API: {target['target']}",
                "passedCases": target["passedCases"],
                "totalCases": target["totalCases"],
                "failedCases": target["failedCases"],
            }
            for target in report["targets"]
        ]
        + [
            {
                "name": f"elementary rows: {item['table']} on {item['target']}",
                "passedCases": item["passedCases"],
                "totalCases": item["totalCases"],
                "failedCases": item["failedCases"],
            }
            for item in report.get("rowTables", [])
        ]
    ]
    summary = report["summary"]
    print_summary(
        "DECIMAL: IEEE 754",
        "checked-in interchange corpus, independent Oracle routes",
        rows,
        summary["passedCases"],
        summary["totalCases"],
        summary["failedCases"],
        summary["elapsedSeconds"],
        summary["failedIds"],
    )


def fetch_main(argv: list[str] | None = None) -> int:
    if argv:
        print("IEEE Decimal uses checked-in fixtures; fetch accepts no arguments", flush=True)
        return 2
    print("IEEE Decimal fixtures are checked in; nothing to fetch")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Run IEEE decimal Oracle conformance")
    parser.add_argument("--run-target", "--target", dest="targets", action="append", default=[])
    parser.add_argument("--jobs", type=int, default=1)
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT)
    parser.add_argument("--smoke", action="store_true")
    parser.add_argument("--plan", action="store_true")
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args(argv)
    try:
        if args.jobs <= 0:
            raise ValueError("--jobs must be positive")
        targets = selected_targets(args.targets)
        if args.plan:
            plan = _plan(targets)
            print(json.dumps(plan, indent=2))
            return 0
        started = time.monotonic()
        checks = collect_corpus_checks()
        excerpt_cases = check_standard_excerpt()
        capabilities = decimal_oracles.probe()
        target_results = run_targets(targets, generated_only=args.smoke)
        # The full pi-inverse table is data run by the release CLI; the quick
        # gate (`--smoke`) runs only the sample compiled into the test module.
        table_results = [] if args.smoke else run_row_tables(targets)
        report = _report(
            checks, excerpt_cases, target_results, capabilities, time.monotonic() - started, table_results
        )
        args.output.resolve().mkdir(parents=True, exist_ok=True)
        report_path = args.output.resolve() / "summary.json"
        report_path.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
        if args.json:
            print(json.dumps(report, indent=2))
        else:
            _print_report(report)
            print(f"summary: {report_path.relative_to(ROOT)}")
        return 0 if report["summary"]["failedCases"] == 0 else 1
    except (CorpusError, OSError, ValueError, decimal.DecimalException) as error:
        print(f"error: {error}")
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
