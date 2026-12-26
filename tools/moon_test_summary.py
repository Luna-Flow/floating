"""Read both Moon test summary formats. A skipped test was never executed."""

import re
from typing import NamedTuple

_SUMMARY = re.compile(r"Total tests: (\d+), passed: (\d+), failed: (\d+)(?:, skipped: (\d+))?\.?")


class Counts(NamedTuple):
    total: int
    passed: int
    failed: int
    skipped: int

    @property
    def executed(self) -> int:
        return self.passed + self.failed


def summaries(output: str) -> list[Counts]:
    """Reject a malformed or contradictory line even if another line is valid."""
    rows = []
    for line in output.splitlines():
        if not line.lstrip().startswith("Total tests:"):
            continue
        match = _SUMMARY.fullmatch(line.strip())
        if match is None:
            raise ValueError("malformed moon test summary")
        row = Counts(*(int(n) for n in match.groups("0")))
        if row.executed + row.skipped != row.total:
            raise ValueError("passed + failed + skipped != total")
        rows.append(row)
    return rows
