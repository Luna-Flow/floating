# Evidence for PR #948 (perf(interval))

Everything here is outside the library: it is the harness that produced the claims of the pull request, so that they can be reproduced. Nothing in `library/` depends on it.

| directory | what it is |
|---|---|
| `difftest/` | the old/new differential: one executable that calls verbatim `interval` of the base commit (package `interval_old`) and the `interval` of the PR head on the same inputs, and compares every bound bit for bit, the decorations, empty and entire results, `try_` errors, `Undecided` and the refinement count. Prints `TOTAL <n> DIFFS <d>` per operation. |
| `probe/` | the probe: instructions retired per call (`proc_pid_rusage`, `ri_instructions`) and allocations per call, for each `Interval` operation, argument class and precision. Same source for both builds. |
| `scripts/` | `mkdiff.sh`, `rundiff.sh`, `diffall.sh`, `diffgrp.sh` (differential); `mkprobe.sh`, `runprobe.sh`, `cmp.py`, `table.py` (probe and table); `mutants.py` (the named mutants of the bundle). |
| `results/` | the tables and logs the pull request quotes. |

## Commands

`W` is a checkout of the PR head, `BASE` the base commit the PR was measured against (`f50239ca`). Run from `scripts/`. The builds go to `ws/` and `probe-old`, `probe-new` beside the scripts.

```sh
cd scripts
export W=/path/to/checkout-of-pr-head BASE=f50239ca

# differential: rebuilds ws/ (head + base interval as interval_old) and runs every operation group
sh diffall.sh <cases> <seed>        # the PR used cases 40, seed 3 (12 and seed 2 for the reverses)
sh rundiff.sh "pow(" 40 3           # one group, with its own rebuild

# probe: instructions and allocations, before and after
sh mkprobe.sh old && sh mkprobe.sh new
sh runprobe.sh old && sh runprobe.sh new
python3 table.py                    # writes evidence.md with the before/after ratio of every row
```

`diffall.sh` reads `TOTAL n DIFFS 0` for every group; any other number is a difference. The allocation counts need the C of the generated probe to be patched (`mkprobe.sh` does it with `sed`, see the comment there): the `-Dmoonbit_malloc` rename does not work with the current generated C.

Counts are instruction and allocation counts, not times; two runs of one build differ by a median of 0.006 % of the rows, p95 0.4 %.
