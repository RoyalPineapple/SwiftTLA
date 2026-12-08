# Production readiness

SwiftTLA qualifies one exact released commit. Evidence for an earlier commit does
not qualify later source changes.

Accepted source has one path:

```text
typed source model → resolved program
                       ├→ generated machine → execution and exploration
                       └→ generated export → formal bundles
```

Native generation and formal export must preserve the same resolved meaning.
Applications use generated typed state and actions. Swift exploration uses the
same generated transitions. Formal text exists at export and external-tool boundaries.

The supported application execution API contains one generated-machine route.
The `@TLAModel` expansion emits native initialization, transitions, and property checks.
Generated machines do not compile or interpret source declarations at runtime.
The package-only formal interpreter supports compiler fixtures, imported TLA+
modules, and compile-time evaluation of closed configuration expressions. It is
not a generated-machine execution or native-checking fallback. Its presence
does not by itself complete the DSL migration.

## Validation tiers

All gates run in this repository's GitHub Actions. No external repository takes part.

| Tier | When | What runs | What it proves |
| --- | --- | --- | --- |
| Per pull request | Every push to a pull request into `main` | `ci.yml` (Swift test legs, Apple client, corpus export; skipped for a prose-only pull request) and the `Validation smoke (not admission)` job of `validation-pipeline.yml` | The change builds and passes tests, and five fast cases still match TLC. It is not admission. |
| Nightly | 02:17 UTC on the head of `main` | `validation-pipeline.yml`, full matrix, admission mode | `Independent validation admission` for that `main` SHA. |
| Nightly | 03:43 UTC on the head of `main` | `ci.yml`, every job including the TLAPS proof diagnostics | The tests pass on `main`; proof results are diagnostics and do not gate. |
| Per release | On demand, for the release SHA | `validation-pipeline.yml`, full matrix, admission mode, results saved | Admission for the exact released commit. |

The smoke cases (`SMOKE_CASE_IDS` in the workflow) are chosen for what they
exercise, and each has an upstream TLC timeout of at most 120 seconds in
`Ports/Verification/FiniteGraph/cases.json`:

| Case | Exercises |
| --- | --- |
| `chang-roberts-mc` | a PlusCal algorithm with processes, weak fairness, a temporal property |
| `missionaries-and-cannibals` | an expected violation with an exhaustive graph comparison |
| `string-literals` | a repository model with string values and no upstream source |
| `mc-alternating-bit` | weak and strong fairness, refinement, sequences, an instance, a constraint |
| `echo-mc` | processes, sequences, a recursive definition, a loop, an assertion |
| `hanoi-five` | arithmetic and an instance, with a violation |
| `ap-mc-inner-fifo` | the decisive-counterexample comparison |
| `dag-consensus-blockdagtest` | the assumptions-only comparison |

They use the same `case_ids` route as a dispatched family diagnostic.

`Ports/Verification/FiniteGraph/expected-coverage.json` pins the number of
registered cases, the count in each comparison mode, and the cases that do not
compare whole graphs. Every run checks the registry against it, and a registered
case outside that list must compare whole graphs to pass.

Only an unfiltered run can pass admission. A filtered run, a focused run, or the
smoke run reports under a different job name and skips the temporal/symmetry and
initial-failure jobs.

## Qualify a release commit

1. Merge the candidate commit to `main`.
2. Record the full 40-character SwiftTLA commit SHA.
3. Wait for the required `ci.yml` jobs to pass for that SHA.
4. Make sure that `canonical-corpus-<SwiftTLA SHA>` exists for that SHA.
5. Run the full validation pipeline in admission mode against that SHA. It runs
   generated-machine and upstream TLC parity for every case, temporal and symmetry
   comparison, and the initial-failure proof. A green nightly run for the same SHA
   also qualifies.
6. Wait for `Independent validation admission` to pass.
7. Save the results: download the run's artifacts and attach them to the GitHub
   release for that SHA. Actions artifacts expire, so a run URL alone is not a
   lasting record.
8. Record the run URLs, the SHA, and the corpus artifact digest.

```sh
gh workflow run validation-pipeline.yml \
  --repo RoyalPineapple/SwiftTLA \
  --ref main \
  -f swift_tla_sha="$swift_tla_sha" \
  -f admission_mode=admission
```

## Required results

- The public products build on each advertised Swift and Apple platform.
- The Swift test jobs pass, including the README and generated-machine fixtures.
- Canonical corpus export publishes the artifact for the exact SwiftTLA SHA.
- Every declared generated-machine scenario matches its independent generated-TLA TLC check; complete runs match full graphs.
- Every declared upstream configuration matches generated TLA through independent TLC checks; complete runs match full graphs.
- Every declared temporal and symmetry case completes and matches TLC.
- Public documentation describes the generated API in that commit.

An incomplete, bounded, unavailable, or warning-only conformance result cannot
satisfy a release requirement.

## Release record

Record these values:

```text
SwiftTLA SHA:
SwiftTLA CI run:
canonical corpus artifact digest:
validation pipeline run (admission):
GitHub release holding the saved artifacts:
```

The validation run identifies its requested SwiftTLA SHA. Its artifact names
contain the resolved SHA, run ID, and run attempt.

## Scope

Production readiness requires evidence for the accepted DSL contract and every
required upstream configuration. The coverage ledger retains missing implementations,
incomplete configurations, and incomplete comparisons.
Finite TLC comparisons supply evidence for their exact configurations, not for
untested configurations or the entire language.
