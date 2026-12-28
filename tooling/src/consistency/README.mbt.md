# `consistency`

Cross-package laws and API audits. The deterministic white-box tests cover
relationships among the library packages. This package exports no stable
application API.

## Run the tests

From the workspace root, run the native consistency suite and the independent
rational checks for the experimental Chebyshev bounds.

```sh
moon test tooling/src/consistency --target native --frozen
python3 tools/chebyshev_bounds_test.py
```

## Compare the Chebyshev packages

The optional native Maremark experiment uses `CHEBYSHEV_BENCH=probe` to
print the endpoint pairs and compile the benchmark plans. Set it to `run`
to record timings as well. Ordinary test runs skip the benchmarks.

```sh
CHEBYSHEV_BENCH=probe moon test --release --target native --frozen \
  --include-skipped --no-parallelize tooling/src/consistency/chebyshev_bench_async_test.mbt
CHEBYSHEV_BENCH=run moon test --release --target native --frozen \
  --include-skipped --no-parallelize tooling/src/consistency/chebyshev_bench_async_test.mbt
```

The `UInt64` cases exercise both functions at 53 and 128 bits around the
switches and near the largest input. The wide cases use `assume_rh` at 53 bits
and at the input bit length. Both functions share this wide path, so the
experiment times just `chebyshev_psi_coeff`.

`CHEBYSHEV_BOUNDS=` lines report case, implementation, input (or input bit
length), lower endpoint and upper endpoint separated by `|`. The benchmark
prints them before timing. Parse `MAREMARK_JSONL=` lines separately and keep
the implementation and the scale when comparing observations. The two
packages can produce different widths. For correctness checks, run the
tests in `library/src/experimental/non_rh` and `library/src/experimental/assume_rh`.

## Compare mixed-precision division

`ASSUME_RH_DIV_BENCH=probe` checks the stable and experimental binary
quotients and flags at 53 bits. Set it to `run` for native timings.
Each 256-, 2048- and 8192-bit group includes three pseudorandom pairs
and a pair that differs only in bit 1. The latter forces ordinary
division after the leading-word test. Compare observations for the
same input and keep these fallback cases separate.

```sh
ASSUME_RH_DIV_BENCH=probe moon test --release --target native --frozen \
  --include-skipped --no-parallelize tooling/src/consistency/division_bench_async_test.mbt
ASSUME_RH_DIV_BENCH=run moon test --release --target native --frozen \
  --include-skipped --no-parallelize tooling/src/consistency/division_bench_async_test.mbt
```
