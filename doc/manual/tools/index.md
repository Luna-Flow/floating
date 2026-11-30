# The floating-tools module

`Luna-Flow/floating-tools` (directory `tooling/`, versioned with the library) holds the developer tools of the repository: the benchmarks, the corpus frontends and command-line programs that run the conformance suites, the seeded random differential harness against MPFR and libmpdec, a small numeric-expression syntax, and the documentation examples that keep the manual compiling. It imports the library of its own version. See the [architecture](../architecture.md) for how the two modules divide the layers.

## Pages

Every package of the module has an API reference, a tutorial and a design page, in the chapters [`tools/api/`](api/numeric_expr.md), [`tools/tutorial/`](tutorial/numeric_expr.md) and [`tools/design/`](design/numeric_expr.md). The chapters `api/`, `tutorial/` and `design/` of the manual hold only the packages of the library.

## Running the gates

`just docs` checks the manual (`tools/doc_quality.py`) and runs the documentation examples. `just pr` runs the quick pull-request gate and `just ci` runs all checks, tests and authoritative suites; see [verification](../verification.md) for what each gate covers.
