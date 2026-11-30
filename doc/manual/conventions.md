# Repository conventions

These rules add to the Luna-Flow documentation standard for `floating`; they
never relax it. The manual describes the implementation on the current branch.
The current version is **`0.12.0`**, the version in `library/moon.mod` and `tooling/moon.mod` (the latest stable release of this repository; the registry lists it once it is published).

## Chapters and guides

Every package has one page per chapter, named after its package path below the source root of its module and kept in the directory of that module (see Module directories):

1. **API reference (`api/<package>.md`)**, titled `# <package> API`, starts
   with `## Purpose` and `## Importing` (the `moon.pkg` import and the aliases
   the examples use), then lists every public item of `pkg.generated.mbti`
   under a heading that names it in code, grouped by purpose: the first
   sentence says what the item does, an `mbti` block gives the signature,
   and the text states its laws and edge behaviour (errors, flags, NaN,
   signed zero, overflow), with a small `test` example for the important
   items. Closely related items may share one heading.
2. **Tutorial (`tutorial/<package>.md`)**, titled `# <package> tutorial`,
   states its goal in the first paragraph, maps tasks to items in an
   `| I want to | Use |` table, and continues with `## Quick start`,
   `## Everyday tasks`, `## Going further`, `## Common pitfalls` and
   `## Next steps`. Its examples are complete and compile.
3. **Design (`design/<package>.md`)**, titled `# <package> design`, explains
   the goal, the representation, the mathematics with its derivations, the
   invariants and the decisions taken, lists the alternatives rejected, and
   ends with `## Boundaries`.

The four numerical cores, `binary`, `decimal`, `decimal_gda` and
`interval`, have two more chapters, as the standard allows:

4. **Conformance (`conformance/<package>.md`)** states a pinned, finite
   evidence claim and its exclusions.
5. **Performance (`performance/<package>.md`)** records reproducible
   measurements and target-specific dispatch evidence without making API
   promises. The page `performance/external.md` is the evidence page of the
   package `bench/external` (the baseline against MPFR and libmpdec) and sits in
   this chapter, not under `floating-tools/`.

The guides are fixed by `tools/doc_quality.py`: `index.md` (overview and
package map), `getting_started.md` (package choice and first steps),
`numeric_semantics.md` (shared numerical vocabulary), `architecture.md`
(layers and responsibilities), `conformance/index.md` (published claims, implementation-defined choices, known gaps and the conformance checklist), `floating-tools/verification.md` (how the repository verifies itself: the gates, CI, incremental verification, triage and the release gate), `performance/index.md` (the method of the measurements and the limits of their claims),
this page, and `floating/index.md` and `floating-tools/index.md` for the two modules. Do not add or rename guides
without updating that list.

An `index.md` inside a chapter directory is a guide of that chapter, not a package page: it states what the chapter as a whole claims or covers, it is listed in `tools/doc_quality.py` with the guides, and the checks that match a page to a package skip it. `conformance/index.md` and `performance/index.md` are such pages.

## Module directories

A repository with several modules gives each module a directory under `doc/manual` named like the module without the organisation; the chapters `api/`, `tutorial/` and `design/` of the directory hold only the packages of the module, and its `index.md` is titled with the module name. A package page is named relative to the source root of its module. This repository has two modules: `floating/` for `Luna-Flow/floating` (`library/src`) and `floating-tools/` for `Luna-Flow/floating-tools` (`tooling/src`). `floating/index.md` and `floating-tools/index.md` introduce the modules and are guides that `tools/doc_quality.py` lists. `conformance/` and `performance/` stay at the root of the manual: they record evidence about the library (the claims it makes and the measurements of it), produced with the help of the tools module, and are not part of the three chapters of one module.

`library/README.md` positions the current release and points into the manual.
`library/CHANGELOG.md` owns release history and migration notes.

## Package pages

- Mirror every `moon.pkg`: the package in `library/src/<path>/moon.pkg` is
  documented in `floating/api/<path>.md`, `floating/tutorial/<path>.md` and
  `floating/design/<path>.md`; the package in `tooling/src/<path>/moon.pkg` is
  documented in the same three chapters of its own module, as
  `floating-tools/api/<path>.md`, `floating-tools/tutorial/<path>.md` and
  `floating-tools/design/<path>.md`. Files do not create packages; `moon.pkg`
  boundaries do.
- Give every package all three pages. Packages without an application API
  (frontends, CLIs, `internal/*`, `bench/*`, `consistency`, `doc_examples`)
  still document their generated interface, maintainer workflow and stability
  boundary.
- Every package also keeps a `README.mbt.md` in its directory.
- `pkg.generated.mbti` is the public-surface inventory; source and tests
  define behaviour. A method is documented as callable with dot syntax only if
  the `.mbti` lists it as `pub fn Type::name`; trait-implementation methods are
  not promoted implicitly and must be declared with `pub extend`.
- Do not document planned APIs as existing, and do not keep research notes as
  separate pages. Promote durable conclusions into design, conformance or
  performance pages, and move superseded history to `library/CHANGELOG.md`.
- Pages name only the current release. A page may mention an older release
  only when it carries a `<!-- historical-performance-baseline: X.Y.Z -->`
  marker for that version; `tools/doc_quality.py` rejects any other historical
  version.

## Naming

An operation is named after the standard of its package, in snake_case:
IEEE 754-2019 for `binary` and `decimal` and their checked tiers, and the
General Decimal Arithmetic Specification, version 1.70, for `decimal_gda` and
its checked tier. A package has one spelling per operation: it carries no alias
and never the name of the other standard for the same thing. For example,
`decimal` names the IEEE `remainder` as `remainder_ctx`, and `decimal_gda` names
the GDA `remainder-near` as `remainder_near`.

- **Case.** `camelCase` names split at each capital (`minimumMagnitudeNumber` is
  `minimum_magnitude_number`) and hyphens become underscores
  (`round-to-integral-exact` is `round_to_integral_exact`). Digits and the
  standard's own abbreviations stay attached to their word: `exp2m1`, `log2p1`,
  `atan2`, `sinpi`.
- **Suffixes.** `_ctx` marks a method that takes a context and returns the value
  with its flags. `try_` marks the form that returns a `Result` for a
  certification failure. `_checked` and `_contextual` are the forms of the
  `Luna-Flow/arithmetic` traits. The checked tiers (`binary_checked`,
  `decimal_checked`, `decimal_gda_checked`) keep the bare names.
- **No standard name.** Where the standard has no name for something, such as a
  constructor (`from_bigint`) or an encoding helper, the spelling with the most
  uses stays, and the API page documents it.
- **Documented exceptions.** These names are kept as they are, although the
  rule would spell them otherwise:
  - `add`, `sub`, `mul`, `div`, `neg`, `abs`, `sqrt`, `fma`;
  - `ln`, `log1p`;
  - `round`, `ceil`, `floor`, `trunc`, `to_integral_exact`,
    `to_integral_value`;
  - `sinpi` and its family;
  - the flag name `division_by_zero`;
  - `parse`, `to_sci_string`, `to_eng_string`;
  - `to_hex`, `from_hex`, `to_interchange_hex` and `from_interchange_hex`;
  - in `decimal_gda`, also `rescale`, `apply` and `trim` (decNumber operations
    that GDA 1.70 does not define), `class_name`, and the `logical_` prefix.
- **Context in `decimal_gda`.** An operation that takes the context is a free
  function named after the GDA operation, taking a `GdaContext` last and
  returning a `GdaOutcome`; a quiet operation that GDA 1.70 says is unaffected by
  context is a method of `Decimal` (`copy`, `copy_sign`, `same_quantum`, the
  `is_*` predicates). `compare_total` and `compare_total_magnitude` are free
  functions although the total order itself uses no context: in a subset
  context (`extended=false`) the operands are first rounded to the precision
  (GDA 1.70, Appendix A), which the `Decimal` methods of the same names do not
  do. The design of 0.12 first took them to be context-free and quiet; the 32
  `comparetotal` rows of the subset corpus `dectest0` showed that this holds
  only in extended contexts.
- **Kept names with the standard's term.** These names differ from the word of the
  standard and are kept on purpose; the API page of each says so:
  - `coefficient` and `BinCoeff`: IEEE 754-2019 2.1 and 3.3 call the component
    the significand (an integer when the exponent is $q$), and the standard does
    not use the word coefficient. The General Decimal Arithmetic Specification
    does ("coefficient – an integer which is zero or positive"), and one word for
    the integer view is used in all four packages;
  - the `*RoundingMode` types: 754-2019 4.3 says rounding-direction attribute;
  - `is_signaling_nan`, `is_quiet_nan` and `class_of`: 754-2019 5.7.2 has
    isSignaling and `class(x)`;
  - `DPD` and `BID`: 754-2019 3.5.2 speaks of the decimal encoding and the
    binary encoding of the significand (a declet is three decimal digits in ten
    bits, 2.1); the abbreviations are the usual names of the two encodings;
  - `normalized`: it returns the canonical representation of a value, not the
    normal number of 754-2019 2.1 (a finite non-zero number of at least the
    smallest normal magnitude);
  - `exponent2` and `exponent10`: the exponent of 754-2019 2.1 is $e$ or $q$
    according to the view of the significand, so the suffix says the radix of the
    integer power.
- **Names of this release that are not the standard's.** `min_num` and `max_num`
  (binary, `decimal`) are the minNum and maxNum of IEEE 754-2008, which
  754-2019 replaced by the operations of 9.6 (see the NOTE of 5.3.1); the name
  says which operation it is. `signum` is the three-valued classification of the
  sign of a scalar (`Negative`, `Zero`, `Positive`; `Zero` for both zeros and for
  NaN); the sign of 754-2019 is a bit, `is_sign_minus` (5.7.2).
- **Old names.** A renamed or removed operation keeps no alias. A name that had
  one meaning is not reused with another meaning in the same release. The
  release that renames or removes an operation lists the old name and its
  replacement under **Breaking** in `library/CHANGELOG.md`.

## API snapshots

Every API page ends with `## Complete public interface`, whose body is an exact
copy of the package's `pkg.generated.mbti` between the markers
`<!-- generated-api-start -->` and `<!-- generated-api-end -->`, fenced as
`mbti`. Individual signatures in the page body are `mbti` blocks too.
`tools/doc_quality.py` compares the snapshot with the generated file (it also
accepts the older `moonbit` fence), so regenerate it whenever `moon info`
changes the interface.

## Numeric documentation rules

- Use `precision`, `rounding`, `classify`, `signum`, `normalized`, `exponent`,
  `context` and `flags` as defined in
  [numeric semantics](./numeric_semantics.md).
- Separate the stored representation, the exact value, the rounded result,
  status flags, checked errors and interval enclosures.
- State when parsing preserves the exponent and when normalization changes the
  cohort without changing the value.
- Name the order an API uses. `compare`, `<` and sorting are a total preorder
  that puts every NaN above every number; the IEEE partial order (with
  *unordered*) and `totalOrder` are separate APIs. Never imply a scalar order
  for interval values.
- For `*_ctx` APIs, document both the returned value and the flags.
- For checked APIs and wrappers, document the domain-specific transition: a
  result error, IEEE flag accumulation, or a GDA trap short-circuit and its
  recovery.
- Document `decimal` and `decimal_gda` as separate contracts: IEEE operations
  return per-operation flags, while GDA operations thread sticky status and
  traps through `GdaOutcome`.
- Write mathematics in TeX (`$…$`, `$$…$$`) and cite the standard clause or
  classical result a derivation relies on.

## Examples

- Runnable examples are complete top-level items, normally a `test` block,
  fenced `moonbit`, and they show their output with `inspect`. They must
  compile and pass against the current branch.
- Partial snippets, signatures in prose, executable-package code and
  `internal/*` code that cannot be imported from outside the module, and
  `moon.pkg` snippets are fenced `moonbit nocheck`; shell commands are fenced
  `bash`. `tools/check_doc_examples.py`, run by `just docs`, compiles and runs
  every other `moonbit` block of the manual.
- Import aliases: `@lf_alg` for `Luna-Flow/luna-generic` and `@lf_arith` for
  `Luna-Flow/arithmetic`; floating packages use their default aliases
  (`@binary`, `@decimal`, …).
- Call only what the `.mbti` lists. For example, `Binary` has no
  `to_double` method; use `to_shortest_string`.

## Translations

English pages in `doc/manual` are the only source. Translations live in the
gettext catalogs `doc/locale/<locale>/LC_MESSAGES/manual.po` for the locales in
`doc/conf.json` and are never edited as page copies. Do not translate
identifiers, package names, paths, commands, version strings or mathematics.
Typst attachments live in `doc/attachments/` and are shared by all locales.

## Review checklist

1. Run `moon info` and compare each changed `pkg.generated.mbti` with its API
   page; refresh the `## Complete public interface` snapshot.
2. Check that every `moon.pkg` still has its `api/`, `tutorial/` and `design/`
   pages (and the evidence pages of the four cores).
3. Compile and run every changed example (`moonbit` blocks) against the
   current branch.
4. Run `just docs`: `tools/doc_quality.py`, the manual examples and the
   `tooling/src/doc_examples` tests.
5. Run `lunadoc update` to refresh `doc/locale/manual.pot` and merge the
   catalogs, translate new and fuzzy entries, then check `lunadoc status`
   (coverage per locale) and `lunadoc check --compile` (layout, catalogs,
   links and Typst attachments).
6. Run `moon fmt`, `moon check --target all --deny-warn`, the relevant tests,
   and `just pr` before submitting.
7. On a release bump, update `library/moon.mod`, the version in `library/README.md`, this page
   and `library/CHANGELOG.md` together.
