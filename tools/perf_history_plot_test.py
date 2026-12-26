from __future__ import annotations

import tempfile
import unittest
from pathlib import Path

import perf_history_model as m
import perf_history_plot as p
from perf_history_model_test import case, run


def ref_set(mark: bool) -> p.ReferenceSet:
    return p.reference_set_from_json({"sets": {"s": {"mark_target": mark, "title": "t", "packages": {
        "binary": {"library": "mpfr", "label": "MPFR {mpfr}"}, "interval": {"library": "mpfi", "label": "MPFI {mpfi}"}}}}}, "s")


class LayoutTest(unittest.TestCase):
    # oracle: A
    # source: the scale is symmetric on the log axis by definition: ratio 1 is the middle, 1/span and span the ends
    # shares: colour_position (the code under test)
    def test_colour_position(self) -> None:
        self.assertEqual(p.colour_position(1.0, 3.0), 0.5)
        self.assertAlmostEqual(p.colour_position(3.0, 3.0), 1.0)
        self.assertAlmostEqual(p.colour_position(1 / 3, 3.0), 0.0)
        self.assertEqual(p.colour_position(100.0, 3.0), 1.0)

    # oracle: A
    # source: hand-built comparison and cases; the expected cells follow from the rules stated in the docstrings
    # shares: past_panels, reference_panels, csv_rows (the code under test)
    def test_past_panels_hatch_one_sided_cells(self) -> None:
        c = m.compare_cases([case("add"), case("mul")], [case("add", median=200.0), case("div")])
        panel = next(x for x in p.past_panels(c, "B", "H") if x.package == "binary")
        self.assertEqual(panel.cells[("add", 53)].text, "2.00")
        self.assertIsNone(panel.cells[("mul", 53)].value)
        self.assertEqual(panel.cells[("mul", 53)].text, "B only")
        self.assertEqual(panel.cells[("div", 53)].text, "H only")
        self.assertEqual(panel.ops, ("add", "mul", "div"))

    def test_reference_panels_outline_and_missing(self) -> None:
        refs = (m.Ref("mpfr", 4.0, 3.5, 4.5),)
        cases = (case("add", 53, refs=refs), case("mul", 53, refs=(m.Ref("mpfr", 1.5, 1.4, 1.6),)))
        for mark in (True, False):
            panels = {x.package: x for x in p.reference_panels(cases, ref_set(mark), run(), "")}
            self.assertEqual(panels["binary"].cells[("add", 53)].outline, mark)
            self.assertFalse(panels["binary"].cells[("mul", 53)].outline)
            self.assertEqual(panels["binary"].cells[("ln", 53)].text, "no counterpart")
            self.assertIn("MPFR", panels["binary"].title)
            self.assertIn("(version not recorded)", panels["interval"].title)
            self.assertEqual(panels["decimal"].title, "decimal: no reference in this set")

    # oracle: A
    # source: hand-built cases with two reference results each (libmpdec 2.0 and decnumber 5.0); the set decides which one
    #   a panel shows; the target outline follows the upper end of the interval (2.9 with high 3.1 is outlined, 3.2 with
    #   high 3.0 is impossible, so 2.0 with high 3.0 is not)
    # shares: reference_panels (the code under test)
    def test_the_set_chooses_the_reference_library(self) -> None:
        refs = (m.Ref("libmpdec", 2.0, 1.9, 2.1), m.Ref("decnumber", 5.0, 4.9, 5.1))
        cases = (case("add", 16, package="decimal_gda", refs=refs),)
        def panel(library: str) -> p.Panel:
            spec = p.reference_set_from_json({"sets": {"s": {"mark_target": True, "packages": {
                "decimal_gda": {"library": library, "label": library + " {libmpdec}"}}}}}, "s")
            return next(x for x in p.reference_panels(cases, spec, run(), "") if x.package == "decimal_gda")
        self.assertEqual(panel("libmpdec").cells[("add", 16)].text, "2.00")
        self.assertEqual(panel("decnumber").cells[("add", 16)].text, "5.00")
        self.assertIn("decnumber", panel("decnumber").title)
        self.assertFalse(panel("libmpdec").cells[("add", 16)].outline)
        self.assertTrue(panel("decnumber").cells[("add", 16)].outline)

    def test_target_outline_follows_the_upper_end(self) -> None:
        spec = ref_set(True)
        edge = (case("add", 53, refs=(m.Ref("mpfr", 2.9, 2.5, 3.1),)), case("mul", 53, refs=(m.Ref("mpfr", 2.0, 1.9, 3.0),)))
        cells = next(x for x in p.reference_panels(edge, spec, run(), "") if x.package == "binary").cells
        self.assertTrue(cells[("add", 53)].outline)
        self.assertFalse(cells[("mul", 53)].outline)  # the upper end at the target is met

    # oracle: A
    # source: 2.8/1.6 exceeds the width limit 1.25 despite an upper end below 3.
    #   The second interval crosses 3 but passes the width check, so it misses the native target.
    # shares: reference_panels and csv_rows (the code under test)
    def test_recorded_verdict_survives_plot_and_csv(self) -> None:
        cases = (
            case("add", refs=(m.Ref("mpfr", 2.1, 1.6, 2.8, None, "unresolved"),)),
            case("mul", refs=(m.Ref("mpfr", 2.9, 2.8, 3.1, None, "not_met"),)),
            case("div", refs=(m.Ref("mpfr", 2.0, 1.9, 2.1),)),
        )
        for mark in (False, True):
            panels = p.reference_panels(cases, ref_set(mark), run())
            cells = panels[0].cells
            self.assertEqual(cells[("add", 53)].text, "2.10 ?")
            self.assertFalse(cells[("add", 53)].outline)
            self.assertEqual(cells[("mul", 53)].outline, mark)
            statuses = {row[1]: row[6] for row in p.csv_rows(panels) if row[0] == "binary" and row[2] == "53"}
            self.assertEqual([statuses[k] for k in ("add", "mul", "div")], ["unresolved", "not_met", "met"])

    def test_unknown_reference_set(self) -> None:
        with self.assertRaises(ValueError):
            p.reference_set_from_json({"sets": {}}, "external")

    def test_csv_rows(self) -> None:
        refs = (m.Ref("mpfr", 2.0, 1.9, 2.1, None, "met"),)
        rows = p.csv_rows(p.reference_panels((case("add", 53, refs=refs),), ref_set(False), run(), ""))
        self.assertEqual(rows[0], ["package", "op", "precision", "value", "low", "high", "status", "note"])
        self.assertEqual(rows[1], ["binary", "add", "53", "2.0000", "1.9000", "2.1000", "met", ""])
        self.assertEqual(sum(1 for r in rows if r[7] == "no counterpart"), len(rows) - 2)


class RenderTest(unittest.TestCase):
    # oracle: S, the file is written and non-empty
    # source: no expected image; the layout is tested above, this only runs the drawing code
    # shares: render (the code under test)
    def test_render_writes_a_png(self) -> None:
        try:
            import matplotlib  # noqa: F401
        except ImportError:
            self.skipTest("matplotlib is not installed (needed by heatmap only)")
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "a.png"
            panels = p.reference_panels((case("add", 53, refs=(m.Ref("mpfr", 4.0, 3.5, 4.5),)),), ref_set(True), run(), "")
            p.render(panels, out, "title", "reference", 9.0, ("note",))
            self.assertGreater(out.stat().st_size, 1000)


if __name__ == "__main__":
    unittest.main()
