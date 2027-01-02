# Test targets

All local test execution goes through `scripts/local-validation.sh`, which
locks the resources each command writes, isolates build artifacts, and stops unsafe
memory pressure. Hosted CI remains the admission authority; local runs are
diagnostic.

`LinkedCompositionTests` runs `LivenessRootSkipTests`, `LivenessSelfCheckTests` and `CheckerTerminationTests`
on the `ordinary-temporal` runner in an optimized build with assertions enabled.
Swift Testing schedules 16 disjoint ranges of 32 edge masks. The TLC supplement does
not repeat them. This keeps all 122,880 three-state judgments and
the four-state sample separate from building the compiler fixtures.

`SwiftTLATests` is the fast semantic-core target. Use it for parser, scope, operator, simultaneous-update,
structured-value, runtime, and generated-machine work:

```sh
./scripts/local-validation.sh swiftpm-test "FormalOperatorTests"
```

The filter matches suite and test identifiers the way `swift test --filter`
does. Pass a final `4` to use four compiler jobs on a large build, for example
`./scripts/local-validation.sh swiftpm-test "FormalOperatorTests" 4`. The default
is one compiler job. Both settings use the same cache lock and memory watchdog.
To measure optimized code, append `--release` after the job count or attachments
directory. For example, run `scripts/local-validation.sh swiftpm-test FormalOperatorTests 4 --release`.
SwiftPM still builds every test target before running the selected
suites. The wrapper keeps SwiftPM's incremental build cache in the worktree’s Git
directory and records a source-content key. Product builds and tests share
that cache lock. Other worktrees can run concurrently within
the host capacity and memory guards. Per-run scratch files stay outside the
working tree.

Before a product build or test, the wrapper keeps the three most recently used
linked-worktree builds in this clone. It skips any other build that is locked or
has been used by the wrapper in the past six hours. For older idle builds it
removes only `swifttla-product-cache/.build/out` under Git's worktree metadata.
SwiftPM recreates that directory on demand. The main checkout, dependency
checkouts, and evidence outside that output directory stay in place. Copy a
returned executable elsewhere if you need it beyond the reuse window.

For the external documentation package's nested-conditional probe, run from
`Tests/Fixtures/GeneratedMachineDocumentation`. The usual invocation uses the
scheme's default test configuration. Use the explicit `release` argument to
compare against optimized compilation with the same guard, package lock, worker
count and test selection.

```sh
../../../scripts/local-validation.sh xcode-test GeneratedMachineDocumentationTests/NestedConditionalClientTests
../../../scripts/local-validation.sh xcode-test GeneratedMachineDocumentationTests/NestedConditionalClientTests release
```

Keep a small model used by one suite private in that suite’s file. Put shared
fixtures in a separate file. Keep a standalone source fixture when a parser
or compiler check reads that file as an input.

During the corpus migration, build the validation CLI once per batch:

```sh
cli="$(./scripts/local-validation.sh port-build)" || exit 1
"$cli" native list
```

This builds the debug `tlc-validate` product and its dependencies in the
same guarded cache. To trial four compiler jobs on a batch, pass
`port-build 4`. The default is one job. Both use the same lock and memory
watchdog. Before compiling, check each configuration against its pinned TLC
capture. Record its selected properties, expected outcome and deadlock setting.
For an exhaustive graph comparison, the state limit must cover all reachable
states in the original. Build output goes to stderr. Stdout gives the executable
path. Use that executable for each case with separate output directories.
Finish comparisons before another build replaces the executable, or retain a
copy for the batch. Run focused tests before publication. Remove this mode and its documentation when the migration ends.

`CompositionShapeTests` holds every way of composing models: a top model, or one wrapped in an owned or a
linked model, holding an `@Owned` or `@Linked` member or copies of it, where the member has a process or not, holds
nothing, an owned or a linked model, and sends to or awaits a link it is given (195 shapes, written by
`scripts/composition-shapes.py`). Each shape that compiles must have the graph TLC finds for its export, held in
`Tests/Fixtures/CompositionShapes`, state for state and edge for edge (`ShapeGraph` says what the comparison
sees), or fail the way its listed gap says. A fix that closes a gap fails the test until the script's list drops
it; rerun the script and, if the gate's verdict changed, record the graphs again with
`FINITE_GRAPH_TOOL_ROOT=… COMPOSITION_SHAPES_RECORD=1 swift test --filter CompositionShapeTLCTests`.
`CompositionShapeTLCTests` holds TLC to the same graphs in the semantic probe step.

`SwiftTLAParityTests` contains the slower upstream corpus, finite-graph,
and temporal/symmetry conformance checks:

```sh
./scripts/local-validation.sh swiftpm-test "UpstreamParityTests"
```

## Linked preparation and root search

Run the native correctness checks from the package root. These tests use
generated machines and need no TLC installation.

```sh
scripts/local-validation.sh swiftpm-test \
  'RootShortestStopTests|ChildProcessCheckTests' 4
scripts/local-validation.sh swiftpm-test \
  'LinkedBudgetTests|LinkedPreparationTests|WorkerCancellationTests' 4
```

A blocked process must give a shorter trace than a sibling's failing next
turn. The child tests cover finished and blocked processes, crashes and
recovery. The default preparation overlap tests require at least three
active processors.

The budget cases exercise 63, 64, 65 and 81 service states, a two-state
service with 1,200 edges, and a partial row that consumes its admission
budget. Cancellation must reach a background worker during a join and leave
no partial reduction for a retry.

## What hosted CI runs

On branches with the manual upstream suite, automatic CI runs the ordinary
SwiftTLATests package suite, the engine fixed-point check and camera parity.
Dispatch `ci.yml` with `upstream_examples=true` to include the ports:

- `upstream-examples` runs the published port tests with pinned TLC and the smaller parity tests in Debug. It
  includes the fair Graph 7 Live counterexample replay and the local counting
  checks.
- `scenarios-1` reuses its Release build for UpstreamParityTests and the seven
  large graph suites. It runs those tests in a separate serial process after
  nano-large, with Debug assertions. The same selector excludes them from
  the Debug job. Each suite must report success.
- `scenarios` runs every registered scenario in Release. EWD840 Animation
  follows its simulation selection and must replay the AnimInv violation.
  The two GraphDH diagnostics and four-node Sailfish require 10,000 states,
  Graph 7 requires 100,000, and ElevatorSafetyLarge checks all 390,625 starts
  and ten million states. Unfinished checks remain undetermined. Set
  `SWIFTTLA_FULL_DIAGNOSTICS=1` for the original exhaustion and expectation
  checks on these five inputs. The independent TLC comparison is unchanged.

Full CI distributes the product tests across three Linux runners using the shared dependency cache.
Each product runs in exactly one group and must pass at least one test.

- `ordinary` runs SwiftTLATests, SwiftTLAGateTests, SwiftTLAExportTests and SwiftTLACheckedModelTests.
  It runs LinkedRunTests and ConcurrentNativeCheckTests serially from the same build to keep their
  deadlines independent of the parallel queue, then runs the semantic probes.
- `ordinary-testing` runs SwiftTLATestingTests and CompositionShapeTests.
- `ordinary-temporal` runs both bounded temporal graph sweeps.

Each job sets `SWIFTTLA_TEST_PRODUCTS` to its space-separated list of test targets.
The manifest keeps those tests, the published libraries and tools, and their
dependencies. This prevents SwiftPM from building unrelated fixtures in each job.
All three jobs build their tests and launchers together with
`swift build --build-tests`. Each parallel or serial invocation runs with
`--skip-build` and records its own Swift Testing events. Leave the variable
unset for a full local run.

The Infinite Deli builds Chapter 1 in Release and shares one Debug build across
Chapters 2–4. Each chapter runs serially in its own test process. A failure in
one Debug chapter still lets the other chapters run and fails the job.

Draft pull requests report **Draft checks** for classification, documentation,
SwiftLint, `portable-spec`, the engine machines and the Deli chapters. The three
test jobs, `portable-clients` and `apple-platform-examples` must be skipped on a
draft. A failed scheduled job still fails the draft. Draft runs use separate
check names so they cannot satisfy branch protection.

Marking the pull request ready runs full CI on the same revision. A manual
dispatch on the branch also runs the full suites by default.

Other client checks include the following.

- `portable-spec`: two tests of `Tests/Fixtures/GeneratedMachineDocumentation` on Ubuntu.
- `infinite-deli`: builds the [Infinite Deli](../Documentation/TheInfiniteDeli) package and runs each
  chapter's tests, one job per chapter.
- `portable-clients`: every test of the demo models (`Demo/Models`), and the external Swift 6
  client under both isolation defaults, on Ubuntu.
- `apple-platform-examples` (shown as "macOS apps"): the only macOS job. It builds the demo apps in `Demo/MacApps`, runs the
  tests that need Apple's frameworks, and runs the whole `GeneratedMachineDocumentation` package, SwiftUI
  views included, through `xcodebuild`. It runs on ready pull requests and pushes to main. The required
  `apple-platform-examples` check comes from `apple-platform-examples-status`, which also reports when the
  macOS job is skipped for a draft, prose-only or supplement run.

Each test leg fails if its filter selects no tests. The suites build the valid
and invalid external-consumer targets that the tests exercise. The ordinary job then
installs pinned TLC and runs the required subset with the same build. The filter
and expected results live in `scripts/check-semantic-probes.py`. Each camera
receiver must complete the original and detect the changed request. The job
also requires swapped jug labels and missing starts to fail graph comparison,
the original and redirected read to give different outcomes, superseded success
and overflow, distinct formal and Unicode keys, Unicode ordered selection,
three exploration budgets, two simulation depth limits and the expected shortest path through a tie.
It checks both fairness outcomes, vacuity,
constraints at reached boundaries, signed arithmetic and overflow, bounded
queues, traversal-dependent writes, VIEW and refinement. Missing, skipped
and duplicate observations fail the job.

### Process turns and linked calls

To compare the Inventory example, install the pinned tools with
`scripts/setup-finite-graph-tools.sh --skip-inputs` and run

```sh
FINITE_GRAPH_TOOL_ROOT="$PWD/.build/finite-graph-tools" scripts/local-validation.sh swiftpm-test \
  'CheckedOutputTLCTests|StoreNativeGraphTests|DirectedCallsTests|DirectedScheduleTests|ImplicitTurnTests' 4
```

`DirectedStoreGraphTests` and `ImplicitTurnTLCTests` extend the serialized
`CheckedOutputTLCTests` suite. Without the tool root Swift Testing skips those
comparisons. The Store and MixedStore clients use the same two operations.
TwoCounters sends the same operation twice, so its ledger distinguishes the
callers by role. Each ledger contains the initial state and 44 labeled edges.
The two requests can arrive in either order. The service and delivery queues
preserve that order, but the callers can resume in either order. This gives
38 complete schedules and 31 distinct states. The native tests also replay
each edge. The formal tests check completion under fairness and require TLC
to find the broken result and refused message in the mutated services.

### Tool-dependent verification tiers

- **Ordinary.** Run each selected test from `scripts/check-semantic-probes.py`
  with pinned tools. For suites sharing ordinary and train tests, the selected
  function names in that registry define the ordinary subset.
  `GuardFieldIdentityTests`, `ExtendedFieldIdentityFormalTests` and `PayloadFieldIdentityTests` extend
  `ExecutableFieldIdentityTests`. The registry requires their TLC results for
  nested arithmetic, lazy evaluation, rollback after collection writes and
  payload membership with and without the selected invariant.
  `OptionalLookupTurnTLCTests` extends `PrimitiveChoiceProcessBindingTests`.
  Its continuation checks and `LanguageExecutionBoundaryTLCTests` require
  both the expected graph and rejection of the reached missing key.
- **Train.** Run the remaining pinned-tool unit cases on the integrated
  candidate when their subsystem changes. `pinnedTLCIsInstalled` and
  `FINITE_GRAPH_TOOL_ROOT` identify the tool-conditional tests. A manual run of
  ci.yml with `tlc_backed_tests` builds only SwiftTLATests and SwiftTLAGateTests
  and retains the full tool-enabled selection during coverage qualification,
  except for the native liveness, Checker and shortest-trace sweeps.
  Ordinary CI runs the two shortest-trace sweeps once. Record Swift Testing
  function and case events for comparison with the ordinary run on the
  same tree. Ordinary CI runs the 137 required probe observations separately
  from its native methods. Both runs isolate LinkedRunTests and
  ConcurrentNativeCheckTests. The tool-enabled run checks scheduling and the 34 Checker
  batches together in one serial invocation. It cannot replace a full CI result.
  - `LivenessSelfCheckTests` splits 512 masks across 16 ranges. Each mask
    keeps all eight goals. The temporal job checks all 4,096 row identities.
  - `CheckerTerminationTests.smallGraphs` checks all 4,128 inputs in the temporal job.
    `CheckerSelfCheckTests` runs `comparesSmallGraphs` and checks the same inputs with TLC.
    Compare all 34 ordered input vectors and state counts using `reconcile` in
    `scripts/check-semantic-probes.py` with the temporal and TLC logs, in that order.
    All four progress claims and all invariants must pass.
    `CheckerTerminationTLCTests` also removes fairness and withholds a replay
    confirmation in separate runs.
  - `LinkedBoundaryTests` checks the reduced nested relay in TLC.
    `PublicActionExpectationTests` checks configured overflow, the fold
    outcomes and operand order with the same exports as the native tests.
  - `LoweringTests` compares linked and hand-composed delivery graphs and
    checks capacity and internal argument admission. `LinkedCopiesTests`
    checks the copied inbox graph and a rejected delivery to an absent member.
    `NestedBrokerTests` checks two concurrent requests through a nested broker.
    `RetiringDeskTests` checks that the original receiver drains before replacement.
  - `CheckerSharingTests` exports the pre-topology Checker fixture and checks
    bounded exploration and the failing receipt under the pinned heap limit.
    `OwnerSharingTests` checks ordered deliveries and lazy evaluation of the
    selected handler branch, including an invalid subscript in the other arm.
  - `NestedInitialChoicePortTests` compares the nested owned starts, labels and
    transitions with pinned TLC. A negative control removes one initial tuple and
    preserves the reachable graph.
  - `OwnedFamilyPortTests` compares both bindings and all interleavings of direct and
    nested process families with pinned TLC. A control changes one label without removing
    an edge.
  - `TemporalJudgeSelfCheckTests` compares six composed temporal searches with pinned TLC,
    including a weak exit, a strong exit and an impossible fairness assumption.
  - `InsideRunTests` compares the settling search on internal moves with pinned TLC.
  - `LiveClaimsSelfCheckTests` sends two real temporal claims through the Checker
    and TemporalJudge. It compares the responsive run with pinned TLC and checks
    that withholding a replay confirmation prevents the answer after exploration ends.
  - `PublishedRowsSelfCheckTests` checks all four combinations of a forged
    stored destination and a dishonest confirmation in Swift and pinned TLC.
    Storage corruption fails at handoff. Publishing the false trace requires
    both faults. The terminal state must refuse further replies.
  - `ClaimOrderSelfCheckTests` checks two supplied judgments through the Checker.
    It withholds a judgment on a terminal graph and an explicit confirmation
    on parallel self-loops. Replay must preserve each slot and the first verdict's witness.
  - Wide arithmetic and process scheduling: `WideIntegerArithmeticTests` compares its graph with pinned TLC.
    Overflow itself is a Swift trap now and has no probe. `SystemSchedulingModelTests` checks the exported scheduling
    model with pinned TLC.
  - Public dispatch: run `PublicActionExpectationTests` with pinned tools.
    Its overflow and fold tests also exercise native assertions without the
    tools. Only a pinned run covers their formal comparisons.
    `SeveralSuccessorExpectationTests` runs the exported probe of a send with
    several successors in pinned TLC: it reaches each expected toss and rejects
    the impossible one.
  - `EnablednessPartitionTLCTests` checks both initial branches of conditional step
    claims with pinned TLC. Finish becomes disabled and the owned pulse stays enabled.
  - Run `NativeEnablednessTests` and `ConjunctionFailureSelectionTests` with
    pinned TLC to exercise short-circuiting, guard failures and write history.
    `CheckedSummationSemanticsTests` checks missing keys, cancellation and
    the exact operands reported when a sum overflows.
  - Scheduled writes and branch histories: `OrderedWriteOutcomeTests`,
    `ScheduledWriteHistoryTests` and `NestedAlternativeOutcomeTests`.
    `ParameterizedWriteFormalTests`, `TypedFailurePayloadTests` and
    `ConfiguredWireActionDomainTests` extend `ExecutableFieldIdentityTests`.
    Select the enclosing suite to include all three.
  - Declaration identity and CASE evaluation: `ActionDeclarationBindingTests`
    and `StructuredCaseSemanticsTests`. `AssertionPathTests` compares a `break` that ends a case.
  - Process populations: `BakeryPopulationBoundaryTests` compares zero and
    one process against generated TLC. It requires the upstream ports build
    (`SWIFTTLA_UPSTREAM_EXAMPLES=1`), which includes `PortIntegration`.
  - Algorithm and engine: `ArraySortingAlgorithmTests`,
    `CompileTimeAlgorithmTLCTests`, `ConformanceAlgorithmTLCTests`,
    `LivenessAlgorithmTLCTests`, `ShortestTraceSearchPerInputTLCTests`,
    `ShortestTraceSearchTLCTests`, `SortedMergeTLCTests`,
    `StronglyConnectedComponentsPerInputTLCTests`. The `races` comparison in
    `ManagedCheckerTests` checks the bounded two-worker schedules against pinned TLC.
  - Execution and export: `ConstantProjectionRefinementTests`,
    `DictionaryKeyInsertionAndRemovalTLCTests`, `ExportedTypeOKTLCTests`,
    `HelperFunctionTLCTests`,
    `ImportedModuleByNameExportTests`, `KeyTypeParameterTests`,
    `LibraryDeclarationTests`, `NestedInstanceExportTests`,
    `RecursiveDataTLCTests`,
    `RecursiveHelperTLCTests`, `SequenceFoldExportTests`,
    `TLCIntegerRepresentationTests`, `DivisionAdmissionTLCTests`, `SwiftHelperLocalTests`,
    `ConfigurationValueExportTests`, `WideDivisionTests` and `SwiftHelperArgumentTests`.
  - Generic delivery uses `GenericModelPortTests` for renamed clients and
    forwarding, `SpecializedDeliveryPortTests` for unaddressed calls, and
    `TicketTrialExportTests` for both clients and three faulty FIFO subjects.
    These run in the TLC supplement. For the full Inventory comparison, run
    `python3 scripts/check-inventory.py` from a clean checkout on macOS
    or Linux with Swift 6.4 and Python 3.9 or later. It stages the downstream
    packages in a disposable worktree and installs pinned Java and TLC. It
    checks 108 offers × four subjects × direct Swift, generated machines,
    public `#check` and the `isolatedOffers` TLC comparison. The printed
    `.build/inventory-…` directory holds logs, plugin outputs and `four-legs.tsv`.
  - Temporal and symmetry: `DerivedKeySymmetryTLCTests`,
    `TemporalFairLassoGraphTLCTests` and the `formalSelections` comparison
    in `FairProgressMatrixTests`.
- **Admission.** Dispatch the complete registered matrix for the candidate.
  This includes the published upstream comparisons, temporal and symmetry checks
  and the required seed rows. The presence of an
  observation in ordinary CI gives no admission credit by itself.

A hand-derived expectation can catch a defect common to native Swift and the
formal export. `scripts/local-tlc-compare.sh` compares native Swift with TLC on
SwiftTLA's generated TLA+ and CFG. A comparison with the published upstream
module needs an upstream TLC run.

`ci.yml` also runs the macOS apps (`apple-platform-examples`) as a separate job, and `build`, which compiles the products only so a compile error
shows early.

No Swift test reads prose. `scripts/check-documentation.py` checks that each Swift
example marked **Example ID** in the authoring guide, Getting started, the
counter and clock guide and Generated machines equals its source in
`Tests/Fixtures/GeneratedMachineDocumentation`, and that the local links and
headings in `README.md`, `Documentation` and the DocC catalogs resolve. The `documentation` job runs it on every change, and
`swift-tests` requires it.

A pull request is prose-only when every file it touches is Markdown outside
`Examples/`, `Tests/` and `.github/`. For a prose-only pull request the `changes`
job reports it, the build and test jobs are skipped, and the aggregate check
requires successful classification, documentation and lint plus the expected skips.

Dispatch `ci.yml` with `upstream_examples` enabled to exercise the ports.
Dispatch `validation-pipeline.yml` separately
for a focused TLC comparison or a full admission run. See the [commands and
evidence requirements](../Documentation/ProductionReadiness.md#run-on-demand-checks).

The `swiftlint` job in `ci.yml`
rejects new SwiftLint violations in `Sources/`, and the required `swift-tests` check depends on it. The same check runs before each commit
once a clone turns the hook on: `git config core.hooksPath .githooks`.

Run focused local diagnosis through the approved wrapper.
