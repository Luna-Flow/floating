# floating

This manual documents the `main` branch of `Luna-Flow/floating`, which builds
on the latest published stable release, `0.12.0`; the changes since that release are listed in the
changelog.

## Overview

`floating` is arbitrary-precision floating-point arithmetic for MoonBit:
binary values with IEEE 754 semantics at any precision, IEEE 754 and General
Decimal Arithmetic decimals, and certified interval arithmetic
following IEEE 1788. Precision, rounding, exponent range, special values,
status flags, traps and enclosures are explicit values in every API rather
than hidden global state.

The library is built around three contracts:

- A rounded operation computes the exact real result and rounds it once, so
  the error of one step is at most one unit in the last place, and at most
  half of one under round-to-nearest.
- A decimal keeps its quantum: `1.20` and `1.2` are equal numbers with
  different exponents, and every operation states which exponent it prefers.
- An interval operation returns a set that contains every exact result of
  its operands, so a chain of interval operations encloses the exact value of
  the whole expression.

## Install

```bash
moon add Luna-Flow/floating@0.12.0
```

Then import the packages you need in your `moon.pkg`:

```moonbit nocheck
import {
  "Luna-Flow/floating/binary",
}
```

The module needs the MoonBit toolchain 0.10.20 or later (`moonc` ≥ 0.10.20). It
depends on `Luna-Flow/arithmetic` (rounding modes, contexts, checked and
contextual traits) and `Luna-Flow/luna-generic` (algebraic traits); add
`Luna-Flow/arithmetic` yourself when you name its types.
[Getting started](getting_started.md) walks through the first program.

## Modules

The repository is a workspace of two modules. `Luna-Flow/floating` (directory
`library/`) is the library: the numerical cores, the checked wrappers, `def`,
and the `internal` helpers. `Luna-Flow/floating-tools`
(directory `tooling/`, versioned with the library) holds the developer tools:
expressions and corpus frontends, the conformance command line, the
differential harness, the benchmarks and the documentation examples. The
sections below say which module a package belongs to; their package names are
import paths below the module name, so `binary` is
`Luna-Flow/floating/binary` and `frontend/gda_expr` is
`Luna-Flow/floating-tools/frontend/gda_expr`.

## Pages

Each documented package has a tutorial (how to use it), an API reference
(what you can call) and a design page (why it works this way). The four
numerical cores also have a conformance page (which standard behaviour is
verified, and how) and a performance page (measurements and their method).

### Numerical cores

| Part | Tutorial | API | Design | Evidence |
| --- | --- | --- | --- | --- |
| `binary`: binary floating point, IEEE 754 binary operations, binary16/32/64/128 interchange | [tutorial](tutorial/binary.md) | [API](api/binary.md) | [design](design/binary.md) | [conformance](conformance/binary.md), [performance](performance/binary.md) |
| `decimal`: IEEE 754 decimal with per-operation flags and DPD/BID interchange | [tutorial](tutorial/decimal.md) | [API](api/decimal.md) | [design](design/decimal.md) | [conformance](conformance/decimal.md), [performance](performance/decimal.md) |
| `decimal_gda`: General Decimal Arithmetic with sticky status and traps | [tutorial](tutorial/decimal_gda.md) | [API](api/decimal_gda.md) | [design](design/decimal_gda.md) | [conformance](conformance/decimal_gda.md), [performance](performance/decimal_gda.md) |
| `interval`: outward-rounded bare and decorated intervals (IEEE 1788) | [tutorial](tutorial/interval.md) | [API](api/interval.md) | [design](design/interval.md) | [conformance](conformance/interval.md), [performance](performance/interval.md) |

### Composition and shared vocabulary

| Part | Tutorial | API | Design |
| --- | --- | --- | --- |
| `def`: `Sign`, `PartialOrder`, the `Floating` trait, re-exported `arithmetic` types | [tutorial](tutorial/def.md) | [API](api/def.md) | [design](design/def.md) |
| `binary_checked`: binary pipelines that stop at the first error | [tutorial](tutorial/binary_checked.md) | [API](api/binary_checked.md) | [design](design/binary_checked.md) |
| `decimal_checked`: IEEE decimal pipelines that accumulate flags | [tutorial](tutorial/decimal_checked.md) | [API](api/decimal_checked.md) | [design](design/decimal_checked.md) |
| `decimal_gda_checked`: GDA pipelines that thread status and stop at traps | [tutorial](tutorial/decimal_gda_checked.md) | [API](api/decimal_gda_checked.md) | [design](design/decimal_gda_checked.md) |
| `interval_checked`: interval pipelines that stop at the first error | [tutorial](tutorial/interval_checked.md) | [API](api/interval_checked.md) | [design](design/interval_checked.md) |

### Library infrastructure

| Part | Tutorial | API | Design |
| --- | --- | --- | --- |
| `internal`: big-integer, parsing, normalization and rounding helpers, dyadic enclosures | [tutorial](tutorial/internal.md) | [API](api/internal.md) | [design](design/internal.md) |
| `internal/decimal_kernel`: exact integer arithmetic on decimal coefficients, shared by `decimal` and `decimal_gda` | [tutorial](tutorial/internal/decimal_kernel.md) | [API](api/internal/decimal_kernel.md) | [design](design/internal/decimal_kernel.md) |
| `internal/binary_kernel`: exact integer arithmetic on the coefficients of `binary` | [tutorial](tutorial/internal/binary_kernel.md) | [API](api/internal/binary_kernel.md) | [design](design/internal/binary_kernel.md) |

### Tools module: expressions and corpus frontends

The pages of the packages below live under [`tools/`](tools/index.md): the
chapters `api/`, `tutorial/` and `design/` of the manual hold only the
packages of the library.

| Part | Tutorial | API | Design |
| --- | --- | --- | --- |
| `numeric_expr`: host-independent numeric expression syntax and evaluation | [tutorial](tools/tutorial/numeric_expr.md) | [API](tools/api/numeric_expr.md) | [design](tools/design/numeric_expr.md) |
| `frontend/gda_expr`: parse and execute GDA `.decTest` files | [tutorial](tools/tutorial/frontend/gda_expr.md) | [API](tools/api/frontend/gda_expr.md) | [design](tools/design/frontend/gda_expr.md) |
| `frontend/itl_expr`: parse and execute ITF1788 interval test rows | [tutorial](tools/tutorial/frontend/itl_expr.md) | [API](tools/api/frontend/itl_expr.md) | [design](tools/design/frontend/itl_expr.md) |
| `frontend/mpfr_expr`: parse and execute pinned MPFR witnesses | [tutorial](tools/tutorial/frontend/mpfr_expr.md) | [API](tools/api/frontend/mpfr_expr.md) | [design](tools/design/frontend/mpfr_expr.md) |
| `frontend/testfloat_expr`: parse and execute Berkeley TestFloat vectors | [tutorial](tools/tutorial/frontend/testfloat_expr.md) | [API](tools/api/frontend/testfloat_expr.md) | [design](tools/design/frontend/testfloat_expr.md) |

### Tools module: conformance command line

| Part | Tutorial | API | Design |
| --- | --- | --- | --- |
| `cli`: native dispatcher for the four conformance backends | [tutorial](tools/tutorial/cli.md) | [API](tools/api/cli.md) | [design](tools/design/cli.md) |
| `cli/dispatch`: the argument scanning and exit code of `cli`, as a library | [tutorial](tools/tutorial/cli/dispatch.md) | [API](tools/api/cli/dispatch.md) | [design](tools/design/cli/dispatch.md) |
| `cli/gda_expr_cli`: file and output adapter for `.decTest` runs | [tutorial](tools/tutorial/cli/gda_expr_cli.md) | [API](tools/api/cli/gda_expr_cli.md) | [design](tools/design/cli/gda_expr_cli.md) |
| `cli/itl_expr_cli`: file and JSON adapter for ITF1788 runs | [tutorial](tools/tutorial/cli/itl_expr_cli.md) | [API](tools/api/cli/itl_expr_cli.md) | [design](tools/design/cli/itl_expr_cli.md) |
| `cli/mpfr_expr_cli`: command adapter for MPFR witness runs | [tutorial](tools/tutorial/cli/mpfr_expr_cli.md) | [API](tools/api/cli/mpfr_expr_cli.md) | [design](tools/design/cli/mpfr_expr_cli.md) |
| `cli/testfloat_expr_cli`: command adapter for TestFloat runs | [tutorial](tools/tutorial/cli/testfloat_expr_cli.md) | [API](tools/api/cli/testfloat_expr_cli.md) | [design](tools/design/cli/testfloat_expr_cli.md) |
| `differential`: seeded random differential harness against MPFR and libmpdec | [tutorial](tools/tutorial/differential.md) | [API](tools/api/differential.md) | [design](tools/design/differential.md) |
| `differential/harness`: the batches, specification and `run` of `differential`, as a library | [tutorial](tools/tutorial/differential/harness.md) | [API](tools/api/differential/harness.md) | [design](tools/design/differential/harness.md) |
| `differential/interval_mpfr`: the untimed differential stage of `Interval` against MPFR | [tutorial](tools/tutorial/differential/interval_mpfr.md) | [API](tools/api/differential/interval_mpfr.md) | [design](tools/design/differential/interval_mpfr.md) |

### Tools module: infrastructure and evidence

| Part | Tutorial | API | Design |
| --- | --- | --- | --- |
| `internal/conformance`: source locations, deterministic shards, case dispositions and summaries | [tutorial](tools/tutorial/internal/conformance.md) | [API](tools/api/internal/conformance.md) | [design](tools/design/internal/conformance.md) |
| `internal/runner_cli`: shared command-line options, files, diagnostics and JSON | [tutorial](tools/tutorial/internal/runner_cli.md) | [API](tools/api/internal/runner_cli.md) | [design](tools/design/internal/runner_cli.md) |
| `semantic`: exact, representation-independent projection for comparisons across packages | [tutorial](tools/tutorial/semantic.md) | [API](tools/api/semantic.md) | [design](tools/design/semantic.md) |
| `consistency`: white-box cross-package laws and API audits | [tutorial](tools/tutorial/consistency.md) | [API](tools/api/consistency.md) | [design](tools/design/consistency.md) |
| `doc_examples`: executable documentation examples run by `just docs` | [tutorial](tools/tutorial/doc_examples.md) | [API](tools/api/doc_examples.md) | [design](tools/design/doc_examples.md) |
| `bench`: shared Maremark benchmark infrastructure | [tutorial](tools/tutorial/bench.md) | [API](tools/api/bench.md) | [design](tools/design/bench.md) |
| `bench/binary`: binary arithmetic and elementary-function benchmarks | [tutorial](tools/tutorial/bench/binary.md) | [API](tools/api/bench/binary.md) | [design](tools/design/bench/binary.md) |
| `bench/decimal`: IEEE decimal benchmarks | [tutorial](tools/tutorial/bench/decimal.md) | [API](tools/api/bench/decimal.md) | [design](tools/design/bench/decimal.md) |
| `bench/decimal_gda`: GDA decimal benchmarks | [tutorial](tools/tutorial/bench/decimal_gda.md) | [API](tools/api/bench/decimal_gda.md) | [design](tools/design/bench/decimal_gda.md) |
| `bench/interval`: interval arithmetic benchmarks | [tutorial](tools/tutorial/bench/interval.md) | [API](tools/api/bench/interval.md) | [design](tools/design/bench/interval.md) |
| `bench/external`: timing against MPFR and libmpdec on shared operands | [tutorial](tools/tutorial/bench/external.md) | [API](tools/api/bench/external.md) | [design](tools/design/bench/external.md), [performance](performance/bench/external.md) |

### Guides

| Guide | Read it for |
| --- | --- |
| [Getting started](getting_started.md) | choosing a package, installing, first values, contexts and failure models |
| [Numeric semantics](numeric_semantics.md) | the shared vocabulary: exact value and rounded result, rounding functions, ulp and unit roundoff, flags, quantum, signed zero, NaN, enclosures |
| [Architecture](architecture.md) | package layers, the numeric core pipeline, certified elementary functions, invariants |
| [The tools module](tools/index.md) | what `Luna-Flow/floating-tools` holds and where its package pages are |
| [Verification](tools/verification.md) | the gates, CI and how to reproduce a result |
| [Conformance](conformance/index.md) | the published claims and how far they are checked, the implementation-defined choices, the known gaps and the checklist |
| [Performance audit](performance_audit.md) | proofs and evidence for the optimized arithmetic paths |
| [External baseline](performance/bench/external.md) | `floating` timed against MPFR and libmpdec: method, machine, ratios |
| [Repository conventions](conventions.md) | documentation rules and the review checklist |

The application surface is the numerical cores, `def` and the checked
wrappers; `semantic` and `numeric_expr` are provisional integration surfaces.
The other packages publish interfaces because repository tools compose them,
and their design pages state narrower stability promises.

## Exported types

### Binary floating point (`binary`)

- Values: `Binary` (signed dyadic number with a precision, signed zeros,
  infinities and NaNs with payloads) and its exact coefficient `BinCoeff`
- Contexts and status: `BinaryContext`, `BinaryRoundingMode`,
  `TininessDetection`, `BinaryFlags`
- Interchange: `BinaryInterchange`, `BinaryInterchangeFormat` (binary16, 32,
  64, 128 and wider)
- Limits: `binary_value_e_min`, `binary_value_e_max`,
  `binary_precision_max`

### Decimal floating point (`decimal`, `decimal_gda`)

- IEEE 754 decimal: `Decimal`, `DecimalContext`, `DecimalRoundingMode`,
  `DecimalFlags`, and the
  DPD/BID interchange types `DecimalInterchange`,
  `DecimalInterchangeFormat`, `DecimalInterchangeEncoding`
- General Decimal Arithmetic: `Decimal`, `GdaContext`, `GdaRoundingMode`,
  `GdaFlags`, `GdaSignal`, `GdaTrapSet`, `GdaOutcome`, `GdaInterchange`,
  `GdaInterchangeFormat`, and one free function per GDA operation (`add`,
  `divide`, `quantize`, `power`, ...)

### Intervals (`interval`)

- `Interval` (bare interval), `DecoratedInterval` with its `Decoration`,
  `OverlapState`
- `IntervalContext` and `IntervalFlags` for intervals in a target format

### Pipelines and shared vocabulary

- Checked wrappers: `BinaryChecked`, `DecimalChecked`, `GdaDecimalChecked`,
  `IntervalChecked`
- `def`: `Sign`, `PartialOrder`, the `Floating` trait, `is_finite`,
  `is_infinite`, `is_nan`, `is_zero`, and the re-exported `RoundingMode`,
  `ArithmeticContext` and `ArithmeticError` of `Luna-Flow/arithmetic`
- `semantic`: `ExactRational`, `SemanticScalar`, `SemanticInterval`,
  `SemanticResult`, `SemanticError`
- `numeric_expr`: `Expr`, `Literal`, `Operation`, `SourceSpan`, `EvalError`
  and `evaluate`

## Where to read next

- **New to the library.** Read [getting started](getting_started.md), then
  the tutorial of the package you chose, for example the
  [`binary` tutorial](tutorial/binary.md) or the
  [`decimal` tutorial](tutorial/decimal.md). Keep
  [numeric semantics](numeric_semantics.md) open for the vocabulary.
- **Using it in an application or library.** Read
  [numeric semantics](numeric_semantics.md) once, then work from the API
  pages of your packages. Before you rely on a standard behaviour, check the
  matching conformance page; for pipelines, read the tutorial of the checked
  wrapper.
- **Contributing.** Read [architecture](architecture.md),
  [verification](tools/verification.md) and the
  [repository conventions](conventions.md), then the design page of the
  package you change. Changes to an optimized path also need the
  [performance audit](performance_audit.md) and the package's performance
  page.

## Evidence snapshot

- The pinned GDA `official` corpus passes **64,986/64,986 legal executable
  scalar rows**, and `official0` passes 16,124/16,124. The 141 `#` placeholder
  or non-scalar rows are diagnostic exclusions.
- The binary TestFloat level-1 matrix passes 254,227,872 vectors across
  binary16/32/64/128, including fused multiply-add, remainder, round to
  integral, integer conversions and the comparison predicates, plus pinned
  MPFR square-root and elementary-function witnesses.
- The strict ITF1788 aggregate passes 6,632/6,632 selected interval cases.
- The IEEE decimal gate covers decimal32/64/128 DPD and BID encodings, flags
  and arithmetic on four targets.

These finite results do not imply support for every operation, every future
corpus revision or every real input. Read the conformance page of a package
before turning a result into a compatibility claim.

## Validation

Recommended checks before a release, from the repository root:

```bash
moon check
moon test
just docs      # manual structure, links, API snapshots and examples
just pr 8      # the fast pull-request gate
just ci 8      # every gate, including the pinned conformance corpora
```

[Verification](tools/verification.md) explains each gate and how to reproduce a
published result.

`pkg.generated.mbti` defines what is public, and source and tests define
behaviour; if a page and the generated interface disagree, the interface wins.
