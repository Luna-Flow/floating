#!/usr/bin/env python3

import argparse
import os
import signal
import subprocess
import sys
import threading
import time
from dataclasses import dataclass, replace
from pathlib import Path

import gate_lock
from ci_schedule import Outcome, execute
from conformance_ui import Console, Progress, format_duration
from conformance_runtime import BackendName


REPO_ROOT = Path(__file__).resolve().parent.parent
DEFAULT_JOBS = max(1, min(8, os.cpu_count() or 1))
INTERVAL_PHASES = (
    "sets",
    "relations",
    "observations",
    "cancellation",
    "arithmetic",
    "elementary-core",
    "exponential-logarithmic",
    "general-power",
    "trigonometric",
    "hyperbolic",
    "inverse-trigonometric",
    "atan2",
    "fma",
    "integer-power",
    "extrema",
    "integer-functions",
    "multiplicative-reverse",
    "algebraic-reverse",
    "trigonometric-reverse",
    "power-reverse-1",
    "power-reverse-2",
    "atan2-reverse",
)
IEEE_STAGE_NAME = "SMOKE: IEEE 754"
SUPPORTED_TARGETS = ("native", "wasm", "wasm-gc", "js")


@dataclass(frozen=True)
class Stage:
    name: str
    command: tuple[str, ...]
    # Stages of one lane run in order; lanes run concurrently (`ci_schedule`).
    # `after` is a stage of another lane that must have passed first.
    lane: str = "main"
    after: str | None = None


KERNEL_PRODUCT_ROUTES_TEST = (
    "sh",
    "tools/run_moon_clean_exec.sh",
    "test",
    "library/src/internal/binary_kernel/coeff_ntt_route_native_wbtest.mbt",
    "--include-skipped",
    "--target",
    "native",
    "--deny-warn",
    "--frozen",
)


# The kernel oracles (tools/kernel_oracle.py, level A): the products and squares of the
# kernel at the sizes where its routes switch and the overlap-add rows, the short
# product, the limb rows and the window row, against digests and residues computed by
# CPython. Their tests are named `oracle: ...`; the slow ones are `#skip`, so this runs
# them with `--include-skipped`, in the three states of the row implementation.
KERNEL_ORACLE_TEST = (
    "sh",
    "tools/run_moon_clean_exec.sh",
    "test",
    "-p",
    "Luna-Flow/floating/internal/binary_kernel",
    "-F",
    "oracle:*",
    "--include-skipped",
    "--target",
    "native",
    "--deny-warn",
    "--frozen",
)


def conformance_command(backend: BackendName, jobs: int) -> tuple[str, ...]:
    base = [
        sys.executable,
        "tools/conformance.py",
        "run",
        "--backend",
        backend.value,
    ]
    if backend != BackendName.DECIMAL:
        base.extend(("--jobs", str(jobs)))
    if backend == BackendName.BINARY:
        base.extend(("--level", "1", "--tininess", "after", "--tininess", "before"))
    if backend == BackendName.INTERVAL:
        phases = tuple(item for phase in INTERVAL_PHASES for item in ("--phase", phase))
        base.extend((*phases, "--strict-supported"))
    if backend == BackendName.DECIMAL:
        base.extend(
            (
                "--run-target",
                "native",
                "--run-target",
                "wasm",
                "--run-target",
                "wasm-gc",
                "--run-target",
                "js",
            )
        )
    return tuple(base)


# Since moon 0.1.20261028 `moon install` without a source installs a binary
# package; dependencies are fetched by an unfrozen build command instead. The
# command is the native check with `--deny-warn`: it fetches, and it is the
# only front-end pass over the native sources before the test build (which
# repeats the warning check on the same sources), so no separate native CHECK
# stage follows. The later stages stay `--frozen`.
DEPENDENCY_STAGE = Stage(
    "DEPENDENCIES: fetch",
    ("sh", "tools/run_moon_clean_exec.sh", "check", "--target", "native", "--deny-warn"),
)


# The native test stage is the longest of the quick gate and grows with every
# white-box test that keeps an old implementation next to the new one. Above
# this many seconds the gate prints a warning (it does not fail) that names the
# tool listing the slowest test files. The maintainer decides later whether the
# threshold becomes a failure.
NATIVE_TEST_STAGE_NAME = "TEST: native"
# Every panic-named test on wasm-gc (`tools/panic_tests.py`): the native runner does not check them
# (moonbitlang/core#5043, Luna-Flow/floating#975). Remove this stage when core#5043 is fixed.
PANIC_STAGE_NAME = "TEST: panic tests on wasm-gc"
NATIVE_TEST_WARN_SECONDS = 150.0

# Front-end check of the other targets with `--deny-warn`: a change to a
# target-specific file (`*_wasm_gc.mbt`, `bin_coeff_js.mbt`, per-target
# thresholds) must not wait for the nightly run. Native keeps its own
# `--deny-warn` check in the dependency stage. Every `moon check` run from the
# repository root covers both workspace modules (library and `tooling`).
OTHER_TARGETS_STAGE_NAME = "CHECK: other targets"

# Builds the zip of each module (`moon -C library package --frozen`, then `tooling`;
# about 2 s each with the dependencies fetched) and checks its contents
# (tools/check_package_contents.py). It runs in the "moon" lane because
# `moon package` uses the target directory of the workspace root.
PACKAGE_STAGE_NAME = "PACKAGE: published contents"

DOCS_STAGE_NAME = "DOCS: manual quality and examples"
DOCS_EXAMPLES_STAGE_NAME = "DOCS: manual examples"
# Every checked-in row file and generated table has only legal contexts (`tools/context_rules.py`).
CONTEXTS_STAGE_NAME = "CONTEXTS: corpus"
# Every test block declares its oracle, or is in the debt list that can only shrink
# (`tools/check_test_oracles.py`); the stage prints the counts by level.
ORACLES_STAGE_NAME = "ORACLES: test declarations"

# The targets whose unit tests the quick gate runs besides native. Empty: the pull-request
# job is at the maintainer's budget, and these targets are tested by the nightly workflow
# (`unit-tests` in `.github/workflows/nightly.yml`). To test js in the quick gate, change
# this one line to `("js",)`.
QUICK_TEST_TARGETS: tuple[str, ...] = ()

# Quick gate lanes (see `ci_schedule`). Stages of the "moon" lane share the
# default target directory `_build`, and `run_moon_clean_exec.sh` clears the
# lock files of that directory, so they stay in order in one lane. The "checks" lane (the
# other-target check, the package contents, the format check) uses its own target directory
# `_build/checks`. The "conformance" lane builds `tooling/src/cli` (module
# `Luna-Flow/floating-tools`) into `_build/conformance/cli`, and the IEEE smoke runs its generated
# tests in a scratch workspace under `.tmp/ieee-smoke` (nothing is written into `src`). Both start
# after the manual examples, the only stage that writes throwaway packages under `src` while the
# lanes run, so that no moon command in them sees those. The "python" lane never calls moon.
QUICK_LANES: dict[str, tuple[str, str | None]] = {
    "DEPENDENCIES: fetch": ("moon", None),
    DOCS_EXAMPLES_STAGE_NAME: ("moon", None),
    "TEST: native": ("moon", None),
    "TEST: js": ("moon", None),
    "TEST: wasm": ("moon", None),
    "TEST: wasm-gc": ("moon", None),
    # The "checks" lane runs beside the native tests with its own target directory
    # (`CHECKS_TARGET_DIR`), the "conformance" lane with the directories of the conformance CLI and
    # of the IEEE smoke's scratch workspace. Both start after the manual examples, the only stage
    # that writes throwaway packages under `src` while the lanes run.
    OTHER_TARGETS_STAGE_NAME: ("checks", DOCS_EXAMPLES_STAGE_NAME),
    # Not in the "moon" lane, the longest one: the stage runs in the "checks" lane with that lane's
    # target directory, after the manual examples (which write throwaway packages under `src`).
    PANIC_STAGE_NAME: ("checks", DOCS_EXAMPLES_STAGE_NAME),
    PACKAGE_STAGE_NAME: ("checks", None),
    "FORMAT: MoonBit sources": ("checks", None),
    "IMPORTS: package independence": ("python", None),
    "INSTALL: version lines": ("python", None),
    CONTEXTS_STAGE_NAME: ("python", None),
    ORACLES_STAGE_NAME: ("python", None),
    "DOCS: manual quality": ("python", None),
    "TEST: Python tooling": ("python", None),
    IEEE_STAGE_NAME: ("conformance", DOCS_EXAMPLES_STAGE_NAME),
    "SMOKE: DecimalGDA": ("conformance", None),
    "SMOKE: Binary": ("conformance", None),
    "SMOKE: Random differential": ("conformance", None),
    "SMOKE: Interval": ("conformance", None),
    "SMOKE: External baseline": ("conformance", None),
}

# The target directory of the cheap checks of the "side" lane: another one than `_build` of the "moon" lane,
# whose native tests hold the lock of `_build`.
CHECKS_TARGET_DIR = "_build/checks"


CHECKS_ENV = ("env", f"CODEX_MOON_TARGET_DIR={CHECKS_TARGET_DIR}")


def assign_lanes(stages: list[Stage]) -> list[Stage]:
    """Quick-gate plan: the stages in lane order with their lanes set."""
    unknown = [stage.name for stage in stages if stage.name not in QUICK_LANES]
    if unknown:
        raise ValueError(f"stages without a lane: {', '.join(unknown)}")
    placed = [
        replace(stage, lane=QUICK_LANES[stage.name][0], after=QUICK_LANES[stage.name][1])
        for stage in stages
    ]
    order = {name: index for index, name in enumerate(("moon", "checks", "python", "conformance"))}
    position = {name: index for index, name in enumerate(QUICK_LANES)}
    return sorted(placed, key=lambda stage: (order[stage.lane], position[stage.name]))


def stages_for(scope: str, jobs: int, reuse: bool = True) -> list[Stage]:
    suites = {
        "decimal": [
            Stage(
                "DECIMAL: IEEE 754",
                conformance_command(BackendName.DECIMAL, 1),
            ),
            # the table of the decimal kernel oracle (CPython integers, about a minute)
            Stage(
                "DECIMAL: kernel oracle table",
                (sys.executable, "tools/decimal_kernel_oracle.py", "--check"),
            ),
        ],
        "decimal_gda": [
            Stage(
                "DECIMAL_GDA: package tests",
                (
                    "sh",
                    "tools/run_moon_clean_exec.sh",
                    "test",
                    "-p",
                    "Luna-Flow/floating/decimal_gda",
                    "--target",
                    "native",
                    "--deny-warn",
                    "--frozen",
                    "--no-parallelize",
                ),
            ),
            Stage(
                "DECIMAL_GDA: frontend tests",
                (
                    "sh",
                    "tools/run_moon_clean_exec.sh",
                    "test",
                    "-p",
                    "Luna-Flow/floating-tools/frontend/gda_expr",
                    "--target",
                    "native",
                    "--deny-warn",
                    "--frozen",
                    "--no-parallelize",
                ),
            ),
            Stage(
                "DECIMAL_GDA: official decTest",
                conformance_command(BackendName.DECIMAL_GDA, jobs),
            ),
            Stage(
                "DECIMAL_GDA: official0 decTest",
                (*conformance_command(BackendName.DECIMAL_GDA, jobs), "--corpus", "official0"),
            ),
        ],
        "binary": [
            Stage(
                "BINARY: TestFloat + MPFR",
                conformance_command(BackendName.BINARY, jobs),
            ),
            # The full list of the product routes of the native kernel (136 products at
            # 4,096 to 15,360 limbs, about 15 s): marked `#skip` so a plain `moon test`
            # runs only its subset, and run here with `--include-skipped` in the three
            # states of the row implementation (assembly or C rows, C rows, portable loops).
            *(
                Stage(f"BINARY: kernel product routes ({state})", (*prefix, *KERNEL_PRODUCT_ROUTES_TEST))
                for state, prefix in (
                    ("default", ()),
                    ("C rows", ("env", "LUNA_FLOATING_LIMBS=c")),
                    ("portable loops", ("env", "LUNA_FLOATING_PORTABLE=1")),
                )
            ),
            # every row of the oracle tables, the slow ones included (about a minute)
            Stage(
                "BINARY: kernel oracle tables",
                (sys.executable, "tools/kernel_oracle.py", "--check", "--all"),
            ),
            *(
                Stage(f"BINARY: kernel oracles ({state})", (*prefix, *KERNEL_ORACLE_TEST))
                for state, prefix in (
                    ("default", ()),
                    ("C rows", ("env", "LUNA_FLOATING_LIMBS=c")),
                    ("portable loops", ("env", "LUNA_FLOATING_PORTABLE=1")),
                )
            ),
        ],
        "interval": [
            Stage(
                "INTERVAL: IEEE 1788",
                conformance_command(BackendName.INTERVAL, jobs),
            ),
            # The long runs of the reverse trigonometric reference test (4,200
            # cases, about 40 s) and of the pow_rev1 and pow_rev2 reference tests (2,100
            # cases each) and of the atan2 reverse reference test (3,000 cases) and the long sweep of the
            # `midpoint_ctx` margin test (about 10 s) and of the bound label test (tens of seconds): marked `#skip` so a plain `moon test` runs only its sample,
            # and run here with `--include-skipped`.
            Stage(
                "INTERVAL: reverse trigonometric reference",
                (
                    "sh",
                    "tools/run_moon_clean_exec.sh",
                    "test",
                    "library/src/interval/trig_reverse_reference_wbtest.mbt",
                    "library/src/interval/pow_reverse_reference_wbtest.mbt",
                    "library/src/interval/pow_reverse2_reference_wbtest.mbt",
                    "library/src/interval/atan2_reverse_reference_wbtest.mbt",
                    "library/src/interval/midpoint_margin_wbtest.mbt",
                    "library/src/interval/bound_label_wbtest.mbt",
                    "--include-skipped",
                    "--target",
                    "native",
                    "--deny-warn",
                    "--frozen",
                ),
            ),
            # The check modes of the Python oracle programs (`tools/itl_oracle_checks.py`): the
            # refinements and the generated atan2 reverse corpus against their exact recomputation.
            # The atan2 check alone takes about 140 s of CPU, so the stage is here and not in `just pr`
            # (the trig, pow and pow2 checks run in the Python tests there, skipped visibly when
            # the corpus is missing). The corpus is required: this gate has fetched it.
            Stage(
                "INTERVAL: oracle checks",
                (sys.executable, "tools/itl_oracle_checks.py", "--require-corpus"),
            ),
            # The untimed differential stage of Interval against two oracles (tools/interval_diff.py): the integer oracle
            # decides every arithmetic row with nothing but CPython; MPFR decides all rows (exp and ln too) when its
            # headers are found, and the report names the oracles that ran and the rows not checked without it.
            Stage(
                "INTERVAL: interval against the oracles",
                (sys.executable, "tools/interval_diff.py", "run"),
            ),
        ],
        "elementary": [
            Stage(
                "ELEMENTARY: correctness and candidate workload",
                (
                    "sh",
                    "tools/run_moon_clean_exec.sh",
                    "test",
                    "-p",
                    "Luna-Flow/floating-tools/bench/binary",
                    "--target",
                    "native",
                    "--deny-warn",
                    "--frozen",
                    "--no-parallelize",
                ),
            ),
            Stage(
                "ELEMENTARY: immutable baseline mare_mark gate",
                (sys.executable, "tools/run_elementary_performance_gate.py"),
            ),
            Stage(
                "ELEMENTARY: candidate mare_mark workload",
                (sys.executable, "tools/benchmark.py", "elementary"),
            ),
        ],
    }
    if scope not in {"all", "quick"}:
        selected = suites[scope]
        stages = selected if isinstance(selected, list) else [selected]
        return [DEPENDENCY_STAGE, *stages]
    common_repository_stages = [
        DEPENDENCY_STAGE,
        Stage(
            "IMPORTS: package independence",
            (sys.executable, "tools/check_imports.py"),
        ),
        Stage(
            "INSTALL: version lines",
            (sys.executable, "tools/check_install_lines.py"),
        ),
        Stage(
            CONTEXTS_STAGE_NAME,
            (sys.executable, "tools/check_corpus_contexts.py"),
        ),
        Stage(
            ORACLES_STAGE_NAME,
            (sys.executable, "tools/check_test_oracles.py"),
        ),
        Stage(
            "FORMAT: MoonBit sources",
            (*(CHECKS_ENV if scope == "quick" else ()), "sh", "tools/run_moon_clean_exec.sh", "fmt", "--check"),
        ),
        Stage(
            PACKAGE_STAGE_NAME,
            (*(CHECKS_ENV if scope == "quick" else ()), sys.executable, "tools/check_package_contents.py", "--module", "all"),
        ),
        Stage(
            DOCS_STAGE_NAME,
            (sys.executable, "tools/run_docs.py", "--skip-package-tests"),
        ),
    ]
    if scope == "quick":
        repository_stages = [
            stage
            for stage in common_repository_stages
            if stage.name != DOCS_STAGE_NAME
        ]
        return assign_lanes([
            *repository_stages,
            Stage(
                OTHER_TARGETS_STAGE_NAME,
                (
                    *CHECKS_ENV,
                    "sh",
                    "tools/run_moon_clean_exec.sh",
                    "check",
                    "--deny-warn",
                    "--frozen",
                    "--target",
                    ",".join(target for target in SUPPORTED_TARGETS if target != "native"),
                ),
            ),
            Stage(
                "DOCS: manual quality",
                (sys.executable, "tools/run_docs.py", "--quality-only"),
            ),
            Stage(
                DOCS_EXAMPLES_STAGE_NAME,
                (
                    sys.executable,
                    "tools/run_docs.py",
                    "--examples-only",
                    "--skip-package-tests",
                ),
            ),
            # The native tests run as incremental units (`tools/native_units.py`: the same `moon test
            # --target native --deny-warn --frozen`, minus the packages whose key is in the ledger).
            Stage(
                "TEST: native",
                (sys.executable, "tools/native_units.py", "--jobs", str(jobs), *(() if reuse else ("--no-reuse",))),
            ),
            *[
                Stage(
                    f"TEST: {target}",
                    (
                        "sh",
                        "tools/run_moon_clean_exec.sh",
                        "test",
                        "--target",
                        target,
                        "--deny-warn",
                        "--frozen",
                        "--jobs",
                        str(jobs),
                    ),
                )
                for target in QUICK_TEST_TARGETS
            ],
            Stage(PANIC_STAGE_NAME, (*CHECKS_ENV, sys.executable, "tools/panic_tests.py", "--jobs", str(jobs))),
            Stage(
                IEEE_STAGE_NAME,
                (
                    sys.executable,
                    "tools/conformance.py",
                    "smoke",
                    "--backend",
                    "decimal",
                ),
            ),
            Stage(
                "TEST: Python tooling",
                # `unittest discover -s tools -p "*_test.py"` with a guard: the stage
                # fails if a test writes into the real repository (#417).
                (sys.executable, "tools/run_python_tests.py"),
            ),
            Stage(
                "SMOKE: DecimalGDA",
                (
                    sys.executable,
                    "tools/conformance.py",
                    "smoke",
                    "--backend",
                    "decimal_gda",
                ),
            ),
            Stage(
                "SMOKE: Binary",
                (
                    sys.executable,
                    "tools/conformance.py",
                    "smoke",
                    "--backend",
                    "binary",
                ),
            ),
            Stage(
                "SMOKE: Random differential",
                (sys.executable, "tools/random_differential.py", "smoke"),
            ),
            Stage(
                "SMOKE: Interval",
                (
                    sys.executable,
                    "tools/conformance.py",
                    "smoke",
                    "--backend",
                    "interval",
                    "--strict-supported",
                ),
            ),
            # The untimed probe of the external baseline (tools/external_baseline.py): builds the C harness
            # and compares the floating side with MPFR, MPFI and libmpdec on a few cases of each kind. It
            # skips itself where those libraries are not installed. Its own target directory, because the
            # release build of the benchmark package is not the one of the other stages.
            Stage(
                "SMOKE: External baseline",
                (
                    "env",
                    "CODEX_MOON_TARGET_DIR=_build/external-probe",
                    sys.executable,
                    "tools/external_baseline.py",
                    "probe",
                    "--skip-if-missing",
                    "--kinds",
                    "binary",
                    "decimal_gda",
                    "interval",
                    "decimal",
                    "--ops",
                    "add",
                    "sqrt",
                    "--binary-precisions",
                    "53",
                    "128",
                    "--decimal-digits",
                    "16",
                    "34",
                    "--out",
                    ".tmp/external-probe",
                ),
            ),
        ])
    repository_stages = [
        *common_repository_stages,
        *[
            Stage(
                f"CHECK: {target}",
                (
                    "sh",
                    "tools/run_moon_clean_exec.sh",
                    "check",
                    "--target",
                    target,
                    "--deny-warn",
                    "--frozen",
                ),
            )
            for target in SUPPORTED_TARGETS
            if target != "native"  # checked, with --deny-warn, by the dependency stage
        ],
    ]
    return [
        *repository_stages,
        Stage("INFO: generated interfaces", ("sh", "tools/run_moon_clean_exec.sh", "info")),
        *[
            Stage(
                f"TEST: {target}",
                (
                    "sh",
                    "tools/run_moon_clean_exec.sh",
                    "test",
                    "--target",
                    target,
                    "--deny-warn",
                    "--frozen",
                    "--jobs",
                    str(jobs),
                ),
            )
            for target in SUPPORTED_TARGETS
        ],
        *suites["decimal"],
        *suites["decimal_gda"],
        *suites["binary"],
        *suites["interval"],
    ]


class Children:
    """The stage processes that are running, so a failure can stop them."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._running: set[subprocess.Popen[str]] = set()

    def add(self, process: "subprocess.Popen[str]") -> None:
        with self._lock:
            self._running.add(process)

    def discard(self, process: "subprocess.Popen[str]") -> None:
        with self._lock:
            self._running.discard(process)

    def terminate(self) -> None:
        with self._lock:
            running = [process for process in self._running if process.poll() is None]
        for process in running:
            try:
                if os.name == "nt":
                    # A stage can launch moon and test runners through sh.
                    # Terminating just sh would leave its children running.
                    stopped = subprocess.run(
                        ["taskkill.exe", "/PID", str(process.pid), "/T", "/F"],
                        stdout=subprocess.DEVNULL,
                        stderr=subprocess.DEVNULL,
                    )
                    if stopped.returncode and process.poll() is None:
                        process.terminate()
                else:
                    os.killpg(process.pid, signal.SIGTERM)  # each stage is its own group
            except (ProcessLookupError, PermissionError):
                pass


def run_captured(stage: Stage, children: Children) -> Outcome:
    started = time.monotonic()
    process = subprocess.Popen(
        stage.command,
        cwd=REPO_ROOT,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        errors="replace",
        start_new_session=True,
    )
    children.add(process)
    try:
        output, _ = process.communicate()
    finally:
        children.discard(process)
    return Outcome(process.returncode, output, time.monotonic() - started)


def slow_stage_warning(stage: Stage, seconds: float) -> str | None:
    """The warning for a native test stage over the threshold, else None."""
    if stage.name != NATIVE_TEST_STAGE_NAME or seconds <= NATIVE_TEST_WARN_SECONDS:
        return None
    return (
        f"WARNING  {stage.name} took {format_duration(seconds)}, over the "
        f"{format_duration(NATIVE_TEST_WARN_SECONDS)} budget. List the slowest test "
        "files with: python3 tools/native_test_timing.py --top 20 "
        "(run it in a heavy slot), then slim the largest."
    )


def run_parallel(stages: list[Stage], console: Console) -> int:
    children = Children()
    started = time.monotonic()

    def report(stage: Stage, outcome: Outcome) -> None:
        # Called under the scheduler's lock: the output of a stage is written in
        # one piece, preceded by its name, so concurrent stages do not interleave.
        if outcome.output.strip():
            print(f"--- output of {stage.name} (lane {stage.lane})", file=console.stream)
            print(outcome.output.rstrip("\n"), file=console.stream, flush=True)
        console.status(
            outcome.returncode == 0,
            stage.name,
            f"{format_duration(outcome.seconds)}, lane {stage.lane}",
        )
        warning = slow_stage_warning(stage, outcome.seconds)
        if warning:
            print(warning, file=console.stream, flush=True)

    code, failed = execute(
        stages,
        lambda stage: run_captured(stage, children),  # type: ignore[arg-type]
        report,  # type: ignore[arg-type]
        cancel=children.terminate,
    )
    elapsed = format_duration(time.monotonic() - started)
    if failed is not None:
        console.status(False, "repository gate", f"{failed}, {elapsed}")
        return code or 1
    console.status(True, "repository gate", elapsed)
    return 0


def run(scope: str, jobs: int, dry_run: bool = False, reuse: bool = True) -> int:
    """Run the gate of a scope. One run per worktree (`tools/gate_lock.py`): a second run in the
    same worktree refuses at once; a `--dry-run` takes no lock."""
    if dry_run:
        return run_stages(scope, jobs, dry_run, reuse)
    return gate_lock.guarded(REPO_ROOT, f"run_ci.py {scope} {jobs}", lambda: run_stages(scope, jobs, dry_run, reuse))


def run_stages(scope: str, jobs: int, dry_run: bool, reuse: bool) -> int:
    stages = stages_for(scope, jobs, reuse)
    console = Console()
    console.heading("LUNAFLOW CI", f"scope={scope}, workers={jobs}")
    if dry_run:
        for stage in stages:
            print(f"{stage.name}: [{stage.lane}] " + " ".join(stage.command))
        return 0
    if len({stage.lane for stage in stages}) > 1:
        return run_parallel(stages, console)
    progress = Progress("repository gate", len(stages), console)
    started = time.monotonic()
    completed = 0
    for stage in stages:
        progress.update(completed, stage.name)
        progress.pause()
        stage_started = time.monotonic()
        result = subprocess.run(stage.command, cwd=REPO_ROOT)
        elapsed = format_duration(time.monotonic() - stage_started)
        if result.returncode != 0:
            progress.finish(False, f"{stage.name}, {elapsed}")
            return result.returncode
        console.status(True, stage.name, elapsed)
        warning = slow_stage_warning(stage, time.monotonic() - stage_started)
        if warning:
            print(warning, file=console.stream, flush=True)
        completed += 1
        progress.update(completed, stage.name)
    progress.finish(True, format_duration(time.monotonic() - started))
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Run LunaFlow repository CI gates")
    parser.add_argument(
        "scope",
        choices=(
            "all",
            "quick",
            "decimal",
            "decimal_gda",
            "binary",
            "interval",
            "elementary",
        ),
    )
    parser.add_argument("jobs", nargs="?", type=int, default=DEFAULT_JOBS)
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument(
        "--no-reuse",
        action="store_true",
        help="run every incremental unit of the quick gate (the native test units); the results are still recorded",
    )
    args = parser.parse_args(argv)
    if args.jobs <= 0:
        parser.error("jobs must be positive")
    return run(args.scope, args.jobs, args.dry_run, not args.no_reuse)


if __name__ == "__main__":
    raise SystemExit(main())
