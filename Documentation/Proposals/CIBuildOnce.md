# Build once in CI: inventory, findings and design

Status: Phase 1 report, revised (lane `takeover/ci-build-once`, 11 December 2026). Measured
from hosted runs with `gh api`. Revision: the owner's corrections arrived after the first
version — the corpus Swift tests keep running, in release, built once, in parallel shards;
no TLC per pull request; `validation-pipeline.yml` keeps its TLC behaviour; a TLC-derived
targets table is designed (§6). Sections 2 and 4 describe the corrected design.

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

## 2. The corpus legs: what each checks, and where it runs now

All three legs stay Swift tests and keep every check. They move from three from-scratch
builds onto one release build with the ports and every test target, shared by artifact.

**scenarios.** `ScenarioValidationTests` runs `modelValidationScenarios()` (365 IDs today:
`cases.json` cases plus `diagnostic-…` scenarios) with 10,000,000 states, checks
`validateExpectations()`, `graph.isComparable`, and that the checked property names equal
the rendered check names. It runs in 12 shards (`SWIFTTLA_SCENARIO_SHARD=k/12`, index modulo
12), each in its own process on its own runner. For reference: the pipeline's
`dsl-native-parity` (`native run` + `compare run`) checks the same expectations plus an exact
graph match with TLC, so on release the TLC comparison is strictly stronger; per pull request
the Swift test is what runs.

**upstream.** `UpstreamParityTests` (12 tests): hand-written expectations — exact state and
edge counts (Lock 12/20), action names in the rendered TLA+, application transitions against
the checker's graph for Channel and AsynchInterface, Dijkstra populations and liveness. TLC
does not witness these. They run in the release `parity` shard (9 s today).

**upstream-examples.** `PublishedPortCompilerTests` (pinned hashes), `ClientCentricModuleTests`
and the 533 other `SwiftTLAParityTests`. They run in the release `parity` shard. Today they ran
in debug; see below for what release changes. The PlusCal export runs on the release build's
`tlc-validate`.

**Release keeps every check.** No source file in `Sources`, `Ports/Sources` or `Tests` uses
`#if DEBUG`, `debugPrecondition` or `_isDebugAssertConfiguration`. Every leg builds with
`-Xswiftc -assert-config -Xswiftc Debug`, which keeps `assert` and `precondition` active under
`-O`; integer overflow traps in `-O` as in debug. Swift Testing's `#expect`/`#require` do not
depend on the configuration. I found no check that holds only in debug. The one difference
seen so far runs the other way: swift-syntax's parser accepts deeper nesting in release
(why `swifttla-generate` is built in release). Not verified by running the suites here.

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
(it needs a 13 GB compiler process for `SwiftTLATests`, as the CI log shows); the corrected
design splits the scenarios into 12 shards, one process per shard, which separates the large
cases; if one case alone is too large for the test route, the shard's memory log will name it. A 70× gap between the two routes for the same search is worth its own
look; it is outside this lane.

## 4. Design

### (a) One debug build per run, test legs on `--skip-build`

- `swift-build`: restores the dependency cache, runs `swift build --build-tests --configuration
  debug -Xswiftc -assert-config -Xswiftc Debug -Xswiftc -warnings-as-errors -j 4` (product,
  no ports, as today), packs `.build` with `tar | zstd` (keeping `checkouts`, which SwiftPM
  needs to load the graph, and the object files, which `TestSupport.swift` reads; dropping
  `repositories`), uploads `swift-debug-build-<sha>` (1 day, compression level 0).
- `swift-test-suites (ordinary)`: downloads it and runs `swift test --skip-build --filter
  SwiftTLATests`, then the camera TLC parity step, unchanged.
- The engine-machine check moves off this path to the release build.

### (b) The corpus Swift tests in release, built once, in parallel shards

- `swift-release-build`: `SWIFTTLA_UPSTREAM_EXAMPLES=1 swift build --build-tests
  --configuration release -Xswiftc -assert-config -Xswiftc Debug -Xswiftc -warnings-as-errors
  -Xswiftc -gline-tables-only -j 4` (the flags of today's release legs) under the resource
  monitor, with a dependency cache. On the same build:
  `scripts/generate-engine-machines.sh --check` (the script gains `SWIFTTLA_BUILD_FLAGS`, so
  its `swift build` uses the same flags and finds `swifttla-generate` already built — no
  second release compile), and `tlc-validate oracle export-pluscal … bakery boulanger kvsnap`,
  uploaded as `canonical-corpus-<sha>`. Then `.build` is packed and uploaded as
  `swift-release-build-<sha>`.
- `corpus-tests`: 13 shards on the release artifact, `swift test --skip-build`:
  `parity` (`SwiftTLAParityTests|PublishedPortCompilerTests|ClientCentricModuleTests`, without
  `ScenarioValidationTests`) and `0/12` … `11/12` (`ScenarioValidationTests` with
  `SWIFTTLA_SCENARIO_SHARD`). Each shard fails if it selects no test. A malformed shard value
  fails the test rather than selecting nothing.
- Runs on every pull request and push (not prose-only). No TLC. `validation-pipeline.yml` is
  unchanged.
- The shards also remove the accumulation behind the scenarios kill (§3): each process runs
  about 30 scenarios, and `btree-bounded` and `sailfish-1` land in different shards. Whether a
  single scenario's `NativeScenarioRun` still exceeds 16 GB is not known (§3); the shard logs
  memory each minute and would show it.

### (c) One Xcode build per Apple job

Tried and reverted. In `apple-platform-examples`, steps (1) camera executable and (3) adoption
tests already share the example package's default DerivedData, so (3) reuses (1). Passing one
`-derivedDataPath` to all three steps (run 48960937971) made the job slower, not faster: the
Tuist workspace (4) rebuilt the package targets with its own settings into the shared folder,
and the test step then rebuilt them again — Tuist 246 s → 278 s, tests 121 s → 331 s, job
12 → 16 min. The Tuist apps keep their own `Derived/Build`, as before. `apple-client` is one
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
| Pull request, `swift-tests` product path | ordinary leg 19–32 min | `swift-build` 10–16 min + ordinary leg ~6 min = 16–22 min |
| Pull request, corpus | not run (manual only) | release build 40–46 min (2,317–2,785 s today; the dependency cache saves part) + pack/upload ~3 min + shards in parallel: parity ~8 min, scenario shards unknown (the scenarios suite has never finished; 73 of 365 ran in 9 min before the kill) |
| Pull request, all checks | 20–33 min | ≈ 55–90 min, bounded by the release build plus the slowest scenario shard |
| Dispatch `upstream_examples` | 3 builds (1 debug + 2 release, 20–46 min each), scenarios never finishes | gone: the corpus runs on every pull request |
| Compilation per run | PR: debug + release (`swifttla-generate`); dispatch: 1 debug + 2 release | 1 debug + 1 release |

The corpus on every pull request is the owner's call; it makes the release build the long
pole. If that is too slow, the scenario shards can run on pushes to `main` only, without a
second route.

Artifact sizes (measured in the lane container with the same toolchain): release
`.build` for `tlc-validate` only 1.8 GB uncompressed, `tlc-validate` 276 MiB; the release
build with every test target is larger (the CI job prints it). Debug `.build` with the ports
and every test target: 4.5 GB, 1.2 GB with `gzip -1` (built here in 1,015 s at `-j 3`). Product debug `.build` ≈
0.9–1.0 GB compressed (the dependency cache holding the same tree is 938 MB). The repository
is public, so artifact storage is not billed; build artifacts keep 1 day.

## 5. Check names

Required checks keep their names: `swift-tests`, `apple-platform-examples`,
`canonical-corpus-export`. `swift-tests` additionally requires `swift-build`,
`swift-release-build` and `corpus-tests` (skipped only for a prose-only pull request).
`canonical-corpus-export` now checks on every non-prose run, from the release build.

Names that change (none required): `swift-test-suites (upstream-examples)`, `(upstream)`,
`(scenarios)` → `corpus-tests (parity)` and `corpus-tests (0/12)` … `(11/12)`; new
`swift-build` and `swift-release-build`. The `upstream_examples` dispatch input is removed.

`Documentation/ProductionReadiness.md` and `Documentation/Design.md` described a
pull-request smoke and a nightly run of `validation-pipeline.yml` that #424 removed. They
now describe the real triggers: `ci.yml` on pull requests and pushes to `main` (with the
corpus Swift tests), and the pipeline only on dispatch for an explicit SHA.

The release test build needs `-Xswiftc -enable-testing`: `swift test -c release` turns on
testable imports by itself, `swift build --build-tests` has no switch for it, and the
parity tests use `@testable import UpstreamParity`. The flag is in `SWIFTTLA_BUILD_FLAGS`,
so the engine-machine check still reuses the same build.

## 6. Target numbers for the corpus (design, not implemented)

The owner wants each pull request to check the native results against known numbers from
TLC. Today no counts are recorded: `Verification/FiniteGraph/cases.json` has no counts, and
nothing in `Ports` or `Tests` holds them per case.

**Which TLC run.** `tlc-validate oracle run` does **not** run TLC on the upstream source. It
runs TLC on **our export**: `OracleCommand` calls `GeneratedTLCOracle.capture(scenario:…,
rendered: batch.render(scenario))` for every case. Its numbers therefore depend on our
compiler and must not be the targets. The pinned upstream run is the reference side of
`tlc-validate upstream run` (`UpstreamTLCParity`): it loads the module named in `cases.json`,
refuses it unless `SHA256(tla) == moduleSHA256` and `SHA256(cfg) == cfgSHA256`, runs TLC,
and keeps `reference-graph/` (graph events) and the reference verdicts
(`referenceProperties`, `referenceDeadlock`, `referencePostcondition`). Its identity
(`UpstreamReferenceCache`) excludes the Swift port. That run is the witness. The
`diagnostic-…` scenarios (about half of the 365) have no upstream source, so they get no
targets; they keep their declared expectations only.

**Table.** `Verification/FiniteGraph/targets.json`, beside `cases.json`, generated, never
edited by hand, under code-owner review with the case registry:

```json
{
  "schema": "FiniteGraphTargets",
  "cases": {
    "channel": {
      "pins": { "moduleSHA256": "…", "cfgSHA256": "…", "toolchain": "<toolchain.json SHA-256>",
                "maximumStateLimit": 1000, "symmetryReduction": "disabled" },
      "states": "<n>", "initialStates": "<n>", "edges": "<n>",
      "verdicts": { "<property>": "satisfied", "deadlock": "satisfied" },
      "counterexampleLength": null
    }
  }
}
```

**Tool.** `tlc-validate upstream targets --evidence <upstream evidence dir> --output
Verification/FiniteGraph/targets.json`: reads each case's reference graph (state, initial
and edge counts from the graph events, as `ValidationEvidenceComparison` already decodes
them) and reference verdicts, and the counterexample length for a decisive case, and writes
the row with the pins copied from `cases.json` and `toolchain.json`. It needs TLC evidence, so
it runs on the release pipeline (from the `upstream-parity` artifacts) or on the Mac.

**Per pull request check (no TLC).** In the corpus shards: for every case with a row, the
native run's distinct states, initial states, edges, verdicts and counterexample length must
equal the row. A row whose pins differ from `cases.json` / `toolchain.json`, or a
`cases.json` case with no row, is an error, never a skip (as `seeds.py check`).

**When a number changes.** The numbers come from the pinned upstream module, so they change
only when a pin changes (module or cfg hash, toolchain, exploration settings) — a change
that already needs code-owner review. That pull request carries the refreshed table,
produced by the tool from a TLC run. A compiler change cannot change a target; if the Swift
side stops matching, the compiler is wrong.

**Strength.** Equal counts and verdicts are weaker than equal graphs: two different graphs
can have the same counts. The release pipeline's edge-for-edge comparison of our machine with
TLC (and of our export with the upstream module) covers that difference.

**Why not implemented here.** Producing the table needs TLC runs, which this lane may not
do, and the tool and check are Swift changes across `UpstreamParity` and the test shards. It
fits a separate lane once a pipeline run supplies the evidence.

## 7. First hosted run of the design (run 48960937971, PR #476)

| Job | Result | Time |
| --- | --- | --- |
| `swift-build` | success: 697 s build (cold cache), `.build` 2.9 GB, artifact 556 MB, pack + upload 10 s | 12.5 min |
| `swift-test-suites (ordinary)` | success: 1,757 tests from the artifact (same count as before), camera TLC parity | 8 min |
| `swift-release-build` | success: 3,740 s build (cold cache, `-enable-testing`), engine-machine check reused it (`Build complete` in 3.2 s and 2.2 s), export; `.build` 4.6 GB, artifact 883 MB. Lowest MemAvailable during the build: 1.1 GB | 65 min |
| `canonical-corpus-export` | success | – |
| `corpus-tests (parity)` | success: 10 + 545 tests (533 + the 12 `UpstreamParityTests`) | 3 min |
| `corpus-tests` scenario shards | see below | 0.5–2 h |
| `apple-platform-examples`, `apple-client`, `portable-spec` | success | – |

Scenario shards — the first time the whole scenario suite has run. Every failure below is
pre-existing; earlier runs never reached these cases.

| Shard | Result | Cause |
| --- | --- | --- |
| 0, 6, 7 | success | |
| 2 | 1 failure, 30 cases | `diagnostic-multicar-elevator-elevatorsafetylarge`: `stateLimitExceeded(10000000)` |
| 4 | killed (out of memory) | `transaction-commit-paxoscommit` (limit 2,000,000) alone: 15 GB → 0.2 GB in 3 min |
| 5 | killed (out of memory) | `slush-medium` |
| 8 | 1 failure, 30 cases | `dijkstra-mutex-0`: `stateLimitExceeded(10000000)`. `cases.json` gives it 1,000,000,000; the test hard-codes 10,000,000, the pipeline uses `max(10,000,000, case limit)` — a test bug |
| 9 | 1 failure, then killed | `tlc-test-mc-reachability`: `stateLimitExceeded(10000000)`; then `multipaxos-smr-multipaxos-mc-small` (limit 2,100,000, timeout 8 h) out of memory |
| 11 | 1 failure, 29 cases | `diagnostic-test-graphs-workers-graphdh`: `stateLimitExceeded(10000000)` |
| 3 | 3 failures, 30 cases, 2.5 h | `nano-large` (case limit 120,130,844) and `elevator-safety-medium` (100,000,000): the hard-coded 10,000,000 again; `ewd840-anim-0` is a `simulation` case that the test runs as an exhaustive search |
| 1 | lost after 5.5 h, no log | "The hosted runner lost communication with the server" — the memory-starvation signature; the shard holds only `diagnostic-…` scenarios (31) |
| 10 | cancelled at the 5 h 50 min job limit, no log | 30 cases, including `checkpoint-coordination` (6,000,000), `keyvaluestore-mckvssafetysmall` (4,000,000, timeout 2 h), `boulanger` (10,000,000), `span-tree-five` and `least-circular-substring-small` (2,000,000 each) |

Result: `swift-tests` failed only because of the scenario shards: 4 of 12 passed, 5 completed
with failures, 3 were lost to memory or time. Every other job passed, including both
builds, the engine-machine check, `canonical-corpus-export`, the parity shard, and the Apple
and portable jobs. The scenario suite is not mergeable as a required check until the items
below are fixed.

Corrections to §3: the scenario running when the old leg died was
`diagnostic-test-graphs-workers-graphdh` (the last one started; it exceeds 10,000,000
states), not `sailfish-1`. And sharding does not stop the kills: single cases
(`transaction-commit-paxoscommit`, `slush-medium`, `multipaxos-smr-multipaxos-mc-small`)
exhaust 16 GB on their own through `NativeScenarioRun`, which keeps the whole graph as Swift
values. The pipeline's streaming route ran `sailfish-1` in 206 MiB.

What it takes to make the scenario shards green (not done here: each is a product or test
decision, and AGENTS.md stops other work for a checker bug):

1. `ScenarioValidationTests` should use the case's `maximumStateLimit` as the pipeline does
   (`dijkstra-mutex-0`, `nano-large`, `elevator-safety-medium`), and run a `simulation` case as
   a simulation (`ewd840-anim-0`), as `NativeValidationRunner.run` does.
2. The `diagnostic-…` scenarios and `tlc-test-mc-reachability` that exceed 10,000,000 states
   need a decision: a smaller configuration, or a declared limit.
3. The test route's memory: `NativeScenarioRun` should not retain the full graph for checks
   that do not need it (the streaming route exists), or the largest cases need bigger
   runners.
4. The release build's 65 min (and 1.1 GB free at its lowest) is the long pole of every pull
   request; that is the cost of running the corpus per pull request.
