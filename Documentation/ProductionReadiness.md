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

The hosted gates run in this repository's GitHub Actions. The comparison jobs
use pinned external tools and reference inputs.

| Workflow | Trigger | Evidence |
| --- | --- | --- |
| Product CI (`ci.yml`) | Automatically for pull requests into `main` and pushes to `main`. Also available on demand. | Documentation, construct ledger and lint. Ordinary product tests, portable client and Apple checks also run except on prose-only pull requests. |
| Upstream CI (`ci.yml`) | On demand with `upstream_examples=true`. | Port compilation and parity tests, upstream tests, the slow scenario suite and a revision-bound PlusCal export. The three upstream test legs take the place of the ordinary Swift test leg in this run. |
| Independent validation (`validation-pipeline.yml`) | On demand for an explicit full SHA. | All registered cases and temporal/symmetry conformance in an unfiltered run. A single case or family selection runs a candidate diagnostic. Release admission requires the full matrix with `admission_mode=admission`. |

There is no scheduled run or automatic pull request comparison matrix. Ordinary
CI requires the [small reference suite](../Tests/TESTING.md) with pinned TLC. The
`canonical-corpus-export` job reports success on ordinary CI after printing that
the export was not requested. An upstream dispatch actually exports Bakery,
Boulanger and KVsnap, uploads `canonical-corpus-<SHA>`, and checks the manifest's
revision, expected modules and file hashes in that job. The artifact contains
PlusCal inputs for those three ports.

## Run on-demand checks

For upstream CI, use a branch or tag already at the intended commit. This
workflow takes its source SHA from the selected ref at dispatch. Confirm the
run's head SHA against the recorded commit, then check the upstream test legs
and corpus artifact.

```sh
gh workflow run ci.yml \
  --repo RoyalPineapple/SwiftTLA \
  --ref "$validation_ref" \
  -f upstream_examples=true
```

Independent validation takes its source revision from `swift_tla_sha`.
The `--ref` selects the workflow definition. Pass a full 40-character commit
SHA and use one of the case selectors for a focused diagnostic.

```sh
gh workflow run validation-pipeline.yml \
  --repo RoyalPineapple/SwiftTLA \
  --ref main \
  -f swift_tla_sha="$swift_tla_sha" \
  -f admission_mode=candidate \
  -f case_id="$case_id"
```

For a family, replace `case_id` with `-f case_ids="$case_ids"`, a comma-separated
list of distinct IDs present in both comparison matrices. Omit both selectors
for the full matrix. An unfiltered candidate run also uses the summary name
`Independent validation admission`. Check the dispatch mode before counting a
result as release admission. Filtered runs skip temporal/symmetry conformance.

The [comparison replay diagnostic](FiniteGraphComparison.md#hosted-admission)
checks retained evidence with the selected comparator and runs neither checker.
Supply the source SHA, run ID and exact name of the retained native or upstream
artifact. The result records both the comparator and evidence revisions.

```sh
gh workflow run validation-pipeline.yml \
  --repo RoyalPineapple/SwiftTLA \
  --ref main \
  -f swift_tla_sha="$comparator_sha" \
  -f admission_mode=candidate \
  -f case_id="$case_id" \
  -f replay_sha="$evidence_sha" \
  -f replay_run_id="$evidence_run_id" \
  -f replay_artifact_name="$evidence_artifact_name"
```

### State budgets and timeouts

A state budget limits native exploration or the size of a graph accepted by
the comparison, depending on the command. A timeout limits elapsed time for a
TLC process or Actions step or job. The hosted native and generated-oracle
legs use case settings with floors of 10,000,000 states and 1,800 seconds.

The `tlc-validate oracle pluscal-witness` command applies `--maximum-states`
to the generated graph at comparison time. TLC can exceed that count during
capture. Its TLC process timeout is set separately by
`SWIFTTLA_ORACLE_TIMEOUT_SECONDS` and defaults to 1,800 seconds. The PlusCal
export job packages inputs for an independent translator check. It does not
execute this witness.

Read each result in its configured scope. An exact completed graph, a matched
expected violation and a sampled result establish different things. A timeout,
reached state limit or interrupted job leaves full-graph evidence incomplete.

## Qualify a release commit

1. Merge the candidate commit to `main`.
2. Record the full 40-character SwiftTLA commit SHA.
3. Wait for the required `ci.yml` jobs to pass for that SHA.
4. Dispatch upstream CI for the same SHA. Confirm the upstream suites passed
   and that the run produced and verified `canonical-corpus-<SwiftTLA SHA>`.
5. Run the full validation pipeline in admission mode against that SHA. It runs
   generated-machine parity for all registered native scenarios, upstream
   parity for all registered upstream cases, and temporal and symmetry
   conformance. The workflow checks that the requested SHA is on `main`'s
   history.
6. Wait for `Independent validation admission` to pass.
7. Download the evidence artifacts before they expire and attach them to the
   GitHub release for that SHA.
8. Record the run URLs and attempts, the SHA and the corpus artifact digest.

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
- Every declared generated-machine scenario matches its independent generated-TLA TLC check in its configured mode. Exhaustive comparisons match full graphs.
- Every declared upstream configuration matches generated TLA through independent TLC checks in its configured mode. Exhaustive comparisons match full graphs.
- Every declared temporal and symmetry case completes and matches TLC.
- Public documentation describes the generated API in that commit.

Requirements for an exhaustive comparison need completed graph evidence.
Unavailable or warning-only results leave the corresponding requirement open.

## Native graph profiling

Run the published three-node EWD840 graph diagnostic from the checkout being
measured. Keep the revision, build configuration, hardware and output together.

```sh
SWIFTTLA_UPSTREAM_EXAMPLES=1 SWIFTTLA_NATIVE_GRAPH_PHASE_BENCHMARK=1 \
  scripts/local-validation.sh swiftpm-test NativeGraphPhaseBenchmarkTests/ewd840GraphPhases
```

The probe checks the 192 starts and 302 complete states, plus each edge of the
recovered trace. It times graph acquisition once and records three samples for
trace recovery, fairness preparation, liveness analysis and generated refinement.
The liveness time includes fair-component computation and reports the component
counts. The refinement time includes abstract initialization, the generated
state mapping, abstract transitions and the abstract fairness query. Both start
with a fresh copy of the same explored graph. Concrete initialization and
compilation are outside those timers.

Reported storage is the inline payload for graph labels, offsets and targets,
and the shortest-trace search's two predecessor arrays. It excludes spare
capacity, heap-backed action payloads and other graph or search storage. It is
distinct from peak process memory. To inspect retained graph bytes and the
instrumented frontier and encoding phases, pass an existing native profile to
`scripts/native-validation-profile.py` with its matching `--graph`. Supplying
`--report` also checks completion, counts and the state budget against the
graph beside that report. The tool checks the graph envelope and its digest.
A profile has no graph-origin digest of its own. Preserve the producing run's
artifact provenance for claims about the measurements. Process and enclosing
job deadlines are separate inputs to the profile tool.

For the existing 500,000-state synthetic liveness and witness benchmark, run
the following command. Both benchmarks are optional local measurements.

```sh
SWIFTTLA_LIVENESS_BENCHMARK=1 \
  scripts/local-validation.sh swiftpm-test LivenessTraversalBenchmarkTests/largeTransitionWitness
```

## Release record

Record these values:

```text
SwiftTLA SHA:
product CI run and attempt:
upstream CI run and attempt:
canonical corpus artifact digest:
validation pipeline run and attempt (admission mode):
GitHub release holding the saved artifacts:
```

The corpus export and Swift test diagnostic artifacts have 14-day retention.
Case and temporal/symmetry artifacts use the repository's Actions retention
setting. Download them by run ID, for example
`gh run download "$validation_run_id" --repo RoyalPineapple/SwiftTLA --dir "$evidence_dir"`.

The independent validator checks out the requested SHA, verifies its prepared
binary against the compiler provenance and uses pinned TLC inputs. Match
`generated-oracle-<SHA>-<run ID>-<case>` to the corresponding
`dsl-native-<SHA>-<run ID>-<attempt>-<case>` and
`upstream-parity-<SHA>-<run ID>-<attempt>-<case>` as applicable.
The temporal/symmetry artifact also includes the SHA, run ID and attempt.
Check the result and origin records inside the artifacts. A capture reused
under a matching input and toolchain key can retain an earlier producer SHA
and run ID, even when the artifact name contains the current run's SHA.

## Scope

Production readiness requires evidence for the accepted DSL contract and every
required upstream configuration. The coverage ledger retains missing implementations,
incomplete configurations, and incomplete comparisons.
Finite TLC comparisons supply evidence for their exact configurations, not for
untested configurations or the entire language.
