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
The package-only compiled expression evaluator supports compile-time evaluation
of closed configuration expressions and formal export. It does not enumerate
states or actions and is not a generated-machine execution or native-checking
fallback.

## Validation tiers

All gates run in this repository's GitHub Actions. No external repository takes part.

| Tier | When | What runs | What it proves |
| --- | --- | --- | --- |
| Per change | Every push to a pull request into `main`, and every push to `main` (skipped for a prose-only pull request) | `ci.yml`: the product tests on one debug build; one release build with the upstream ports and every test target, which checks the committed engine machines and exports the PlusCal corpus (`canonical-corpus-<SHA>`); the corpus Swift tests from that build in shards (`corpus-tests (parity)`: port compiler, client-centric, parity and `UpstreamParityTests`; `corpus-tests (k/12)`: every registered validation scenario's declared outcome); the external consumer; the Apple jobs | The change builds, passes the product and corpus Swift tests, and every scenario reaches its declared outcome in Swift. No TLC runs on the corpus. It is not admission. |
| Per release | On demand, for an explicit SHA | `validation-pipeline.yml`, dispatched with `swift_tla_sha`, full matrix, admission mode, results saved | Admission for the exact released commit: generated-machine and upstream TLC parity for every case, and temporal and symmetry comparison. |

`validation-pipeline.yml` has no automatic trigger: it runs only when dispatched,
always for an explicit SHA. There is no pull-request smoke run and no nightly run.
A dispatch can also run a candidate diagnostic for one case (`case_id`) or a
family (`case_ids`), or replay retained evidence (`replay_run_id`).

To run the port and corpus tests on a branch without a pull request, dispatch
`ci.yml` on that branch (`gh workflow run ci.yml --ref <branch>`); it runs the
same jobs as a pull request. Locally, run one suite through the wrapper, for
example `./scripts/local-validation.sh swiftpm-test "UpstreamParityTests"`.

Only an unfiltered run can pass admission. A filtered run or a focused run
reports under a different job name and skips the temporal/symmetry job.

## Qualify a release commit

1. Merge the candidate commit to `main`.
2. Record the full 40-character SwiftTLA commit SHA.
3. Wait for the required `ci.yml` jobs to pass for that SHA.
4. Make sure that `canonical-corpus-<SwiftTLA SHA>` exists for that SHA. The
   `swift-release-build` job of every `ci.yml` run uploads it.
5. Run the full validation pipeline in admission mode against that SHA. It runs
   generated-machine and upstream TLC parity for every case, and temporal and symmetry
   comparison.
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
