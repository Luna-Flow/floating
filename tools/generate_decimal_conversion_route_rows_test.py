"""Tests of tools/generate_decimal_conversion_route_rows.py. Expected values are worked out by hand
(binary and decimal expansions, IEEE 754-2019 5.4.2 preferred exponent, directed roundings), not
computed by the generator."""

from __future__ import annotations

import contextlib
import io
import tempfile
import unittest
import unittest.mock
from pathlib import Path

import generate_decimal_conversion_route_rows as gen

SMALL_TEXT = '///|\nfn f() -> Array[(String, Int32)] {\n  [\n    ("PA", "3E0", 2, "3", 0),\n  ]\n}\n'


class RoundBinaryTest(unittest.TestCase):
    def test_exact_values(self) -> None:
        self.assertEqual(gen.round_binary(1, 2, 11, False, "floor"), (1, -1))  # 0.5
        self.assertEqual(gen.round_binary(3, 1, 2, False, "ceiling"), (3, 0))  # 11b fits in 2 bits
        self.assertEqual(gen.round_binary(12, 1, 2, False, "floor"), (3, 2))  # 12 = 3 * 2^2

    def test_five_in_two_bits(self) -> None:
        # 5 = 101b needs 3 bits: below is 4 = 1 * 2^2, above is 6 = 3 * 2^1
        self.assertEqual(gen.round_binary(5, 1, 2, False, "floor"), (1, 2))
        self.assertEqual(gen.round_binary(5, 1, 2, False, "ceiling"), (3, 1))

    def test_negative_value_swaps_the_magnitude_direction(self) -> None:
        # -5: toward negative is -6, toward positive is -4; magnitudes 6 = 3*2^1 and 4 = 1*2^2
        self.assertEqual(gen.round_binary(5, 1, 2, True, "floor"), (3, 1))
        self.assertEqual(gen.round_binary(5, 1, 2, True, "ceiling"), (1, 2))

    def test_carry_into_the_next_power_of_two(self) -> None:
        # 7 in two bits: below 6 = 3 * 2^1, above 8 = 1 * 2^3
        self.assertEqual(gen.round_binary(7, 1, 2, False, "floor"), (3, 1))
        self.assertEqual(gen.round_binary(7, 1, 2, False, "ceiling"), (1, 3))

    def test_fractions(self) -> None:
        # 1/3 = 0.0101..b: three bits 101b * 2^-4 = 5/16 below, 110b * 2^-4 = 3 * 2^-3 above
        self.assertEqual(gen.round_binary(1, 3, 3, False, "floor"), (5, -4))
        self.assertEqual(gen.round_binary(1, 3, 3, False, "ceiling"), (3, -3))
        # 1/10 = 6.4 / 64: below 6/64 = 3 * 2^-5, above 7/64
        self.assertEqual(gen.round_binary(1, 10, 3, False, "floor"), (3, -5))
        self.assertEqual(gen.round_binary(1, 10, 3, False, "ceiling"), (7, -6))


class BoundsRowTest(unittest.TestCase):
    def test_exact_positive_and_negative(self) -> None:
        self.assertEqual(gen.bounds_row("PA", "3E0", 2), '    ("PA", "3E0", 2, "3", 0, "3", 0),')
        self.assertEqual(gen.bounds_row("PA", "-1E0", 2), '    ("PA", "-1E0", 2, "-1", 0, "-1", 0),')

    def test_inexact_signs(self) -> None:
        self.assertEqual(gen.bounds_row("DR", "5E0", 2), '    ("DR", "5E0", 2, "1", 2, "3", 1),')
        # toward negative is -6 = -3 * 2^1, toward positive is -4 = -1 * 2^2
        self.assertEqual(gen.bounds_row("DR", "-5E0", 2), '    ("DR", "-5E0", 2, "-3", 1, "-1", 2),')

    def test_decimal_exponents(self) -> None:
        # 1E1 = 1010b: below 8 = 1 * 2^3, above 12 = 3 * 2^2
        self.assertEqual(gen.bounds_row("PA", "1E1", 2), '    ("PA", "1E1", 2, "1", 3, "3", 2),')
        # 1E-1 = 0.1 in three bits
        self.assertEqual(gen.bounds_row("PA", "1E-1", 3), '    ("PA", "1E-1", 3, "3", -5, "7", -6),')
        self.assertEqual(gen.bounds_row("EX", "5E-1", 11), '    ("EX", "5E-1", 11, "1", -1, "1", -1),')


class DigitsTest(unittest.TestCase):
    def test_digits(self) -> None:
        self.assertEqual([gen.digits(n) for n in (0, 9, 10, 999, 10**5)], [1, 1, 2, 3, 6])


class FromRefTest(unittest.TestCase):
    def ref(self, c, e2, p, mode="half_even", negative=False):
        return gen.from_ref(negative, c, e2, p, mode)

    def test_exact_with_preferred_exponent_zero(self) -> None:
        self.assertEqual(self.ref(3, 0, 7), (3, 0))
        self.assertEqual(self.ref(1, 5, 7), (32, 0))  # 2^5
        self.assertEqual(self.ref(1, 64, 34), (18446744073709551616, 0))  # 2^64, 20 digits

    def test_exact_negative_binary_exponent_keeps_its_fraction_digits(self) -> None:
        self.assertEqual(self.ref(1, -1, 7), (5, -1))  # 0.5
        self.assertEqual(self.ref(1, -3, 7), (125, -3))  # 0.125

    def test_exact_value_with_trailing_zeros(self) -> None:
        # 5 * 2 = 10: coefficient 10 at exponent 0 when two digits fit; one digit forces 1E+1
        self.assertEqual(self.ref(5, 1, 2), (10, 0))
        self.assertEqual(self.ref(5, 1, 1), (1, 1))

    def test_tie_directions(self) -> None:
        # 25 to one digit is a tie between 2E+1 and 3E+1
        self.assertEqual(self.ref(25, 0, 1, "half_even"), (2, 1))
        self.assertEqual(self.ref(35, 0, 1, "half_even"), (4, 1))
        self.assertEqual(self.ref(25, 0, 1, "half_up"), (3, 1))
        self.assertEqual(self.ref(25, 0, 1, "down"), (2, 1))

    def test_directed_modes_and_sign(self) -> None:
        self.assertEqual(self.ref(21, 0, 1, "ceiling"), (3, 1))
        self.assertEqual(self.ref(21, 0, 1, "floor"), (2, 1))
        # the sign is applied by the caller: the magnitude rounds up for floor when negative
        self.assertEqual(self.ref(21, 0, 1, "ceiling", negative=True), (2, 1))
        self.assertEqual(self.ref(21, 0, 1, "floor", negative=True), (3, 1))

    def test_two_to_the_64_rounded_to_17_digits(self) -> None:
        # 18446744073709551|616: the dropped 616 is above half
        self.assertEqual(self.ref(1, 64, 17, "half_even"), (18446744073709552, 3))
        self.assertEqual(self.ref(1, 64, 17, "down"), (18446744073709551, 3))
        self.assertEqual(self.ref(1, 64, 17, "floor"), (18446744073709551, 3))
        self.assertEqual(self.ref(1, 64, 17, "ceiling"), (18446744073709552, 3))

    def test_carry_to_a_power_of_ten(self) -> None:
        # 999 to two digits rounds up to 100 * 10 = 1000, kept as 10 digits-wide coefficient 10 at 10^2
        self.assertEqual(self.ref(999, 0, 2, "half_up"), (10, 2))


class RenderTest(unittest.TestCase):
    def test_header_and_tiny_tables(self) -> None:
        patches = {
            "BIN_COEFFS": [3], "PA_EXPONENTS": [0], "DR_EXPONENTS": [], "BIN_PRECISIONS": [2],
            "EXACT_ROWS": [("EX", "5E-1", 2)], "FROM_MANTISSAS": [3], "FROM_EXPONENTS": [0],
            "BOUNDED_EXPONENTS": [], "FROM_PRECISIONS": [1], "MODES": ["half_even"],
        }
        with contextlib.ExitStack() as stack:
            for name, value in patches.items():
                stack.enter_context(unittest.mock.patch.object(gen, name, value))
            lines = gen.render().split("\n")
        self.assertEqual(lines[0], "///|")
        self.assertEqual(lines[2], "// producer: tools/generate_decimal_conversion_route_rows.py (Python integer arithmetic)")
        self.assertEqual(lines[6], "// check: python3 tools/generate_decimal_conversion_route_rows.py --check")
        self.assertEqual(lines[7:], [
            "",
            "///|",
            "fn to_binary_bounds_route_rows() -> Array[(String, String, Int32, String, Int32, String, Int32)] {",
            "  [",
            '    ("PA", "3E0", 2, "3", 0, "3", 0),',
            '    ("PA", "-3E0", 2, "-3", 0, "-3", 0),',
            '    ("EX", "5E-1", 2, "1", -1, "1", -1),',
            "  ]",
            "}",
            "",
            "///|",
            "fn from_binary_route_rows() -> Array[(String, String, Int32, Bool, Int32, String, String, Int32)] {",
            "  [",
            '    ("E+", "3", 0, false, 1, "half_even", "3", 0),',
            '    ("E+", "3", 0, true, 1, "half_even", "-3", 0),',
            "  ]",
            "}",
            "",
        ])

    def test_class_tags_of_the_from_binary_table(self) -> None:
        patches = {
            "BIN_COEFFS": [], "EXACT_ROWS": [], "FROM_MANTISSAS": [1], "FROM_EXPONENTS": [-1],
            "BOUNDED_EXPONENTS": [1100], "FROM_PRECISIONS": [2], "MODES": ["down"],
        }
        with contextlib.ExitStack() as stack:
            for name, value in patches.items():
                stack.enter_context(unittest.mock.patch.object(gen, name, value))
            lines = gen.render().split("\n")
        # 0.5 is (5, -1); 2^1100 is exact in the bounded arm only if it fits, so check the tag only
        self.assertIn('    ("E-", "1", -1, false, 2, "down", "5", -1),', lines)
        self.assertEqual(sum(1 for line in lines if line.startswith('    ("BO", "1", 1100,')), 2)


class TableSizeTest(unittest.TestCase):
    def test_constants_give_the_documented_row_counts(self) -> None:
        # to_binary_bounds: 3 precisions * (8 + 8 exponents) * 5 coefficients * 2 signs + 7 exact rows
        bounds = len(gen.BIN_PRECISIONS) * (len(gen.PA_EXPONENTS) + len(gen.DR_EXPONENTS)) * len(gen.BIN_COEFFS) * 2
        self.assertEqual(bounds + len(gen.EXACT_ROWS), 3 * 16 * 5 * 2 + 7)
        # from_binary: 5 precisions * (11 + 4 exponents) * 3 mantissas * 2 signs * 5 modes
        frm = len(gen.FROM_PRECISIONS) * (len(gen.FROM_EXPONENTS) + len(gen.BOUNDED_EXPONENTS)) * len(gen.FROM_MANTISSAS) * 2 * len(gen.MODES)
        self.assertEqual(frm, 5 * 15 * 3 * 2 * 5)


class CheckPathTest(unittest.TestCase):
    """The unified `--check` and write paths, in process, on a temporary file."""

    def setUp(self) -> None:
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.target = Path(directory.name) / "decimal_conversion_route_rows_wbtest.mbt"
        for patch in (
            unittest.mock.patch.object(gen, "OUTPUT", self.target),
            unittest.mock.patch.object(gen, "render", lambda: SMALL_TEXT),
        ):
            patch.start()
            self.addCleanup(patch.stop)

    def run_main(self, *argv: str) -> tuple[int, str, str]:
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = gen.main(list(argv))
        return code, out.getvalue(), err.getvalue()

    def test_write_then_check(self) -> None:
        code, out, _ = self.run_main()
        self.assertEqual(code, 0)
        self.assertEqual(self.target.read_text(encoding="utf-8"), SMALL_TEXT)
        self.assertEqual(out, f"generate_decimal_conversion_route_rows.py: wrote 1 file, {self.target.stat().st_size} bytes\n")
        self.assertEqual(self.run_main("--check"), (0, "generate_decimal_conversion_route_rows.py: 1 file matches\n", ""))

    def test_a_rewrapped_file_passes_and_a_changed_digit_fails(self) -> None:
        self.run_main()
        line = '    ("PA", "3E0", 2, "3", 0),'
        self.target.write_text(SMALL_TEXT.replace(line, line.replace(", ", ",\n      ")), encoding="utf-8")
        self.assertEqual(self.run_main("--check")[0], 0)
        self.target.write_text(SMALL_TEXT.replace('"3", 0)', '"4", 0)'), encoding="utf-8")
        code, out, err = self.run_main("--check")
        self.assertEqual((code, out), (1, ""))
        self.assertEqual(
            err,
            f"generate_decimal_conversion_route_rows.py: stale: {self.target}; run python3 tools/generate_decimal_conversion_route_rows.py\n",
        )


if __name__ == "__main__":
    unittest.main()
