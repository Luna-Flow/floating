from __future__ import annotations

import json
import tempfile
import unittest
from pathlib import Path

import benchmark_compare


def observation(case: str, scale: str, micros: float, phase: str = "confirmatory") -> dict[str, object]:
    return {
        "type": "observation",
        "case": case,
        "scale": scale,
        "elapsed_us": micros,
        "phase": phase,
        "valid": True,
    }


def write(directory: Path, name: str, events: list[dict[str, object]]) -> Path:
    path = directory / name
    path.write_text("".join(json.dumps(event) + "\n" for event in events), encoding="utf-8")
    return path


class BenchmarkCompareTests(unittest.TestCase):
    def test_minimum_over_files_and_ratio(self) -> None:
        with tempfile.TemporaryDirectory() as raw:
            directory = Path(raw)
            base = [
                write(directory, "b1", [observation("c", "n3", 0.2), observation("c", "n3", 0.3)]),
                write(directory, "b2", [observation("c", "n3", 0.1)]),
            ]
            head = [write(directory, "h1", [observation("c", "n3", 0.15), observation("c", "n3", 0.01, "exploratory")])]
            rows = benchmark_compare.compare(benchmark_compare.minima(base), benchmark_compare.minima(head))
        self.assertEqual(len(rows), 1)
        case, scale, base_ns, head_ns, ratio = rows[0]
        self.assertEqual((case, scale), ("c", "n3"))
        self.assertAlmostEqual(base_ns, 100.0)
        self.assertAlmostEqual(head_ns, 150.0)
        self.assertAlmostEqual(ratio, 1.5)

    def test_render_summary_line(self) -> None:
        text = benchmark_compare.render([("c", "n1", 10.0, 10.0, 1.0), ("c", "n2", 10.0, 12.0, 1.2)])
        self.assertIn("2 cells: median 1.100, minimum 1.000, maximum 1.200", text)


if __name__ == "__main__":
    unittest.main()
