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

## Planned public beta boundary

This table describes the intended beta scope. Confirm the supported surfaces,
toolchains and deployment targets in the release notes for the qualified tag.
The platform demonstrations are a clean external SwiftPM client on macOS and
Ubuntu and a clean external app on iOS.

| Surface | Beta scope |
| --- | --- |
| Authoring | Documented `@TLAModel` and `#spec` declarations, typed state and actions, and the supported DSL in the [generated-machine guide](GeneratedMachines.md). |
| Application | Generated machine construction, typed `send`, committed state and snapshots, and documented effect and delivery APIs. The application owns the external work, including cancellation, persistence and recovery. |
| Checking and replay | Documented native checking and typed reports with the selected starts, properties, scope and stopping reason. Public replay checks whether the witness can be reproduced through dispatch and can report refusal. |
| Formal export | The documented compiler entry for a model source file, its resolved configuration and selected checks. The output is a TLA+ module bundle and TLC configuration for separate verification. |
| Outside the beta compatibility scope | Compiler internals and IR, plugin implementation and generation hooks, private generated members, port and validation tooling, and evidence file formats. |

An exhausted search covers its selected graph. A projection can omit distinct
snapshots, a sampled run covers the paths it took, and a reached cap leaves
unfinished verdicts undetermined. Large or unbounded domains can prevent a
finite exhaustive search. The checker executes the model's transitions. It
does not exercise the application's external services or prove the compiler
correct for arbitrary input. See [running a pilot](Adoption.md) for deciding
what to include in a model.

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

### Graph 7 comparison limit

The exact graph comparator uses 32-bit unsigned state ranks, with one value
reserved as a sentinel. Its compact edge records also use 32-bit state
endpoints. That limits the comparator to about 4.29 billion states even on
a 64-bit runner.

The reviewed unreduced Graph 7 model (`tlc-test-mc-reachability`) has at
least 10,871,635,968 reachable states. This is a lower bound from the model's
transitions. The registered workflow budgets are 10 million states for
generated and native evidence and 1 million for the upstream comparison.
Widening the ranks would address the representation limit. Complete admission
would also require higher state budgets and sufficient memory, storage, and
time. The two widened rank arrays alone would use about 162 GiB at the lower
bound. The bounded PR check and replay retain their existing scope. Full
Graph 7 admission remains open.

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
7. Qualify clean external clients from the published pre-release candidate
   with the promised toolchains. Record the resolved commit and platform for
   each client. Review the [release record](#release-record) with the owner.
8. Retain the evidence artifacts before expiry. Publish the release and its
   evidence only after the owner confirms qualification for that SHA.

```sh
gh workflow run validation-pipeline.yml \
  --repo RoyalPineapple/SwiftTLA \
  --ref main \
  -f swift_tla_sha="$swift_tla_sha" \
  -f admission_mode=admission
```

## Required results

- The clean external clients build and run on macOS, Ubuntu and iOS, with a
  recorded candidate pin, toolchain and SDK where applicable.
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

The person running each gate records its inputs, exact SHA, run URL and
attempt, outcome and artifact digests. The release coordinator checks those
records against the frozen SHA, records unfinished checks and reused evidence
at their actual scope, and archives the records before their Actions retention
expires. Review package and tool pin changes with the [repository owners](../.github/CODEOWNERS)
and requalify affected evidence before promoting a new candidate.

```text
Candidate tag and SwiftTLA SHA:
Previous qualified tag and SHA, or first release:
Product and upstream CI URLs and attempts:
Canonical corpus artifact digest:
Validation admission URL and attempt:
External client pins, toolchains, platforms, commands and results:
Retained artifact names, origins and digests:
Release notes, known limits, migration and notices:
Release owner, decision and evidence archive:
```

Record what the release actually distributes. Include the repository license
and verify the notices for any bundled examples, third-party source or tools
against their recorded origins. Keep the command, selected input and tool
identity needed to reproduce a result after the workflow artifact expires.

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

## Roll back a candidate

1. Preserve the affected application's current build, resolved dependency
   lockfile, state schema version, and a sanitized replay or diagnostic.
   Take a backup of data and outbox state through the application's normal
   backup path. Record which external operations were already confirmed.
2. Select the previous qualified application revision from the release
   record. For development or a rebuild, restore its SwiftTLA dependency
   and lockfile, or set the SwiftPM requirement to
   `.package(url: "https://github.com/RoyalPineapple/SwiftTLA.git", revision: "<previous-qualified-sha>")`
   and resolve. In an Xcode app, restore the matching package requirement and
   resolved pin and resolve the workspace. Check the full SwiftTLA revision
   and other resolved versions before rebuilding. If this is the first
   release, use the application's prior build or disable the affected feature
   through its established rollback path.
3. Exercise the older client on a copy of the current data. Confirm it can
   read the current schema, handle pending operations and avoid replaying
   already confirmed effects. Reconcile outstanding requests with the
   external service before resuming the writer. If the older client cannot
   read the data, keep the backup and use a reviewed compatibility migration
   or a forward repair before restoring service. Generated snapshots have no
   cross-version storage guarantee.
4. Deploy the verified rollback build through the application's normal
   release process. Record the restored pin and reproduction against the
   affected candidate. Maintainers should record the regression and affected
   scope on the candidate release, preserve its tag and evidence, and qualify
   any replacement at a new revision.

For incidents, use the [support report checklist](Adoption.md#migrate-and-troubleshoot).

## Scope

Production readiness requires evidence for the accepted DSL contract and every
required upstream configuration. The coverage ledger retains missing implementations,
incomplete configurations, and incomplete comparisons.
Finite TLC comparisons supply evidence for their exact configurations, not for
untested configurations or the entire language.
