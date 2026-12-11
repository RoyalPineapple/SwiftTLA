# Build once in CI: inventory, findings and design

Status: Phase 1 report (lane `takeover/ci-build-once`, 11 December 2026). Measured from
hosted runs with `gh api`; nothing here changes a workflow yet.

## 1. Inventory

Times are from runs 48865674569 (pull request), 48863542336 (push to `main`), 48862668862
and 48850567825, 48823201440, 48791596661 (dispatched with `upstream_examples`).

### `ci.yml`

| Job | When | Builds | Configuration and flags | Time | Checks |
| --- | --- | --- | --- | --- | --- |
| `changes`, `documentation`, `swiftlint` | every run | nothing (SwiftLint in Docker) | – | < 1 min each | prose-only classification, documentation examples, construct ledger, new lint violations |
| `portable-spec` | not prose-only | the `GeneratedMachineDocumentation` fixture package, then the `ExternalConsumerContracts` package; each compiles SwiftTLA in its own `.build` | debug, `-j 3`, no extra flags | 4–7 min (164 s + 116 s) | two documented-client tests; one clean external SwiftPM consumer |
| `swift-test-suites (ordinary)` | automatic runs | the root package without ports, then a second release build of `swifttla-generate` | debug, `-assert-config Debug -warnings-as-errors -j 4`; then `-c release` with no flags | 19–32 min: cache restore 17 s (938 MB), build 488–862 s, tests 205 s (1757 tests), engine-machine check 362 s (release build) + generation, camera TLC parity 33 s | `SwiftTLATests`, committed engine machines are a fixed point, camera requests against pinned TLC |
| `swift-test-suites (upstream-examples)` | dispatch only | root package with ports, from scratch (no cache) | debug, same flags | 26–28 min: build 1195 s, tests 9 s + 430 s, export 4 s | `PublishedPortCompilerTests`, `ClientCentricModuleTests` (10 tests), `SwiftTLAParityTests` without `UpstreamParityTests`/`ScenarioValidationTests` (533 tests); produces `canonical-corpus-<sha>` |
| `swift-test-suites (upstream)` | dispatch only | root package with ports, from scratch | **release**, same flags plus `-gline-tables-only` | 45–58 min: build 2785 s, tests **9 s** (12 tests) | `UpstreamParityTests` |
| `swift-test-suites (scenarios)` | dispatch only | root package with ports, from scratch | **release**, same as above | build 2317–2769 s, then killed (48–178 min) | `ScenarioValidationTests`: every registered scenario through the native checker |
| `apple-client` | not prose-only | `GeneratedMachineDocumentation` through `xcodebuild test` | Xcode 27.2 Debug, `-jobs 1` | 6–8 min (451 s test step) | the documented client including SwiftUI |
| `apple-platform-examples` | not prose-only | (1) `av-pipeline-example` in the example package, (2) four Tuist apps in `SwiftTLAExamples.xcworkspace` with `-derivedDataPath Derived/Build`, (3) `xcodebuild test` of `ApplePlatformExamples-Package` | Xcode Debug, warnings as errors, `-jobs 1` | 12–16 min: 361 s + 246 s + 121 s | camera adoption contracts, four apps build |
| `canonical-corpus-export` | every run | nothing | – | < 1 min | on dispatch only: manifest of the exported PlusCal inputs |
| `swift-tests` | every run | nothing | – | < 1 min | gate over the jobs above |

Duplicate compilation in one run today:

- Dispatch: three runners each compile the whole package with ports from scratch — two
  in release (46 min each), one in debug (20 min). About 1 h 50 min of compilation to run
  12 + 543 tests and the scenario suite.
- Every automatic run: the ordinary leg compiles SwiftTLA and swift-syntax twice, once in
  debug for the tests and once in release for `swifttla-generate` (362 s on the critical
  path).
- `apple-platform-examples`: step (2) uses its own DerivedData, so SwiftTLA and the macro
  plugin's swift-syntax compile a second time on that runner. Steps (1) and (3) already
  share the default DerivedData of the package.
- `portable-spec` compiles SwiftTLA in two more root packages. That is the purpose of the
  job (a clean external consumer through SwiftPM), so it stays.

### `validation-pipeline.yml`

Its header comment and its `on:` block are **dispatch only**. The pull-request smoke and
the 02:17 nightly that `Documentation/ProductionReadiness.md` and `Tests/TESTING.md`
describe were removed in #424 ("fast CI"); the pull-request and schedule branches inside
the jobs are dead code. Last runs: pull-request smoke on 9 December (22 min), dispatch on
8 December. No full run since 30 November.

| Job | Builds | Time | Checks |
| --- | --- | --- | --- |
| `prepare` | release `tlc-validate` with ports, `-warnings-as-errors -j 3`; binary cached by source hash; no dependency cache | 21 min uncached (1273 s) | pinned bridge and reference inputs; case enumeration (every native scenario and every `cases.json` case) |
| `case-validation` → `validation-batch.yml` → `validation-case.yml` | nothing; downloads the binary | per small case: oracle ~30 s, native ~30 s, upstream ~30 s | generated TLA+ through TLC; native graph and verdicts equal TLC's and satisfy the declared expectations; generated TLA+ equals upstream TLA+ through TLC |
| `temporal-symmetry-parity` | nothing; downloads the binary | – | full tier only |
| `validation-pipeline` | – | seconds | gate; job name depends on tier |

## 2. The corpus legs: what is covered, what must stay a Swift test

**scenarios — covered by the pipeline, retire the leg.** `ScenarioValidationTests` runs
`modelValidationScenarios()` with 10,000,000 states, checks `validateExpectations()`,
`graph.isComparable`, and that the checked property names equal the rendered check names.
The pipeline's case list is `tlc-validate native list`, which is the same
`modelValidationScenarios()` (plus the assumption scenarios), and `prepare` fails if an
upstream case has no native scenario. For each case the `dsl-native-parity` job runs
`native run` with `max(10,000,000, case limit)` states and `compare run`, which
(`ScenarioEvidenceComparison.compare`) requires an exact graph match with TLC, the check
coverage to equal the scenario's selected properties and deadlock setting, and both the
native and the TLC verdicts to satisfy every declared expectation, deadlock and
postcondition expectation. That is the scenario assertion plus an independent witness.
The pipeline runs each case on its own runner, so one large case cannot take down the
others.

**upstream — keep as Swift tests.** `UpstreamParityTests` (12 tests) are hand-written
expectations: exact state and edge counts (Lock 12/20), action names in the rendered TLA+,
application transitions compared with the checker's graph for Channel and AsynchInterface,
Dijkstra populations and liveness. TLC does not witness these. They take 9 s in release.
Nothing in the tests or the history says they need release; the release configuration came
with the matrix in #418. The design runs them in the debug ports build next to the other
parity tests (risk: slower in debug; the other 533 parity tests, including corpus graph
tests, take 430 s in debug).

**upstream-examples — keep as Swift tests.** `PublishedPortCompilerTests` (pinned hashes),
`ClientCentricModuleTests`, and the 533 `SwiftTLAParityTests` (parity unit tests, corpus
contracts, evidence formats) are not what the pipeline checks. They stay, on the shared
debug ports build. The PlusCal export moves to the release binary (§4b).

Nothing is dropped: every scenario is checked by the pipeline's full tier (nightly and on
dispatch with `upstream_examples`), and every Swift test still runs.

## 3. Why the scenarios leg dies

The job is not cancelled by GitHub: it is out of memory. The leg's own resource monitor
(`scripts/run-with-swift-resource-monitor.sh`) logs `/proc/meminfo` each minute. In run
48862668862:

| Time | MemAvailable | SwapFree | Running |
| --- | --- | --- | --- |
| 20:32 | 15.3 GB | 2.8 GB | tests start 20:31:38 |
| 20:35–20:38 | 14.6 → 9.5 GB | 2.8 GB | `btree-bounded` (20:31:38–20:38:44) |
| 20:38:45 | – | – | the 15 `test-graphs-workers` scenarios finish within one second; `diagnostic-test-graphs-workers-graphdh` is the last start |
| 20:39 | 6.3 GB | 2.8 GB | next scenario |
| 20:40 | 1.2 GB | 0.9 GB | next scenario |
| 20:40:42 | – | – | "The runner has received a shutdown signal", exit 143 |

Run 48791596661 (job 150005899008) is the same: `graphdh` starts at 14:26:32, then
MemAvailable 8.9 → 7.5 → 5.9 → 1.5 → 0.7 GB, swap 2.8 → 0 GB, shutdown at 14:35:44.
(The logs of the other two killed jobs have expired.) The runner VM has 16 GB and no OOM
kill is recorded in the cgroup, so the host runs out of memory and the runner service is
stopped with the job.

Registration order (`fixtureModelRegistrations + upstreamModelRegistrations`, then
`Ports/Sources/PortRegistry/PublishedPorts.swift`) is `bounded-btree`,
`test-graphs-workers`, `sailfish`. The scenario that runs when the runner dies is
therefore `sailfish` `ThreeNodes` = case **`sailfish-1`** (`maximumStateLimit` 1,000,000,
`timeoutSeconds` 3600).

Causes, in order of weight:

1. `ScenarioValidationTests` builds `NativeScenarioRun`, which retains the whole
   `ReachabilityGraph` (every state and edge as Swift values) for `graph.isComparable`.
   The pipeline's `native run` streams states to `machine.bin.gz` and keeps a graph only
   when a temporal or refinement check needs one.
2. All scenarios run in one test process, one after another; memory of earlier cases
   (`btree-bounded` took the process to about 6 GB) is not necessarily returned to the OS
   before the next large case.
3. `sailfish-1` itself: measured below; it is small.

Measurement (lane container, 4 cores, Swift 6.4.3, release `tlc-validate` built with CI's
flags in 1,440 s): `tlc-validate native check --case sailfish-1 --maximum-states 10000000`
— the same `runValidation` search the pipeline's `native run` uses, which keeps a graph here
because `Liveness` is temporal — explored 109,604 states and 300,491 edges in 522 s, all
four checks satisfied, with a **peak RSS of 206 MiB**. `native list` confirms the order:
`…graph13, …graphdh, sailfish-1, diagnostic-sailfish-fournodes`.

So `sailfish-1` is not large in itself. The 14+ GB the test process reached comes from the
test's route, not from the case: `NativeScenarioRun` (`ReachabilityGraph.check`, then
`NativeModelRun` and the fairness evaluation over the retained graph) for a liveness case
with 300k edges, on top of whatever the process kept from `btree-bounded` (about 6 GB
before `sailfish-1` started). I did not build the release test target to separate the two
(it needs a 13 GB compiler process for `SwiftTLATests`, as the CI log shows); either way the
fix is the same: run the scenarios as the pipeline does, one case per runner on the
streaming path. A 70× gap between the two routes for the same search is worth its own
look; it is outside this lane.

## 4. Design

### (a) One debug build per run, test legs on `--skip-build`

- New job `swift-build`: restores the dependency cache, runs
  `swift build --build-tests --configuration debug -Xswiftc -assert-config -Xswiftc Debug
  -Xswiftc -warnings-as-errors -j 4`, packs `.build` with `tar --zstd` (keeping
  `checkouts`, which SwiftPM needs to load the graph, and the object files, which
  `TestSupport.swift` reads; dropping `repositories`), and uploads it as
  `swift-debug-build-<sha>-<run>` (1-day retention, compression level 0 since the tarball
  is already compressed).
- On automatic runs the build is the product only (no ports), as today. On a nightly run
  and on dispatch with `upstream_examples` it sets `SWIFTTLA_UPSTREAM_EXAMPLES=1`, so the
  same one build also serves the ordinary leg. A run never compiles the package twice in
  debug.
- `swift-test-suites` legs download it, `chmod`-free (tar keeps modes), and run
  `swift test --skip-build --no-parallel --filter …` with the same flags:
  - `ordinary`: `SwiftTLATests` (with ports it also includes `PortIntegration`:
    `PublishedPortCompilerTests`, `ClientCentricModuleTests`), then the camera TLC parity
    step, unchanged.
  - `parity` (nightly / `upstream_examples` only): `SwiftTLAParityTests` minus
    `ScenarioValidationTests`; `UpstreamParityTests` joins it in debug.
- The `scenarios` leg is removed (§2). The release test build disappears with it.
- The engine-machine check moves to the release build (§4b), off the ordinary leg.

On a pull request this adds about 1.5–2 min of pack/upload/download to the ordinary path
and removes the 6-min release build from it.

### (b) The corpus as a release matrix on one prebuilt binary

- `validation-pipeline.yml` gains `workflow_call` with inputs `tier` (`fast` | `full`)
  and `swift_tla_sha`. `ci.yml` calls it as job `corpus` (skipped for a prose-only pull
  request): `fast` on pull requests and pushes, `full` on the nightly schedule and on
  dispatch with `upstream_examples`. One way to run the corpus: the same `prepare`, the
  same `validation-batch.yml` / `validation-case.yml`.
- Tier `fast` = every case in `Verification/FiniteGraph/cases.json` with `timeoutSeconds`
  ≤ 60: 32 cases today (`ap-hour-clock-composing`, …, `dag-consensus-blockdagtest`). It
  replaces the five-case smoke list and `SMOKE_CASE_IDS`. `chang-roberts-mc` (smoke,
  timeout 120) is no longer per pull request; it stays in the full tier. Raising the
  threshold to 120 would give 92 cases.
- Nightly: `ci.yml` gets `schedule: 17 2 * * *` (the documented time). The scheduled run
  is everything: product and parity tests, Apple jobs, and the corpus `full` tier in
  admission mode (`ADMISSION_MODE` is already `admission` for `schedule`). The
  pipeline's own dispatch stays for release admission and diagnostics. The pipeline's
  concurrency block is removed: called from `ci.yml`, the caller's group governs, and a
  group equal to the caller's would deadlock.
- `prepare` builds the one release binary. It also builds `swifttla-generate` with the
  same flags in the same `.build/release` and runs
  `scripts/generate-engine-machines.sh --check` there (the script gains
  `SWIFTTLA_BUILD_FLAGS` so its `swift build` uses the same flags and reuses the products).
  The binary cache key adds `scripts/generate-engine-machines.sh`; a cache entry is saved
  only after a successful job, so a hit means the same sources and toolchain already passed
  the check.
- `prepare` gets the same dependency cache as the debug build (keyed on
  `Package.resolved`, toolchain and configuration), restored only on a binary-cache miss.
- `prepare` exports the PlusCal corpus (`oracle export-pluscal … bakery boulanger kvsnap`)
  with the release binary and uploads `canonical-corpus-<sha>`. `canonical-corpus-export`
  in `ci.yml` downloads and checks it on every run that is not prose-only, instead of only
  on dispatch. The export output does not depend on the configuration (passes are pure).
- Engine-machine check, export and corpus all run on one runner build: one release
  compile per run.

### (c) One Xcode build per Apple job

`apple-platform-examples` passes one `-derivedDataPath "$RUNNER_TEMP/DerivedData"` to all
three steps (camera executable, the four Tuist apps, the adoption tests); the app check
reads `Build/Products/Debug/<app>.app` from there. Steps (1) and (3) already share the
package's DerivedData; whether Xcode reuses the package targets for the Tuist workspace is
not verified (no macOS here). Worst case it builds as today. `apple-client` is already one
`xcodebuild test`. `-jobs 1` stays (it looks deliberate for the 7 GB macOS runners).

### (d) Caching our own build products between commits

Possible, not adopted for the required checks. A checkout gives every file a new mtime, so
SwiftPM (llbuild) treats every source of this package as changed and rebuilds all our
targets; only dependencies are reused (today's cache). Setting each file's mtime to its
last commit time (`git restore-mtime`, needs full history) would make unchanged files
look unchanged and allow incremental builds across commits. The risks are the usual ones
of incremental Swift builds (stale products after flag or toolchain changes, cross-module
invalidation) in the job that admits the change, and the 10 GB cache limit: a debug
`.build` with our products is ~1 GB compressed per key and the release one similar.
Recommendation: keep caching dependencies only; revisit if build time still dominates.

### Times, before and after

| Run | Before | After (estimate) |
| --- | --- | --- |
| Pull request, first result (`swift-tests` inputs) | ordinary leg 19–32 min | `swift-build` 10–16 min + ordinary leg ~6 min = 16–22 min |
| Pull request, all checks | 20–33 min, no TLC | 25–30 min with 32 TLC comparisons (prepare 15–21 min + cases ~8–10 min); ~12 min on a binary-cache hit |
| Dispatch `upstream_examples` / nightly, Swift tests | 3 builds, 26–58 min, scenarios never finishes | ports debug build ~20 min + pack 3 min + legs in parallel ~10–14 min ≈ 35–40 min |
| Dispatch / nightly, scenarios | killed after 48–178 min | full corpus matrix: hours, bounded by the slowest cases (`timeoutSeconds` up to 8 h for 4 cases), each case on its own runner |
| Compilation per run | PR: debug + release; dispatch: 1 debug + 2 release | PR: 1 debug + 1 release; dispatch/nightly: 1 debug + 1 release |

Artifact sizes: product debug `.build` ≈ 0.9–1.0 GB compressed (the dependency cache,
which holds the same tree, is 938 MB); ports debug `.build` estimated 2–3 GB compressed
(not measured; the build job prints the size); release `tlc-validate` 276 MiB uncompressed (the whole release `.build` is 1.8 GB).
The repository is public, so artifact storage is not billed; retention is 1 day for build
artifacts.

## 5. Check names

Required checks keep their names and meaning: `swift-tests`, `apple-platform-examples`,
`canonical-corpus-export`. `swift-tests` additionally requires `swift-build` and `corpus`
(skipped only for a prose-only pull request). `canonical-corpus-export` now really checks
on every non-prose run.

Names that change (none are required): `swift-test-suites (upstream-examples)`,
`(upstream)`, `(scenarios)` → `swift-test-suites (parity)`; new `swift-build`; new
`corpus / …` jobs from the called pipeline, ending in `corpus / Validation fast cases (not
admission)` or `corpus / Independent validation admission`. The pipeline's
`Validation smoke (not admission)` becomes `Validation fast cases (not admission)`.

Documentation to update with the change: `Documentation/ProductionReadiness.md`
(validation tiers, smoke list) and `Tests/TESTING.md` (what hosted CI runs) — both already
describe triggers that no longer exist.
