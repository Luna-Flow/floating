#!/usr/bin/env python3
"""Compare two sets of Maremark JSONL artifacts (base and head) as a ratio table.

For every (case, scale) the value is the minimum `elapsed_us` of the confirmatory
observations over all files of one side (the minimum of the run minima), in
nanoseconds per call. The table prints base / head per case and the ratio
head/base; the summary line gives the median, minimum and maximum ratio.

    benchmark_compare.py --base base1.jsonl base2.jsonl --head head1.jsonl head2.jsonl

`tools/benchmark_ab.sh` produces the files with alternating runs.
"""

from __future__ import annotations

import argparse
import json
import statistics
import sys
from pathlib import Path


def minima(paths: list[Path]) -> dict[tuple[str, str], float]:
    best: dict[tuple[str, str], float] = {}
    for path in paths:
        for line in path.read_text(encoding="utf-8").splitlines():
            if not line.strip():
                continue
            event = json.loads(line)
            if event.get("type") != "observation" or event.get("phase") != "confirmatory":
                continue
            if not event.get("valid", False):
                continue
            key = (str(event["case"]), str(event["scale"]))
            value = float(event["elapsed_us"]) * 1000.0
            if key not in best or value < best[key]:
                best[key] = value
    return best


def compare(
    base: dict[tuple[str, str], float], head: dict[tuple[str, str], float]
) -> list[tuple[str, str, float, float, float]]:
    rows = []
    for key in sorted(base.keys() & head.keys()):
        rows.append((key[0], key[1], base[key], head[key], head[key] / base[key]))
    return rows


def render(rows: list[tuple[str, str, float, float, float]]) -> str:
    lines = ["| case | scale | base ns | head ns | head/base |", "|---|---|---|---|---|"]
    for case, scale, base, head, ratio in rows:
        lines.append(f"| {case} | {scale} | {base:.1f} | {head:.1f} | {ratio:.3f} |")
    if rows:
        ratios = [row[4] for row in rows]
        lines.append("")
        lines.append(
            f"{len(rows)} cells: median {statistics.median(ratios):.3f}, "
            f"minimum {min(ratios):.3f}, maximum {max(ratios):.3f}"
        )
    return "\n".join(lines) + "\n"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", nargs="+", type=Path, required=True)
    parser.add_argument("--head", nargs="+", type=Path, required=True)
    args = parser.parse_args(argv)
    rows = compare(minima(args.base), minima(args.head))
    if not rows:
        print("no common (case, scale) cells", file=sys.stderr)
        return 1
    print(render(rows), end="")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
