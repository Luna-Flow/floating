#!/bin/sh
# Alternating base/head runs of one Maremark suite, then the ratio table.
#
#   benchmark_ab.sh <suite> <base-worktree> <head-worktree> <outdir> [runs]
#
# Both worktrees must contain the suite's sources (for a new suite, copy its
# files into the base worktree first; the suite calls only public API). Run it
# on AC power on a quiet machine, under the bench slot of the scheduler when
# one is used: `slot.sh run bench <owner> -- sh tools/benchmark_ab.sh ...`.
# The load average at the start of every run is written to <outdir>/load.txt.
set -eu
suite="$1"; base="$2"; head="$3"; out="$4"; runs="${5:-5}"
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$out"
: > "$out/load.txt"
i=1
while [ "$i" -le "$runs" ]; do
  uptime >> "$out/load.txt"
  (cd "$base" && python3 tools/benchmark.py "$suite" --output "$out/base-$i.jsonl" > "$out/base-$i.log" 2>&1)
  (cd "$head" && python3 tools/benchmark.py "$suite" --output "$out/head-$i.jsonl" > "$out/head-$i.log" 2>&1)
  i=$((i + 1))
done
python3 "$here/benchmark_compare.py" --base "$out"/base-*.jsonl --head "$out"/head-*.jsonl
