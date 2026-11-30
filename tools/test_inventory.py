#!/usr/bin/env python3
"""A reproducible inventory of the MoonBit test blocks (Phase 0 of the test normalization audit).

One record per `test` block of `library/src` and `tooling/src` (`*_test.mbt`, `*_wbtest.mbt`):
package, file, block name, line, the oracle level and the header lines `source`, `shares`,
`primitives`, `producer`, `underneath` and `obligation` when present, membership of a
generated-table file (by file name), the run time of the file when a timing file is given, and a
few cheap static signals. The oracle headers are read with `tools/check_test_oracles.py`
(imported, not copied), so the inventory and the checker cannot read a header two ways.

Honesty rules: a field that is not in the source is `null` (a header line that is absent) or the
string `"unknown"` (a fact that this tool cannot establish: the obligation kind, the covered
semantic class, the cost of one block, the run time when there is no timing file, the end line of
a block whose end it cannot find reliably). Nothing is guessed. The `signals` are candidates for a
reviewer, never findings.

    test_inventory.py [--root DIR] [--timing FILE] [--out FILE]      JSON to stdout or FILE
    test_inventory.py --summary [--timing FILE]                      counts by package and level
    test_inventory.py --candidates                                   D3 and D4 candidates, static signals
    test_inventory.py --check-counts                                 compare with check_test_oracles.py

`--timing` is the `--json` output of `tools/native_test_timing.py` (a heavy job, run in a heavy
slot). The inventory itself is not committed: write it outside the repository or under `.tmp/`.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
from collections import Counter
from pathlib import Path
from typing import Any

sys.path.insert(0, str(Path(__file__).resolve().parent))
import check_test_oracles as oracles  # noqa: E402

REPO = oracles.REPO
UNKNOWN = "unknown"
LEVELS = oracles.LEVELS
GENERATED_NAME_RE = re.compile(r"(?:^|_)(?:rows|table)(?:_|\.)")
OBLIGATION_RE = re.compile(r"^//+\s*obligation\s*:\s*(.*)$")
MIN_DUPLICATE_BODY_LINES = 4

SOURCE_ADMITS_LIBRARY_RE = re.compile(
    r"library output|ran the library|running the library|our implementation"
    r"|current implementation|the implementation under test|snapshot|as produced by (?:the )?code",
    re.IGNORECASE,
)
SAME_ARGUMENTS_RE = re.compile(r"\bassert_eq\(\s*([^,()]+?)\s*,\s*\1\s*[,)]")
PARSE_NAME = r"(?:from_string|of_string|parse)\w*"
FORMAT_NAME = r"(?:to_string|show|format\w*)"
# a parse call whose argument line contains a format call, or the reverse: one line, both directions
ROUNDTRIP_RE = re.compile(rf"\b{PARSE_NAME}\([^\n]*\b{FORMAT_NAME}\b|\b{FORMAT_NAME}\b[^\n]*\b{PARSE_NAME}\(")


# ---------------------------------------------------------------------------
# Pure core: no file access below this line until "I/O".
# ---------------------------------------------------------------------------


def package_of(relative: str) -> str:
    return relative.rsplit("/", 1)[0] if "/" in relative else ""


def is_generated_name(relative: str) -> bool:
    """A file whose name has the word `rows` or `table` (`..._rows_wbtest.mbt`, `..._table_wbtest.mbt`).
    By name only: the oracle-file header is recorded separately and the two are compared in the report."""
    return GENERATED_NAME_RE.search(relative.rsplit("/", 1)[-1]) is not None


def block_end(lines: list[str], start: int, next_start: int | None) -> int | None:
    """The 1-based line of the closing `}` at column 0 of the block that starts at 1-based `start`.

    Only a `}` found before the next block starts counts. A block that is closed on its own line
    or whose end is not at column 0 gives None (unknown), never a guess. A block whose own closing brace
    is indented (never after `moon fmt`) could be ended too late, at a later `}` before the next block."""
    if lines[start - 1].rstrip().endswith("}"):
        return start
    limit = len(lines) if next_start is None else next_start - 1
    for number in range(start + 1, limit + 1):
        if lines[number - 1].rstrip() == "}":
            return number
    return None


def body_lines(lines: list[str], start: int, end: int) -> list[str]:
    return lines[start : end - 1]


def normalised_body(body: list[str]) -> str:
    return "\n".join(" ".join(line.split()) for line in body if line.strip() and not line.strip().startswith("//"))


def declaration_of(
    block: oracles.Block,
    values: dict[str, str],
    file_values: dict[str, str] | None,
    in_debt: bool,
) -> tuple[str, list[str]]:
    """How the checker counts this block: (kind, levels it counts under).

    kind is `key`, `as_the_file`, `prose`, `none`, `invalid` or `debt`. `levels` is what
    `check_test_oracles.check` adds to its `declared` counter for the block: one entry (the first level)
    for `key`, one entry per level of the file declaration for `as_the_file`, `prose X` for `prose`, and
    nothing for the rest."""
    if oracles.says_as_the_file(values):
        if file_values is None:
            return "invalid", []
        return "as_the_file", list(oracles.levels_of(file_values["oracle-file"]))
    if in_debt:
        return "debt", []
    if "oracle" not in values:
        stated = oracles.prose_levels(block.comment)
        if stated:
            return ("invalid", []) if stated[0] == "C" else ("prose", ["prose " + stated[0]])
        return "none", []
    if oracles.check_declaration(block, values):
        return "invalid", []
    return "key", [oracles.levels_of(values["oracle"])[0]]


def split_obligation(comment: list[str]) -> tuple[list[str], str]:
    """The comment without its `// obligation:` line (and the continuation lines of that line), and the
    obligation text or `unknown`. `check_test_oracles.parse_keys` does not know the key yet (Phase 1 adds
    it) and would fold the line into the key above it, so it is taken out before the checker reads the
    rest."""
    rest: list[str] = []
    obligation: str | None = None
    in_obligation = False
    for text in comment:
        match = OBLIGATION_RE.match(text)
        if match is not None:
            in_obligation = True
            if obligation is None and match.group(1).strip():
                obligation = match.group(1).strip()
        elif in_obligation and oracles.KEY_RE.match(text) is None:
            if obligation is not None:
                obligation += " " + text.lstrip("/ ").strip()
        else:
            in_obligation = False
            rest.append(text)
    return rest, UNKNOWN if obligation is None else obligation.strip()


def signals_of(values: dict[str, str], body: list[str] | None) -> dict[str, Any]:
    """Cheap static signals (candidates for the inspection categories D3 and D4). Each is a fact about
    the text, not a verdict."""
    source = values.get("source", "")
    signals: dict[str, Any] = {"source_admits_library": SOURCE_ADMITS_LIBRARY_RE.search(source) is not None}
    if body is None:
        signals.update({"same_argument_assert": UNKNOWN, "roundtrip_on_one_line": UNKNOWN, "body_lines": UNKNOWN, "body_hash": UNKNOWN})
        return signals
    text = "\n".join(body)
    signals["same_argument_assert"] = SAME_ARGUMENTS_RE.search(text) is not None
    signals["roundtrip_on_one_line"] = ROUNDTRIP_RE.search(text) is not None
    normal = normalised_body(body)
    signals["body_lines"] = len([line for line in body if line.strip()])
    signals["body_hash"] = hashlib.sha256(normal.encode()).hexdigest()[:12]
    return signals


def file_records(
    relative: str,
    lines: list[str],
    blocks: list[oracles.Block],
    file_values: dict[str, str] | None,
    debt: dict[str, str],
    timing: dict[str, dict[str, Any]],
) -> list[dict[str, Any]]:
    records: list[dict[str, Any]] = []
    file_time = timing.get(relative)
    for index, block in enumerate(blocks):
        next_start = blocks[index + 1].line if index + 1 < len(blocks) else None
        end = block_end(lines, block.line, next_start)
        rest, obligation = split_obligation(block.comment)
        values = oracles.parse_keys(rest)
        kind, declared = declaration_of(block, values, file_values, block.key in debt)
        body = None if end is None else body_lines(lines, block.line, end)
        key_levels = oracles.levels_of(values["oracle"]) if "oracle" in values else []
        if kind == "as_the_file" and file_values is not None:
            levels = oracles.levels_of(file_values["oracle-file"])
        else:
            levels = key_levels
        records.append(
            {
                "package": package_of(relative),
                "file": relative,
                "name": block.name,
                "line": block.line,
                "end_line": UNKNOWN if end is None else end,
                "source_lines": UNKNOWN if end is None else end - block.line + 1,
                "declaration": kind,
                "oracle_level": declared[0] if declared else kind if kind in ("invalid", "debt") else "none",
                "declared_levels": declared,
                "stated_levels": levels,
                "source": values.get("source"),
                "shares": values.get("shares"),
                "primitives": values.get("primitives"),
                "underneath": values.get("underneath"),
                "producer": values.get("producer"),
                "obligation": obligation,
                "semantic_class": UNKNOWN,
                "in_debt_list": block.key in debt,
                "generated_table_by_name": is_generated_name(relative),
                "file_oracle_header": None if file_values is None else {"levels": oracles.levels_of(file_values["oracle-file"]), "producer": file_values.get("producer")},
                "file_seconds": UNKNOWN if file_time is None else file_time["seconds"],
                "block_seconds": UNKNOWN,
                "signals": signals_of(values, body),
            }
        )
    return records


def counted_levels(records: list[dict[str, Any]]) -> Counter:
    """The counter that `check_test_oracles.check` returns as `declared`, rebuilt from the records."""
    counter: Counter = Counter()
    for record in records:
        for level in record["declared_levels"]:
            counter[level] += 1
    return counter


def compare_counts(records: list[dict[str, Any]], declared: Counter) -> list[str]:
    mine = counted_levels(records)
    problems = []
    for level in sorted(set(mine) | set(declared)):
        if mine[level] != declared[level]:
            problems.append(f"declared level {level!r}: inventory {mine[level]}, check_test_oracles {declared[level]}")
    return problems


def duplicate_bodies(records: list[dict[str, Any]]) -> list[list[dict[str, Any]]]:
    """Groups of two or more blocks with the same normalised body of at least MIN_DUPLICATE_BODY_LINES
    non-blank lines (D4 candidates: the same text is the same obligation or a copy)."""
    groups: dict[str, list[dict[str, Any]]] = {}
    for record in records:
        signals = record["signals"]
        if isinstance(signals["body_lines"], int) and signals["body_lines"] >= MIN_DUPLICATE_BODY_LINES:
            groups.setdefault(signals["body_hash"], []).append(record)
    return [group for group in groups.values() if len(group) > 1]


def repeated_names(records: list[dict[str, Any]]) -> list[list[dict[str, Any]]]:
    """Groups of blocks with the same name in two or more files of one package."""
    groups: dict[tuple[str, str], list[dict[str, Any]]] = {}
    for record in records:
        groups.setdefault((record["package"], record["name"]), []).append(record)
    return [group for group in groups.values() if len({r["file"] for r in group}) > 1]


def summary_tables(records: list[dict[str, Any]], file_lines: dict[str, int]) -> dict[str, Any]:
    by_package: dict[str, Counter] = {}
    for record in records:
        by_package.setdefault(record["package"], Counter())[record["oracle_level"]] += 1
    total_lines = sum(file_lines.values())
    generated_lines = sum(count for name, count in file_lines.items() if is_generated_name(name))
    return {
        "blocks": len(records),
        "files": len(file_lines),
        "by_package": {package: dict(sorted(counter.items())) for package, counter in sorted(by_package.items())},
        "by_level": dict(sorted(Counter(record["oracle_level"] for record in records).items())),
        "declared_levels": dict(sorted(counted_levels(records).items())),
        "test_file_lines": total_lines,
        "generated_table_lines": generated_lines,
        "generated_table_share": 0.0 if total_lines == 0 else generated_lines / total_lines,
        "block_lines": sum(r["source_lines"] for r in records if isinstance(r["source_lines"], int)),
        "block_lines_in_generated_files": sum(r["source_lines"] for r in records if isinstance(r["source_lines"], int) and r["generated_table_by_name"]),
        "block_lines_unknown": sum(1 for r in records if not isinstance(r["source_lines"], int)),
        "headers": header_facts(records, file_lines),
    }


def format_summary(summary: dict[str, Any]) -> str:
    levels = sorted(summary["by_level"])
    lines = [
        f"{summary['blocks']} test blocks in {summary['files']} files",
        "",
        "| package | " + " | ".join(levels) + " | all |",
        "| --- | " + " | ".join("---:" for _ in levels) + " | ---: |",
    ]
    for package, counts in summary["by_package"].items():
        lines.append(f"| {package} | " + " | ".join(str(counts.get(level, 0)) for level in levels) + f" | {sum(counts.values())} |")
    lines.append("| all | " + " | ".join(str(summary["by_level"][level]) for level in levels) + f" | {summary['blocks']} |")
    lines += [
        "",
        f"test file lines {summary['test_file_lines']}, in files named rows or table "
        f"{summary['generated_table_lines']} ({100 * summary['generated_table_share']:.1f} %); "
        f"lines of the test blocks themselves {summary['block_lines']}, in those files {summary['block_lines_in_generated_files']}",
        "",
        json.dumps({k: (len(v) if isinstance(v, list) else v) for k, v in summary["headers"].items()}, indent=1),
    ]
    return "\n".join(lines)


def shares_named(record: dict[str, Any]) -> bool:
    """The `shares:` line names something (it does not begin with the word `nothing`)."""
    value = record["shares"]
    return value is not None and not value.strip().lower().startswith("nothing")


def header_facts(records: list[dict[str, Any]], file_lines: dict[str, int]) -> dict[str, Any]:
    files = {record["file"]: record for record in records}
    by_header = {name for name, record in files.items() if record["file_oracle_header"] is not None}
    by_name = {name for name in file_lines if is_generated_name(name)}
    block_files = set(files)
    return {
        "no_declaration": sum(1 for r in records if r["oracle_level"] == "none"),
        "invalid_declaration": sum(1 for r in records if r["oracle_level"] == "invalid"),
        "shares_named": sum(1 for r in records if shares_named(r)),
        "shares_nothing": sum(1 for r in records if r["shares"] is not None and not shares_named(r)),
        "shares_absent": sum(1 for r in records if r["shares"] is None),
        "primitives_present": sum(1 for r in records if r["primitives"] is not None),
        "producer_on_block": sum(1 for r in records if r["producer"] is not None),
        "obligation_present": sum(1 for r in records if r["obligation"] != UNKNOWN),
        "files_with_oracle_file_header": len(by_header),
        "files_named_rows_or_table": len(by_name),
        "files_named_rows_or_table_without_blocks": len(by_name - block_files),
        "files_without_blocks": len(set(file_lines) - block_files),
        "header_and_name": len(by_header & by_name),
        "header_only": sorted(by_header - by_name),
        "name_only": sorted(by_name - by_header),
    }


def candidates(records: list[dict[str, Any]]) -> dict[str, list[Any]]:
    """Candidates for D3 (circular) and D4 (repeated obligation) by static signals alone."""
    return {
        "d3_source_admits_library": [r for r in records if r["signals"]["source_admits_library"]],
        "d3_same_argument_assert": [r for r in records if r["signals"]["same_argument_assert"] is True],
        "d3_roundtrip_on_one_line": [r for r in records if r["signals"]["roundtrip_on_one_line"] is True],
        "d4_duplicate_bodies": duplicate_bodies(records),
        "d4_repeated_names": repeated_names(records),
    }


def timing_by_file(rows: list[dict[str, Any]]) -> dict[str, dict[str, Any]]:
    """Rows of `native_test_timing.py --json` keyed by file."""
    return {row["file"]: row for row in rows}


# ---------------------------------------------------------------------------
# I/O
# ---------------------------------------------------------------------------


def scan(root: Path, timing: dict[str, dict[str, Any]]) -> tuple[list[dict[str, Any]], dict[str, int]]:
    debt = oracles.read_debt(root / "tools" / "oracle_debt.txt")
    records: list[dict[str, Any]] = []
    file_lines: dict[str, int] = {}
    for path in oracles.test_files(root):
        relative = path.relative_to(root).as_posix()
        lines = path.read_text(encoding="utf-8").splitlines()
        file_lines[relative] = len(lines)
        records.extend(file_records(relative, lines, oracles.parse_blocks(path, root), oracles.file_declaration(path, root), debt, timing))
    return records, file_lines


def load_timing(path: Path | None) -> dict[str, dict[str, Any]]:
    if path is None:
        return {}
    return timing_by_file(json.loads(path.read_text(encoding="utf-8")))


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--root", type=Path, default=REPO)
    parser.add_argument("--timing", type=Path, help="the --json file of native_test_timing.py")
    parser.add_argument("--out", type=Path, help="write the JSON here instead of stdout")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--summary", action="store_true", help="print counts by package and level")
    mode.add_argument("--candidates", action="store_true", help="print the D3 and D4 candidates (static signals)")
    mode.add_argument("--check-counts", action="store_true", help="compare with check_test_oracles.py")
    args = parser.parse_args(argv)
    root = args.root.resolve()
    records, file_lines = scan(root, load_timing(args.timing))
    if args.check_counts:
        _, declared, _ = oracles.check(root)
        problems = compare_counts(records, declared)
        for problem in problems:
            print(problem, file=sys.stderr)
        print("test_inventory: declared levels " + ", ".join(f"{k} {v}" for k, v in sorted(counted_levels(records).items())))
        return 1 if problems else 0
    if args.summary:
        print(format_summary(summary_tables(records, file_lines)))
        return 0
    if args.candidates:
        for name, found in candidates(records).items():
            print(f"{name}: {len(found)}")
            for item in found:
                group = item if isinstance(item, list) else [item]
                print("  " + "; ".join(f"{r['file']}:{r['line']} {r['name']}" for r in group))
        return 0
    text = json.dumps(records, indent=1) + "\n"
    if args.out:
        args.out.write_text(text, encoding="utf-8")
    else:
        sys.stdout.write(text)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
