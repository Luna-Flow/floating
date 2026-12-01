# perf_history

Recorded performance runs of `floating`, one JSON file per measurement window under `runs/`
(`<date>-<short sha>[-<tag>].json`), and the two small tables the tool reads:
`case_aliases.json` (old name to new name, so a renamed case stays comparable) and
`reference_sets.json` (which reference library each package of the reference heatmap is
compared with). The tool is `tools/perf_history.py`; the schema is in
`tools/perf_history_model.py`. A run records its commit, toolchain, machine fingerprint,
conditions and, per case, the median with a 95 percent interval and the method.

`decimal` meant the GDA package before the split of 2026-11-19; the alias rule for it applies only
to runs older than that date.
