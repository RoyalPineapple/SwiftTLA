# Handoff: composition shapes and PR 704 CI (25 Dec 2026, ~09:10 UTC)

## Branches and commits
- **PR 704** (first merge to main: "the author's struct is the state"): branch `claude/project-thread-hvng2x`.
  Head: `d0887cd0` (a refused `send` no longer runs inside steps unless only the busy rule refuses it; Deli Chapter02 earlyPickup). Earlier fixes on it: `9029c16d` (accessory demo macro conformances), `699ad4bd`
  (Deli chapters 2-4 MenuModel conformances), `fe94cf1e` (Deli chapter 4 queueing), `776aa999` (service poll).
- **Shapes line**: `claude/project-thread-o53tkt-shapes`, head `66c82c9e` (PR 708 merged: the gate test no longer reads
  the deleted `Tests/CompositionShapeTests/Refused` folder).
- **Owned-copy merge** (not built): git bundle at project file `copies-hold-members/owned-copies-merge.bundle`, commit
  `b48e24f0`, = owned copies given links merged onto the shapes line. Fetch: `git fetch <bundle> HEAD:owned-copies-merge`.

## State of PR 704's CI (full run 51753545404 at 68316804)
- Fixed and pushed: demos/apple examples (AccessoryResetPair), Deli chapter 4, `EveryInputLeadsToIdleTests.pollAsksAgain`
  (`MachineRun.take` in `Sources/SwiftTLA/Runtime/LiveMachine.swift` dropped a turn that read a service reply and
  changed nothing, so a polling process asked once and waited for ever). SwiftTLATestingTests: 322 pass on Linux.
- Done by the PR owner in `da5f3fd5` (CI still showed gate-plugin failures for some outside clients after it): `checkReport` is now behind
  `@_spi(Checking)`, so test clients built from source strings need `@_spi(Checking) import SwiftTLA`. Files:
  AuthoredBranchWitness, NativeCounterReport, NestedWiredModel, PendingDeliveriesAndIdle, PrimitiveTypeOwnership,
  ProcessClientBoundary, WiredSystem, InvariantQuery tests (all in `Tests/SwiftTLATests`).
- Not yet looked at: `SystemInvariantQueryTests:99` (expects the client build output to contain
  `InvalidOwners.swift:N:` for each `_ =` line; 6 issues) and `InvariantQueryTests:148` (may be the same SPI cause).
- LinkedRunTests results were still pending.

## Exact next step
1. Build `SwiftTLATests` (see below), run the failing suites with `--filter`, fix, push to `claude/project-thread-hvng2x`.
2. Start a full CI run there; mark PR 704 ready when green.

## How to build and test on Linux
- `export PATH=/opt/swift/usr/bin:$PATH`
- Build one test target: `swift build --target <Target> --configuration debug -Xswiftc -assert-config -Xswiftc Debug`
  (6-15 min cold; run long builds in the background).
- Run: `.build/out/Products/Debug-linux-x86_64/<Target>-test-runner --testing-library swift-testing --filter <Suite>`.
- TLC-backed gate tests need `FINITE_GRAPH_TOOL_ROOT=$PWD/.build/finite-graph-tools`
  (install once: `scripts/setup-finite-graph-tools.sh --skip-inputs`). `COMPOSITION_SHAPES_RECORD=1` re-records graphs.

## Shape report (195 composition shapes vs TLC)
- Build `CompositionShapeTests` as above, then:
  `COMPOSED_SHAPES_REPORT=/tmp/report.txt COMPOSITION_SHAPES_GRAPHS=<graphs dir> .build/out/Products/Debug-linux-x86_64/CompositionShapeTests-test-runner --testing-library swift-testing --filter ComposedShapeTests`
- Column 2 is the strict verdict (labels and copy ids); `loose=` is the older unlabelled one.
- Latest at shapes `2ff6df6c`: 157/195 loose, 154 strict; 15 crash and 18 missing (owned copies: the bundle above
  targets them), 5 differ (export bug; the idle guard being built on the shared-protocol line fixes them).

## Outside-client tests on 704 (branch claude/project-thread-hbx1gz-clients, on top of d0887cd0)
Five failing tests, four distinct gate refusals (both counts are right: two tests share refusal 1). Cause: since
da5f3fd5 a client built in a test goes through `swifttla-export` first (TestSupport `gateRecord`); when the gate
refuses the client's model there is no record, and the macro then fails with "The macro cannot judge this model alone".
| Test (Tests/SwiftTLATests/...) | Gate's real error | Fix |
|---|---|---|
| Semantics/WiredSystemTests.swift:152 membersInAnotherFile | System.swift:9:46 "This call can say no, and the step has already changed the model above it" (phone writes in `tapPair`, then `device.pairRequested`/`phone.paired` can refuse) | model reordered: `tapPair` tests `!device.checking` at its top; the phone's `paired` takes the answer without a test (`orderedBody`, `membersFile`). Still 2 states and DEADLOCK. |
| Semantics/WiredSystemTests.swift:260 actionNotForwarded (passing half) | same as above | same `orderedBody` |
| Frontend/ProcessClientBoundaryTests.swift:52 | Counter.swift:19:17 "A procedure is a `private func name() async throws` and may return a value." (a plain `public func label() async`) | GAP: `label()` removed from the turn test; new test `ordinaryAsyncMethodIsRefused` asserts the message at 19:17 |
| Frontend/PrimitiveTypeOwnershipTests.swift:64 | NominalPrimitiveNames.swift:6:15 "An enum is plain, `Int` or `String` here, and may be `CaseIterable`." | GAP: client run replaced by `runGateOnly` asserting that message |
| Frontend/PrimitiveTypeOwnershipTests.swift:113 | PrimitiveAliases.swift:6:15 "`typealias Int` changes what a standard name means for every model in the module" | RULE: same; message now adds "give the alias a name of its own." (GateTests.swift:354-379 updated) |
- New helper: `runGateOnly(files:)` in Tests/SwiftTLATests/Support/TestSupport.swift (runs `swifttla-export` only).
- Main refuses the same three models: `git worktree add /tmp/m origin/main && cd /tmp/m && swift build --product
  swifttla-export`, then `.build/out/Products/Debug-linux-x86_64/swifttla-export --output o --record r.swift --module
  GeneratedConsumer <Model>.swift`. Done 25 Dec: all three refused with the same messages.
- Check: build `SwiftTLATests` (about 15 min), then `PATH=/opt/swift/usr/bin:$PATH .build/out/Products/Debug-linux-x86_64/
  SwiftTLATests-test-runner --testing-library swift-testing --filter "WiredSystemTests|PrimitiveTypeOwnershipTests|ProcessClientBoundaryTests"`:
  expect "25 tests in 3 suites passed". PATH must hold swiftc, or every client fails with "env: 'swiftc'".

## N1 cause (for after 704)
A false Swift `assert` in an `@Action` of a model WITH a process traps the check. The gate makes "asserting copies"
(`Gate.assertionMethods`, Sources/GateCore/TurnSites.swift; called from ModelReader.swift ~1471) only for process
steps, and `StructModelSyntax` keeps them only for process models. A process model's actions are run by the checker
on the author's struct (`_checkArrivalEvaluation` -> `_visitSuccessors` -> `bump()`), so the real `assert` fires.
Without a process the action goes through the formal path and the assert is the invariant `__step_assert_bump_0`.
Fix direction: make asserting copies for asserting `@Action` methods too and run them first (`_assertionsHold`, as
`authoredTurnCall` does for turns), so the path is refused and the exported `bump_defined` invariant reports it.
Test: reviewer's model AsA (project file soundness/review-704/cases/a/Models.swift).

## Gate gaps to fix after 704 (tests assert today's refusal and say it is a gap)
- A plain `async` method beside a process (`public func label() async -> String`) is refused as a procedure
  ("A procedure is a `private func name() async throws`"). Test: ProcessClientBoundaryTests.ordinaryAsyncMethodIsRefused.
- A model's own enum named after a standard type (`enum Int: Swift.Int`, with `Swift.`-qualified fields) is not read
  by the gate ("An enum is plain, `Int` or `String` here"). Test: PrimitiveTypeOwnershipTests.nominalNamesAndQualifiedPrimitives.
- Refused on purpose, not a gap: a model's own `typealias Int` (message now ends "give the alias a name of its own").
- Main's gate refuses all three too, so 704 is not a regression for packages with the gate plugin.

## Waiting (do not start until told)
- Shape report on the owned-copy bundle.
- Review note N1 on 704: `checkReport` crashes instead of reporting when an `@Action` of a process model has a false
  `assert`. Fix for the second merge with the reviewer's model AsA as the test; not in 704.
- Copies line run F3: branch `claude/project-thread-6vefh7-owned-removal` (`a199d0ec`): record `T_OC_CloseNNS` and
  `T_OC_ClosePNA` (GateTests, filter LinkedCopiesTLCTests, record mode), then CompositionShapeTests filter OwnedRemovalTests.

## Traps
- Never hand-edit `Sources/SwiftTLA/Engine` (generated). The commit hook runs SwiftLint (line length 150).
- `OwnStepTLCTests` fails anywhere: `Tests/Fixtures/OwnStepShapes/*.graph` were never committed.
- c12d48d7 (copies line) reorders fields in caller records in TLC's output: same graphs, re-record text only.
- `UnevenSendsTests.checkIsTLC` must use the composer graph (`ComposedTop`); the system machine refuses copies that hold members.
