# floating

[![Maintainer](https://img.shields.io/badge/Maintainer-KCN--judu-violet)](https://github.com/KCN-judu)
[![License](https://img.shields.io/badge/License-Apache--2.0-blue)](./LICENSE)

Arbitrary-precision binary, decimal, General Decimal Arithmetic and interval
arithmetic for MoonBit, with explicit numeric semantics. This repository is a
`moon.work` workspace of two modules, the manual that covers both, the pinned
conformance corpora and the scripts of the gates.

[Version 0.12.3](./library/CHANGELOG.md) fixes 53-bit binary rounding when
the host changes its rounding mode and preserves the requested precision
on tiny decimal quotients. It also reduces work in high-precision products,
division and interval arithmetic. Rebuild native callers after upgrading.

Use `moon add Luna-Flow/floating@0.12.3` for the library or
`moon add Luna-Flow/floating-tools@0.12.3` for the developer tools.

| Directory | What it holds |
| --- | --- |
| [`library/`](./library/README.md) | the published module `Luna-Flow/floating`: the numeric packages, its README, LICENSE and CHANGELOG |
| [`tooling/`](./tooling/moon.mod) | the module `Luna-Flow/floating-tools`, versioned with the library: benchmarks, command-line programs, the differential harness, corpus frontends and the documentation examples |
| [`doc/manual`](./doc/manual/index.md) | one manual for both modules (English source; Chinese and Japanese catalogs in `doc/locale`), also published at <https://lunaflow.cn/en/floating/> |
| [`testdata/`](./testdata/) | pinned corpora and expected values, documented per directory |
| [`tools/`](./tools/) | the Python and shell scripts of the gates, generators and checks |
| [`.github/`](./.github/workflows) | CI, nightly, docs and publish workflows |

Start with the [library README](./library/README.md) to use the package, with the
[manual](./doc/manual/index.md) to learn it and with [CONTRIBUTING](./CONTRIBUTING.md)
to work on it. Release history is in [library/CHANGELOG.md](./library/CHANGELOG.md).

## Development

The repository uses [`just`](https://github.com/casey/just) as its task runner.
Every `moon` command run at the root acts on both modules; `-p <package>` or a
path such as `library/src/binary` narrows it.

```bash
just pr 8                    # pull-request gate
just fmt                     # format MoonBit sources
just docs                    # manual checks and documentation examples
just gate binary 8           # TestFloat and MPFR
just gate decimal 8          # IEEE decimal vectors
just gate decimal_gda 8      # GDA decTest corpora
just gate interval 8         # strict ITF1788
just ci 8                    # everything, before a release
```

Smoke fixtures, plans, pinned corpora, targets and phases go through one entry
point:

```bash
just conformance smoke binary
just conformance run decimal --run-target native --run-target wasm
just conformance run interval --phase trigonometric --strict-supported
```

Corpus provenance and options are described in
[`testdata/binary`](./testdata/binary/README.md),
[`testdata/decimal`](./testdata/decimal/README.md) (IEEE 754),
[`testdata/decimal_gda`](./testdata/decimal_gda/README.md) (GDA) and
[`testdata/interval`](./testdata/interval/README.md).

## Native builds

For `--target native --release` builds that generate C, we recommend GCC
where supported, especially on Linux x86-64. On Windows, use an MSVC-compatible
toolchain with C++ tools and the Windows SDK. See
[native builds and debugging](./doc/manual/getting_started.md#native-builds-and-debugging)
to check the compiler and try direct object generation in debug builds.

## License

Apache-2.0. See [LICENSE](./LICENSE).
