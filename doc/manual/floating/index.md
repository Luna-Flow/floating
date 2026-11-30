# floating

`Luna-Flow/floating` (directory `library/`) is the library of the repository: binary, IEEE decimal, General Decimal Arithmetic and interval arithmetic, the checked wrappers, the shared vocabulary `def` and the `internal` helpers. It depends on `Luna-Flow/arithmetic` and `Luna-Flow/luna-generic` only. See the [architecture](../architecture.md) for how the two modules divide the layers.

## Pages

Every package of the module has an API reference, a tutorial and a design page, in the chapters [`api/`](api/binary.md), [`tutorial/`](tutorial/binary.md) and [`design/`](design/binary.md) of this directory. The package map in the [manual overview](../index.md) lists every page.

## Evidence

The four numerical cores also have a conformance page and a performance page. These chapters stay at the root of the manual because they record evidence about the library (the claims it makes and the measurements of it), produced with the help of the tools module, and are not part of the three chapters of one module: see [conformance](../conformance/index.md) and [performance](../performance/index.md).

## The other module

The developer tools of the repository are the module `Luna-Flow/floating-tools`; its pages are in [floating-tools](../floating-tools/index.md).
