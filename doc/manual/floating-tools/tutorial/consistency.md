# consistency tutorial

The goal of this page is to show maintainers how to run the cross-package
consistency tests and how to add a new law when a change touches more than one
numeric package.

| I want to | Use |
| --- | --- |
| run the whole suite | [the quick start command](#quick-start) |
| run one test | [`--filter`](#run-one-test) |
| compare Chebyshev bounds | [the optional native benchmark](#compare-chebyshev-bounds) |
| add a law that spans packages | [a white-box test](#add-a-cross-package-law) |
| decide whether a test belongs here | [the placement rule](#decide-where-a-test-belongs) |

## Quick start

There is nothing to install or import: the package is part of the
repository's test suite. Run it from the repository root (the wrapper keeps
the build directory clean):

```bash
sh tools/run_moon_clean_exec.sh test -p Luna-Flow/floating-tools/consistency --target native
```

A passing run ends with `passed: N, failed: 0`. The ordinary suite is
part of `just pr`. The performance experiments require an explicit opt-in.

## Everyday tasks

### Run one test

```bash
sh tools/run_moon_clean_exec.sh test -p Luna-Flow/floating-tools/consistency \
  --filter "decimal quantize*"
```

### Compare Chebyshev bounds

Run the independent certificates and print the endpoint pairs before
measuring the two experimental packages.

```bash
python3 tools/chebyshev_bounds_test.py
CHEBYSHEV_BENCH=probe moon test --release --target native --frozen \
  --include-skipped --no-parallelize tooling/src/consistency/chebyshev_bench_async_test.mbt
```

Change `probe` to `run` for Maremark timing. The `CHEBYSHEV_BOUNDS=` lines
give the case, implementation, argument or bit length and two hexadecimal
endpoints. Compare the `MAREMARK_JSONL=` measurements at matching scales
and precisions. Only `assume_rh` accepts inputs wider than 64 bits.

The timed callback returns the method index with the interval. This small cost applies to every implementation. Validation compares the endpoints and precision with a separate call to the same method on the same input. The independent certificates and endpoint tests check the mathematical bounds.

### Compare mixed-precision division

The native division benchmark compares `Binary::div_ctx` with
`@assume_rh.div_ctx`. At each input width it checks three pseudorandom
pairs and one pair whose leading words agree. Both methods must produce
the same 53-bit result and flags. Set `ASSUME_RH_DIV_BENCH` to `probe`
to check the inputs or `run` to measure both methods.

```sh
ASSUME_RH_DIV_BENCH=probe moon test --release --target native --frozen \
  --include-skipped --no-parallelize tooling/src/consistency/division_bench_async_test.mbt
```

### Add a cross-package law

Write a white-box test in `core_wbtest.mbt` (arithmetic laws) or
`api_audit_wbtest.mbt` (observable API behaviour). State the law against an
exact oracle whenever possible:

```moonbit
///|
test "binary addition of small dyadics is exact" {
  let a = @binary.Binary::from_int(3)
  let b = @binary.Binary::from_int(5)
  let sum = @semantic.SemanticScalar::from_binary(a + b)
  let exact = @semantic.SemanticScalar::from_binary(
    @binary.Binary::from_int(8),
  )
  assert_true(sum == exact)
}
```

Use official decTest rows as fixed witnesses when you test GDA cohort or
flag rules, and quote the row id in the test name.

### Decide where a test belongs

A law about one package goes into that package's own tests. A test belongs
here when it needs two or more packages, or an oracle such as `semantic` exact rationals.

## Going further

- The conformance corpora ([verification](../../conformance/index.md)) check each
  core against external references; this suite checks the cores against each
  other and against exact arithmetic.

## Common pitfalls

- **Run from a workspace.** The package imports sibling Luna-Flow modules;
  use the repository wrapper or a workspace that resolves them.
- **Keep tests deterministic.** Use fixed seeds and explicit contexts; no
  test may depend on timing or the target's `Double` formatting.

## Next steps

- [consistency API](../api/consistency.md) for the file layout.
- [consistency design](../design/consistency.md) for what the suite proves.
