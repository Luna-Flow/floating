# consistency design

## Design goal

`floating` has four numeric cores with overlapping claims: a binary value
converted to a decimal and back must denote the same rational number; the
checked wrappers must give the same values as the cores; an interval must
enclose the exact result of the scalar operation. A package's own tests see one package;
cross-package tests placed there would add test-only dependencies between the
cores. `consistency` is the one place where these cross-package laws are
written down and executed.

## Mathematical background

Every finite value of every core denotes a rational number. Let
$\llbracket\cdot\rrbracket$ map a value to $\mathbb{Q}$ (implemented by
`semantic`, with `ExactRational` as canonical form). The laws the suite
checks have three shapes:

- **Agreement:** for values $x$ of package $A$ and $y$ of package $B$ that
  represent the same input, $\llbracket f_A(x) \rrbracket =
  \llbracket f_B(y) \rrbracket$ when both operations are exact, and the
  results are the two packages' roundings of the same real otherwise.
- **Exact oracles:** an operation equals a `BigInt` or rational
  computation.
- **Enclosure:** for an interval operation $F$ and a point operation $f$,
  $x \in X \Rightarrow f(x) \in F(X)$, and enclosure relations behave as
  partial orders rather than total orders.

Representation laws are checked as well: GDA results keep the right cohort,
signed zero and NaN payload; interchange encodings round-trip bit for bit.

## Design decisions

### Test dependencies

The package has no source files besides tests. White-box tests check
cross-package laws. The native Chebyshev benchmark uses separate test
imports for Maremark and the public operations. It reports endpoints
before timing so the widths can be compared independently of elapsed time.

### Fixed witnesses from official corpora

Many decimal tests use rows of the official decTest suite as named
witnesses. They pin the exact cases that once disagreed between packages,
in-process and without the corpus download.

### Oracles over expectations

Where possible a test computes the expected result independently (with
`BigInt` or `semantic`) instead of hard-coding output strings, so
a law stays meaningful when formatting changes.

## Correctness and invariants

- A passing run shows that each stated law holds on its witnesses; it is
  finite evidence, not a proof for all inputs.
- Correctness tests are deterministic. The native-only
  `context_vectors_wbtest.mbt` reads `testdata/context_vectors.txt`.
  The Chebyshev endpoint checks run on every supported target.

## Alternatives rejected

- **Putting cross-package tests into each package.** It would create
  test-only dependency cycles between the cores.
- **Property-based random testing only.** Random inputs rarely hit cohort
  boundaries and ties; fixed witnesses do.

## Boundaries

- No public API and no runtime code.
- Conformance frontends own external corpora. The optional Chebyshev
  benchmark checks repeatability. The independent endpoint tests and
  rational certificates check the mathematical bounds.
