# tools

The scripts of the repository: the gates, the corpus fetchers, the generators of
expected values and white-box tables, the oracle programs written in C, the
checks that no compiler enforces and the benchmark drivers. They are Python 3
without third-party packages (the C programs need GMP, MPFR and libmpdec), and each
has a `*_test.py` next to it; `just pr` runs the tests (`TEST: Python tooling`).
Nothing here is part of a published package.

Run them from the repository root, normally through `just`.

## Gates and orchestration

| Script | Purpose |
| --- | --- |
| `run_ci.py`, `ci_schedule.py` | `just gate <scope>` and `just pr`: the stages, their lanes and the scheduler |
| `run_docs.py` | `just docs`: the manual's quality checks and examples |
| `conformance.py`, `conformance_runtime.py`, `conformance_ui.py`, `conformance_cli.py`, `corpus_common.py` | `just conformance <action> <backend>`: fetch, plan, run and report one conformance backend; builds the `floating-conformance` executable |
| `run_binary_interpreter.py`, `run_dectest_interpreter.py`, `run_itl_interpreter.py`, `run_ieee_decimal.py` | the staged interpreters for TestFloat and MPFR, GDA decTest, ITF1788 and the IEEE decimal corpus |
| `itl_refinements.py`, `itl_trig_reverse_oracle.py` | refinements of ITF1788 expected values (corpus values that are valid but wider than the exact result): the parser and validator the ITF1788 runner uses, and a pure-Python oracle (no `interval` code) that derives and checks `testdata/interval/interpreter_refinements.json`; `python3 tools/itl_trig_reverse_oracle.py --check`; `itl_pow_reverse_oracle.py` and `itl_pow2_reverse_oracle.py` do the same for `powRev1` and `powRev2`; `itl_atan2_reverse_oracle.py` writes and checks `testdata/interval/generated/atan2_rev.itl` (`--write`, `--check`) and validates every expected hull by the forward definition |
| `interval_literal_oracle.py` | `python3 tools/interval_literal_oracle.py --write` writes `library/src/interval/interval_literal_table_wbtest.mbt`, the expected result of `from_string` for 9,242 literals computed from the definition (exact `Fraction` values, outward rounding by integer arithmetic, the uncertain form from the ulp of 9.7.3), and `--check` recomputes it and tests every rational literal by cross-multiplication |
| `random_differential.py`, `random_differential_minimize.py` | `just random-diff`: seeded campaigns against MPFR and libmpdec, replay and minimization |
| `run_moon_clean_exec.sh` | runs `moon` with a clean lock state and a chosen target directory |

## Checks

| Script | Purpose |
| --- | --- |
| `run_python_tests.py` | the Python tooling tests (`TEST: Python tooling`) with a guard: it fails if a test writes into `library/`, `tooling/`, `doc/` or `testdata/` of the checkout, however briefly |
| `generated_paths.py` | the one list of the throwaway sources that gate stages write into the source trees (the manual examples, the IEEE smoke); shared by the package check and the Python test guard |
| `check_imports.py` | package independence, the library's dependencies, equal versions and identical `LICENSE` files |
| `check_package_contents.py` | the shape of the zip of each module (`just publish`) |
| `check_rewrite_pr.py` | `python3 tools/check_rewrite_pr.py [<base> [<head>]] [--json]`: a self-check to run before pushing a manual rewrite (not a gate): from the merge base to the head it prints one finding per line for quantifier words lost from a rewritten manual line, wrong-language, empty, fuzzy and stale catalog messages, differing code spans, formulas and link targets, backslash corruption, tracked `.tmp/` and agent files, and changed `mbti` blocks; exit 1 if any |
| `code_fingerprint.py` | fingerprints of the compiled code reachable from an entry, taken from the generated C of the native backend (`python3 tools/code_fingerprint.py <cli.c> [entry ...]` prints the line accounting, the residue, the layout-index and shared-local counts and the fingerprints; `--cut` names the dispatchers); the basis of incremental verification, not yet used by a gate |
| `incremental.py` | incremental verification: unit keys (frame fingerprint, input, toolchain, recorded arms), the append-only ledger (`.tmp/verification-ledger/ledger.jsonl` of the main checkout, shared by worktrees), the 2 % sampled rerun and the report lines; used by `run_binary_interpreter.py --incremental` (TestFloat tasks and MPFR files); a differing sampled rerun exits with status 70; `conformance_cli.py` writes a build record next to each copied interpreter so that the C file the keys are taken from is bound to the executable that runs |
| `verify.py` | `just verify <scope>`: the stages of the gate with `--incremental` on the conformance stage of a supported backend (binary) and the kernel stages as units (`--full-kernel` runs them in full) |
| `gate_lock.py` | one gate run per worktree: `run_ci.py` and `verify.py` hold `<worktree>/.tmp/gate.lock` for the whole run; a second run in the same worktree refuses at once (exit 75) with one line naming the holder's pid and start time, never waits and never ends the other run; a lock of a dead pid is taken over with a line saying so; `--dry-run` takes none |
| `kernel_units.py` | the kernel test stages as incremental units: one per stage and state, keyed by the content of `library/src/internal/binary_kernel` (a leaf of the module, checked from its `moon.pkg`), the command, the build commands, the toolchain and the verifier; reused stages are printed as reused, each is rerun with probability 2 % |
| `native_units.py` | the `TEST: native` stage of the quick gate as incremental units: one per heavy package (interval, decimal_gda, decimal, binary_kernel, binary, decimal_kernel) and two for the rest, keyed by the content of the package and of everything it imports inside the two modules (computed from `moon.pkg`), the module files, the command, moon's dry-run build lines, the toolchain and the verifier; packages whose closure imports the file system, async or the benchmark harness always run; reused units are printed as `REUSED`, each is rerun with probability 2 %; `just gate quick --no-reuse` runs all |
| `stage_units.py` | whole stages as incremental units for `just verify interval` and `just verify decimal_gda`: the interval corpus run (kind `conformance`: package closure of `tooling/src/cli`, the declared corpus directory and the static import closure of `tools/conformance.py`, a pass needs one `PASS  TOTAL  n/n passed` line), the reverse trigonometric reference tests and the `decimal_gda` package tests keyed by the content of the package closure, the oracle checks (Python) keyed by a declared set of files and the interpreter's version, that every real run checks under the audit hook `stage_audit/sitecustomize.py` (a read of the repository outside it is exit status 70); a pass is recorded only if the log holds exactly one hook start line (the stage's own process) and no launch event (`subprocess.Popen`, `os.posix_spawn`, `os.exec*`, `os.spawn*`, `os.system`, `os.fork`, `os.forkpty`, `pty.spawn`, ...) and no `ctypes` event, no read or listing outside the repository is left (the standard library, the interpreter's own `sys.path` directories, the run's private `PYTHONPYCACHEPREFIX`, files created by an open with `O_CREAT` and directories made by `os.mkdir` with what is below them are not counted; installed packages are) and no compiled module was read from the tree; a check against an honest mistake, not a sandbox |
| `verify_mutation.py` | the mutation test of incremental verification (`python3 tools/verify_mutation.py`, heavy; `--kernel` for the kernel units): one-line edits of the kernel, `binary`, `interval`, both decimal packages, the TestFloat frontend and an initialiser, a unit that fails on the mutated build must never be reused; its test `test_every_mutation_applies_to_the_current_sources_exactly_once` runs in the quick gate, so a pull request that edits a mutated line updates the mutation in the same change |
| `semantic_mutation.py`, `mutants/` | the semantic mutation audit (Phase 3 of the test normalization): `python3 tools/semantic_mutation.py check` (read only) proves that every mutant of the registry names a site that occurs exactly once: the quick gate runs `check --touched <base>` through the tool's test (only the mutants of the files, and of the test paths, that differ from the merge base with `origin/main` or from `SEMANTIC_MUTATION_BASE` must still match: a change that edits a mutated line repairs the mutant in the same change), the nightly job `mutant-registry` runs `check --moved-report` over all mutants and lists every moved site as a task (`MOVED <id>`, not a failure), and `repin <id>` shows where a moved site went (the closest places of the current file) and, with `--site-file F --replacement-file G`, rewrites the mutant's site and replacement in its registry file (editing the JSON by hand and running `check` is the same); `list`, `run` and `report` apply a mutant (a named site and a replacement, as `verify_mutation.py` does) only in a scratch git worktree under `/private/tmp`, run the chosen test files through `slot.sh` (one heavy slot for the whole run) with a time limit per run and per mutant, and classify each mutant KILLED, SURVIVED, PROVEN_EQUIVALENT (only from a registry argument), INVALID, BUILD_FAILURE (never a kill), TIMEOUT (a kill only for a termination test), INFRASTRUCTURE_FAILURE or UNRESOLVED (a column not executed is never SURVIVED); `--touched <git diff range>` selects the mutants whose sites a diff touches (PR gates), `--matrix` runs every column, `--build-only` type-checks each mutant only; the reports are JSON and a table with the cuts of DESIGN section 7 (by package, family and obligation kind; killed by none, by one test only, tests with unique kills, S-only kills). The registry is committed data, one file per package (`binary`, `decimal`, `decimal_gda`, `interval`, `certified`), and `accepted_survivors.json` lists the survivors accepted with an argument, an owner and the condition to look again |
| `ci_base.py` | `python3 tools/ci_base.py --event E --pr-base SHA --before SHA --github-env FILE`: the base revision of the change a CI run checks (`SEMANTIC_MUTATION_BASE`), taken from the event's own range: the base commit of a pull request, `github.event.before` for a push (several commits, a merge commit and a squash merge are `before..after`); the first push of a ref, a force push whose old tip is gone, an unfetchable base and any other event (manual run, schedule) give `FULL`, for which the gate checks every mutant; a fallback is never an empty change set |
| `verify_replay.py` | the replay of incremental verification over the last merged commits of main (heavy, one build per commit) |
| `doc_quality.py`, `check_doc_examples.py`, `conformance_checklist.py` | the manual: sections, links, versions, API snapshots, runnable examples, the generated checklist |
| `native_test_timing.py` | which native test files are slowest |
| `test_inventory.py` | `python3 tools/test_inventory.py [--summary \| --candidates \| --check-counts]`: one JSON record per MoonBit test block (package, file, name, line, oracle level and the `source`, `shares`, `primitives`, `producer`, `underneath` and `obligation` headers, membership of a generated-table file by name, the run time of the file from a `native_test_timing.py --json` file, cheap static signals); absent headers are `null`, what cannot be established is `unknown`; reads the headers with `check_test_oracles.py`, `--check-counts` compares its count of declared levels with that checker's; the inventory is written outside the repository and not committed (Phase 0 of the test normalization audit) |

## Corpus fetchers

`fetch_binary_corpora.py`, `fetch_decimal_corpora.py` and `fetch_interval_corpora.py`
download the pinned corpora of [`testdata/`](../testdata/README.md) and verify their
SHA-256.

## Generators of expected values and tables

| Script | Produces |
| --- | --- |
| `table_io.py`, `table_registry.py` | the one generate/check/write contract of the table generators (the `*_oracle.py` programs stay independent of it) (`--check`, `--write`, one comparison rule: layout-free for `.mbt`, byte-exact for the rest) and the list of the tools that follow it, which the nightly `check_oracle_tables.py` runs; a tool registers with `table_io.register(__file__)` and is listed in `table_registry.MODULES` |
| `generate_mpfr_random_oracle.c`, `generate_mpfr_elementary_oracle.c`, `generate_mpfr_ln_wide_oracle.c`, `generate_mpfr_pow_oracle.c`, `generate_mpfr_decimal_string_oracle.c`, `generate_mpfr_decimal_interval_oracle.c`, `mpfr_decimal_enclosure.c` | MPFR 4.2.2 oracle rows (C programs) |
| `generate_mpfr_decimal_random.py`, `generate_libmpdec_random.py`, `generate_decimal_elementary_oracle.py`, `range_boundary_rows.py`, `decimal_oracles.py` | seeded and range-boundary rows for the decimal and binary cores |
| `generate_ieee_decimal_vectors.py`, `generate_decimal_total_order.py` | IEEE decimal vectors and the totalOrder corpus |
| `generate_decimal_atan2pi_scaled_rows.py`, `generate_decimal_exp_range_rows.py`, `generate_decimal_pi_inverse_rows.py`, `generate_decimal_pm1_rows.py`, `generate_decimal_rcp_rows.py`, `generate_decimal_to_bin_rows.py`, `decimal_row_table.py` | the MoonBit tables compiled into the white-box tests of `library/src/decimal` |
| `mpfr_sqrt_ternary_repro.c`, `mpfr_sqrt_ternary_search.c` | the standalone reproducer and search for the MPFR `sqrt` ternary-value bug |

## Benchmarks

| Script | Purpose |
| --- | --- |
| `benchmark.py` | `just bench <suite>`: the Maremark suites of `tooling/src/bench` and the external baseline |
| `external_baseline.py`, `external_baseline.c` | floating against MPFR and libmpdec on the same operands (`just bench external ...`) |
| `interval_diff.py`, `interval_mpfr_oracle.c`, `mpfr_ours.h`, `interval_diff_known.txt` | the untimed differential stage of `Interval` against MPFR (`python3 tools/interval_diff.py run`): seeded interval rows, the MPFR oracle in the range of `binary`, a second oracle in Python integers, the rows known to differ with their issues |
| `check_corpus_contexts.py` | the quick-gate stage `CONTEXTS: corpus`: every checked-in row file, decTest file and generated table has only legal contexts under `context_rules.py` |
| `check_random_rna_rows.py` | checks the nearest-away rows of a `mpfr-random-v1` file (value, inexact and underflow flags) with exact `Fraction` arithmetic: the second oracle of the nearest-away subnormal class |
| `check_limbs_tier.py` | the nightly arm64 job: checks the log of the native tests of `internal/binary_kernel` for the runner architecture, the tier of the row primitives and whether the `LUNA_FLOATING_PORTABLE` switch took (`enabled=`) |
| `context_rules.py` | the one definition of a legal context (`binary`, IEEE `decimal`, `decimal_gda`): checks, one frozen dataclass per standard, and the parser of `testdata/context_vectors.txt`; `corpus_common` and `generate_libmpdec_random` use it |
| `external_stats.py` | pure statistics of the external baseline: paired net times, bootstrap intervals, the verdict on the net ratio |
| `run_elementary_performance_gate.py`, `run_gda_benchmark.py`, `decimal_dispatch_model.py`, `fixtures/` | the immutable baseline gate, the quick GDA benchmark and the dispatch calibration model, with the white-box fixtures they inject |
