#!/usr/bin/env python3
"""The one generate/check/write contract of the table generators of `tools/` (`generate_*`; the `*_oracle.py`
programs are deliberately independent of it).

A generator builds the text of one or more committed files. This module decides whether a
committed file still matches (`same_text`), parses the command line (`parse_mode`), runs the
check or the write (`run`) and keeps the registry of the tools that follow the contract
(`register_generator`, `register`, `registered`; the nightly `check_oracle_tables.py` reads it).

The comparison rule (one rule for every tool):

- A file of `MOONBIT_SUFFIXES` is compared with `normalised`. `moon fmt` rewraps the long tuples
  of a generated table, adds or drops trailing commas and re-indents; nothing else changes. So
  `normalised` ignores whitespace and trailing commas before `)` and `]`, keeps a word break where
  two names or numbers would otherwise fuse, keeps every string literal and every `//` or `#|` line
  verbatim, and keeps whether a gap outside any bracket holds a line break. A changed digit, a
  moved comma, a changed string or a joined line outside a bracket is a difference.
- Every other file (`.txt`, `.json`, `.itl`) is compared byte for byte.
- A table that sits inside a larger hand-edited file (`Output.embedded`) is looked for in it under the same rule.

The command line (`--check` or `--write`, default write):

- `--check` prints one line to stdout when every file matches (`<tool>: <n> files match`), and
  one line to stderr when not (`<tool>: stale: <files>; run python3 tools/<tool>`), and exits 0
  or 1. A file that does not exist is stale.
- `--write` (or no option) writes the files and prints `<tool>: wrote <n> files, <b> bytes`, exit 0.
- A wrong command line is argparse's: exit 2.

A tool that cannot run here (no C compiler) calls `skipped`: one line that holds the word
"skipped" (the nightly counts it), exit 0 in a check.

Everything above `run` is pure (strings in, strings out) and is tested by `table_io_test.py` with
expected strings written by hand. `run` is the only function that reads or writes files.
"""

from __future__ import annotations

import argparse
import sys
from collections.abc import Callable, Sequence
from dataclasses import dataclass
from pathlib import Path
from typing import TextIO

CHECK_FLAG = "--check"
WRITE_FLAG = "--write"
MOONBIT_SUFFIXES = frozenset({".mbt"})
OPENERS = "([{"
CLOSERS = ")]}"
# `moon fmt` adds a trailing comma before `)` and `]`; no committed table has one before `}`.
TRAILING_COMMA_CLOSERS = ")]"


def _is_word(char: str) -> bool:
    return char.isalnum() or char == "_"


def _verbatim_line_start(text: str, index: int) -> bool:
    return text.startswith("//", index) or text.startswith("#|", index)


def _string_end(text: str, start: int) -> int:
    """Index just after the string literal that opens at `start` (a double quote)."""
    index = start + 1
    while index < len(text) and text[index] != '"':
        index += 2 if text[index] == "\\" else 1
    return min(index + 1, len(text))


def _comma_before_closer(text: str, index: int) -> bool:
    """True if the comma at `index` is followed, after whitespace, by `)`, `]` or `}`."""
    look = index + 1
    while look < len(text) and text[look].isspace():
        look += 1
    return look < len(text) and text[look] in TRAILING_COMMA_CLOSERS


def normalised(text: str) -> str:
    """The layout-free form of MoonBit text; see the module docstring for the rule."""
    out: list[str] = []
    depth = 0
    gap = ""  # the whitespace seen since the last token

    def flush_gap(next_char: str) -> None:
        nonlocal gap
        if gap:
            if depth == 0 and "\n" in gap:
                if not out[-1:] == [] and not out[-1].endswith("\n"):
                    out.append("\n")
            elif out and _is_word(out[-1][-1]) and _is_word(next_char):
                out.append(" ")
        gap = ""

    index = 0
    while index < len(text):
        char = text[index]
        if char == '"':
            flush_gap(char)
            end = _string_end(text, index)
            out.append(text[index:end])
            index = end
        elif _verbatim_line_start(text, index):
            flush_gap(char)
            end = text.find("\n", index)
            end = len(text) if end < 0 else end
            out.append(text[index:end].rstrip() + "\n")
            index = end
        elif char.isspace():
            gap += char
            index += 1
        elif char == "," and _comma_before_closer(text, index):
            index += 1
        else:
            flush_gap(char)
            if char in OPENERS:
                depth += 1
            elif char in CLOSERS:
                depth -= 1
            out.append(char)
            index += 1
    return "".join(out)


def same_text(path: Path, committed: str, generated: str) -> bool:
    """Does the committed text of `path` match the generated one?"""
    if path.suffix in MOONBIT_SUFFIXES:
        return normalised(committed) == normalised(generated)
    return committed == generated


@dataclass(frozen=True)
class Output:
    """One file a tool generates: where it lives and what it should hold.

    `embedded`: the text is a table inside a file that people also edit; a check looks for the table in the
    file (under the same rule) and a write prints `preface` and the table to stdout instead of writing.
    `prepare`: applied to both texts before the comparison (it drops what is not data, such as a version line).
    """

    path: Path
    text: str
    embedded: bool = False
    preface: str = ""
    prepare: Callable[[str], str] | None = None


@dataclass(frozen=True)
class Mode:
    check: bool


def parse_mode(argv: Sequence[str], description: str = "") -> Mode:
    """`--check` or `--write` (the default); anything else is argparse's error (exit 2)."""
    parser = argparse.ArgumentParser(description=description, formatter_class=argparse.RawDescriptionHelpFormatter)
    group = parser.add_mutually_exclusive_group()
    group.add_argument(CHECK_FLAG, action="store_true", help="fail if a committed file differs")
    group.add_argument(WRITE_FLAG, action="store_true", help="write the files (the default)")
    return Mode(check=parser.parse_args(list(argv)).check)


def output_matches(output: Output, committed: str) -> bool:
    """Does the committed text of an output match it (see `Output`)?"""
    generated = output.text
    if output.prepare is not None:
        generated, committed = output.prepare(generated), output.prepare(committed)
    if not output.embedded:
        return same_text(output.path, committed, generated)
    if output.path.suffix in MOONBIT_SUFFIXES:
        return normalised(generated) in normalised(committed)
    return generated in committed


def stale_files(outputs: Sequence[Output], read: Callable[[Path], str | None]) -> list[Path]:
    """The outputs whose committed file is missing or does not match."""
    stale: list[Path] = []
    for output in outputs:
        committed = read(output.path)
        if committed is None or not output_matches(output, committed):
            stale.append(output.path)
    return stale


def stale_message(tool: str, files: Sequence[Path]) -> str:
    return f"{tool}: stale: {', '.join(str(path) for path in files)}; run python3 tools/{tool}"


def match_message(tool: str, count: int) -> str:
    return f"{tool}: {count} {'file matches' if count == 1 else 'files match'}"


def wrote_message(tool: str, outputs: Sequence[Output]) -> str:
    size = sum(len(output.text.encode("utf-8")) for output in outputs)
    return f"{tool}: wrote {len(outputs)} {'file' if len(outputs) == 1 else 'files'}, {size} bytes"


def skipped(tool: str, reason: str, stdout: TextIO | None = None) -> int:
    """The line and exit code of a check that cannot run here."""
    print(f"{tool}: skipped: {reason}", file=stdout or sys.stdout)
    return 0


def _read(path: Path) -> str | None:
    return path.read_text(encoding="utf-8") if path.is_file() else None


def check_outputs(tool: str, built: Sequence[Output], stdout: TextIO | None = None, stderr: TextIO | None = None) -> int:
    """The `--check` of already built outputs: the one stale line on stderr or the one match line on stdout."""
    stale = stale_files(built, _read)
    if stale:
        print(stale_message(tool, stale), file=stderr or sys.stderr)
        return 1
    print(match_message(tool, len(built)), file=stdout or sys.stdout)
    return 0


def write_outputs(tool: str, built: Sequence[Output], stdout: TextIO | None = None) -> int:
    """The write of already built outputs and its one line (embedded tables are printed, not written)."""
    out = stdout or sys.stdout
    files = [output for output in built if not output.embedded]
    for output in built:
        if output.embedded:
            out.write(output.preface + output.text)
        else:
            output.path.write_text(output.text, encoding="utf-8", newline="\n")
    if files:
        print(wrote_message(tool, files), file=out)
    return 0


def run(
    tool: str,
    outputs: Callable[[], Sequence[Output]],
    argv: Sequence[str] | None = None,
    *,
    description: str = "",
    stdout: TextIO | None = None,
    stderr: TextIO | None = None,
) -> int:
    """The generate/check/write of one tool. `outputs` builds the files (called once)."""
    mode = parse_mode(sys.argv[1:] if argv is None else argv, description)
    built = list(outputs())
    if mode.check:
        return check_outputs(tool, built, stdout, stderr)
    return write_outputs(tool, built, stdout)


# The registry: a tool that follows the contract says so when it is imported.
_REGISTRY: dict[str, Path] = {}


def register(script: str | Path) -> None:
    """Called at import by a tool, as `table_io.register(__file__)`."""
    path = Path(script).resolve()
    _REGISTRY[path.name] = path


def register_generator(
    script: str, description: str, outputs: Callable[[], Sequence[Output]]
) -> Callable[..., int]:
    """Register a standard generator and return its main(argv=None).

    Pass `lambda: outputs()` to defer lookup until after argument parsing.
    Generators with additional options register directly and supply their own main.
    """
    register(script)

    def main(argv: list[str] | None = None) -> int:
        return run(Path(script).name, outputs, argv, description=description)

    return main


def registered() -> tuple[str, ...]:
    """The file names of the tools registered so far, sorted."""
    return tuple(sorted(_REGISTRY))
